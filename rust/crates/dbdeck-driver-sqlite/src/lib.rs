use std::sync::{Arc, Mutex};
use std::time::Instant;

use async_trait::async_trait;
use dbdeck_core::{
    AccessMode, CellValue, ColumnMeta, ConnectionConfig, DatabaseDriver, DatabaseSession, DbError,
    DbResult, DriverCapabilities, EngineKind, IsolationLevel, QueryExecutionResult, QueryLanguage,
    QueryPayload, SchemaNode, SchemaNodeKind, TableColumnInfo, TableConstraintInfo, TableDetails,
    TableForeignKeyInfo, TableIndexInfo, TableTriggerInfo, TransactionStatus,
};
use dbdeck_sql::{looks_like_row_query, quote_identifier, validate_savepoint_name};
use rusqlite::types::ValueRef;
use rusqlite::{Connection, OpenFlags};

pub struct SqliteDriver;

impl SqliteDriver {
    pub fn new() -> Self {
        Self
    }
}

impl Default for SqliteDriver {
    fn default() -> Self {
        Self::new()
    }
}

#[async_trait]
impl DatabaseDriver for SqliteDriver {
    fn kind(&self) -> EngineKind {
        EngineKind::Sqlite
    }

    fn capabilities(&self) -> DriverCapabilities {
        DriverCapabilities {
            query_language: QueryLanguage::Sql,
            supports_transactions: true,
            supports_savepoints: true,
            supports_schemas: false,
            supports_explain: true,
            supports_ssh_tunnel: false,
            supports_tls: false,
            supports_cancel: true,
            supports_foreign_keys: true,
            supports_triggers: true,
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
        let seed_demo = config
            .options
            .get("seed_demo")
            .map(|v| v == "true")
            .unwrap_or(false);

        let (conn, os_read_only) =
            tokio::task::spawn_blocking(move || -> DbResult<(Connection, bool)> {
                let (conn, os_ro, created_new) = if path == ":memory:" || path.is_empty() {
                    (
                        Connection::open_in_memory().map_err(|e| {
                            DbError::ConnectionFailed(format!("SQLite open failed: {e}"))
                        })?,
                        false,
                        false,
                    )
                } else {
                    let fs_path = std::path::Path::new(&path);
                    if fs_path.is_dir() {
                        return Err(DbError::ConnectionFailed(format!(
                            "SQLite path points to a directory, not a database file: {path}"
                        )));
                    }

                    let existed_before = fs_path.exists();
                    if !existed_before && !create_if_missing {
                        return Err(DbError::ConnectionFailed(format!(
                            "SQLite database file not found: {path}. Choose an existing file or switch to 'Create New File'."
                        )));
                    }

                    if !existed_before && create_if_missing {
                        if let Some(parent) = fs_path.parent() {
                            if !parent.as_os_str().is_empty() {
                                std::fs::create_dir_all(parent).map_err(|e| {
                                    DbError::ConnectionFailed(format!(
                                        "Failed to create directory '{}' for new SQLite database: {e}",
                                        parent.display()
                                    ))
                                })?;
                            }
                        }
                    }

                    let rw_flags = if create_if_missing {
                        OpenFlags::SQLITE_OPEN_READ_WRITE
                            | OpenFlags::SQLITE_OPEN_CREATE
                            | OpenFlags::SQLITE_OPEN_URI
                            | OpenFlags::SQLITE_OPEN_NO_MUTEX
                    } else {
                        OpenFlags::SQLITE_OPEN_READ_WRITE
                            | OpenFlags::SQLITE_OPEN_URI
                            | OpenFlags::SQLITE_OPEN_NO_MUTEX
                    };

                    // Open read-write when permitted by the OS so live mode elevation
                    // (Read -> ReadWrite/Full) works smoothly; fall back to OS read-only
                    // if the file itself is read-only and Read mode was requested.
                    match Connection::open_with_flags(&path, rw_flags) {
                        Ok(c) => (c, false, !existed_before),
                        Err(rw_err) if is_read_only && existed_before => {
                            let c = Connection::open_with_flags(
                                &path,
                                OpenFlags::SQLITE_OPEN_READ_ONLY
                                    | OpenFlags::SQLITE_OPEN_URI
                                    | OpenFlags::SQLITE_OPEN_NO_MUTEX,
                            )
                            .map_err(|e| {
                                DbError::ConnectionFailed(format!(
                                    "SQLite open failed: {e} (rw error: {rw_err})"
                                ))
                            })?;
                            (c, true, false)
                        }
                        Err(e) => {
                            return Err(DbError::ConnectionFailed(format!(
                                "SQLite open failed: {e}"
                            )));
                        }
                    }
                };

                conn.busy_timeout(std::time::Duration::from_secs(5))
                    .map_err(|e| DbError::ConnectionFailed(e.to_string()))?;
                let _ = conn.execute_batch("PRAGMA foreign_keys = ON;");

                // Flush a valid SQLite 3 header immediately on brand-new files so the file
                // exists on disk as a real SQLite database even before creating tables.
                if created_new && !os_ro {
                    let _ = conn.execute_batch("PRAGMA user_version = 0;");
                }

                if seed_demo {
                    seed_demo_database(&conn)
                        .map_err(|e| DbError::Internal(format!("Failed to seed demo DB: {e}")))?;
                }

                if is_read_only {
                    let _ = conn.execute_batch("PRAGMA query_only = ON;");
                }

                Ok((conn, os_ro))
            })
            .await
            .map_err(|e| DbError::Internal(format!("Blocking task panicked: {e}")))??;

        let interrupt_handle = conn.get_interrupt_handle();

        Ok(Box::new(SqliteSession {
            conn: Arc::new(Mutex::new(Some(conn))),
            interrupt_handle,
            tx_status: Arc::new(Mutex::new(TransactionStatus::inactive())),
            access_mode: Arc::new(Mutex::new(access_mode)),
            os_read_only,
            capabilities: self.capabilities(),
        }))
    }
}

struct SqliteSession {
    conn: Arc<Mutex<Option<Connection>>>,
    interrupt_handle: rusqlite::InterruptHandle,
    tx_status: Arc<Mutex<TransactionStatus>>,
    access_mode: Arc<Mutex<AccessMode>>,
    os_read_only: bool,
    capabilities: DriverCapabilities,
}

impl SqliteSession {
    async fn with_conn<F, T>(&self, f: F) -> DbResult<T>
    where
        F: FnOnce(&Connection) -> DbResult<T> + Send + 'static,
        T: Send + 'static,
    {
        let conn_arc = Arc::clone(&self.conn);
        tokio::task::spawn_blocking(move || {
            let guard = conn_arc
                .lock()
                .map_err(|_| DbError::Internal("SQLite connection mutex poisoned".to_string()))?;
            let conn = guard
                .as_ref()
                .ok_or_else(|| DbError::ConnectionFailed("SQLite session is closed".to_string()))?;
            f(conn)
        })
        .await
        .map_err(|e| DbError::Internal(format!("SQLite worker failed: {e}")))?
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
impl DatabaseSession for SqliteSession {
    fn kind(&self) -> EngineKind {
        EngineKind::Sqlite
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
                reason: "SQLite database file is read-only at the OS level".to_string(),
            });
        }

        let pragma = if mode == AccessMode::Read {
            "PRAGMA query_only = ON;"
        } else {
            "PRAGMA query_only = OFF;"
        };
        self.with_conn(move |conn| {
            conn.execute_batch(pragma)
                .map_err(|e| DbError::Internal(format!("Failed to update SQLite query_only: {e}")))
        })
        .await?;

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
        dbdeck_sql::enforce_access_mode(trimmed, EngineKind::Sqlite, current_mode)?;

        let sql = trimmed.to_string();
        let max_rows = max_rows.max(1);
        let result = self
            .with_conn(move |conn| execute_sqlite_query(conn, &sql, max_rows))
            .await?;

        self.bump_tx_statement_count();
        Ok(result)
    }

    async fn list_schema_tree(&self) -> DbResult<Vec<SchemaNode>> {
        self.with_conn(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT name, type, tbl_name FROM sqlite_master \
                     WHERE type IN ('table', 'view', 'index', 'trigger') \
                       AND name NOT LIKE 'sqlite_%' \
                       AND (type != 'index' OR sql IS NOT NULL) \
                     ORDER BY type, name",
                )
                .map_err(|e| DbError::query(e.to_string()))?;

            let mut tables = Vec::new();
            let mut views = Vec::new();
            let mut indexes = Vec::new();
            let mut triggers = Vec::new();

            let rows = stmt
                .query_map([], |row| {
                    Ok((
                        row.get::<_, String>(0)?,
                        row.get::<_, String>(1)?,
                        row.get::<_, Option<String>>(2)?,
                    ))
                })
                .map_err(|e| DbError::query(e.to_string()))?;

            for row in rows {
                let (name, obj_type, tbl_name) = row.map_err(|e| DbError::query(e.to_string()))?;
                let row_count = if obj_type == "table" {
                    let count_sql = format!(
                        "SELECT COUNT(*) FROM {}",
                        quote_identifier(&name, EngineKind::Sqlite)
                    );
                    conn.query_row(&count_sql, [], |r| r.get::<_, i64>(0))
                        .ok()
                        .and_then(|v| u64::try_from(v).ok())
                } else {
                    None
                };

                let kind = match obj_type.as_str() {
                    "view" => SchemaNodeKind::View,
                    "index" => SchemaNodeKind::Index,
                    "trigger" => SchemaNodeKind::Trigger,
                    _ => SchemaNodeKind::Table,
                };
                let display_name = match (obj_type.as_str(), tbl_name.as_deref()) {
                    ("index" | "trigger", Some(t)) if !t.is_empty() => format!("{name} ({t})"),
                    _ => name.clone(),
                };

                let node = SchemaNode {
                    id: format!("main.{obj_type}.{name}"),
                    name: display_name,
                    schema: Some("main".to_string()),
                    kind,
                    row_count_estimate: row_count,
                    children: Vec::new(),
                };

                match obj_type.as_str() {
                    "view" => views.push(node),
                    "index" => indexes.push(node),
                    "trigger" => triggers.push(node),
                    _ => tables.push(node),
                }
            }

            let mut children = Vec::new();
            children.extend(tables);
            children.extend(views);
            children.extend(indexes);
            children.extend(triggers);

            Ok(vec![SchemaNode {
                id: "main".to_string(),
                name: "main".to_string(),
                schema: Some("main".to_string()),
                kind: SchemaNodeKind::Database,
                row_count_estimate: None,
                children,
            }])
        })
        .await
    }

    async fn describe_table(&self, schema: Option<&str>, table: &str) -> DbResult<TableDetails> {
        let table_name = table.to_string();
        let schema_name = schema.map(ToOwned::to_owned);
        self.with_conn(move |conn| {
            let pragma_sql = format!(
                "PRAGMA table_info({})",
                quote_identifier(&table_name, EngineKind::Sqlite)
            );
            let mut stmt = conn
                .prepare(&pragma_sql)
                .map_err(|e| DbError::query(e.to_string()))?;

            let columns = stmt
                .query_map([], |row| {
                    let name: String = row.get(1)?;
                    let data_type: String = row.get(2)?;
                    let not_null: i64 = row.get(3)?;
                    let default_value: Option<String> = row.get(4)?;
                    let pk: i64 = row.get(5)?;
                    Ok(TableColumnInfo {
                        name,
                        data_type,
                        nullable: not_null == 0,
                        default_value,
                        is_primary_key: pk > 0,
                        extra: None,
                        comment: None,
                    })
                })
                .map_err(|e| DbError::query(e.to_string()))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| DbError::query(e.to_string()))?;

            let idx_sql = format!(
                "PRAGMA index_list({})",
                quote_identifier(&table_name, EngineKind::Sqlite)
            );
            let mut idx_stmt = conn
                .prepare(&idx_sql)
                .map_err(|e| DbError::query(e.to_string()))?;
            let raw_indexes: Vec<(String, bool, String)> = idx_stmt
                .query_map([], |row| {
                    Ok((
                        row.get::<_, String>(1)?,
                        row.get::<_, i64>(2)? != 0,
                        row.get::<_, String>(3)?,
                    ))
                })
                .map_err(|e| DbError::query(e.to_string()))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| DbError::query(e.to_string()))?;

            let mut indexes = Vec::new();
            for (idx_name, is_unique, origin) in raw_indexes {
                let info_sql = format!(
                    "PRAGMA index_info({})",
                    quote_identifier(&idx_name, EngineKind::Sqlite)
                );
                let mut col_stmt = conn
                    .prepare(&info_sql)
                    .map_err(|e| DbError::query(e.to_string()))?;
                let idx_cols: Vec<String> = col_stmt
                    .query_map([], |r| r.get::<_, String>(2))
                    .map_err(|e| DbError::query(e.to_string()))?
                    .collect::<Result<Vec<_>, _>>()
                    .map_err(|e| DbError::query(e.to_string()))?;
                indexes.push(TableIndexInfo {
                    name: idx_name,
                    columns: idx_cols,
                    is_unique,
                    is_primary: origin == "pk",
                });
            }

            let ddl: Option<String> = conn
                .query_row(
                    "SELECT sql FROM sqlite_master WHERE name = ?1 AND type IN ('table', 'view')",
                    [&table_name],
                    |r| r.get(0),
                )
                .ok();
            let ddl_has_autoincrement = ddl
                .as_deref()
                .is_some_and(|s| s.to_uppercase().contains("AUTOINCREMENT"));

            let columns: Vec<TableColumnInfo> = columns
                .into_iter()
                .map(|mut c| {
                    if c.is_primary_key
                        && c.data_type.eq_ignore_ascii_case("INTEGER")
                        && ddl_has_autoincrement
                    {
                        c.extra = Some("auto_increment".to_string());
                    }
                    c
                })
                .collect();

            // Foreign keys via PRAGMA foreign_key_list
            let fk_sql = format!(
                "PRAGMA foreign_key_list({})",
                quote_identifier(&table_name, EngineKind::Sqlite)
            );
            let mut fk_stmt = conn
                .prepare(&fk_sql)
                .map_err(|e| DbError::query(e.to_string()))?;
            let fk_rows: Vec<(i64, String, String, String, String, String)> = fk_stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, String>(3)?,
                        r.get::<_, String>(4)?,
                        r.get::<_, String>(5)?,
                        r.get::<_, String>(6)?,
                    ))
                })
                .map_err(|e| DbError::query(e.to_string()))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| DbError::query(e.to_string()))?;

            let mut fk_map: std::collections::BTreeMap<i64, TableForeignKeyInfo> =
                std::collections::BTreeMap::new();
            for (fk_id, ref_table, from_col, to_col, on_update, on_delete) in fk_rows {
                let entry = fk_map.entry(fk_id).or_insert_with(|| TableForeignKeyInfo {
                    name: format!("fk_{table_name}_{fk_id}"),
                    columns: Vec::new(),
                    ref_schema: Some("main".to_string()),
                    ref_table,
                    ref_columns: Vec::new(),
                    on_update,
                    on_delete,
                });
                entry.columns.push(from_col);
                entry.ref_columns.push(to_col);
            }
            let foreign_keys: Vec<TableForeignKeyInfo> = fk_map.into_values().collect();

            // Constraints (PRIMARY KEY, UNIQUE indexes, and CHECK expressions from DDL)
            let mut constraints = Vec::new();
            let pk_cols: Vec<String> = columns
                .iter()
                .filter(|c| c.is_primary_key)
                .map(|c| c.name.clone())
                .collect();
            if !pk_cols.is_empty() {
                constraints.push(TableConstraintInfo {
                    name: format!("pk_{table_name}"),
                    kind: "PRIMARY KEY".to_string(),
                    definition: format!("PRIMARY KEY ({})", pk_cols.join(", ")),
                });
            }
            for idx in &indexes {
                if idx.is_unique && !idx.is_primary {
                    constraints.push(TableConstraintInfo {
                        name: idx.name.clone(),
                        kind: "UNIQUE".to_string(),
                        definition: format!("UNIQUE ({})", idx.columns.join(", ")),
                    });
                }
            }
            if let Some(ddl_str) = &ddl {
                for (ci, chunk) in ddl_str.match_indices("CHECK") {
                    let tail = &ddl_str[ci..];
                    if let Some(open) = tail.find('(') {
                        let mut depth = 0i32;
                        let mut end_idx = None;
                        for (off, ch) in tail[open..].char_indices() {
                            if ch == '(' {
                                depth += 1;
                            } else if ch == ')' {
                                depth -= 1;
                                if depth == 0 {
                                    end_idx = Some(open + off + 1);
                                    break;
                                }
                            }
                        }
                        if let Some(end) = end_idx {
                            constraints.push(TableConstraintInfo {
                                name: format!("chk_{table_name}_{}", constraints.len() + 1),
                                kind: "CHECK".to_string(),
                                definition: tail[..end].trim().to_string(),
                            });
                        }
                    }
                    let _ = chunk;
                }
            }

            // Triggers from sqlite_master
            let mut trig_stmt = conn
                .prepare(
                    "SELECT name, COALESCE(sql, '') FROM sqlite_master \
                     WHERE type = 'trigger' AND tbl_name = ?1 ORDER BY name",
                )
                .map_err(|e| DbError::query(e.to_string()))?;
            let triggers: Vec<TableTriggerInfo> = trig_stmt
                .query_map([&table_name], |r| {
                    let name: String = r.get(0)?;
                    let sql: String = r.get(1)?;
                    let upper = sql.to_uppercase();
                    let timing = if upper.contains("BEFORE ") {
                        "BEFORE"
                    } else if upper.contains("AFTER ") {
                        "AFTER"
                    } else if upper.contains("INSTEAD OF") {
                        "INSTEAD OF"
                    } else {
                        "TRIGGER"
                    };
                    let event = if upper.contains("INSERT") {
                        "INSERT"
                    } else if upper.contains("UPDATE") {
                        "UPDATE"
                    } else if upper.contains("DELETE") {
                        "DELETE"
                    } else {
                        "EVENT"
                    };
                    Ok(TableTriggerInfo {
                        name,
                        timing: timing.to_string(),
                        event: event.to_string(),
                        definition: sql,
                    })
                })
                .map_err(|e| DbError::query(e.to_string()))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| DbError::query(e.to_string()))?;

            Ok(TableDetails {
                schema: schema_name.or_else(|| Some("main".to_string())),
                name: table_name,
                columns,
                indexes,
                foreign_keys,
                constraints,
                triggers,
                partitions: Vec::new(),
                ddl,
                table_comment: None,
            })
        })
        .await
    }

    async fn preview_table(
        &self,
        _schema: Option<&str>,
        table: &str,
        limit: usize,
        offset: usize,
    ) -> DbResult<QueryExecutionResult> {
        let sql = format!(
            "SELECT * FROM {} LIMIT {} OFFSET {}",
            quote_identifier(table, EngineKind::Sqlite),
            limit.max(1),
            offset
        );
        self.execute(&sql, limit.max(1)).await
    }

    async fn begin_transaction(&self, isolation: IsolationLevel) -> DbResult<TransactionStatus> {
        if self.transaction_status().await.active {
            return Err(DbError::TransactionError(
                "A transaction is already active in this session".to_string(),
            ));
        }

        let begin_sql = match isolation {
            IsolationLevel::Serializable => "BEGIN IMMEDIATE",
            _ => "BEGIN DEFERRED",
        };
        let sql = begin_sql.to_string();
        self.with_conn(move |conn| {
            conn.execute_batch(&sql)
                .map_err(|e| DbError::TransactionError(e.to_string()))
        })
        .await?;

        let status = TransactionStatus::started(isolation);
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
            conn.execute_batch("COMMIT")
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
            conn.execute_batch("ROLLBACK")
                .map_err(|e| DbError::TransactionError(e.to_string()))
        })
        .await?;

        let status = TransactionStatus::inactive();
        if let Ok(mut guard) = self.tx_status.lock() {
            *guard = status.clone();
        }
        Ok(status)
    }

    async fn create_savepoint(&self, name: &str) -> DbResult<TransactionStatus> {
        validate_savepoint_name(name).map_err(DbError::TransactionError)?;
        if !self.transaction_status().await.active {
            return Err(DbError::TransactionError(
                "Start a transaction before creating a savepoint".to_string(),
            ));
        }
        let sp = name.to_string();
        let sql = format!("SAVEPOINT {sp}");
        self.with_conn(move |conn| {
            conn.execute_batch(&sql)
                .map_err(|e| DbError::TransactionError(e.to_string()))
        })
        .await?;

        let mut guard = self
            .tx_status
            .lock()
            .map_err(|_| DbError::Internal("Transaction mutex poisoned".to_string()))?;
        guard.savepoints.push(name.to_string());
        Ok(guard.clone())
    }

    async fn rollback_to_savepoint(&self, name: &str) -> DbResult<TransactionStatus> {
        validate_savepoint_name(name).map_err(DbError::TransactionError)?;
        let sql = format!("ROLLBACK TO SAVEPOINT {name}");
        self.with_conn(move |conn| {
            conn.execute_batch(&sql)
                .map_err(|e| DbError::TransactionError(e.to_string()))
        })
        .await?;

        let mut guard = self
            .tx_status
            .lock()
            .map_err(|_| DbError::Internal("Transaction mutex poisoned".to_string()))?;
        if let Some(pos) = guard.savepoints.iter().rposition(|s| s == name) {
            guard.savepoints.truncate(pos + 1);
        }
        Ok(guard.clone())
    }

    async fn release_savepoint(&self, name: &str) -> DbResult<TransactionStatus> {
        validate_savepoint_name(name).map_err(DbError::TransactionError)?;
        let sql = format!("RELEASE SAVEPOINT {name}");
        self.with_conn(move |conn| {
            conn.execute_batch(&sql)
                .map_err(|e| DbError::TransactionError(e.to_string()))
        })
        .await?;

        let mut guard = self
            .tx_status
            .lock()
            .map_err(|_| DbError::Internal("Transaction mutex poisoned".to_string()))?;
        if let Some(pos) = guard.savepoints.iter().rposition(|s| s == name) {
            guard.savepoints.truncate(pos);
        }
        Ok(guard.clone())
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
        let conn_arc = Arc::clone(&self.conn);
        tokio::task::spawn_blocking(move || {
            if let Ok(mut guard) = conn_arc.lock() {
                *guard = None;
            }
        })
        .await
        .map_err(|e| DbError::Internal(e.to_string()))?;
        Ok(())
    }
}

fn execute_sqlite_query(
    conn: &Connection,
    sql: &str,
    max_rows: usize,
) -> DbResult<QueryExecutionResult> {
    let start = Instant::now();

    let mut stmt = conn
        .prepare(sql)
        .map_err(|e| DbError::query(e.to_string()))?;

    let col_count = stmt.column_count();
    if col_count == 0 && !looks_like_row_query(sql) {
        let affected = stmt
            .execute([])
            .map_err(|e| DbError::query(e.to_string()))? as u64;
        return Ok(QueryExecutionResult {
            payload: QueryPayload::CommandResult {
                affected_rows: affected,
                message: format!("{affected} row(s) affected"),
            },
            elapsed_ms: start.elapsed().as_millis() as u64,
            warnings: Vec::new(),
        });
    }

    let columns: Vec<ColumnMeta> = (0..col_count)
        .map(|i| ColumnMeta {
            name: stmt
                .column_name(i)
                .map(ToOwned::to_owned)
                .unwrap_or_else(|_| format!("col_{i}")),
            data_type: "DYNAMIC".to_string(),
            nullable: None,
        })
        .collect();

    let mut rows_out = Vec::new();
    let mut truncated = false;
    let mut rows = stmt.query([]).map_err(|e| DbError::query(e.to_string()))?;

    while let Some(row) = rows.next().map_err(|e| DbError::query(e.to_string()))? {
        if rows_out.len() >= max_rows {
            truncated = true;
            break;
        }
        let mut cells = Vec::with_capacity(col_count);
        for idx in 0..col_count {
            let val = match row.get_ref(idx).map_err(|e| DbError::query(e.to_string()))? {
                ValueRef::Null => CellValue::Null,
                ValueRef::Integer(v) => CellValue::Int(v),
                ValueRef::Real(v) => CellValue::Float(v),
                ValueRef::Text(bytes) => {
                    let s = String::from_utf8_lossy(bytes).into_owned();
                    if (s.starts_with('{') && s.ends_with('}'))
                        || (s.starts_with('[') && s.ends_with(']'))
                    {
                        CellValue::Json(s)
                    } else {
                        CellValue::Text(s)
                    }
                }
                ValueRef::Blob(bytes) => CellValue::Bytes(bytes.to_vec()),
            };
            cells.push(val);
        }
        rows_out.push(cells);
    }

    Ok(QueryExecutionResult {
        payload: QueryPayload::Tabular {
            columns,
            rows: rows_out,
            truncated,
            total_hint: None,
        },
        elapsed_ms: start.elapsed().as_millis() as u64,
        warnings: Vec::new(),
    })
}

fn seed_demo_database(conn: &Connection) -> rusqlite::Result<()> {
    conn.execute_batch(
        r#"
        CREATE TABLE IF NOT EXISTS workspaces (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            slug TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            plan TEXT NOT NULL DEFAULT 'starter',
            metadata TEXT,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            workspace_id INTEGER NOT NULL REFERENCES workspaces(id),
            email TEXT NOT NULL UNIQUE,
            full_name TEXT NOT NULL,
            role TEXT NOT NULL DEFAULT 'member',
            is_active INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS orders (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL REFERENCES users(id),
            order_code TEXT NOT NULL UNIQUE,
            status TEXT NOT NULL,
            total_cents INTEGER NOT NULL,
            currency TEXT NOT NULL DEFAULT 'USD',
            payload TEXT,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE INDEX IF NOT EXISTS idx_orders_user_status ON orders(user_id, status);

        CREATE TRIGGER IF NOT EXISTS trg_orders_non_negative
        BEFORE INSERT ON orders
        FOR EACH ROW
        WHEN NEW.total_cents < 0
        BEGIN
            SELECT RAISE(ABORT, 'total_cents must be >= 0');
        END;

        CREATE VIEW IF NOT EXISTS active_order_summary AS
        SELECT
            u.full_name,
            u.email,
            COUNT(o.id) AS order_count,
            COALESCE(SUM(o.total_cents), 0) AS lifetime_cents
        FROM users u
        LEFT JOIN orders o ON o.user_id = u.id
        WHERE u.is_active = 1
        GROUP BY u.id;

        INSERT OR IGNORE INTO workspaces (id, slug, name, plan, metadata) VALUES
            (1, 'northstar-labs', 'Northstar Labs', 'enterprise', '{"region":"ap-southeast-1","seats":45}'),
            (2, 'karsa-studio', 'Karsa Digital Studio', 'pro', '{"region":"ap-southeast-3","seats":12}'),
            (3, 'indie-forge', 'Indie Forge', 'starter', '{"region":"us-west-2","seats":3}');

        INSERT OR IGNORE INTO users (id, workspace_id, email, full_name, role, is_active) VALUES
            (1, 1, 'nadia@northstar.io', 'Nadia Kusuma', 'owner', 1),
            (2, 1, 'rafi@northstar.io', 'Rafi Pratama', 'admin', 1),
            (3, 2, 'sinta@karsa.id', 'Sinta Wijaya', 'owner', 1),
            (4, 2, 'bima@karsa.id', 'Bima Santoso', 'engineer', 1),
            (5, 3, 'alex@indieforge.dev', 'Alex Chen', 'owner', 0);

        INSERT OR IGNORE INTO orders (id, user_id, order_code, status, total_cents, currency, payload) VALUES
            (1, 1, 'ORD-2026-001', 'paid', 24900, 'USD', '{"items":["Pro Seat x5","Priority Support"]}'),
            (2, 1, 'ORD-2026-002', 'paid', 12900, 'USD', '{"items":["SSH Audit Add-on"]}'),
            (3, 2, 'ORD-2026-003', 'pending', 8900, 'USD', '{"items":["Storage Pack 100GB"]}'),
            (4, 3, 'ORD-2026-004', 'paid', 4900, 'USD', '{"items":["Team Plan Monthly"]}'),
            (5, 4, 'ORD-2026-005', 'refunded', 1900, 'USD', '{"reason":"duplicate invoice"}');
        "#,
    )
}
