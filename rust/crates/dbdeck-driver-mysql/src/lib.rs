use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};
use std::time::Instant;

use async_trait::async_trait;
use dbdeck_core::{
    AccessMode, CellValue, ColumnMeta, ConnectionConfig, DatabaseDriver, DatabaseSession, DbError,
    DbResult, DriverCapabilities, EngineKind, IsolationLevel, QueryExecutionResult, QueryLanguage,
    QueryPayload, SchemaNode, SchemaNodeKind, SslMode, TableColumnInfo, TableConstraintInfo,
    TableDetails, TableForeignKeyInfo, TableIndexInfo, TablePartitionInfo, TableTriggerInfo,
    TransactionStatus,
};
use dbdeck_sql::{quote_identifier, quote_table_ref, validate_savepoint_name};
use mysql_async::prelude::Queryable;
use mysql_async::{Conn, OptsBuilder, Row, SslOpts, Value};
use tokio::sync::Mutex as AsyncMutex;

/// Modular MySQL & MariaDB driver. Instantiated for either `EngineKind::Mysql`
/// or `EngineKind::MariaDb`.
pub struct MysqlDriver {
    kind: EngineKind,
}

impl MysqlDriver {
    pub fn mysql() -> Self {
        Self {
            kind: EngineKind::Mysql,
        }
    }

    pub fn mariadb() -> Self {
        Self {
            kind: EngineKind::MariaDb,
        }
    }
}

#[async_trait]
impl DatabaseDriver for MysqlDriver {
    fn kind(&self) -> EngineKind {
        self.kind
    }

    fn capabilities(&self) -> DriverCapabilities {
        DriverCapabilities {
            query_language: QueryLanguage::Sql,
            supports_transactions: true,
            supports_savepoints: true,
            supports_schemas: true,
            supports_explain: true,
            supports_ssh_tunnel: true,
            supports_tls: true,
            supports_cancel: true,
            supports_foreign_keys: true,
            supports_triggers: true,
            supports_partitions: true,
        }
    }

    async fn connect(
        &self,
        config: &ConnectionConfig,
        resolved_host: Option<&str>,
        resolved_port: Option<u16>,
    ) -> DbResult<Box<dyn DatabaseSession>> {
        let host = resolved_host.unwrap_or_else(|| config.effective_host());
        let port = resolved_port.unwrap_or_else(|| config.effective_port());

        let mut opts = OptsBuilder::default()
            .ip_or_hostname(host)
            .tcp_port(port)
            .user(config.username.clone())
            .pass(config.password.clone())
            .db_name(config.database.clone().filter(|s| !s.trim().is_empty()));

        match config.ssl_mode {
            SslMode::Disable => {}
            SslMode::Prefer | SslMode::Require => {
                opts = opts.ssl_opts(SslOpts::default().with_danger_accept_invalid_certs(true));
            }
            SslMode::VerifyFull => {
                opts = opts.ssl_opts(SslOpts::default());
            }
        }

        let mut conn = Conn::new(opts.clone())
            .await
            .map_err(|e| DbError::ConnectionFailed(format!("{} connect failed: {e}", self.kind.display_name())))?;
        let connection_id = conn.id();

        if config.access_mode == AccessMode::Read {
            // Defense-in-depth: also instruct MySQL/MariaDB to run transactions read-only.
            let _ = conn.query_drop("SET SESSION TRANSACTION READ ONLY").await;
        }

        Ok(Box::new(MysqlSession {
            kind: self.kind,
            default_db: config.database.clone(),
            opts,
            connection_id,
            conn: Arc::new(AsyncMutex::new(Some(conn))),
            tx_status: Arc::new(Mutex::new(TransactionStatus::inactive())),
            access_mode: Arc::new(Mutex::new(config.access_mode)),
            capabilities: self.capabilities(),
        }))
    }
}

struct MysqlSession {
    kind: EngineKind,
    default_db: Option<String>,
    opts: OptsBuilder,
    connection_id: u32,
    conn: Arc<AsyncMutex<Option<Conn>>>,
    tx_status: Arc<Mutex<TransactionStatus>>,
    access_mode: Arc<Mutex<AccessMode>>,
    capabilities: DriverCapabilities,
}

impl MysqlSession {
    fn bump_tx_statement_count(&self) {
        if let Ok(mut guard) = self.tx_status.lock() {
            if guard.active {
                guard.statement_count = guard.statement_count.saturating_add(1);
            }
        }
    }
}

#[async_trait]
impl DatabaseSession for MysqlSession {
    fn kind(&self) -> EngineKind {
        self.kind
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

        let sql = if mode == AccessMode::Read {
            "SET SESSION TRANSACTION READ ONLY"
        } else {
            "SET SESSION TRANSACTION READ WRITE"
        };
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;
        let _ = conn.query_drop(sql).await;

        if let Ok(mut m) = self.access_mode.lock() {
            *m = mode;
        }
        Ok(mode)
    }

    async fn ping(&self) -> DbResult<u64> {
        let start = Instant::now();
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;
        conn.ping()
            .await
            .map_err(|e| DbError::ConnectionFailed(e.to_string()))?;
        Ok(start.elapsed().as_millis() as u64)
    }

    async fn execute(&self, query: &str, max_rows: usize) -> DbResult<QueryExecutionResult> {
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Err(DbError::query("Query is empty"));
        }

        let current_mode = self.access_mode().await;
        dbdeck_sql::enforce_access_mode(trimmed, self.kind, current_mode)?;

        let start = Instant::now();
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;

        let mut result_set = conn
            .query_iter(trimmed)
            .await
            .map_err(|e| DbError::query(e.to_string()))?;

        let columns: Vec<ColumnMeta> = result_set
            .columns()
            .map(|cols| {
                cols.iter()
                    .map(|c| ColumnMeta {
                        name: c.name_str().into_owned(),
                        data_type: format!("{:?}", c.column_type()),
                        nullable: None,
                    })
                    .collect()
            })
            .unwrap_or_default();

        if columns.is_empty() {
            let affected = result_set.affected_rows();
            drop(result_set);
            self.bump_tx_statement_count();
            return Ok(QueryExecutionResult {
                payload: QueryPayload::CommandResult {
                    affected_rows: affected,
                    message: format!("{affected} row(s) affected"),
                },
                elapsed_ms: start.elapsed().as_millis() as u64,
                warnings: Vec::new(),
            });
        }

        let rows: Vec<Row> = result_set
            .collect()
            .await
            .map_err(|e| DbError::query(e.to_string()))?;

        let total = rows.len();
        let truncated = total > max_rows;
        let mut rows_out = Vec::with_capacity(total.min(max_rows));

        for row in rows.into_iter().take(max_rows) {
            let raw_values = row.unwrap();
            let cells = raw_values.into_iter().map(mysql_value_to_cell).collect();
            rows_out.push(cells);
        }

        self.bump_tx_statement_count();
        Ok(QueryExecutionResult {
            payload: QueryPayload::Tabular {
                columns,
                rows: rows_out,
                truncated,
                total_hint: Some(total as u64),
            },
            elapsed_ms: start.elapsed().as_millis() as u64,
            warnings: Vec::new(),
        })
    }

    async fn list_schema_tree(&self) -> DbResult<Vec<SchemaNode>> {
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;

        let rows: Vec<(String, String, String, Option<u64>)> = conn
            .query(
                "SELECT TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE, TABLE_ROWS
                 FROM information_schema.TABLES
                 WHERE TABLE_SCHEMA NOT IN ('information_schema', 'mysql', 'performance_schema', 'sys')
                 ORDER BY TABLE_SCHEMA, TABLE_TYPE, TABLE_NAME",
            )
            .await
            .map_err(|e| DbError::query(e.to_string()))?;

        let mut grouped: BTreeMap<String, Vec<SchemaNode>> = BTreeMap::new();
        if let Ok(db_rows) = conn
            .query::<String, _>(
                "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA
                 WHERE SCHEMA_NAME NOT IN ('information_schema', 'mysql', 'performance_schema', 'sys')
                 ORDER BY SCHEMA_NAME",
            )
            .await
        {
            for db_name in db_rows {
                grouped.entry(db_name).or_default();
            }
        }
        for (schema_name, table_name, table_type, row_est) in rows {
            let upper_type = table_type.to_uppercase();
            let kind = if upper_type.contains("SEQUENCE") {
                SchemaNodeKind::Sequence
            } else if upper_type.contains("VIEW") {
                SchemaNodeKind::View
            } else {
                SchemaNodeKind::Table
            };
            grouped
                .entry(schema_name.clone())
                .or_default()
                .push(SchemaNode {
                    id: format!("{schema_name}.{table_name}"),
                    name: table_name,
                    schema: Some(schema_name),
                    kind,
                    row_count_estimate: row_est,
                    children: Vec::new(),
                });
        }

        // Functions & Procedures
        if let Ok(routine_rows) = conn
            .query::<(String, String, String), _>(
                "SELECT ROUTINE_SCHEMA, ROUTINE_NAME, ROUTINE_TYPE
                 FROM information_schema.ROUTINES
                 WHERE ROUTINE_SCHEMA NOT IN ('information_schema', 'mysql', 'performance_schema', 'sys')
                 ORDER BY ROUTINE_SCHEMA, ROUTINE_TYPE, ROUTINE_NAME",
            )
            .await
        {
            for (schema_name, routine_name, routine_type) in routine_rows {
                let kind = if routine_type.eq_ignore_ascii_case("PROCEDURE") {
                    SchemaNodeKind::Procedure
                } else {
                    SchemaNodeKind::Function
                };
                grouped
                    .entry(schema_name.clone())
                    .or_default()
                    .push(SchemaNode {
                        id: format!("{schema_name}.{routine_type}.{routine_name}"),
                        name: routine_name,
                        schema: Some(schema_name),
                        kind,
                        row_count_estimate: None,
                        children: Vec::new(),
                    });
            }
        }

        // Triggers
        if let Ok(trig_rows) = conn
            .query::<(String, String, String), _>(
                "SELECT TRIGGER_SCHEMA, TRIGGER_NAME, EVENT_OBJECT_TABLE
                 FROM information_schema.TRIGGERS
                 WHERE TRIGGER_SCHEMA NOT IN ('information_schema', 'mysql', 'performance_schema', 'sys')
                 ORDER BY TRIGGER_SCHEMA, TRIGGER_NAME",
            )
            .await
        {
            for (schema_name, trig_name, table_name) in trig_rows {
                grouped
                    .entry(schema_name.clone())
                    .or_default()
                    .push(SchemaNode {
                        id: format!("{schema_name}.trigger.{trig_name}"),
                        name: format!("{trig_name} ({table_name})"),
                        schema: Some(schema_name),
                        kind: SchemaNodeKind::Trigger,
                        row_count_estimate: None,
                        children: Vec::new(),
                    });
            }
        }

        // Scheduled Events
        if let Ok(event_rows) = conn
            .query::<(String, String), _>(
                "SELECT EVENT_SCHEMA, EVENT_NAME
                 FROM information_schema.EVENTS
                 WHERE EVENT_SCHEMA NOT IN ('information_schema', 'mysql', 'performance_schema', 'sys')
                 ORDER BY EVENT_SCHEMA, EVENT_NAME",
            )
            .await
        {
            for (schema_name, event_name) in event_rows {
                grouped
                    .entry(schema_name.clone())
                    .or_default()
                    .push(SchemaNode {
                        id: format!("{schema_name}.event.{event_name}"),
                        name: event_name,
                        schema: Some(schema_name),
                        kind: SchemaNodeKind::Event,
                        row_count_estimate: None,
                        children: Vec::new(),
                    });
            }
        }

        Ok(grouped
            .into_iter()
            .map(|(schema_name, children)| SchemaNode {
                id: format!("db.{schema_name}"),
                name: schema_name.clone(),
                schema: Some(schema_name),
                kind: SchemaNodeKind::Database,
                row_count_estimate: None,
                children,
            })
            .collect())
    }

    async fn describe_table(&self, schema: Option<&str>, table: &str) -> DbResult<TableDetails> {
        let db = schema
            .or(self.default_db.as_deref())
            .ok_or_else(|| DbError::InvalidConfig("Database/schema name is required".to_string()))?
            .to_string();
        let table_name = table.to_string();

        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;

        let col_rows: Vec<(String, String, String, Option<String>, String, String, String)> = conn
            .exec(
                "SELECT COLUMN_NAME, COLUMN_TYPE, IS_NULLABLE, COLUMN_DEFAULT, COLUMN_KEY, EXTRA, COALESCE(COLUMN_COMMENT, '')
                 FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = ? AND TABLE_NAME = ?
                 ORDER BY ORDINAL_POSITION",
                (&db, &table_name),
            )
            .await
            .map_err(|e| DbError::query(e.to_string()))?;

        let columns = col_rows
            .into_iter()
            .map(
                |(name, data_type, is_null, default_value, key, extra, comment)| TableColumnInfo {
                    name,
                    data_type,
                    nullable: is_null.eq_ignore_ascii_case("YES"),
                    default_value,
                    is_primary_key: key.eq_ignore_ascii_case("PRI"),
                    extra: if extra.is_empty() { None } else { Some(extra) },
                    comment: if comment.trim().is_empty() {
                        None
                    } else {
                        Some(comment)
                    },
                },
            )
            .collect();

        let table_comment: Option<String> = conn
            .exec_first::<Option<String>, _, _>(
                "SELECT TABLE_COMMENT FROM information_schema.TABLES WHERE TABLE_SCHEMA = ? AND TABLE_NAME = ?",
                (&db, &table_name),
            )
            .await
            .ok()
            .flatten()
            .flatten()
            .filter(|s| !s.trim().is_empty());

        let idx_rows: Vec<(String, i64, String)> = conn
            .exec(
                "SELECT INDEX_NAME, NON_UNIQUE, COLUMN_NAME
                 FROM information_schema.STATISTICS
                 WHERE TABLE_SCHEMA = ? AND TABLE_NAME = ?
                 ORDER BY INDEX_NAME, SEQ_IN_INDEX",
                (&db, &table_name),
            )
            .await
            .map_err(|e| DbError::query(e.to_string()))?;

        let mut idx_map: BTreeMap<String, TableIndexInfo> = BTreeMap::new();
        for (idx_name, non_unique, col_name) in idx_rows {
            let entry = idx_map.entry(idx_name.clone()).or_insert_with(|| TableIndexInfo {
                is_primary: idx_name.eq_ignore_ascii_case("PRIMARY"),
                is_unique: non_unique == 0,
                name: idx_name,
                columns: Vec::new(),
            });
            entry.columns.push(col_name);
        }

        let show_create_sql = format!(
            "SHOW CREATE TABLE {}.{}",
            quote_identifier(&db, self.kind),
            quote_identifier(&table_name, self.kind)
        );
        let ddl: Option<String> = conn
            .query_first::<(String, String), _>(show_create_sql)
            .await
            .ok()
            .flatten()
            .map(|(_, ddl)| ddl);

        // Foreign keys
        let fk_rows: Vec<(String, String, String, String, String, String, String)> = conn
            .exec(
                "SELECT k.CONSTRAINT_NAME,
                        k.COLUMN_NAME,
                        k.REFERENCED_TABLE_SCHEMA,
                        k.REFERENCED_TABLE_NAME,
                        k.REFERENCED_COLUMN_NAME,
                        COALESCE(r.UPDATE_RULE, 'NO ACTION'),
                        COALESCE(r.DELETE_RULE, 'NO ACTION')
                 FROM information_schema.KEY_COLUMN_USAGE k
                 LEFT JOIN information_schema.REFERENTIAL_CONSTRAINTS r
                   ON r.CONSTRAINT_SCHEMA = k.TABLE_SCHEMA
                  AND r.CONSTRAINT_NAME = k.CONSTRAINT_NAME
                  AND r.TABLE_NAME = k.TABLE_NAME
                 WHERE k.TABLE_SCHEMA = ? AND k.TABLE_NAME = ?
                   AND k.REFERENCED_TABLE_NAME IS NOT NULL
                 ORDER BY k.CONSTRAINT_NAME, k.ORDINAL_POSITION",
                (&db, &table_name),
            )
            .await
            .unwrap_or_default();

        let mut fk_map: BTreeMap<String, TableForeignKeyInfo> = BTreeMap::new();
        for (name, col, ref_schema, ref_table, ref_col, on_upd, on_del) in fk_rows {
            let entry = fk_map.entry(name.clone()).or_insert_with(|| TableForeignKeyInfo {
                name,
                columns: Vec::new(),
                ref_schema: Some(ref_schema),
                ref_table,
                ref_columns: Vec::new(),
                on_update: on_upd,
                on_delete: on_del,
            });
            entry.columns.push(col);
            entry.ref_columns.push(ref_col);
        }
        let foreign_keys: Vec<TableForeignKeyInfo> = fk_map.into_values().collect();

        // Constraints
        let con_rows: Vec<(String, String)> = conn
            .exec(
                "SELECT CONSTRAINT_NAME, CONSTRAINT_TYPE
                 FROM information_schema.TABLE_CONSTRAINTS
                 WHERE TABLE_SCHEMA = ? AND TABLE_NAME = ?
                   AND CONSTRAINT_TYPE IN ('PRIMARY KEY', 'UNIQUE', 'CHECK')
                 ORDER BY CONSTRAINT_TYPE, CONSTRAINT_NAME",
                (&db, &table_name),
            )
            .await
            .unwrap_or_default();
        let constraints = con_rows
            .into_iter()
            .map(|(name, kind)| TableConstraintInfo {
                definition: format!("{kind} ({name})"),
                name,
                kind,
            })
            .collect();

        // Triggers
        let trig_rows: Vec<(String, String, String, String)> = conn
            .exec(
                "SELECT TRIGGER_NAME, ACTION_TIMING, EVENT_MANIPULATION, ACTION_STATEMENT
                 FROM information_schema.TRIGGERS
                 WHERE EVENT_OBJECT_SCHEMA = ? AND EVENT_OBJECT_TABLE = ?
                 ORDER BY TRIGGER_NAME",
                (&db, &table_name),
            )
            .await
            .unwrap_or_default();
        let triggers = trig_rows
            .into_iter()
            .map(|(name, timing, event, definition)| TableTriggerInfo {
                name,
                timing,
                event,
                definition,
            })
            .collect();

        // Partitions
        let part_rows: Vec<(String, String, String, String, Option<u64>)> = conn
            .exec(
                "SELECT PARTITION_NAME,
                        COALESCE(PARTITION_METHOD, ''),
                        COALESCE(PARTITION_EXPRESSION, ''),
                        COALESCE(PARTITION_DESCRIPTION, ''),
                        TABLE_ROWS
                 FROM information_schema.PARTITIONS
                 WHERE TABLE_SCHEMA = ? AND TABLE_NAME = ?
                   AND PARTITION_NAME IS NOT NULL
                 ORDER BY PARTITION_ORDINAL_POSITION",
                (&db, &table_name),
            )
            .await
            .unwrap_or_default();
        let partitions = part_rows
            .into_iter()
            .map(|(name, method, expression, bound, row_count_estimate)| TablePartitionInfo {
                name,
                method,
                expression,
                bound,
                row_count_estimate,
            })
            .collect();

        Ok(TableDetails {
            schema: Some(db),
            name: table_name,
            columns,
            indexes: idx_map.into_values().collect(),
            foreign_keys,
            constraints,
            triggers,
            partitions,
            ddl,
            table_comment,
        })
    }

    async fn preview_table(
        &self,
        schema: Option<&str>,
        table: &str,
        limit: usize,
        offset: usize,
    ) -> DbResult<QueryExecutionResult> {
        let target = quote_table_ref(schema.or(self.default_db.as_deref()), table, self.kind);
        let sql = format!("SELECT * FROM {target} LIMIT {} OFFSET {offset}", limit.max(1));
        self.execute(&sql, limit.max(1)).await
    }

    async fn begin_transaction(&self, isolation: IsolationLevel) -> DbResult<TransactionStatus> {
        if self.transaction_status().await.active {
            return Err(DbError::TransactionError(
                "A transaction is already active in this session".to_string(),
            ));
        }

        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;

        if let Some(clause) = isolation.sql_clause() {
            conn.query_drop(format!("SET TRANSACTION ISOLATION LEVEL {clause}"))
                .await
                .map_err(|e| DbError::TransactionError(e.to_string()))?;
        }
        conn.query_drop("START TRANSACTION")
            .await
            .map_err(|e| DbError::TransactionError(e.to_string()))?;

        let status = TransactionStatus::started(isolation);
        if let Ok(mut tx) = self.tx_status.lock() {
            *tx = status.clone();
        }
        Ok(status)
    }

    async fn commit_transaction(&self) -> DbResult<TransactionStatus> {
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;
        conn.query_drop("COMMIT")
            .await
            .map_err(|e| DbError::TransactionError(e.to_string()))?;

        let status = TransactionStatus::inactive();
        if let Ok(mut tx) = self.tx_status.lock() {
            *tx = status.clone();
        }
        Ok(status)
    }

    async fn rollback_transaction(&self) -> DbResult<TransactionStatus> {
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;
        conn.query_drop("ROLLBACK")
            .await
            .map_err(|e| DbError::TransactionError(e.to_string()))?;

        let status = TransactionStatus::inactive();
        if let Ok(mut tx) = self.tx_status.lock() {
            *tx = status.clone();
        }
        Ok(status)
    }

    async fn create_savepoint(&self, name: &str) -> DbResult<TransactionStatus> {
        validate_savepoint_name(name).map_err(DbError::TransactionError)?;
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;
        conn.query_drop(format!("SAVEPOINT {name}"))
            .await
            .map_err(|e| DbError::TransactionError(e.to_string()))?;

        let mut tx = self
            .tx_status
            .lock()
            .map_err(|_| DbError::Internal("Transaction mutex poisoned".to_string()))?;
        tx.savepoints.push(name.to_string());
        Ok(tx.clone())
    }

    async fn rollback_to_savepoint(&self, name: &str) -> DbResult<TransactionStatus> {
        validate_savepoint_name(name).map_err(DbError::TransactionError)?;
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;
        conn.query_drop(format!("ROLLBACK TO SAVEPOINT {name}"))
            .await
            .map_err(|e| DbError::TransactionError(e.to_string()))?;

        let mut tx = self
            .tx_status
            .lock()
            .map_err(|_| DbError::Internal("Transaction mutex poisoned".to_string()))?;
        if let Some(pos) = tx.savepoints.iter().rposition(|s| s == name) {
            tx.savepoints.truncate(pos + 1);
        }
        Ok(tx.clone())
    }

    async fn release_savepoint(&self, name: &str) -> DbResult<TransactionStatus> {
        validate_savepoint_name(name).map_err(DbError::TransactionError)?;
        let mut guard = self.conn.lock().await;
        let conn = guard
            .as_mut()
            .ok_or_else(|| DbError::ConnectionFailed("MySQL session is closed".to_string()))?;
        conn.query_drop(format!("RELEASE SAVEPOINT {name}"))
            .await
            .map_err(|e| DbError::TransactionError(e.to_string()))?;

        let mut tx = self
            .tx_status
            .lock()
            .map_err(|_| DbError::Internal("Transaction mutex poisoned".to_string()))?;
        if let Some(pos) = tx.savepoints.iter().rposition(|s| s == name) {
            tx.savepoints.truncate(pos);
        }
        Ok(tx.clone())
    }

    async fn transaction_status(&self) -> TransactionStatus {
        self.tx_status
            .lock()
            .map(|g| g.clone())
            .unwrap_or_else(|_| TransactionStatus::inactive())
    }

    async fn cancel_query(&self) -> DbResult<()> {
        let mut killer = Conn::new(self.opts.clone())
            .await
            .map_err(|e| DbError::ConnectionFailed(format!("Cancel helper connect failed: {e}")))?;
        let kill_res = killer
            .query_drop(format!("KILL QUERY {}", self.connection_id))
            .await;
        let _ = killer.disconnect().await;
        kill_res.map_err(|e| DbError::query(format!("Failed to cancel query: {e}")))?;
        Ok(())
    }

    async fn close(&self) -> DbResult<()> {
        let mut guard = self.conn.lock().await;
        if let Some(conn) = guard.take() {
            let _ = conn.disconnect().await;
        }
        Ok(())
    }
}

fn mysql_value_to_cell(val: Value) -> CellValue {
    match val {
        Value::NULL => CellValue::Null,
        Value::Int(v) => CellValue::Int(v),
        Value::UInt(v) => {
            if let Ok(signed) = i64::try_from(v) {
                CellValue::Int(signed)
            } else {
                CellValue::Text(v.to_string())
            }
        }
        Value::Float(v) => CellValue::Float(f64::from(v)),
        Value::Double(v) => CellValue::Float(v),
        Value::Bytes(b) => match String::from_utf8(b) {
            Ok(s) => {
                if (s.starts_with('{') && s.ends_with('}'))
                    || (s.starts_with('[') && s.ends_with(']'))
                {
                    CellValue::Json(s)
                } else {
                    CellValue::Text(s)
                }
            }
            Err(e) => CellValue::Bytes(e.into_bytes()),
        },
        Value::Date(y, m, d, h, min, s, us) => {
            if us > 0 {
                CellValue::Timestamp(format!("{y:04}-{m:02}-{d:02} {h:02}:{min:02}:{s:02}.{us:06}"))
            } else {
                CellValue::Timestamp(format!("{y:04}-{m:02}-{d:02} {h:02}:{min:02}:{s:02}"))
            }
        }
        Value::Time(neg, days, h, m, s, us) => {
            let sign = if neg { "-" } else { "" };
            let total_h = days * 24 + u32::from(h);
            if us > 0 {
                CellValue::Timestamp(format!("{sign}{total_h:02}:{m:02}:{s:02}.{us:06}"))
            } else {
                CellValue::Timestamp(format!("{sign}{total_h:02}:{m:02}:{s:02}"))
            }
        }
    }
}
