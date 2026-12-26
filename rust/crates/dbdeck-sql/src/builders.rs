use dbdeck_core::{
    AddConstraintInput, AddForeignKeyInput, AlterColumnInput, CellValue, ColumnDefInput,
    ColumnMeta, ColumnValueInput, CreateIndexInput, DbError, DbResult, EngineKind, FilterOperator,
    RowDeleteInput, RowUpdateInput, TableColumnInfo, TableDetails, TableFilterSpec, TableQuerySpec,
};

use crate::{quote_identifier, quote_table_ref};

/// Safely formats a SQL string literal by doubling single quotes.
pub fn quote_string_literal(value: &str) -> String {
    format!("'{}'", value.replace('\'', "''"))
}

/// Formats an optional value as SQL `NULL` or a safely quoted literal.
pub fn format_value_literal(value: Option<&str>) -> String {
    match value {
        None => "NULL".to_string(),
        Some(v) => quote_string_literal(v),
    }
}

/// Validates a SQL data type expression to prevent injection while allowing
/// parameterized types like `VARCHAR(255)`, `DECIMAL(10, 2)`, `TIMESTAMP WITH TIME ZONE`, `INT[]`.
pub fn validate_data_type(data_type: &str) -> DbResult<String> {
    let trimmed = data_type.trim();
    if trimmed.is_empty() || trimmed.len() > 80 {
        return Err(DbError::InvalidConfig(
            "Column data type must be 1..=80 characters".to_string(),
        ));
    }
    let ok = trimmed.chars().all(|c| {
        c.is_ascii_alphanumeric()
            || matches!(c, ' ' | '_' | '(' | ')' | ',' | '[' | ']')
    });
    if !ok {
        return Err(DbError::InvalidConfig(format!(
            "Invalid characters in column data type: {trimmed}"
        )));
    }
    Ok(trimmed.to_string())
}

/// Builds a WHERE clause from structured table column filters.
pub fn build_where_clause(filters: &[TableFilterSpec], engine: EngineKind) -> String {
    if filters.is_empty() {
        return String::new();
    }
    let mut parts = Vec::with_capacity(filters.len());
    for f in filters {
        let col = quote_identifier(&f.column, engine);
        let raw = f.value.as_deref().unwrap_or("");
        let expr = match f.operator {
            FilterOperator::IsNull => format!("{col} IS NULL"),
            FilterOperator::IsNotNull => format!("{col} IS NOT NULL"),
            FilterOperator::Eq => format!("{col} = {}", quote_string_literal(raw)),
            FilterOperator::Neq => format!("{col} <> {}", quote_string_literal(raw)),
            FilterOperator::Gt => format!("{col} > {}", quote_string_literal(raw)),
            FilterOperator::Gte => format!("{col} >= {}", quote_string_literal(raw)),
            FilterOperator::Lt => format!("{col} < {}", quote_string_literal(raw)),
            FilterOperator::Lte => format!("{col} <= {}", quote_string_literal(raw)),
            FilterOperator::Contains => {
                let pattern = format!("%{}%", raw.replace('%', "\\%").replace('_', "\\_"));
                match engine {
                    EngineKind::Postgres | EngineKind::DuckDb => {
                        format!("CAST({col} AS TEXT) ILIKE {}", quote_string_literal(&pattern))
                    }
                    EngineKind::Mysql | EngineKind::MariaDb => {
                        format!("LOWER(CAST({col} AS CHAR)) LIKE LOWER({})", quote_string_literal(&pattern))
                    }
                    EngineKind::Sqlite | EngineKind::MongoDb | EngineKind::Redis => {
                        format!("CAST({col} AS TEXT) LIKE {}", quote_string_literal(&pattern))
                    }
                }
            }
            FilterOperator::StartsWith => {
                let pattern = format!("{}%", raw.replace('%', "\\%").replace('_', "\\_"));
                match engine {
                    EngineKind::Postgres | EngineKind::DuckDb => {
                        format!("CAST({col} AS TEXT) ILIKE {}", quote_string_literal(&pattern))
                    }
                    EngineKind::Mysql | EngineKind::MariaDb => {
                        format!("LOWER(CAST({col} AS CHAR)) LIKE LOWER({})", quote_string_literal(&pattern))
                    }
                    EngineKind::Sqlite | EngineKind::MongoDb | EngineKind::Redis => {
                        format!("CAST({col} AS TEXT) LIKE {}", quote_string_literal(&pattern))
                    }
                }
            }
        };
        parts.push(expr);
    }
    format!(" WHERE {}", parts.join(" AND "))
}

/// Builds `(data_sql, count_sql)` for paginated, sorted, filtered table browsing.
pub fn build_table_page_queries(spec: &TableQuerySpec, engine: EngineKind) -> (String, String) {
    let target = quote_table_ref(spec.schema.as_deref(), &spec.table, engine);
    let where_clause = build_where_clause(&spec.filters, engine);
    let order_clause = match &spec.sort {
        Some(sort) => format!(
            " ORDER BY {} {}",
            quote_identifier(&sort.column, engine),
            if sort.ascending { "ASC" } else { "DESC" }
        ),
        None => String::new(),
    };
    let limit = spec.limit.max(1);
    let data_sql = format!(
        "SELECT * FROM {target}{where_clause}{order_clause} LIMIT {limit} OFFSET {}",
        spec.offset
    );
    let count_sql = format!("SELECT COUNT(*) FROM {target}{where_clause}");
    (data_sql, count_sql)
}

pub fn build_insert_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    row: &[ColumnValueInput],
) -> DbResult<String> {
    if row.is_empty() {
        return Err(DbError::InvalidConfig(
            "Insert row must contain at least one column".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let cols: Vec<String> = row
        .iter()
        .map(|c| quote_identifier(&c.column, engine))
        .collect();
    let vals: Vec<String> = row
        .iter()
        .map(|c| format_value_literal(c.value.as_deref()))
        .collect();
    Ok(format!(
        "INSERT INTO {target} ({}) VALUES ({})",
        cols.join(", "),
        vals.join(", ")
    ))
}

pub fn build_update_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    update: &RowUpdateInput,
) -> DbResult<String> {
    if update.set_columns.is_empty() {
        return Err(DbError::InvalidConfig(
            "Update must specify at least one modified column".to_string(),
        ));
    }
    if update.match_columns.is_empty() {
        return Err(DbError::InvalidConfig(
            "Update must specify row match columns to avoid full-table overwrite".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let sets: Vec<String> = update
        .set_columns
        .iter()
        .map(|c| {
            format!(
                "{} = {}",
                quote_identifier(&c.column, engine),
                format_value_literal(c.value.as_deref())
            )
        })
        .collect();
    let wheres = build_row_match_clause(&update.match_columns, engine);
    Ok(format!(
        "UPDATE {target} SET {} WHERE {wheres}",
        sets.join(", ")
    ))
}

pub fn build_delete_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    delete: &RowDeleteInput,
) -> DbResult<String> {
    if delete.match_columns.is_empty() {
        return Err(DbError::InvalidConfig(
            "Delete must specify row match columns to avoid deleting all rows".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let wheres = build_row_match_clause(&delete.match_columns, engine);
    Ok(format!("DELETE FROM {target} WHERE {wheres}"))
}

fn build_row_match_clause(cols: &[ColumnValueInput], engine: EngineKind) -> String {
    cols.iter()
        .map(|c| {
            let ident = quote_identifier(&c.column, engine);
            match &c.value {
                None => format!("{ident} IS NULL"),
                Some(v) => format!("{ident} = {}", quote_string_literal(v)),
            }
        })
        .collect::<Vec<_>>()
        .join(" AND ")
}

fn format_default_expr(engine: EngineKind, raw: &str) -> String {
    let trimmed = raw.trim();
    if engine == EngineKind::Sqlite
        && trimmed.contains('(')
        && !trimmed.starts_with('\'')
        && !(trimmed.starts_with('(') && trimmed.ends_with(')'))
    {
        format!("({trimmed})")
    } else {
        trimmed.to_string()
    }
}

/// Returns the dialect-native SQL DEFAULT expression that auto-generates a UUID v4.
pub fn uuid_default_expr(engine: EngineKind) -> &'static str {
    match engine {
        EngineKind::Postgres => "gen_random_uuid()",
        EngineKind::DuckDb => "uuid()",
        EngineKind::Mysql => "(UUID())",
        EngineKind::MariaDb => "UUID()",
        EngineKind::Sqlite | EngineKind::MongoDb | EngineKind::Redis => {
            "(lower(hex(randomblob(4)) || '-' || hex(randomblob(2)) || '-4' || substr(hex(randomblob(2)),2) || '-' || substr('89ab',abs(random()) % 4 + 1, 1) || substr(hex(randomblob(2)),2) || '-' || hex(randomblob(6))))"
        }
    }
}

pub fn build_create_table_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    columns: &[ColumnDefInput],
) -> DbResult<String> {
    if table.trim().is_empty() {
        return Err(DbError::InvalidConfig("Table name is required".to_string()));
    }
    if columns.is_empty() {
        return Err(DbError::InvalidConfig(
            "At least one column is required to create a table".to_string(),
        ));
    }

    let target = quote_table_ref(schema, table.trim(), engine);
    let mut defs = Vec::new();
    let mut pk_cols = Vec::new();
    let mut inline_sqlite_pk = false;

    for col in columns {
        if col.name.trim().is_empty() {
            return Err(DbError::InvalidConfig("Column name cannot be empty".to_string()));
        }
        let col_ident = quote_identifier(col.name.trim(), engine);
        let col_type = validate_data_type(&col.data_type)?;

        let mut line = if engine == EngineKind::Sqlite && col.auto_increment {
            // SQLite requires inline `INTEGER PRIMARY KEY AUTOINCREMENT`.
            inline_sqlite_pk = true;
            format!("{col_ident} INTEGER PRIMARY KEY AUTOINCREMENT")
        } else {
            let mut base = format!("{col_ident} {col_type}");
            if col.auto_increment {
                match engine {
                    EngineKind::Postgres => {
                        let upper = col_type.to_uppercase();
                        if !upper.contains("SERIAL") {
                            base.push_str(" GENERATED BY DEFAULT AS IDENTITY");
                        }
                    }
                    EngineKind::Mysql | EngineKind::MariaDb => {
                        base.push_str(" AUTO_INCREMENT");
                    }
                    EngineKind::Sqlite
                    | EngineKind::DuckDb
                    | EngineKind::MongoDb
                    | EngineKind::Redis => {}
                }
            }
            if !col.nullable || col.is_primary_key || col.auto_increment {
                base.push_str(" NOT NULL");
            }
            let effective_default = if col.auto_uuid && !col.auto_increment {
                Some(uuid_default_expr(engine))
            } else {
                col.default_value
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
            };
            if let Some(def) = effective_default {
                let formatted = format_default_expr(engine, def);
                base.push_str(&format!(" DEFAULT {formatted}"));
            }
            base
        };

        if engine == EngineKind::Sqlite && col.auto_increment && !col.nullable {
            line.push_str(" NOT NULL");
        }

        defs.push(line);
        if col.is_primary_key && !(engine == EngineKind::Sqlite && col.auto_increment) {
            pk_cols.push(col_ident);
        }
    }

    if !pk_cols.is_empty() && !inline_sqlite_pk {
        defs.push(format!("PRIMARY KEY ({})", pk_cols.join(", ")));
    }

    Ok(format!(
        "CREATE TABLE {target} (\n  {}\n)",
        defs.join(",\n  ")
    ))
}

pub fn build_drop_table_sql(engine: EngineKind, schema: Option<&str>, table: &str) -> String {
    let target = quote_table_ref(schema, table, engine);
    format!("DROP TABLE {target}")
}

pub fn build_truncate_table_sql(engine: EngineKind, schema: Option<&str>, table: &str) -> String {
    let target = quote_table_ref(schema, table, engine);
    match engine {
        EngineKind::Sqlite => format!("DELETE FROM {target}"),
        EngineKind::Postgres
        | EngineKind::DuckDb
        | EngineKind::Mysql
        | EngineKind::MariaDb
        | EngineKind::MongoDb
        | EngineKind::Redis => {
            format!("TRUNCATE TABLE {target}")
        }
    }
}

pub fn build_add_column_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    col: &ColumnDefInput,
) -> DbResult<String> {
    if col.name.trim().is_empty() {
        return Err(DbError::InvalidConfig("Column name is required".to_string()));
    }
    let target = quote_table_ref(schema, table, engine);
    let col_ident = quote_identifier(col.name.trim(), engine);
    let col_type = validate_data_type(&col.data_type)?;
    let mut sql = format!("ALTER TABLE {target} ADD COLUMN {col_ident} {col_type}");
    if col.auto_increment {
        match engine {
            EngineKind::Postgres => {
                if !col_type.to_uppercase().contains("SERIAL") {
                    sql.push_str(" GENERATED BY DEFAULT AS IDENTITY");
                }
            }
            EngineKind::Mysql | EngineKind::MariaDb => {
                sql.push_str(" AUTO_INCREMENT");
            }
            EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
                return Err(DbError::InvalidConfig(
                    "Auto-increment via ALTER TABLE ADD COLUMN is not supported on this engine; use a sequence or define it on CREATE TABLE.".to_string(),
                ));
            }
        }
    }
    if !col.nullable || col.auto_increment {
        sql.push_str(" NOT NULL");
    }
    let effective_default = if col.auto_uuid && !col.auto_increment {
        Some(uuid_default_expr(engine))
    } else {
        col.default_value
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
    };
    if let Some(def) = effective_default {
        let formatted = format_default_expr(engine, def);
        sql.push_str(&format!(" DEFAULT {formatted}"));
    }
    Ok(sql)
}

pub fn build_drop_column_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    column_name: &str,
) -> String {
    let target = quote_table_ref(schema, table, engine);
    let col_ident = quote_identifier(column_name, engine);
    format!("ALTER TABLE {target} DROP COLUMN {col_ident}")
}

/// Builds one or more dialect-appropriate DDL statements to modify a column's name, type, nullability, and default.
pub fn build_alter_column_statements(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    alter: &AlterColumnInput,
) -> DbResult<Vec<String>> {
    if alter.old_name.trim().is_empty() || alter.new_name.trim().is_empty() {
        return Err(DbError::InvalidConfig(
            "Old and new column names are required".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let old_ident = quote_identifier(alter.old_name.trim(), engine);
    let new_ident = quote_identifier(alter.new_name.trim(), engine);
    let col_type = validate_data_type(&alter.data_type)?;

    match engine {
        EngineKind::Mysql | EngineKind::MariaDb => {
            let null_clause = if alter.nullable && !alter.auto_increment {
                "NULL"
            } else {
                "NOT NULL"
            };
            let ai_clause = if alter.auto_increment {
                " AUTO_INCREMENT"
            } else {
                ""
            };
            let effective_default = if alter.auto_uuid && !alter.auto_increment {
                Some(uuid_default_expr(engine))
            } else if alter.auto_increment {
                None
            } else {
                alter
                    .default_value
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
            };
            let default_clause = match effective_default {
                Some(def) => format!(" DEFAULT {def}"),
                None => String::new(),
            };
            Ok(vec![format!(
                "ALTER TABLE {target} CHANGE COLUMN {old_ident} {new_ident} {col_type} {null_clause}{ai_clause}{default_clause}"
            )])
        }
        EngineKind::Postgres => {
            let mut stmts = Vec::new();
            if alter.old_name.trim() != alter.new_name.trim() {
                stmts.push(format!(
                    "ALTER TABLE {target} RENAME COLUMN {old_ident} TO {new_ident}"
                ));
            }
            stmts.push(format!(
                "ALTER TABLE {target} ALTER COLUMN {new_ident} TYPE {col_type} USING {new_ident}::{col_type}"
            ));
            if alter.nullable && !alter.auto_increment {
                stmts.push(format!(
                    "ALTER TABLE {target} ALTER COLUMN {new_ident} DROP NOT NULL"
                ));
            } else {
                stmts.push(format!(
                    "ALTER TABLE {target} ALTER COLUMN {new_ident} SET NOT NULL"
                ));
            }
            if alter.auto_increment {
                stmts.push(format!(
                    "ALTER TABLE {target} ALTER COLUMN {new_ident} DROP DEFAULT"
                ));
                stmts.push(format!(
                    "ALTER TABLE {target} ALTER COLUMN {new_ident} ADD GENERATED BY DEFAULT AS IDENTITY"
                ));
            } else {
                let effective_default = if alter.auto_uuid {
                    Some(uuid_default_expr(engine))
                } else {
                    alter
                        .default_value
                        .as_deref()
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                };
                match effective_default {
                    Some(def) => stmts.push(format!(
                        "ALTER TABLE {target} ALTER COLUMN {new_ident} SET DEFAULT {def}"
                    )),
                    None => stmts.push(format!(
                        "ALTER TABLE {target} ALTER COLUMN {new_ident} DROP DEFAULT"
                    )),
                }
            }
            Ok(stmts)
        }
        EngineKind::DuckDb => {
            let mut stmts = Vec::new();
            if alter.old_name.trim() != alter.new_name.trim() {
                stmts.push(format!(
                    "ALTER TABLE {target} RENAME COLUMN {old_ident} TO {new_ident}"
                ));
            }
            stmts.push(format!(
                "ALTER TABLE {target} ALTER COLUMN {new_ident} TYPE {col_type}"
            ));
            Ok(stmts)
        }
        EngineKind::Sqlite | EngineKind::MongoDb | EngineKind::Redis => {
            // SQLite supports RENAME COLUMN natively; changing type/nullability/default on an existing column
            // is handled by rebuilding the table cleanly inside the driver/engine if needed.
            if alter.old_name.trim() != alter.new_name.trim() {
                Ok(vec![format!(
                    "ALTER TABLE {target} RENAME COLUMN {old_ident} TO {new_ident}"
                )])
            } else {
                Ok(Vec::new())
            }
        }
    }
}

pub fn build_create_index_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    input: &CreateIndexInput,
) -> DbResult<String> {
    if input.name.trim().is_empty() {
        return Err(DbError::InvalidConfig("Index name is required".to_string()));
    }
    if input.columns.is_empty() {
        return Err(DbError::InvalidConfig(
            "Select at least one column for the index".to_string(),
        ));
    }
    let unique = if input.is_unique { "UNIQUE " } else { "" };
    let idx_ident = quote_identifier(input.name.trim(), engine);
    let target = quote_table_ref(schema, table, engine);
    let cols = input
        .columns
        .iter()
        .map(|c| quote_identifier(c.trim(), engine))
        .collect::<Vec<_>>()
        .join(", ");
    Ok(format!("CREATE {unique}INDEX {idx_ident} ON {target} ({cols})"))
}

pub fn build_drop_index_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    index_name: &str,
) -> String {
    let idx_ident = quote_identifier(index_name.trim(), engine);
    match engine {
        EngineKind::Mysql | EngineKind::MariaDb => {
            let target = quote_table_ref(schema, table, engine);
            format!("DROP INDEX {idx_ident} ON {target}")
        }
        EngineKind::Postgres => match schema.filter(|s| !s.trim().is_empty()) {
            Some(s) => format!("DROP INDEX {}.{}", quote_identifier(s, engine), idx_ident),
            None => format!("DROP INDEX {idx_ident}"),
        },
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            format!("DROP INDEX {idx_ident}")
        }
    }
}

fn validate_fk_action(action: &str) -> DbResult<&'static str> {
    match action.trim().to_uppercase().as_str() {
        "" | "NO ACTION" => Ok("NO ACTION"),
        "RESTRICT" => Ok("RESTRICT"),
        "CASCADE" => Ok("CASCADE"),
        "SET NULL" => Ok("SET NULL"),
        "SET DEFAULT" => Ok("SET DEFAULT"),
        other => Err(DbError::InvalidConfig(format!(
            "Unsupported foreign key action: {other}"
        ))),
    }
}

pub fn build_add_foreign_key_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    input: &AddForeignKeyInput,
) -> DbResult<String> {
    if engine == EngineKind::Sqlite {
        return Err(DbError::UnsupportedCapability(
            "SQLite does not support ALTER TABLE ADD FOREIGN KEY directly; define foreign keys at CREATE TABLE time or via SQL console.".to_string(),
        ));
    }
    if input.name.trim().is_empty() || input.ref_table.trim().is_empty() {
        return Err(DbError::InvalidConfig(
            "Constraint name and referenced table are required".to_string(),
        ));
    }
    if input.columns.is_empty() || input.ref_columns.is_empty() {
        return Err(DbError::InvalidConfig(
            "Local and referenced columns are required".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let ref_target = quote_table_ref(input.ref_schema.as_deref(), input.ref_table.trim(), engine);
    let fk_name = quote_identifier(input.name.trim(), engine);
    let local_cols = input
        .columns
        .iter()
        .map(|c| quote_identifier(c.trim(), engine))
        .collect::<Vec<_>>()
        .join(", ");
    let ref_cols = input
        .ref_columns
        .iter()
        .map(|c| quote_identifier(c.trim(), engine))
        .collect::<Vec<_>>()
        .join(", ");
    let on_delete = validate_fk_action(&input.on_delete)?;
    let on_update = validate_fk_action(&input.on_update)?;
    Ok(format!(
        "ALTER TABLE {target} ADD CONSTRAINT {fk_name} FOREIGN KEY ({local_cols}) REFERENCES {ref_target} ({ref_cols}) ON DELETE {on_delete} ON UPDATE {on_update}"
    ))
}

pub fn build_drop_foreign_key_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    fk_name: &str,
) -> DbResult<String> {
    if engine == EngineKind::Sqlite {
        return Err(DbError::UnsupportedCapability(
            "SQLite does not support ALTER TABLE DROP FOREIGN KEY directly.".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let fk_ident = quote_identifier(fk_name.trim(), engine);
    match engine {
        EngineKind::Mysql | EngineKind::MariaDb => {
            Ok(format!("ALTER TABLE {target} DROP FOREIGN KEY {fk_ident}"))
        }
        EngineKind::Postgres => Ok(format!("ALTER TABLE {target} DROP CONSTRAINT {fk_ident}")),
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            Err(DbError::UnsupportedCapability(format!(
                "{} does not support ALTER TABLE DROP FOREIGN KEY directly.",
                engine.display_name()
            )))
        }
    }
}

pub fn build_add_constraint_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    input: &AddConstraintInput,
) -> DbResult<String> {
    if engine == EngineKind::Sqlite {
        return Err(DbError::UnsupportedCapability(
            "SQLite does not support ALTER TABLE ADD CONSTRAINT directly (use Create Index with Unique, or define CHECK in CREATE TABLE).".to_string(),
        ));
    }
    if input.name.trim().is_empty() {
        return Err(DbError::InvalidConfig(
            "Constraint name is required".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let c_name = quote_identifier(input.name.trim(), engine);
    match input.kind.trim().to_uppercase().as_str() {
        "UNIQUE" => {
            if input.columns.is_empty() {
                return Err(DbError::InvalidConfig(
                    "Select at least one column for UNIQUE constraint".to_string(),
                ));
            }
            let cols = input
                .columns
                .iter()
                .map(|c| quote_identifier(c.trim(), engine))
                .collect::<Vec<_>>()
                .join(", ");
            Ok(format!(
                "ALTER TABLE {target} ADD CONSTRAINT {c_name} UNIQUE ({cols})"
            ))
        }
        "CHECK" => {
            let expr = input
                .check_expression
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .ok_or_else(|| {
                    DbError::InvalidConfig("CHECK expression is required".to_string())
                })?;
            Ok(format!(
                "ALTER TABLE {target} ADD CONSTRAINT {c_name} CHECK ({expr})"
            ))
        }
        other => Err(DbError::InvalidConfig(format!(
            "Unsupported constraint kind: {other}"
        ))),
    }
}

pub fn build_drop_constraint_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    constraint_name: &str,
) -> DbResult<String> {
    if engine == EngineKind::Sqlite {
        return Err(DbError::UnsupportedCapability(
            "SQLite does not support ALTER TABLE DROP CONSTRAINT directly.".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let c_ident = quote_identifier(constraint_name.trim(), engine);
    match engine {
        EngineKind::Postgres => Ok(format!("ALTER TABLE {target} DROP CONSTRAINT {c_ident}")),
        EngineKind::Mysql | EngineKind::MariaDb => {
            Ok(format!("ALTER TABLE {target} DROP CHECK {c_ident}"))
        }
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            Err(DbError::UnsupportedCapability(format!(
                "{} does not support ALTER TABLE DROP CONSTRAINT directly.",
                engine.display_name()
            )))
        }
    }
}

pub fn build_drop_trigger_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    trigger_name: &str,
) -> String {
    let trig_ident = quote_identifier(trigger_name.trim(), engine);
    match engine {
        EngineKind::Postgres => {
            let target = quote_table_ref(schema, table, engine);
            format!("DROP TRIGGER {trig_ident} ON {target}")
        }
        EngineKind::Mysql | EngineKind::MariaDb => match schema.filter(|s| !s.trim().is_empty()) {
            Some(s) => format!("DROP TRIGGER {}.{}", quote_identifier(s, engine), trig_ident),
            None => format!("DROP TRIGGER {trig_ident}"),
        },
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            format!("DROP TRIGGER {trig_ident}")
        }
    }
}

/// Splits a multi-statement `.sql` script into individual executable statements,
/// preserving string literals (`'...'`), quoted identifiers (`"..."`, `` `...` ``),
/// line comments (`-- ...`), block comments (`/* ... */`), and PostgreSQL
/// dollar-quoted blocks (`$tag$ ... $tag$`).
pub fn split_sql_statements(script: &str) -> Vec<String> {
    let bytes = script.as_bytes();
    let len = bytes.len();
    let mut stmts = Vec::new();
    let mut start = 0usize;
    let mut i = 0usize;
    let mut in_single = false;
    let mut in_double = false;
    let mut in_backtick = false;
    let mut in_line_comment = false;
    let mut in_block_comment = false;
    let mut dollar_tag: Option<String> = None;
    let mut compound_depth = 0usize;

    while i < len {
        let ch = bytes[i];
        let next = if i + 1 < len { Some(bytes[i + 1]) } else { None };

        if in_line_comment {
            if ch == b'\n' {
                in_line_comment = false;
            }
            i += 1;
            continue;
        }
        if in_block_comment {
            if ch == b'*' && next == Some(b'/') {
                in_block_comment = false;
                i += 2;
            } else {
                i += 1;
            }
            continue;
        }
        if let Some(ref tag) = dollar_tag {
            if script[i..].starts_with(tag) {
                i += tag.len();
                dollar_tag = None;
            } else {
                i += 1;
            }
            continue;
        }
        if in_single {
            if ch == b'\'' {
                if next == Some(b'\'') {
                    i += 2;
                } else {
                    in_single = false;
                    i += 1;
                }
            } else if ch == b'\\' && next.is_some() {
                i += 2;
            } else {
                i += 1;
            }
            continue;
        }
        if in_double {
            if ch == b'"' {
                if next == Some(b'"') {
                    i += 2;
                } else {
                    in_double = false;
                    i += 1;
                }
            } else {
                i += 1;
            }
            continue;
        }
        if in_backtick {
            if ch == b'`' {
                if next == Some(b'`') {
                    i += 2;
                } else {
                    in_backtick = false;
                    i += 1;
                }
            } else {
                i += 1;
            }
            continue;
        }

        if ch == b'-' && next == Some(b'-') {
            in_line_comment = true;
            i += 2;
            continue;
        }
        if ch == b'/' && next == Some(b'*') {
            in_block_comment = true;
            i += 2;
            continue;
        }
        if ch == b'\'' {
            in_single = true;
            i += 1;
            continue;
        }
        if ch == b'"' {
            in_double = true;
            i += 1;
            continue;
        }
        if ch == b'`' {
            in_backtick = true;
            i += 1;
            continue;
        }
        if ch == b'$' {
            // Check for PostgreSQL $tag$ or $$
            let rest = &script[i + 1..];
            if let Some(end_offset) = rest.find('$') {
                let tag_body = &rest[..end_offset];
                if tag_body
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '_')
                {
                    let full_tag = format!("${tag_body}$");
                    i += full_tag.len();
                    dollar_tag = Some(full_tag);
                    continue;
                }
            }
        }
        if ch.is_ascii_alphabetic() || ch == b'_' {
            let word_start = i;
            while i < len && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'_') {
                i += 1;
            }
            let word = &script[word_start..i];
            if word.eq_ignore_ascii_case("BEGIN") {
                // Compound block `BEGIN ... END` inside CREATE TRIGGER / PROCEDURE
                // (not a standalone transaction `BEGIN;`).
                if !is_only_comments(&script[start..word_start]) {
                    compound_depth += 1;
                }
            } else if word.eq_ignore_ascii_case("CASE") && compound_depth > 0 {
                compound_depth += 1;
            } else if word.eq_ignore_ascii_case("END") && compound_depth > 0 {
                compound_depth -= 1;
            }
            continue;
        }
        if ch == b';' && compound_depth == 0 {
            let chunk = script[start..i].trim();
            if !chunk.is_empty() && !is_only_comments(chunk) {
                stmts.push(chunk.to_string());
            }
            start = i + 1;
        }
        i += 1;
    }

    let tail = script[start..].trim();
    if !tail.is_empty() && !is_only_comments(tail) {
        stmts.push(tail.to_string());
    }
    stmts
}

fn is_only_comments(s: &str) -> bool {
    let mut rest = s.trim();
    loop {
        if let Some(after) = rest.strip_prefix("--") {
            rest = after
                .split_once('\n')
                .map(|(_, tail)| tail.trim())
                .unwrap_or("");
        } else if let Some(after) = rest.strip_prefix("/*") {
            rest = after
                .split_once("*/")
                .map(|(_, tail)| tail.trim())
                .unwrap_or("");
        } else {
            break;
        }
    }
    rest.is_empty()
}

pub fn build_rename_table_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    new_name: &str,
) -> DbResult<String> {
    let trimmed = new_name.trim();
    if trimmed.is_empty() {
        return Err(DbError::InvalidConfig("New table name is required".to_string()));
    }
    let target = quote_table_ref(schema, table, engine);
    match engine {
        EngineKind::Postgres
        | EngineKind::Sqlite
        | EngineKind::DuckDb
        | EngineKind::MongoDb
        | EngineKind::Redis => Ok(format!(
            "ALTER TABLE {target} RENAME TO {}",
            quote_identifier(trimmed, engine)
        )),
        EngineKind::Mysql | EngineKind::MariaDb => {
            let dest = quote_table_ref(schema, trimmed, engine);
            Ok(format!("RENAME TABLE {target} TO {dest}"))
        }
    }
}

pub fn build_duplicate_table_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    new_name: &str,
    copy_data: bool,
) -> DbResult<Vec<String>> {
    let trimmed = new_name.trim();
    if trimmed.is_empty() {
        return Err(DbError::InvalidConfig("New table name is required".to_string()));
    }
    let src = quote_table_ref(schema, table, engine);
    let dst = quote_table_ref(schema, trimmed, engine);
    match engine {
        EngineKind::Postgres => {
            let mut stmts = vec![format!(
                "CREATE TABLE {dst} (LIKE {src} INCLUDING ALL)"
            )];
            if copy_data {
                stmts.push(format!("INSERT INTO {dst} SELECT * FROM {src}"));
            }
            Ok(stmts)
        }
        EngineKind::Mysql | EngineKind::MariaDb => {
            let mut stmts = vec![format!("CREATE TABLE {dst} LIKE {src}")];
            if copy_data {
                stmts.push(format!("INSERT INTO {dst} SELECT * FROM {src}"));
            }
            Ok(stmts)
        }
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            if copy_data {
                Ok(vec![format!("CREATE TABLE {dst} AS SELECT * FROM {src}")])
            } else {
                Ok(vec![format!(
                    "CREATE TABLE {dst} AS SELECT * FROM {src} WHERE 1 = 0"
                )])
            }
        }
    }
}

pub fn build_set_primary_key_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    existing_pk_constraint: Option<&str>,
    columns: &[String],
) -> DbResult<Vec<String>> {
    if engine == EngineKind::Sqlite {
        return Err(DbError::UnsupportedCapability(
            "SQLite does not support ALTER TABLE PRIMARY KEY directly; set primary keys during CREATE TABLE or rebuild the table.".to_string(),
        ));
    }
    if columns.is_empty() {
        return Err(DbError::InvalidConfig(
            "Select at least one column for the Primary Key".to_string(),
        ));
    }
    let target = quote_table_ref(schema, table, engine);
    let cols = columns
        .iter()
        .map(|c| quote_identifier(c.trim(), engine))
        .collect::<Vec<_>>()
        .join(", ");
    let mut stmts = Vec::new();
    match engine {
        EngineKind::Postgres => {
            if let Some(pk_name) = existing_pk_constraint.filter(|s| !s.trim().is_empty()) {
                stmts.push(format!(
                    "ALTER TABLE {target} DROP CONSTRAINT {}",
                    quote_identifier(pk_name.trim(), engine)
                ));
            }
            stmts.push(format!("ALTER TABLE {target} ADD PRIMARY KEY ({cols})"));
        }
        EngineKind::Mysql | EngineKind::MariaDb => {
            if existing_pk_constraint.is_some() {
                stmts.push(format!("ALTER TABLE {target} DROP PRIMARY KEY"));
            }
            stmts.push(format!("ALTER TABLE {target} ADD PRIMARY KEY ({cols})"));
        }
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            return Err(DbError::UnsupportedCapability(format!(
                "{} does not support ALTER TABLE PRIMARY KEY directly.",
                engine.display_name()
            )));
        }
    }
    Ok(stmts)
}

pub fn build_set_table_comment_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    comment: Option<&str>,
) -> DbResult<String> {
    let target = quote_table_ref(schema, table, engine);
    let trimmed = comment.map(str::trim).filter(|s| !s.is_empty());
    match engine {
        EngineKind::Postgres => match trimmed {
            Some(text) => Ok(format!(
                "COMMENT ON TABLE {target} IS {}",
                quote_string_literal(text)
            )),
            None => Ok(format!("COMMENT ON TABLE {target} IS NULL")),
        },
        EngineKind::Mysql | EngineKind::MariaDb => Ok(format!(
            "ALTER TABLE {target} COMMENT = {}",
            quote_string_literal(trimmed.unwrap_or(""))
        )),
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            Err(DbError::UnsupportedCapability(format!(
                "{} does not natively support table comments.",
                engine.display_name()
            )))
        }
    }
}

pub fn build_set_column_comment_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    col: &TableColumnInfo,
    comment: Option<&str>,
) -> DbResult<String> {
    let target = quote_table_ref(schema, table, engine);
    let col_ident = quote_identifier(col.name.trim(), engine);
    let trimmed = comment.map(str::trim).filter(|s| !s.is_empty());
    match engine {
        EngineKind::Postgres => match trimmed {
            Some(text) => Ok(format!(
                "COMMENT ON COLUMN {target}.{col_ident} IS {}",
                quote_string_literal(text)
            )),
            None => Ok(format!("COMMENT ON COLUMN {target}.{col_ident} IS NULL")),
        },
        EngineKind::Mysql | EngineKind::MariaDb => {
            let null_clause = if col.nullable { "NULL" } else { "NOT NULL" };
            let default_clause = match col.default_value.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
                Some(def) => format!(" DEFAULT {def}"),
                None => String::new(),
            };
            let ai_clause = if col
                .extra
                .as_deref()
                .unwrap_or("")
                .to_lowercase()
                .contains("auto_increment")
            {
                " AUTO_INCREMENT"
            } else {
                ""
            };
            Ok(format!(
                "ALTER TABLE {target} MODIFY COLUMN {col_ident} {} {null_clause}{default_clause}{ai_clause} COMMENT {}",
                col.data_type,
                quote_string_literal(trimmed.unwrap_or(""))
            ))
        }
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            Err(DbError::UnsupportedCapability(format!(
                "{} does not natively support column comments.",
                engine.display_name()
            )))
        }
    }
}

pub fn build_create_view_sql(
    engine: EngineKind,
    schema: Option<&str>,
    name: &str,
    query_sql: &str,
    is_materialized: bool,
) -> DbResult<Vec<String>> {
    let trimmed_name = name.trim();
    let trimmed_sql = query_sql.trim().trim_end_matches(';');
    if trimmed_name.is_empty() || trimmed_sql.is_empty() {
        return Err(DbError::InvalidConfig(
            "View name and SELECT query are required".to_string(),
        ));
    }
    let target = quote_table_ref(schema, trimmed_name, engine);
    if is_materialized {
        if engine != EngineKind::Postgres {
            return Err(DbError::UnsupportedCapability(format!(
                "{} does not natively support Materialized Views.",
                engine.display_name()
            )));
        }
        return Ok(vec![
            format!("DROP MATERIALIZED VIEW IF EXISTS {target}"),
            format!("CREATE MATERIALIZED VIEW {target} AS {trimmed_sql}"),
        ]);
    }
    match engine {
        EngineKind::Postgres | EngineKind::DuckDb | EngineKind::Mysql | EngineKind::MariaDb => {
            Ok(vec![format!(
                "CREATE OR REPLACE VIEW {target} AS {trimmed_sql}"
            )])
        }
        EngineKind::Sqlite | EngineKind::MongoDb | EngineKind::Redis => Ok(vec![
            format!("DROP VIEW IF EXISTS {target}"),
            format!("CREATE VIEW {target} AS {trimmed_sql}"),
        ]),
    }
}

pub fn build_drop_view_sql(
    engine: EngineKind,
    schema: Option<&str>,
    name: &str,
    is_materialized: bool,
) -> DbResult<String> {
    let target = quote_table_ref(schema, name.trim(), engine);
    if is_materialized {
        if engine != EngineKind::Postgres {
            return Err(DbError::UnsupportedCapability(format!(
                "{} does not support Materialized Views.",
                engine.display_name()
            )));
        }
        Ok(format!("DROP MATERIALIZED VIEW {target}"))
    } else {
        Ok(format!("DROP VIEW {target}"))
    }
}

pub fn build_refresh_materialized_view_sql(
    engine: EngineKind,
    schema: Option<&str>,
    name: &str,
    concurrently: bool,
) -> DbResult<String> {
    if engine != EngineKind::Postgres {
        return Err(DbError::UnsupportedCapability(
            "REFRESH MATERIALIZED VIEW is supported on PostgreSQL only.".to_string(),
        ));
    }
    let target = quote_table_ref(schema, name.trim(), engine);
    if concurrently {
        Ok(format!("REFRESH MATERIALIZED VIEW CONCURRENTLY {target}"))
    } else {
        Ok(format!("REFRESH MATERIALIZED VIEW {target}"))
    }
}

pub fn build_create_enum_sql(
    engine: EngineKind,
    schema: Option<&str>,
    name: &str,
    values: &[String],
) -> DbResult<String> {
    if engine != EngineKind::Postgres {
        return Err(DbError::UnsupportedCapability(
            "Standalone ENUM types are supported on PostgreSQL.".to_string(),
        ));
    }
    let trimmed = name.trim();
    let cleaned: Vec<String> = values
        .iter()
        .map(|v| v.trim())
        .filter(|v| !v.is_empty())
        .map(quote_string_literal)
        .collect();
    if trimmed.is_empty() || cleaned.is_empty() {
        return Err(DbError::InvalidConfig(
            "Enum name and at least one value are required".to_string(),
        ));
    }
    let target = quote_table_ref(schema, trimmed, engine);
    Ok(format!("CREATE TYPE {target} AS ENUM ({})", cleaned.join(", ")))
}

pub fn build_add_enum_value_sql(
    engine: EngineKind,
    schema: Option<&str>,
    name: &str,
    value: &str,
) -> DbResult<String> {
    if engine != EngineKind::Postgres {
        return Err(DbError::UnsupportedCapability(
            "ALTER TYPE ... ADD VALUE is supported on PostgreSQL.".to_string(),
        ));
    }
    let val = value.trim();
    if name.trim().is_empty() || val.is_empty() {
        return Err(DbError::InvalidConfig(
            "Enum name and new value are required".to_string(),
        ));
    }
    let target = quote_table_ref(schema, name.trim(), engine);
    Ok(format!(
        "ALTER TYPE {target} ADD VALUE IF NOT EXISTS {}",
        quote_string_literal(val)
    ))
}

pub fn build_drop_enum_sql(
    engine: EngineKind,
    schema: Option<&str>,
    name: &str,
) -> DbResult<String> {
    if engine != EngineKind::Postgres {
        return Err(DbError::UnsupportedCapability(
            "DROP TYPE is supported on PostgreSQL.".to_string(),
        ));
    }
    let target = quote_table_ref(schema, name.trim(), engine);
    Ok(format!("DROP TYPE {target}"))
}

pub fn build_set_sequence_value_sql(
    engine: EngineKind,
    schema: Option<&str>,
    name: &str,
    value: i64,
    is_called: bool,
) -> DbResult<String> {
    if engine != EngineKind::Postgres {
        return Err(DbError::UnsupportedCapability(
            "Sequence management is supported on PostgreSQL.".to_string(),
        ));
    }
    let target = quote_table_ref(schema, name.trim(), engine);
    Ok(format!(
        "SELECT setval({}, {value}, {})",
        quote_string_literal(&target),
        if is_called { "true" } else { "false" }
    ))
}

pub fn build_create_namespace_sql(engine: EngineKind, name: &str) -> DbResult<String> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err(DbError::InvalidConfig("Name is required".to_string()));
    }
    let ident = quote_identifier(trimmed, engine);
    match engine {
        EngineKind::Postgres | EngineKind::DuckDb => Ok(format!("CREATE SCHEMA {ident}")),
        EngineKind::Mysql | EngineKind::MariaDb => Ok(format!("CREATE DATABASE {ident}")),
        EngineKind::Sqlite | EngineKind::MongoDb | EngineKind::Redis => {
            Err(DbError::UnsupportedCapability(format!(
                "{} does not support SQL CREATE SCHEMA/DATABASE.",
                engine.display_name()
            )))
        }
    }
}

pub fn build_drop_namespace_sql(
    engine: EngineKind,
    name: &str,
    cascade: bool,
) -> DbResult<String> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err(DbError::InvalidConfig("Name is required".to_string()));
    }
    let ident = quote_identifier(trimmed, engine);
    match engine {
        EngineKind::Postgres | EngineKind::DuckDb => Ok(if cascade {
            format!("DROP SCHEMA {ident} CASCADE")
        } else {
            format!("DROP SCHEMA {ident}")
        }),
        EngineKind::Mysql | EngineKind::MariaDb => Ok(format!("DROP DATABASE {ident}")),
        EngineKind::Sqlite | EngineKind::MongoDb | EngineKind::Redis => {
            Err(DbError::UnsupportedCapability(format!(
                "{} does not support SQL DROP SCHEMA/DATABASE.",
                engine.display_name()
            )))
        }
    }
}

pub fn build_create_partition_sql(
    engine: EngineKind,
    schema: Option<&str>,
    parent_table: &str,
    partition_name: &str,
    bound_clause: &str,
) -> DbResult<String> {
    let p_name = partition_name.trim();
    let bound = bound_clause.trim();
    if p_name.is_empty() || bound.is_empty() {
        return Err(DbError::InvalidConfig(
            "Partition name and bound clause are required".to_string(),
        ));
    }
    let parent = quote_table_ref(schema, parent_table.trim(), engine);
    match engine {
        EngineKind::Postgres => {
            let child = quote_table_ref(schema, p_name, engine);
            Ok(format!(
                "CREATE TABLE {child} PARTITION OF {parent} {bound}"
            ))
        }
        EngineKind::Mysql | EngineKind::MariaDb => {
            let p_ident = quote_identifier(p_name, engine);
            Ok(format!(
                "ALTER TABLE {parent} ADD PARTITION (PARTITION {p_ident} {bound})"
            ))
        }
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            Err(DbError::UnsupportedCapability(format!(
                "{} does not support table partitions.",
                engine.display_name()
            )))
        }
    }
}

pub fn build_detach_partition_sql(
    engine: EngineKind,
    schema: Option<&str>,
    parent_table: &str,
    partition_name: &str,
) -> DbResult<String> {
    if engine != EngineKind::Postgres {
        return Err(DbError::UnsupportedCapability(
            "DETACH PARTITION is supported on PostgreSQL.".to_string(),
        ));
    }
    let parent = quote_table_ref(schema, parent_table.trim(), engine);
    let child = quote_table_ref(schema, partition_name.trim(), engine);
    Ok(format!("ALTER TABLE {parent} DETACH PARTITION {child}"))
}

pub fn build_drop_partition_sql(
    engine: EngineKind,
    schema: Option<&str>,
    parent_table: &str,
    partition_name: &str,
) -> DbResult<String> {
    let p_name = partition_name.trim();
    if p_name.is_empty() {
        return Err(DbError::InvalidConfig(
            "Partition name is required".to_string(),
        ));
    }
    match engine {
        EngineKind::Postgres => {
            let child = quote_table_ref(schema, p_name, engine);
            Ok(format!("DROP TABLE {child}"))
        }
        EngineKind::Mysql | EngineKind::MariaDb => {
            let parent = quote_table_ref(schema, parent_table.trim(), engine);
            let p_ident = quote_identifier(p_name, engine);
            Ok(format!("ALTER TABLE {parent} DROP PARTITION {p_ident}"))
        }
        EngineKind::Sqlite | EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {
            Err(DbError::UnsupportedCapability(format!(
                "{} does not support table partitions.",
                engine.display_name()
            )))
        }
    }
}

pub fn build_maintenance_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: Option<&str>,
    operation: &str,
) -> DbResult<String> {
    let op = operation.trim().to_lowercase();
    let table_ref = table
        .filter(|t| !t.trim().is_empty())
        .map(|t| quote_table_ref(schema, t.trim(), engine));
    match (engine, op.as_str()) {
        (EngineKind::Postgres, "vacuum") => Ok(match table_ref {
            Some(t) => format!("VACUUM {t}"),
            None => "VACUUM".to_string(),
        }),
        (EngineKind::Postgres, "vacuum_analyze") => Ok(match table_ref {
            Some(t) => format!("VACUUM ANALYZE {t}"),
            None => "VACUUM ANALYZE".to_string(),
        }),
        (EngineKind::Postgres, "analyze") => Ok(match table_ref {
            Some(t) => format!("ANALYZE {t}"),
            None => "ANALYZE".to_string(),
        }),
        (EngineKind::Postgres, "reindex") => match table_ref {
            Some(t) => Ok(format!("REINDEX TABLE {t}")),
            None => Err(DbError::InvalidConfig(
                "Table name is required for REINDEX TABLE".to_string(),
            )),
        },
        (EngineKind::Mysql | EngineKind::MariaDb, "optimize") => match table_ref {
            Some(t) => Ok(format!("OPTIMIZE TABLE {t}")),
            None => Err(DbError::InvalidConfig(
                "Table name is required for OPTIMIZE TABLE".to_string(),
            )),
        },
        (EngineKind::Mysql | EngineKind::MariaDb, "analyze") => match table_ref {
            Some(t) => Ok(format!("ANALYZE TABLE {t}")),
            None => Err(DbError::InvalidConfig(
                "Table name is required for ANALYZE TABLE".to_string(),
            )),
        },
        (EngineKind::Mysql | EngineKind::MariaDb, "check") => match table_ref {
            Some(t) => Ok(format!("CHECK TABLE {t}")),
            None => Err(DbError::InvalidConfig(
                "Table name is required for CHECK TABLE".to_string(),
            )),
        },
        (EngineKind::Sqlite, "vacuum") => Ok("VACUUM".to_string()),
        (EngineKind::Sqlite, "analyze") => Ok(match table_ref {
            Some(t) => format!("ANALYZE {t}"),
            None => "ANALYZE".to_string(),
        }),
        (EngineKind::Sqlite, "integrity_check") => Ok("PRAGMA integrity_check".to_string()),
        (EngineKind::DuckDb, "vacuum") => Ok("VACUUM".to_string()),
        (EngineKind::DuckDb, "analyze") => Ok(match table_ref {
            Some(t) => format!("ANALYZE {t}"),
            None => "ANALYZE".to_string(),
        }),
        (EngineKind::DuckDb, "checkpoint") => Ok("CHECKPOINT".to_string()),
        _ => Err(DbError::UnsupportedCapability(format!(
            "Maintenance operation '{op}' is not supported on {}",
            engine.display_name()
        ))),
    }
}

pub fn format_export_csv(columns: &[ColumnMeta], rows: &[Vec<CellValue>]) -> String {
    fn escape_csv(val: &str) -> String {
        if val.contains(',') || val.contains('"') || val.contains('\n') || val.contains('\r') {
            format!("\"{}\"", val.replace('"', "\"\""))
        } else {
            val.to_string()
        }
    }

    let mut out = String::new();
    let header = columns
        .iter()
        .map(|c| escape_csv(&c.name))
        .collect::<Vec<_>>()
        .join(",");
    out.push_str(&header);
    out.push('\n');

    for row in rows {
        let line = row
            .iter()
            .map(|cell| match cell {
                CellValue::Null => String::new(),
                _ => escape_csv(&cell.to_display_string()),
            })
            .collect::<Vec<_>>()
            .join(",");
        out.push_str(&line);
        out.push('\n');
    }
    out
}

pub fn format_export_json(columns: &[ColumnMeta], rows: &[Vec<CellValue>]) -> String {
    let mut arr = Vec::with_capacity(rows.len());
    for row in rows {
        let mut obj = serde_json::Map::new();
        for (idx, col) in columns.iter().enumerate() {
            let val = match row.get(idx) {
                None | Some(CellValue::Null) => serde_json::Value::Null,
                Some(CellValue::Bool(b)) => serde_json::Value::Bool(*b),
                Some(CellValue::Int(i)) => serde_json::Value::Number((*i).into()),
                Some(CellValue::Float(f)) => serde_json::Number::from_f64(*f)
                    .map(serde_json::Value::Number)
                    .unwrap_or_else(|| serde_json::Value::String(f.to_string())),
                Some(CellValue::Json(raw)) => serde_json::from_str(raw)
                    .unwrap_or_else(|_| serde_json::Value::String(raw.clone())),
                Some(other) => serde_json::Value::String(other.to_display_string()),
            };
            obj.insert(col.name.clone(), val);
        }
        arr.push(serde_json::Value::Object(obj));
    }
    serde_json::to_string_pretty(&serde_json::Value::Array(arr))
        .unwrap_or_else(|_| "[]".to_string())
}

pub fn format_export_sql_inserts(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    columns: &[ColumnMeta],
    rows: &[Vec<CellValue>],
) -> String {
    if columns.is_empty() || rows.is_empty() {
        return format!("-- No rows exported from {table}\n");
    }
    let target = quote_table_ref(schema, table, engine);
    let cols_sql = columns
        .iter()
        .map(|c| quote_identifier(&c.name, engine))
        .collect::<Vec<_>>()
        .join(", ");

    let mut out = String::new();
    for row in rows {
        let vals_sql = (0..columns.len())
            .map(|idx| match row.get(idx) {
                None | Some(CellValue::Null) => "NULL".to_string(),
                Some(CellValue::Bool(b)) => {
                    if *b {
                        "TRUE".to_string()
                    } else {
                        "FALSE".to_string()
                    }
                }
                Some(CellValue::Int(i)) => i.to_string(),
                Some(CellValue::Float(f)) => {
                    if f.is_finite() {
                        f.to_string()
                    } else {
                        "NULL".to_string()
                    }
                }
                Some(other) => quote_string_literal(&other.to_display_string()),
            })
            .collect::<Vec<_>>()
            .join(", ");
        out.push_str(&format!(
            "INSERT INTO {target} ({cols_sql}) VALUES ({vals_sql});\n"
        ));
    }
    out
}

/// Orders tables topologically so parent tables (referenced by foreign keys)
/// come BEFORE child tables. Handles self-references and cycles gracefully.
pub fn topological_sort_tables(deps: &[(String, Vec<String>)]) -> Vec<String> {
    use std::collections::{BTreeMap, BTreeSet, VecDeque};

    let all_tables: BTreeSet<&str> = deps.iter().map(|(t, _)| t.as_str()).collect();
    let mut in_degree: BTreeMap<&str, usize> = BTreeMap::new();
    let mut dependents: BTreeMap<&str, Vec<&str>> = BTreeMap::new();

    for (tbl, _) in deps {
        in_degree.entry(tbl.as_str()).or_insert(0);
    }

    for (child, parents) in deps {
        let mut seen_parents = BTreeSet::new();
        for parent in parents {
            let p = parent.as_str();
            if p == child.as_str() || !all_tables.contains(p) || !seen_parents.insert(p) {
                continue;
            }
            dependents.entry(p).or_default().push(child.as_str());
            *in_degree.entry(child.as_str()).or_insert(0) += 1;
        }
    }

    let mut queue: VecDeque<&str> = in_degree
        .iter()
        .filter(|(_, deg)| **deg == 0)
        .map(|(t, _)| *t)
        .collect();
    let mut ordered = Vec::with_capacity(deps.len());

    while let Some(node) = queue.pop_front() {
        ordered.push(node.to_string());
        if let Some(children) = dependents.get(node) {
            for &ch in children {
                if let Some(deg) = in_degree.get_mut(ch) {
                    *deg = deg.saturating_sub(1);
                    if *deg == 0 {
                        queue.push_back(ch);
                    }
                }
            }
        }
    }

    // Append any remaining tables involved in circular FK references deterministically.
    if ordered.len() < deps.len() {
        let placed: BTreeSet<String> = ordered.iter().cloned().collect();
        for (tbl, _) in deps {
            if !placed.contains(tbl) {
                ordered.push(tbl.clone());
            }
        }
    }
    ordered
}

/// Formats a batch of rows as a single fast multi-row `INSERT INTO ... VALUES (...), (...);`.
pub fn build_batched_insert_sql(
    engine: EngineKind,
    schema: Option<&str>,
    table: &str,
    columns: &[ColumnMeta],
    rows: &[Vec<CellValue>],
) -> String {
    if columns.is_empty() || rows.is_empty() {
        return String::new();
    }
    let target = quote_table_ref(schema, table, engine);
    let cols_sql = columns
        .iter()
        .map(|c| quote_identifier(&c.name, engine))
        .collect::<Vec<_>>()
        .join(", ");

    let mut out = format!("INSERT INTO {target} ({cols_sql}) VALUES\n");
    for (r_idx, row) in rows.iter().enumerate() {
        let vals_sql = (0..columns.len())
            .map(|idx| match row.get(idx) {
                None | Some(CellValue::Null) => "NULL".to_string(),
                Some(CellValue::Bool(b)) => {
                    if *b {
                        "TRUE".to_string()
                    } else {
                        "FALSE".to_string()
                    }
                }
                Some(CellValue::Int(i)) => i.to_string(),
                Some(CellValue::Float(f)) => {
                    if f.is_finite() {
                        f.to_string()
                    } else {
                        "NULL".to_string()
                    }
                }
                Some(CellValue::Bytes(bytes)) => match engine {
                    EngineKind::Postgres => {
                        let mut hex = String::with_capacity(bytes.len() * 2);
                        for b in bytes {
                            use std::fmt::Write;
                            let _ = write!(&mut hex, "{b:02x}");
                        }
                        format!("'\\x{hex}'::bytea")
                    }
                    EngineKind::Mysql
                    | EngineKind::MariaDb
                    | EngineKind::Sqlite
                    | EngineKind::DuckDb
                    | EngineKind::MongoDb
                    | EngineKind::Redis => {
                        let mut hex = String::with_capacity(bytes.len() * 2);
                        for b in bytes {
                            use std::fmt::Write;
                            let _ = write!(&mut hex, "{b:02x}");
                        }
                        format!("X'{hex}'")
                    }
                },
                Some(other) => quote_string_literal(&other.to_display_string()),
            })
            .collect::<Vec<_>>()
            .join(", ");
        out.push_str("  (");
        out.push_str(&vals_sql);
        if r_idx + 1 < rows.len() {
            out.push_str("),\n");
        } else {
            out.push_str(");\n");
        }
    }
    out
}

/// Builds a complete CREATE TABLE + secondary indexes + constraints + triggers script
/// from `TableDetails` for backup dumps.
pub fn build_table_backup_ddl(
    engine: EngineKind,
    details: &TableDetails,
) -> DbResult<(String, Vec<String>)> {
    let schema = details.schema.as_deref();
    let table = details.name.as_str();
    let mut create_stmts = String::new();
    let mut post_data_stmts = Vec::new();

    if let Some(ddl) = details.ddl.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        create_stmts.push_str(ddl.trim_end_matches(';'));
        create_stmts.push_str(";\n");

        // SQLite's sqlite_master table DDL doesn't include separate secondary indexes or triggers.
        if engine == EngineKind::Sqlite {
            for idx in &details.indexes {
                if idx.is_primary || idx.name.starts_with("sqlite_autoindex_") {
                    continue;
                }
                if !idx.columns.is_empty() {
                    if let Ok(sql) = build_create_index_sql(
                        engine,
                        None,
                        table,
                        &CreateIndexInput {
                            name: idx.name.clone(),
                            columns: idx.columns.clone(),
                            is_unique: idx.is_unique,
                        },
                    ) {
                        post_data_stmts.push(format!("{sql};"));
                    }
                }
            }
            for trig in &details.triggers {
                let def = trig.definition.trim().trim_end_matches(';');
                if !def.is_empty() {
                    post_data_stmts.push(format!("{def};"));
                }
            }
        }
        return Ok((create_stmts, post_data_stmts));
    }

    // Synthesize full PostgreSQL (or metadata-only) CREATE TABLE DDL.
    let col_defs: Vec<ColumnDefInput> = details
        .columns
        .iter()
        .map(|c| {
            let is_ai = c
                .extra
                .as_deref()
                .is_some_and(|e| e.to_lowercase().contains("auto_increment"));
            ColumnDefInput {
                name: c.name.clone(),
                data_type: c.data_type.clone(),
                nullable: c.nullable,
                default_value: if is_ai { None } else { c.default_value.clone() },
                is_primary_key: c.is_primary_key,
                auto_increment: is_ai,
                auto_uuid: false,
                comment: c.comment.clone(),
            }
        })
        .collect();

    let create_sql = build_create_table_sql(engine, schema, table, &col_defs)?;
    create_stmts.push_str(&create_sql);
    create_stmts.push_str(";\n");

    if let Some(tbl_comment) = details.table_comment.as_deref().filter(|s| !s.trim().is_empty()) {
        if let Ok(c_sql) = build_set_table_comment_sql(engine, schema, table, Some(tbl_comment)) {
            create_stmts.push_str(&c_sql);
            create_stmts.push_str(";\n");
        }
    }
    for col in &details.columns {
        if let Some(c_text) = col.comment.as_deref().filter(|s| !s.trim().is_empty()) {
            if let Ok(c_sql) = build_set_column_comment_sql(engine, schema, table, col, Some(c_text)) {
                create_stmts.push_str(&c_sql);
                create_stmts.push_str(";\n");
            }
        }
    }

    // Secondary indexes, foreign keys, CHECK/UNIQUE constraints, and triggers emitted post-data
    // so bulk INSERTs load faster and don't fail on FK ordering.
    for idx in &details.indexes {
        if idx.is_primary {
            continue;
        }
        if let Some(raw_def) = idx.columns.first() {
            if raw_def.trim_start().to_uppercase().starts_with("CREATE ") {
                post_data_stmts.push(format!("{};", raw_def.trim().trim_end_matches(';')));
                continue;
            }
        }
        if !idx.columns.is_empty() {
            if let Ok(sql) = build_create_index_sql(
                engine,
                schema,
                table,
                &CreateIndexInput {
                    name: idx.name.clone(),
                    columns: idx.columns.clone(),
                    is_unique: idx.is_unique,
                },
            ) {
                post_data_stmts.push(format!("{sql};"));
            }
        }
    }

    for fk in &details.foreign_keys {
        if let Ok(sql) = build_add_foreign_key_sql(
            engine,
            schema,
            table,
            &AddForeignKeyInput {
                name: fk.name.clone(),
                columns: fk.columns.clone(),
                ref_schema: fk.ref_schema.clone(),
                ref_table: fk.ref_table.clone(),
                ref_columns: fk.ref_columns.clone(),
                on_delete: fk.on_delete.clone(),
                on_update: fk.on_update.clone(),
            },
        ) {
            post_data_stmts.push(format!("{sql};"));
        }
    }

    for con in &details.constraints {
        if con.kind.eq_ignore_ascii_case("PRIMARY KEY") {
            continue;
        }
        let target = quote_table_ref(schema, table, engine);
        let c_name = quote_identifier(&con.name, engine);
        post_data_stmts.push(format!(
            "ALTER TABLE {target} ADD CONSTRAINT {c_name} {};",
            con.definition.trim().trim_end_matches(';')
        ));
    }

    for trig in &details.triggers {
        let def = trig.definition.trim().trim_end_matches(';');
        if !def.is_empty() {
            post_data_stmts.push(format!("{def};"));
        }
    }

    Ok((create_stmts, post_data_stmts))
}

#[cfg(test)]
mod builder_tests {
    use super::*;

    #[test]
    fn splits_sql_scripts_with_quotes_comments_and_dollar_blocks() {
        let script = r#"
            -- header comment
            BEGIN;
            CREATE TABLE items (id INT, note TEXT);
            INSERT INTO items VALUES (1, 'hello; world');
            CREATE TRIGGER trg_demo BEFORE INSERT ON items
            BEGIN
                SELECT CASE WHEN NEW.id < 0 THEN RAISE(ABORT, 'neg') END;
            END;
            CREATE FUNCTION demo() RETURNS void AS $$
            BEGIN
                PERFORM 1;
            END;
            $$ LANGUAGE plpgsql;
            COMMIT;
            /* trailing comment */
        "#;
        let parts = split_sql_statements(script);
        assert_eq!(parts.len(), 6);
        assert!(parts[0].contains("BEGIN"));
        assert!(parts[1].contains("CREATE TABLE items"));
        assert!(parts[2].contains("'hello; world'"));
        assert!(parts[3].contains("CREATE TRIGGER trg_demo"));
        assert!(parts[3].contains("END"));
        assert!(parts[4].contains("PERFORM 1;"));
        assert!(parts[5].contains("COMMIT"));
    }

    #[test]
    fn builds_duplicate_and_maintenance_per_dialect() {
        let pg_dup = build_duplicate_table_sql(
            EngineKind::Postgres,
            Some("public"),
            "orders",
            "orders_bak",
            true,
        )
        .unwrap();
        assert_eq!(pg_dup.len(), 2);
        assert!(pg_dup[0].contains("INCLUDING ALL"));

        let my_maint =
            build_maintenance_sql(EngineKind::Mysql, Some("app"), Some("orders"), "optimize")
                .unwrap();
        assert_eq!(my_maint, "OPTIMIZE TABLE `app`.`orders`");

        let sq_maint =
            build_maintenance_sql(EngineKind::Sqlite, None, None, "integrity_check").unwrap();
        assert_eq!(sq_maint, "PRAGMA integrity_check");
    }

    #[test]
    fn formats_csv_json_and_sql_exports() {
        let cols = vec![
            ColumnMeta {
                name: "id".into(),
                data_type: "INT".into(),
                nullable: Some(false),
            },
            ColumnMeta {
                name: "note".into(),
                data_type: "TEXT".into(),
                nullable: Some(true),
            },
        ];
        let rows = vec![vec![
            CellValue::Int(1),
            CellValue::Text("hello, \"db\"".into()),
        ]];
        let csv = format_export_csv(&cols, &rows);
        assert!(csv.contains("\"hello, \"\"db\"\"\""));

        let json = format_export_json(&cols, &rows);
        assert!(json.contains("\"id\": 1"));

        let sql = format_export_sql_inserts(EngineKind::Postgres, Some("public"), "t", &cols, &rows);
        assert!(sql.contains("INSERT INTO \"public\".\"t\""));
    }

    #[test]
    fn topological_sort_orders_parents_before_children() {
        let deps = vec![
            ("order_items".to_string(), vec!["orders".to_string(), "products".to_string()]),
            ("orders".to_string(), vec!["users".to_string()]),
            ("users".to_string(), vec![]),
            ("products".to_string(), vec![]),
        ];
        let ordered = topological_sort_tables(&deps);
        let pos = |name: &str| ordered.iter().position(|t| t == name).unwrap();
        assert!(pos("users") < pos("orders"));
        assert!(pos("orders") < pos("order_items"));
        assert!(pos("products") < pos("order_items"));
    }
}
