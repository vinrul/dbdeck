use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};
use std::time::Instant;

use async_trait::async_trait;
use dbdeck_core::{
    AccessMode, CellValue, ColumnMeta, ConnectionConfig, DatabaseDriver, DatabaseSession, DbError,
    DbResult, DriverCapabilities, EngineKind, IsolationLevel, QueryExecutionResult, QueryLanguage,
    QueryPayload, SchemaNode, SchemaNodeKind, TableColumnInfo, TableDetails, TableIndexInfo,
    TransactionStatus,
};
use dbdeck_sql::{looks_like_row_query, quote_identifier, quote_table_ref};
use duckdb::types::ValueRef;
use duckdb::{AccessMode as DuckAccessMode, Config, Connection};

pub struct DuckDbDriver;

impl DuckDbDriver {
    pub fn new() -> Self {
        Self
    }
}

impl Default for DuckDbDriver {
    fn default() -> Self {
        Self::new()
    }
}

#[async_trait]
impl DatabaseDriver for DuckDbDriver {
    fn kind(&self) -> EngineKind {
        EngineKind::DuckDb
    }

    fn capabilities(&self) -> DriverCapabilities {
        DriverCapabilities {
            query_language: QueryLanguage::Sql,
            supports_transactions: true,
            supports_savepoints: false,
            supports_schemas: true,
            supports_explain: true,
            supports_ssh_tunnel: false,
            supports_tls: false,
            supports_cancel: true,
            supports_foreign_keys: true,
            supports_triggers: false,
            supports_partitions: false,
        }
    }

    async fn connect(
        &self,
        config: &ConnectionConfig,
        _resolved_host: Option<&str>,
        _resolved_port: Option<u16>,
    ) -> DbResult<Box<dyn DatabaseSession>> {
        let path = config
            .file_path
            .clone()
            .unwrap_or_else(|| ":memory:".to_string())
            .trim()
            .to_string();
        let access_mode = config.access_mode;
        let is_read_only = access_mode == AccessMode::Read;
        let create_if_missing = config.should_create_if_missing();

        let (conn, os_read_only) =
            tokio::task::spawn_blocking(move || -> DbResult<(Connection, bool)> {
                if path == ":memory:" || path.is_empty() {
                    let conn = Connection::open_in_memory().map_err(|e| {
                        DbError::ConnectionFailed(format!("DuckDB in-memory open failed: {e}"))
                    })?;
                    return Ok((conn, false));
                }

                let fs_path = std::path::Path::new(&path);
                if fs_path.is_dir() {
                    return Err(DbError::ConnectionFailed(format!(
                        "DuckDB path points to a directory, not a database file: {path}"
                    )));
                }

                let existed_before = fs_path.exists();
                if !existed_before && !create_if_missing {
                    return Err(DbError::ConnectionFailed(format!(
                        "DuckDB database file not found: {path}. Choose an existing file or switch to 'Create New File'."
                    )));
                }

                let mut replaced_empty_stub = false;
                if create_if_missing {
                    if let Some(parent) = fs_path.parent() {
                        if !parent.as_os_str().is_empty() {
                            std::fs::create_dir_all(parent).map_err(|e| {
                                DbError::ConnectionFailed(format!(
                                    "Failed to create directory '{}' for new DuckDB database: {e}",
                                    parent.display()
                                ))
                            })?;
                        }
                    }
                    // Guard against 0-byte placeholder files (e.g. from OS save pickers):
                    // DuckDB rejects 0-byte existing files as invalid headers.
                    if existed_before
                        && std::fs::metadata(fs_path)
                            .map(|m| m.len() == 0)
                            .unwrap_or(false)
                    {
                        let _ = std::fs::remove_file(fs_path);
                        replaced_empty_stub = true;
                    }
                }

                // Prefer read-write open when permitted so live mode switching works smoothly;
                // fall back to read-only config when opening a read-only file in Read mode.
                match Connection::open(&path) {
                    Ok(c) => {
                        if !existed_before || replaced_empty_stub {
                            let _ = c.execute_batch("CHECKPOINT;");
                        }
                        Ok((c, false))
                    }
                    Err(rw_err) if is_read_only && existed_before => {
                        let cfg = Config::default()
                            .access_mode(DuckAccessMode::ReadOnly)
                            .map_err(|e| DbError::ConnectionFailed(e.to_string()))?;
                        let c = Connection::open_with_flags(&path, cfg).map_err(|e| {
                            DbError::ConnectionFailed(format!(
                                "DuckDB open failed: {e} (rw error: {rw_err})"
                            ))
                        })?;
                        Ok((c, true))
                    }
                    Err(e) => Err(DbError::ConnectionFailed(format!(
                        "DuckDB open failed: {e}"
                    ))),
                }
            })
            .await
            .map_err(|e| DbError::Internal(format!("DuckDB connect task failed: {e}")))??;

        let interrupt_handle = conn.interrupt_handle();

        Ok(Box::new(DuckDbSession {
            conn: Arc::new(Mutex::new(Some(conn))),
            interrupt_handle,
            tx_status: Arc::new(Mutex::new(TransactionStatus::inactive())),
            access_mode: Arc::new(Mutex::new(access_mode)),
            os_read_only,
            capabilities: self.capabilities(),
        }))
    }
}

struct DuckDbSession {
    conn: Arc<Mutex<Option<Connection>>>,
    interrupt_handle: Arc<duckdb::InterruptHandle>,
    tx_status: Arc<Mutex<TransactionStatus>>,
    access_mode: Arc<Mutex<AccessMode>>,
    os_read_only: bool,
    capabilities: DriverCapabilities,
}

impl DuckDbSession {
    async fn with_conn<F, T>(&self, f: F) -> DbResult<T>
    where
        F: FnOnce(&Connection) -> DbResult<T> + Send + 'static,
        T: Send + 'static,
    {
        let conn_arc = Arc::clone(&self.conn);
        tokio::task::spawn_blocking(move || {
            let guard = conn_arc
                .lock()
                .map_err(|_| DbError::Internal("DuckDB connection mutex poisoned".to_string()))?;
            let conn = guard
                .as_ref()
                .ok_or_else(|| DbError::ConnectionFailed("DuckDB session is closed".to_string()))?;
            f(conn)
        })
        .await
        .map_err(|e| DbError::Internal(format!("DuckDB worker failed: {e}")))?
    }

    fn bump_tx_statement_count(&self) {
        if let Ok(mut guard) = self.tx_status.lock() {
            if guard.active {
                guard.statement_count = guard.statement_count.saturating_add(1);
            }
        }
    }
}

#[async_trait]
impl DatabaseSession for DuckDbSession {
    fn kind(&self) -> EngineKind {
        EngineKind::DuckDb
    }

    fn capabilities(&self) -> DriverCapabilities {
        self.capabilities.clone()
    }

    async fn access_mode(&self) -> AccessMode {
        self.access_mode
            .lock()
            .map(|g| *g)
            .unwrap_or(AccessMode::Read)
    }

    async fn set_access_mode(&self, mode: AccessMode) -> DbResult<AccessMode> {
        if self.transaction_status().await.active {
            return Err(DbError::TransactionError(
                "Commit or rollback the active transaction before changing access mode".to_string(),
            ));
        }
        if self.os_read_only && mode != AccessMode::Read {
            return Err(DbError::AccessModeViolation {
                mode: AccessMode::Read.display_name().to_string(),
                reason: "DuckDB file was opened read-only at the OS level".to_string(),
            });
        }
        if let Ok(mut guard) = self.access_mode.lock() {
            *guard = mode;
        }
        Ok(mode)
    }

    async fn ping(&self) -> DbResult<u64> {
        let start = Instant::now();
        self.with_conn(|conn| {
            conn.query_row("SELECT 1", [], |_| Ok(()))
                .map_err(|e| DbError::ConnectionFailed(e.to_string()))
        })
        .await?;
        Ok(start.elapsed().as_millis() as u64)
    }

    async fn execute(&self, query: &str, max_rows: usize) -> DbResult<QueryExecutionResult> {
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Err(DbError::query("Query is empty"));
        }

        let current_mode = self.access_mode().await;
        dbdeck_sql::enforce_access_mode(trimmed, EngineKind::DuckDb, current_mode)?;

        let sql = trimmed.to_string();
        let max_rows = max_rows.max(1);
        let result = self
            .with_conn(move |conn| execute_duckdb_query(conn, &sql, max_rows))
            .await?;

        self.bump_tx_statement_count();
        Ok(result)
    }

    async fn list_schema_tree(&self) -> DbResult<Vec<SchemaNode>> {
        self.with_conn(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT table_schema, table_name, table_type \
                     FROM information_schema.tables \
                     WHERE table_schema NOT IN ('information_schema', 'pg_catalog') \
                     ORDER BY table_schema, table_type, table_name",
                )
                .map_err(|e| DbError::query(e.to_string()))?;

            let mut by_schema: BTreeMap<String, Vec<SchemaNode>> = BTreeMap::new();
            by_schema.entry("main".to_string()).or_default();

            let rows = stmt
                .query_map([], |row| {
                    Ok((
                        row.get::<_, String>(0)?,
                        row.get::<_, String>(1)?,
                        row.get::<_, String>(2)?,
                    ))
                })
                .map_err(|e| DbError::query(e.to_string()))?;

            for entry in rows {
                let (schema, name, table_type) =
                    entry.map_err(|e| DbError::query(e.to_string()))?;
                let is_view = table_type.to_uppercase().contains("VIEW");
                let count = if !is_view {
                    let target = quote_table_ref(Some(&schema), &name, EngineKind::DuckDb);
                    conn.query_row(&format!("SELECT COUNT(*) FROM {target}"), [], |r| {
                        r.get::<_, i64>(0)
                    })
                    .ok()
                    .and_then(|v| u64::try_from(v).ok())
                } else {
                    None
                };

                by_schema.entry(schema.clone()).or_default().push(SchemaNode {
                    id: format!(
                        "{}.{}.{}",
                        schema,
                        if is_view { "view" } else { "table" },
                        name
                    ),
                    name,
                    schema: Some(schema),
                    kind: if is_view {
                        SchemaNodeKind::View
                    } else {
                        SchemaNodeKind::Table
                    },
                    row_count_estimate: count,
                    children: Vec::new(),
                });
            }

            // DuckDB Sequences
            if let Ok(mut s_stmt) = conn.prepare(
                "SELECT schema_name, sequence_name FROM duckdb_sequences() \
                 WHERE NOT internal ORDER BY schema_name, sequence_name",
            ) {
                if let Ok(s_rows) = s_stmt.query_map([], |r| {
                    Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                }) {
                    for item in s_rows.flatten() {
                        let (schema, seq_name) = item;
                        by_schema.entry(schema.clone()).or_default().push(SchemaNode {
                            id: format!("{schema}.sequence.{seq_name}"),
                            name: seq_name,
                            schema: Some(schema),
                            kind: SchemaNodeKind::Sequence,
                            row_count_estimate: None,
                            children: Vec::new(),
                        });
                    }
                }
            }

            // DuckDB User-defined Macros & Functions
            if let Ok(mut f_stmt) = conn.prepare(
                "SELECT DISTINCT schema_name, function_name, function_type \
                 FROM duckdb_functions() \
                 WHERE NOT internal \
                   AND schema_name NOT IN ('pg_catalog', 'information_schema') \
                 ORDER BY schema_name, function_name",
            ) {
                if let Ok(f_rows) = f_stmt.query_map([], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                    ))
                }) {
                    for item in f_rows.flatten() {
                        let (schema, fn_name, fn_type) = item;
                        let kind = if fn_type.to_lowercase().contains("macro") {
                            SchemaNodeKind::Macro
                        } else if fn_type.to_lowercase().contains("aggregate") {
                            SchemaNodeKind::Aggregate
                        } else {
                            SchemaNodeKind::Function
                        };
                        by_schema.entry(schema.clone()).or_default().push(SchemaNode {
                            id: format!("{schema}.{fn_type}.{fn_name}"),
                            name: fn_name,
                            schema: Some(schema),
                            kind,
                            row_count_estimate: None,
                            children: Vec::new(),
                        });
                    }
                }
            }

            // DuckDB User-defined Types (ENUM / STRUCT / UNION)
            if let Ok(mut t_stmt) = conn.prepare(
                "SELECT DISTINCT schema_name, type_name FROM duckdb_types() \
                 WHERE NOT internal \
                   AND schema_name NOT IN ('pg_catalog', 'information_schema') \
                 ORDER BY schema_name, type_name",
            ) {
                if let Ok(t_rows) = t_stmt.query_map([], |r| {
                    Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                }) {
                    for item in t_rows.flatten() {
                        let (schema, type_name) = item;
                        by_schema.entry(schema.clone()).or_default().push(SchemaNode {
                            id: format!("{schema}.type.{type_name}"),
                            name: type_name,
                            schema: Some(schema),
                            kind: SchemaNodeKind::DataType,
                            row_count_estimate: None,
                            children: Vec::new(),
                        });
                    }
                }
            }

            let mut tree: Vec<SchemaNode> = by_schema
                .into_iter()
                .map(|(schema, children)| SchemaNode {
                    id: format!("schema.{schema}"),
                    name: schema.clone(),
                    schema: Some(schema),
                    kind: SchemaNodeKind::Schema,
                    row_count_estimate: None,
                    children,
                })
                .collect();

            // DuckDB Installed / Loaded Extensions
            if let Ok(mut e_stmt) = conn.prepare(
                "SELECT extension_name, loaded FROM duckdb_extensions() \
                 WHERE installed = true ORDER BY loaded DESC, extension_name",
            ) {
                if let Ok(e_rows) = e_stmt.query_map([], |r| {
                    Ok((r.get::<_, String>(0)?, r.get::<_, bool>(1).unwrap_or(false)))
                }) {
                    let ext_nodes: Vec<SchemaNode> = e_rows
                        .flatten()
                        .map(|(ext_name, loaded)| SchemaNode {
                            id: format!("ext.{ext_name}"),
                            name: if loaded {
                                format!("{ext_name} (loaded)")
                            } else {
                                ext_name
                            },
                            schema: None,
                            kind: SchemaNodeKind::Extension,
                            row_count_estimate: None,
                            children: Vec::new(),
                        })
                        .collect();
                    if !ext_nodes.is_empty() {
                        tree.push(SchemaNode {
                            id: "folder.extensions".to_string(),
                            name: "Extensions".to_string(),
                            schema: None,
                            kind: SchemaNodeKind::Folder,
                            row_count_estimate: None,
                            children: ext_nodes,
                        });
                    }
                }
            }

            Ok(tree)
        })
        .await
    }

    async fn describe_table(&self, schema: Option<&str>, table: &str) -> DbResult<TableDetails> {
        let schema_str = schema
            .filter(|s| !s.trim().is_empty())
            .unwrap_or("main")
            .to_string();
        let table_str = table.to_string();

        self.with_conn(move |conn| {
            let target = quote_table_ref(Some(&schema_str), &table_str, EngineKind::DuckDb);
            let mut stmt = conn
                .prepare(&format!("PRAGMA table_info({target})"))
                .map_err(|e| DbError::query(e.to_string()))?;

            let mut columns = Vec::new();
            let rows = stmt
                .query_map([], |row| {
                    Ok(TableColumnInfo {
                        name: row.get::<_, String>(1)?,
                        data_type: row.get::<_, String>(2)?,
                        nullable: !row.get::<_, bool>(3).unwrap_or(false),
                        default_value: row.get::<_, Option<String>>(4).ok().flatten(),
                        is_primary_key: row.get::<_, bool>(5).unwrap_or(false),
                        extra: None,
                        comment: None,
                    })
                })
                .map_err(|e| DbError::query(e.to_string()))?;

            for col in rows {
                columns.push(col.map_err(|e| DbError::query(e.to_string()))?);
            }

            // Collect indexes from duckdb_indexes()
            let mut indexes = Vec::new();
            if let Ok(mut idx_stmt) = conn.prepare(
                "SELECT index_name, is_unique, is_primary, sql \
                 FROM duckdb_indexes() \
                 WHERE schema_name = ? AND table_name = ?",
            ) {
                if let Ok(idx_rows) = idx_stmt.query_map([&schema_str, &table_str], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, bool>(1).unwrap_or(false),
                        r.get::<_, bool>(2).unwrap_or(false),
                        r.get::<_, Option<String>>(3).ok().flatten(),
                    ))
                }) {
                    for item in idx_rows.flatten() {
                        indexes.push(TableIndexInfo {
                            name: item.0,
                            columns: item.3.into_iter().collect(),
                            is_unique: item.1,
                            is_primary: item.2,
                        });
                    }
                }
            }

            // Fetch CREATE TABLE / VIEW DDL from duckdb_tables() / duckdb_views()
            let ddl = conn
                .query_row(
                    "SELECT sql FROM duckdb_tables() WHERE schema_name = ? AND table_name = ? \
                     UNION ALL \
                     SELECT sql FROM duckdb_views() WHERE schema_name = ? AND view_name = ? \
                     LIMIT 1",
                    [&schema_str, &table_str, &schema_str, &table_str],
                    |r| r.get::<_, Option<String>>(0),
                )
                .ok()
                .flatten();

            Ok(TableDetails {
                schema: Some(schema_str),
                name: table_str,
                columns,
                indexes,
                foreign_keys: Vec::new(),
                constraints: Vec::new(),
                triggers: Vec::new(),
                partitions: Vec::new(),
                ddl,
                table_comment: None,
            })
        })
        .await
    }

    async fn preview_table(
        &self,
        schema: Option<&str>,
        table: &str,
        limit: usize,
        offset: usize,
    ) -> DbResult<QueryExecutionResult> {
        let target = quote_table_ref(schema, table, EngineKind::DuckDb);
        let sql = format!("SELECT * FROM {target} LIMIT {limit} OFFSET {offset}");
        self.execute(&sql, limit).await
    }

    async fn begin_transaction(&self, _isolation: IsolationLevel) -> DbResult<TransactionStatus> {
        let current = self.transaction_status().await;
        if current.active {
            return Err(DbError::TransactionError(
                "A transaction is already active in this session".to_string(),
            ));
        }

        self.with_conn(|conn| {
            conn.execute_batch("BEGIN TRANSACTION;")
                .map_err(|e| DbError::TransactionError(e.to_string()))
        })
        .await?;

        let status = TransactionStatus {
            active: true,
            isolation_level: Some(IsolationLevel::Default),
            savepoints: Vec::new(),
            statement_count: 0,
            started_at_unix_ms: Some(chrono::Utc::now().timestamp_millis()),
        };
        if let Ok(mut guard) = self.tx_status.lock() {
            *guard = status.clone();
        }
        Ok(status)
    }

    async fn commit_transaction(&self) -> DbResult<TransactionStatus> {
        if !self.transaction_status().await.active {
            return Err(DbError::TransactionError(
                "No active transaction to commit".to_string(),
            ));
        }
        self.with_conn(|conn| {
            conn.execute_batch("COMMIT;")
                .map_err(|e| DbError::TransactionError(e.to_string()))
        })
        .await?;
        let status = TransactionStatus::inactive();
        if let Ok(mut guard) = self.tx_status.lock() {
            *guard = status.clone();
        }
        Ok(status)
    }

    async fn rollback_transaction(&self) -> DbResult<TransactionStatus> {
        if !self.transaction_status().await.active {
            return Err(DbError::TransactionError(
                "No active transaction to rollback".to_string(),
            ));
        }
        self.with_conn(|conn| {
            conn.execute_batch("ROLLBACK;")
                .map_err(|e| DbError::TransactionError(e.to_string()))
        })
        .await?;
        let status = TransactionStatus::inactive();
        if let Ok(mut guard) = self.tx_status.lock() {
            *guard = status.clone();
        }
        Ok(status)
    }

    async fn create_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "DuckDB does not support nested SAVEPOINTs; use top-level transactions instead."
                .to_string(),
        ))
    }

    async fn rollback_to_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "DuckDB does not support SAVEPOINT rollback.".to_string(),
        ))
    }

    async fn release_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "DuckDB does not support SAVEPOINT release.".to_string(),
        ))
    }

    async fn transaction_status(&self) -> TransactionStatus {
        self.tx_status
            .lock()
            .map(|g| g.clone())
            .unwrap_or_else(|_| TransactionStatus::inactive())
    }

    async fn cancel_query(&self) -> DbResult<()> {
        self.interrupt_handle.interrupt();
        Ok(())
    }

    async fn close(&self) -> DbResult<()> {
        if let Ok(mut guard) = self.conn.lock() {
            let _ = guard.take();
        }
        Ok(())
    }
}

fn execute_duckdb_query(
    conn: &Connection,
    sql: &str,
    max_rows: usize,
) -> DbResult<QueryExecutionResult> {
    let start = Instant::now();
    let is_row_query = looks_like_row_query(sql);

    if !is_row_query {
        let affected = conn
            .execute(sql, [])
            .map_err(|e| DbError::query(e.to_string()))?;
        return Ok(QueryExecutionResult {
            payload: QueryPayload::CommandResult {
                affected_rows: affected as u64,
                message: format!("Statement executed ({affected} row(s) affected)"),
            },
            elapsed_ms: start.elapsed().as_millis() as u64,
            warnings: Vec::new(),
        });
    }

    let mut stmt = conn
        .prepare(sql)
        .map_err(|e| DbError::query(e.to_string()))?;

    let mut rows_cursor = stmt.query([]).map_err(|e| DbError::query(e.to_string()))?;
    let col_count = rows_cursor
        .as_ref()
        .map(|s| s.column_count())
        .unwrap_or(0);

    let columns: Vec<ColumnMeta> = (0..col_count)
        .map(|idx| {
            let name = rows_cursor
                .as_ref()
                .and_then(|s| s.column_name(idx).ok())
                .map(|s| s.to_string())
                .unwrap_or_else(|| format!("col_{idx}"));
            let data_type = rows_cursor
                .as_ref()
                .map(|s| s.column_type(idx).to_string())
                .unwrap_or_else(|| "ANY".to_string());
            ColumnMeta {
                name,
                data_type,
                nullable: None,
            }
        })
        .collect();

    let mut rows = Vec::new();
    let mut truncated = false;

    while let Some(row) = rows_cursor
        .next()
        .map_err(|e| DbError::query(e.to_string()))?
    {
        if rows.len() >= max_rows {
            truncated = true;
            break;
        }
        let mut cells = Vec::with_capacity(col_count);
        for idx in 0..col_count {
            let cell = match row.get_ref(idx) {
                Ok(val_ref) => duck_value_to_cell(val_ref),
                Err(_) => match row.get::<_, Option<String>>(idx) {
                    Ok(Some(s)) => CellValue::Text(s),
                    _ => CellValue::Null,
                },
            };
            cells.push(cell);
        }
        rows.push(cells);
    }

    Ok(QueryExecutionResult {
        payload: QueryPayload::Tabular {
            columns,
            rows,
            truncated,
            total_hint: None,
        },
        elapsed_ms: start.elapsed().as_millis() as u64,
        warnings: Vec::new(),
    })
}

fn duck_value_to_cell(val: ValueRef<'_>) -> CellValue {
    match val {
        ValueRef::Null => CellValue::Null,
        ValueRef::Boolean(b) => CellValue::Bool(b),
        ValueRef::TinyInt(v) => CellValue::Int(i64::from(v)),
        ValueRef::SmallInt(v) => CellValue::Int(i64::from(v)),
        ValueRef::Int(v) => CellValue::Int(i64::from(v)),
        ValueRef::BigInt(v) => CellValue::Int(v),
        ValueRef::UTinyInt(v) => CellValue::Int(i64::from(v)),
        ValueRef::USmallInt(v) => CellValue::Int(i64::from(v)),
        ValueRef::UInt(v) => CellValue::Int(i64::from(v)),
        ValueRef::UBigInt(v) => {
            if let Ok(i) = i64::try_from(v) {
                CellValue::Int(i)
            } else {
                CellValue::Text(v.to_string())
            }
        }
        ValueRef::HugeInt(v) => {
            if let Ok(i) = i64::try_from(v) {
                CellValue::Int(i)
            } else {
                CellValue::Text(v.to_string())
            }
        }
        ValueRef::Float(v) => CellValue::Float(f64::from(v)),
        ValueRef::Double(v) => CellValue::Float(v),
        ValueRef::Decimal(d) => CellValue::Text(d.to_string()),
        ValueRef::Text(bytes) => {
            let s = String::from_utf8_lossy(bytes).to_string();
            let trimmed = s.trim();
            if (trimmed.starts_with('{') && trimmed.ends_with('}'))
                || (trimmed.starts_with('[') && trimmed.ends_with(']'))
            {
                CellValue::Json(s)
            } else {
                CellValue::Text(s)
            }
        }
        ValueRef::Blob(bytes) => CellValue::Bytes(bytes.to_vec()),
        ValueRef::Date32(days) => {
            let epoch = chrono::NaiveDate::from_ymd_opt(1970, 1, 1);
            if let Some(d) = epoch.and_then(|e| e.checked_add_signed(chrono::Duration::days(i64::from(days)))) {
                CellValue::Timestamp(d.format("%Y-%m-%d").to_string())
            } else {
                CellValue::Int(i64::from(days))
            }
        }
        ValueRef::Timestamp(unit, raw) => {
            let micros = match unit {
                duckdb::types::TimeUnit::Second => raw.saturating_mul(1_000_000),
                duckdb::types::TimeUnit::Millisecond => raw.saturating_mul(1_000),
                duckdb::types::TimeUnit::Microsecond => raw,
                duckdb::types::TimeUnit::Nanosecond => raw / 1_000,
            };
            if let Some(dt) = chrono::DateTime::from_timestamp_micros(micros) {
                CellValue::Timestamp(dt.format("%Y-%m-%d %H:%M:%S%.f UTC").to_string())
            } else {
                CellValue::Text(raw.to_string())
            }
        }
        other => CellValue::Text(format!("{:?}", other.to_owned())),
    }
}

// Keep unused import check clean when quote_identifier is used in future helpers.
#[allow(dead_code)]
fn _quote_col(c: &str) -> String {
    quote_identifier(c, EngineKind::DuckDb)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn duckdb_in_memory_query_describe_and_tx_rollback() {
        let driver = DuckDbDriver::new();
        let cfg = ConnectionConfig::duckdb_memory("DuckDB Unit Test");
        let session = driver.connect(&cfg, None, None).await.expect("connect");

        session
            .execute(
                "CREATE TABLE metrics (id INTEGER PRIMARY KEY, label VARCHAR, score DOUBLE)",
                100,
            )
            .await
            .expect("create table");
        session
            .execute("INSERT INTO metrics VALUES (1, 'alpha', 98.5)", 100)
            .await
            .expect("insert");

        let tree = session.list_schema_tree().await.expect("schema tree");
        assert!(tree.iter().any(|s| s.children.iter().any(|t| t.name == "metrics")));

        let details = session
            .describe_table(Some("main"), "metrics")
            .await
            .expect("describe");
        assert_eq!(details.columns.len(), 3);
        assert!(details.columns[0].is_primary_key);

        session
            .begin_transaction(IsolationLevel::Default)
            .await
            .expect("begin");
        session
            .execute("INSERT INTO metrics VALUES (2, 'beta', 50.0)", 100)
            .await
            .expect("insert in tx");
        session.rollback_transaction().await.expect("rollback");

        let res = session
            .preview_table(Some("main"), "metrics", 10, 0)
            .await
            .expect("preview");
        if let QueryPayload::Tabular { rows, .. } = res.payload {
            assert_eq!(rows.len(), 1);
        } else {
            panic!("expected tabular result");
        }
    }
}
