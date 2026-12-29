mod backup;
mod diagnostics;

use std::collections::HashMap;
use std::sync::Arc;
use std::time::Instant;

use dbdeck_core::{
    AccessMode, AddConstraintInput, AddForeignKeyInput, AlterColumnInput, CellValue,
    ColumnDefInput, ColumnValueInput, CommitChangesReport, ConnectionConfig, CreateIndexInput,
    DatabaseDriver, DatabaseObjectsInfo, DatabaseSession, DbError, DbResult, DriverCapabilities,
    DriverRegistry, DryRunReport, EngineKind, EnumTypeInfo, EnvironmentTag, ErDiagramData,
    ErRelationEdge, ErTableNode, IsolationLevel, MaintenanceReport, QueryExecutionResult,
    QueryPayload, SchemaNode, SchemaNodeKind, SequenceInfo, SqlScriptReport, StagedTableChanges,
    TableDetails, TablePageResult, TableQuerySpec, TransactionStatus, TunnelHandle,
    TunnelProvider,
};
use dbdeck_driver_duckdb::DuckDbDriver;
use dbdeck_driver_mongodb::MongoDbDriver;
use dbdeck_driver_mysql::MysqlDriver;
use dbdeck_driver_postgres::PostgresDriver;
use dbdeck_driver_redis::RedisDriver;
use dbdeck_driver_sqlite::SqliteDriver;
use dbdeck_sql::QuerySafetyReport;
use dbdeck_tunnel_ssh::SshTunnelProvider;
use serde::{Deserialize, Serialize};
use tokio::sync::RwLock;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SessionInfo {
    pub session_id: String,
    pub connection_id: String,
    pub connection_name: String,
    pub engine: EngineKind,
    pub environment: EnvironmentTag,
    pub access_mode: AccessMode,
    pub via_ssh_tunnel: bool,
    pub ssh_host_fingerprint: Option<String>,
    pub capabilities: DriverCapabilities,
    pub transaction: TransactionStatus,
}

struct ActiveSession {
    id: String,
    config: ConnectionConfig,
    session: Box<dyn DatabaseSession>,
    tunnel: Option<Box<dyn TunnelHandle>>,
}

/// High-level orchestrator composing modular drivers, SSH tunnels, pinned sessions,
/// and query safety analysis. Completely UI-agnostic.
pub struct DbDeckEngine {
    registry: RwLock<DriverRegistry>,
    tunnel_provider: Arc<dyn TunnelProvider>,
    sessions: RwLock<HashMap<String, Arc<ActiveSession>>>,
}

impl Default for DbDeckEngine {
    fn default() -> Self {
        Self::new()
    }
}

impl DbDeckEngine {
    pub fn new() -> Self {
        let mut registry = DriverRegistry::new();
        registry.register(SqliteDriver::new());
        registry.register(DuckDbDriver::new());
        registry.register(PostgresDriver::new());
        registry.register(MysqlDriver::mysql());
        registry.register(MysqlDriver::mariadb());
        registry.register(MongoDbDriver::new());
        registry.register(RedisDriver::new());

        Self {
            registry: RwLock::new(registry),
            tunnel_provider: Arc::new(SshTunnelProvider::new()),
            sessions: RwLock::new(HashMap::new()),
        }
    }

    /// Modular extension hook: register future drivers (MongoDB, Redis, etc.) at runtime.
    pub async fn register_driver<D: DatabaseDriver + 'static>(&self, driver: D) {
        self.registry.write().await.register(driver);
    }

    pub async fn supported_engines(&self) -> Vec<(EngineKind, DriverCapabilities)> {
        self.registry.read().await.supported_engines()
    }

    pub fn analyze_query(&self, sql: &str, engine: EngineKind) -> QuerySafetyReport {
        dbdeck_sql::analyze_sql(sql, engine)
    }

    /// Opens a session (automatically spinning up an SSH tunnel if configured).
    pub async fn connect(&self, config: ConnectionConfig) -> DbResult<SessionInfo> {
        let driver = self.registry.read().await.get(config.engine)?;
        let caps = driver.capabilities();

        let (tunnel, resolved_host, resolved_port) = if let Some(ssh_cfg) = &config.ssh_tunnel {
            if !caps.supports_ssh_tunnel {
                return Err(DbError::UnsupportedCapability(format!(
                    "{} does not use network SSH tunneling",
                    config.engine.display_name()
                )));
            }
            let target_host = config.effective_host();
            let target_port = config.effective_port();
            let handle = self
                .tunnel_provider
                .open(ssh_cfg, target_host, target_port)
                .await?;
            let lh = handle.local_host().to_string();
            let lp = handle.local_port();
            (Some(handle), Some(lh), Some(lp))
        } else {
            (None, None, None)
        };

        let db_session = match driver
            .connect(&config, resolved_host.as_deref(), resolved_port)
            .await
        {
            Ok(session) => session,
            Err(err) => {
                if let Some(t) = tunnel {
                    let _ = t.close().await;
                }
                return Err(err);
            }
        };

        let session_id = uuid::Uuid::new_v4().to_string();
        let tx = db_session.transaction_status().await;
        let info = SessionInfo {
            session_id: session_id.clone(),
            connection_id: config.id.clone(),
            connection_name: config.name.clone(),
            engine: config.engine,
            environment: config.environment,
            access_mode: config.access_mode,
            via_ssh_tunnel: tunnel.is_some(),
            ssh_host_fingerprint: tunnel
                .as_ref()
                .and_then(|t| t.host_fingerprint().map(ToOwned::to_owned)),
            capabilities: db_session.capabilities(),
            transaction: tx,
        };

        let entry = Arc::new(ActiveSession {
            id: session_id.clone(),
            config,
            session: db_session,
            tunnel,
        });
        self.sessions.write().await.insert(session_id, entry);

        Ok(info)
    }

    /// Convenience helper to launch a pre-populated in-memory SQLite workspace
    /// so tablet users can test schemas, grids, and transactions right away.
    pub async fn connect_demo_sqlite(&self) -> DbResult<SessionInfo> {
        let mut cfg = ConnectionConfig::sqlite_memory("DBDeck Demo Store (SQLite)");
        cfg.options
            .insert("seed_demo".to_string(), "true".to_string());
        self.connect(cfg).await
    }

    pub async fn test_connection(&self, config: ConnectionConfig) -> DbResult<u64> {
        // For file-based engines targeting a brand-new file that does not yet exist,
        // validate directory writability without creating an empty database file on disk
        // (so clicking Test Connection then Cancel never leaves junk files behind).
        if config.engine.is_file_based() {
            if let Some(raw_path) = config.file_path.as_deref().map(str::trim) {
                if !raw_path.is_empty() && raw_path != ":memory:" {
                    let fs_path = std::path::Path::new(raw_path);
                    if fs_path.is_dir() {
                        return Err(DbError::ConnectionFailed(format!(
                            "{} path points to a directory, not a database file: {raw_path}",
                            config.engine.display_name()
                        )));
                    }
                    if !fs_path.exists() {
                        if !config.should_create_if_missing() {
                            return Err(DbError::ConnectionFailed(format!(
                                "{} database file not found: {raw_path}. Choose an existing file or switch to 'Create New File'.",
                                config.engine.display_name()
                            )));
                        }
                        let start = Instant::now();
                        let mut probe_dir = fs_path.parent();
                        while let Some(dir) = probe_dir {
                            if dir.as_os_str().is_empty() {
                                probe_dir = None;
                                break;
                            }
                            if dir.exists() {
                                if !dir.is_dir() {
                                    return Err(DbError::ConnectionFailed(format!(
                                        "Parent path '{}' is not a directory",
                                        dir.display()
                                    )));
                                }
                                break;
                            }
                            probe_dir = dir.parent();
                        }
                        let target_dir = probe_dir
                            .map(std::path::Path::to_path_buf)
                            .unwrap_or_else(|| std::path::PathBuf::from("."));
                        let probe_file = target_dir.join(format!(
                            ".dbdeck_write_probe_{}",
                            uuid::Uuid::new_v4()
                        ));
                        std::fs::OpenOptions::new()
                            .write(true)
                            .create_new(true)
                            .open(&probe_file)
                            .map_err(|e| {
                                DbError::ConnectionFailed(format!(
                                    "Cannot create new {} file in '{}': {e}",
                                    config.engine.display_name(),
                                    target_dir.display()
                                ))
                            })?;
                        let _ = std::fs::remove_file(&probe_file);
                        return Ok(start.elapsed().as_millis() as u64);
                    }
                }
            }
        }

        let info = self.connect(config).await?;
        let latency = self.ping(&info.session_id).await;
        let _ = self.disconnect(&info.session_id).await;
        latency
    }

    pub async fn list_sessions(&self) -> Vec<SessionInfo> {
        let sessions: Vec<Arc<ActiveSession>> = {
            self.sessions.read().await.values().cloned().collect()
        };
        let mut out = Vec::with_capacity(sessions.len());
        for entry in sessions {
            let tx = entry.session.transaction_status().await;
            let live_mode = entry.session.access_mode().await;
            out.push(SessionInfo {
                session_id: entry.id.clone(),
                connection_id: entry.config.id.clone(),
                connection_name: entry.config.name.clone(),
                engine: entry.config.engine,
                environment: entry.config.environment,
                access_mode: live_mode,
                via_ssh_tunnel: entry.tunnel.is_some(),
                ssh_host_fingerprint: entry
                    .tunnel
                    .as_ref()
                    .and_then(|t| t.host_fingerprint().map(ToOwned::to_owned)),
                capabilities: entry.session.capabilities(),
                transaction: tx,
            });
        }
        out
    }

    pub async fn disconnect(&self, session_id: &str) -> DbResult<()> {
        let removed = self.sessions.write().await.remove(session_id);
        if let Some(entry) = removed {
            let _ = entry.session.close().await;
            if let Some(t) = &entry.tunnel {
                let _ = t.close().await;
            }
        }
        Ok(())
    }

    pub async fn ping(&self, session_id: &str) -> DbResult<u64> {
        let entry = self.get_session(session_id).await?;
        if let Some(tunnel) = &entry.tunnel {
            if !tunnel.is_alive().await {
                return Err(DbError::TunnelError(
                    "SSH tunnel is no longer alive (mobile background or network drop)".to_string(),
                ));
            }
        }
        entry.session.ping().await
    }

    pub async fn set_access_mode(
        &self,
        session_id: &str,
        mode: AccessMode,
    ) -> DbResult<AccessMode> {
        let entry = self.get_session(session_id).await?;
        entry.session.set_access_mode(mode).await
    }

    pub async fn execute(
        &self,
        session_id: &str,
        query: &str,
        max_rows: usize,
    ) -> DbResult<QueryExecutionResult> {
        let entry = self.get_session(session_id).await?;
        entry.session.execute(query, max_rows).await
    }

    pub async fn cancel_query(&self, session_id: &str) -> DbResult<()> {
        let entry = self.get_session(session_id).await?;
        entry.session.cancel_query().await
    }

    /// Executes a SQL statement inside a temporary transaction or savepoint and
    /// unconditionally rolls it back so the user can preview how many rows would be affected.
    pub async fn dry_run_query(
        &self,
        session_id: &str,
        query: &str,
    ) -> DbResult<DryRunReport> {
        let entry = self.get_session(session_id).await?;
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Err(DbError::query("Query is empty"));
        }
        let kind = entry.session.kind();
        let mode = entry.session.access_mode().await;
        dbdeck_sql::enforce_access_mode(trimmed, kind, mode)?;

        let start = Instant::now();
        let had_active_tx = entry.session.transaction_status().await.active;
        let savepoint_name = "__dbdeck_dry_run";

        if had_active_tx {
            entry.session.create_savepoint(savepoint_name).await?;
        } else {
            entry
                .session
                .begin_transaction(IsolationLevel::Default)
                .await?;
        }

        let exec_res = entry.session.execute(trimmed, 200).await;

        // Always rollback regardless of success or error.
        if had_active_tx {
            let _ = entry.session.rollback_to_savepoint(savepoint_name).await;
            let _ = entry.session.release_savepoint(savepoint_name).await;
        } else {
            let _ = entry.session.rollback_transaction().await;
        }

        let res = exec_res?;
        let elapsed_ms = start.elapsed().as_millis() as u64;
        let (affected_rows, returned_rows, detail) = match res.payload {
            QueryPayload::CommandResult {
                affected_rows,
                message,
            } => (
                affected_rows,
                0,
                if message.is_empty() {
                    format!("{affected_rows} row(s) would be affected")
                } else {
                    format!("{affected_rows} row(s) would be affected ({message})")
                },
            ),
            QueryPayload::Tabular { rows, .. } => {
                let count = rows.len() as u64;
                (
                    count,
                    count,
                    format!("{count} row(s) returned (rolled back cleanly)"),
                )
            }
            _ => (0, 0, "Dry-run completed (rolled back)".to_string()),
        };

        Ok(DryRunReport {
            affected_rows,
            returned_rows,
            elapsed_ms,
            message: format!("Dry-Run (Rolled Back): {detail} in {elapsed_ms}ms"),
            rolled_back: true,
        })
    }

    pub async fn list_schema_tree(&self, session_id: &str) -> DbResult<Vec<SchemaNode>> {
        let entry = self.get_session(session_id).await?;
        entry.session.list_schema_tree().await
    }

    pub async fn describe_table(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
    ) -> DbResult<TableDetails> {
        let entry = self.get_session(session_id).await?;
        entry.session.describe_table(schema, table).await
    }

    pub async fn preview_table(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        limit: usize,
        offset: usize,
    ) -> DbResult<QueryExecutionResult> {
        let entry = self.get_session(session_id).await?;
        entry
            .session
            .preview_table(schema, table, limit, offset)
            .await
    }

    pub async fn query_table_page(
        &self,
        session_id: &str,
        spec: TableQuerySpec,
    ) -> DbResult<TablePageResult> {
        let entry = self.get_session(session_id).await?;
        let engine_kind = entry.session.kind();

        // Non-SQL engines (MongoDB collections & Redis keyspaces) browse via native preview_table
        if !engine_kind.is_sql() {
            let result = entry
                .session
                .preview_table(
                    spec.schema.as_deref(),
                    &spec.table,
                    spec.limit.max(1),
                    spec.offset,
                )
                .await?;
            let executed_sql = match engine_kind {
                EngineKind::MongoDb => format!("db.{}.find({{}})", spec.table),
                EngineKind::Redis => format!("SCAN 0 MATCH {} COUNT {}", spec.table, spec.limit.max(1)),
                _ => String::new(),
            };
            let row_count = match &result.payload {
                QueryPayload::Tabular { rows, truncated, .. } if !truncated => {
                    Some((spec.offset + rows.len()) as u64)
                }
                _ => None,
            };
            return Ok(TablePageResult {
                result,
                total_rows: row_count,
                executed_sql,
            });
        }

        let (data_sql, count_sql) =
            dbdeck_sql::builders::build_table_page_queries(&spec, engine_kind);

        let total_rows = match entry.session.execute(&count_sql, 1).await {
            Ok(res) => match res.payload {
                QueryPayload::Tabular { rows, .. } => rows.first().and_then(|r| {
                    r.first().and_then(|cell| match cell {
                        CellValue::Int(v) => u64::try_from(*v).ok(),
                        CellValue::Text(s) => s.trim().parse::<u64>().ok(),
                        _ => None,
                    })
                }),
                _ => None,
            },
            Err(_) => None,
        };

        let result = entry.session.execute(&data_sql, spec.limit.max(1)).await?;
        Ok(TablePageResult {
            result,
            total_rows,
            executed_sql: data_sql,
        })
    }

    /// Applies staged inserts, updates, and deletes atomically inside a transaction.
    /// Allowed in `ReadWrite` and `Full` modes; blocked in `Read` mode.
    pub async fn apply_staged_changes(
        &self,
        session_id: &str,
        changes: StagedTableChanges,
    ) -> DbResult<CommitChangesReport> {
        let entry = self.get_session(session_id).await?;
        let mode = entry.session.access_mode().await;
        if mode == AccessMode::Read {
            return Err(DbError::AccessModeViolation {
                mode: mode.display_name().to_string(),
                reason: "Committing row edits, inserts, or deletes requires 'Read-Write' or 'Full' mode.".to_string(),
            });
        }

        let start = Instant::now();
        let engine_kind = entry.session.kind();
        let schema = changes.schema.as_deref();
        let table = changes.table.as_str();

        if engine_kind == EngineKind::Redis {
            return apply_redis_staged_changes(&entry, &changes, start).await;
        }
        if engine_kind == EngineKind::MongoDb {
            return apply_mongodb_staged_changes(&entry, table, &changes, start).await;
        }

        let mut statements = Vec::with_capacity(
            changes.inserts.len() + changes.updates.len() + changes.deletes.len(),
        );
        for row in &changes.inserts {
            statements.push(dbdeck_sql::builders::build_insert_sql(
                engine_kind,
                schema,
                table,
                row,
            )?);
        }
        for upd in &changes.updates {
            statements.push(dbdeck_sql::builders::build_update_sql(
                engine_kind,
                schema,
                table,
                upd,
            )?);
        }
        for del in &changes.deletes {
            statements.push(dbdeck_sql::builders::build_delete_sql(
                engine_kind,
                schema,
                table,
                del,
            )?);
        }

        if statements.is_empty() {
            return Ok(CommitChangesReport {
                inserted: 0,
                updated: 0,
                deleted: 0,
                elapsed_ms: 0,
            });
        }

        let had_active_tx = entry.session.transaction_status().await.active;
        if !had_active_tx {
            entry
                .session
                .begin_transaction(IsolationLevel::Default)
                .await?;
        }

        for sql in &statements {
            if let Err(err) = entry.session.execute(sql, 1).await {
                if !had_active_tx {
                    let _ = entry.session.rollback_transaction().await;
                }
                return Err(err);
            }
        }

        entry.session.commit_transaction().await?;

        Ok(CommitChangesReport {
            inserted: changes.inserts.len() as u64,
            updated: changes.updates.len() as u64,
            deleted: changes.deletes.len() as u64,
            elapsed_ms: start.elapsed().as_millis() as u64,
        })
    }

    pub async fn create_table(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        columns: Vec<ColumnDefInput>,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "create table").await?;
        let sql = dbdeck_sql::builders::build_create_table_sql(
            entry.session.kind(),
            schema,
            table,
            &columns,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn drop_table(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop table").await?;
        let sql = dbdeck_sql::builders::build_drop_table_sql(entry.session.kind(), schema, table);
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn truncate_table(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "truncate table").await?;
        let sql =
            dbdeck_sql::builders::build_truncate_table_sql(entry.session.kind(), schema, table);
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn add_column(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        column: ColumnDefInput,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "add column").await?;
        let kind = entry.session.kind();
        let sql = dbdeck_sql::builders::build_add_column_sql(kind, schema, table, &column)?;
        entry.session.execute(&sql, 1).await?;

        if let Some(comment) = column.comment.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
            if kind != EngineKind::Sqlite {
                if let Ok(details) = entry.session.describe_table(schema, table).await {
                    if let Some(col_info) =
                        details.columns.iter().find(|c| c.name == column.name.trim())
                    {
                        if let Ok(c_sql) = dbdeck_sql::builders::build_set_column_comment_sql(
                            kind,
                            schema,
                            table,
                            col_info,
                            Some(comment),
                        ) {
                            let _ = entry.session.execute(&c_sql, 1).await;
                            return Ok(format!("{sql};\n{c_sql}"));
                        }
                    }
                }
            }
        }
        Ok(sql)
    }

    pub async fn drop_column(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        column_name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop column").await?;
        let sql = dbdeck_sql::builders::build_drop_column_sql(
            entry.session.kind(),
            schema,
            table,
            column_name,
        );
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn create_index(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        input: CreateIndexInput,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "create index").await?;
        let sql = dbdeck_sql::builders::build_create_index_sql(
            entry.session.kind(),
            schema,
            table,
            &input,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn drop_index(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        index_name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop index").await?;
        let sql = dbdeck_sql::builders::build_drop_index_sql(
            entry.session.kind(),
            schema,
            table,
            index_name,
        );
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn add_foreign_key(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        input: AddForeignKeyInput,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "add foreign key").await?;
        let sql = dbdeck_sql::builders::build_add_foreign_key_sql(
            entry.session.kind(),
            schema,
            table,
            &input,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn drop_foreign_key(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        fk_name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop foreign key").await?;
        let sql = dbdeck_sql::builders::build_drop_foreign_key_sql(
            entry.session.kind(),
            schema,
            table,
            fk_name,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn add_constraint(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        input: AddConstraintInput,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "add constraint").await?;
        let sql = dbdeck_sql::builders::build_add_constraint_sql(
            entry.session.kind(),
            schema,
            table,
            &input,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn drop_constraint(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        constraint_name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop constraint").await?;
        let sql = dbdeck_sql::builders::build_drop_constraint_sql(
            entry.session.kind(),
            schema,
            table,
            constraint_name,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn create_trigger(&self, session_id: &str, ddl_sql: &str) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "create trigger").await?;
        let trimmed = ddl_sql.trim();
        if trimmed.is_empty() {
            return Err(DbError::InvalidConfig(
                "Trigger SQL definition is required".to_string(),
            ));
        }
        entry.session.execute(trimmed, 1).await?;
        Ok(trimmed.to_string())
    }

    pub async fn drop_trigger(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        trigger_name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop trigger").await?;
        let sql = dbdeck_sql::builders::build_drop_trigger_sql(
            entry.session.kind(),
            schema,
            table,
            trigger_name,
        );
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn alter_column(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        alter: AlterColumnInput,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "alter column").await?;
        let kind = entry.session.kind();

        if kind == EngineKind::Sqlite {
            return self.alter_sqlite_column(&entry, schema, table, alter).await;
        }

        let mut stmts =
            dbdeck_sql::builders::build_alter_column_statements(kind, schema, table, &alter)?;
        for sql in &stmts {
            entry.session.execute(sql, 1).await?;
        }
        if let Some(comment_opt) = alter.comment.as_deref() {
            if let Ok(details) = entry.session.describe_table(schema, table).await {
                if let Some(col_info) = details
                    .columns
                    .iter()
                    .find(|c| c.name == alter.new_name.trim())
                {
                    if let Ok(c_sql) = dbdeck_sql::builders::build_set_column_comment_sql(
                        kind,
                        schema,
                        table,
                        col_info,
                        Some(comment_opt),
                    ) {
                        let _ = entry.session.execute(&c_sql, 1).await;
                        stmts.push(c_sql);
                    }
                }
            }
        }
        Ok(stmts.join(";\n"))
    }

    async fn alter_sqlite_column(
        &self,
        entry: &ActiveSession,
        schema: Option<&str>,
        table: &str,
        alter: AlterColumnInput,
    ) -> DbResult<String> {
        let details = entry.session.describe_table(schema, table).await?;
        let mut found = false;
        let mut updated_cols = Vec::with_capacity(details.columns.len());
        let mut copy_select_exprs = Vec::with_capacity(details.columns.len());
        let mut copy_target_cols = Vec::with_capacity(details.columns.len());

        for col in &details.columns {
            if col.name == alter.old_name {
                found = true;
                updated_cols.push(ColumnDefInput {
                    name: alter.new_name.trim().to_string(),
                    data_type: alter.data_type.trim().to_string(),
                    nullable: alter.nullable,
                    default_value: alter.default_value.clone(),
                    is_primary_key: col.is_primary_key || alter.auto_increment,
                    auto_increment: alter.auto_increment,
                    auto_uuid: alter.auto_uuid,
                    comment: None,
                });
                copy_select_exprs.push(dbdeck_sql::quote_identifier(&col.name, EngineKind::Sqlite));
                copy_target_cols.push(dbdeck_sql::quote_identifier(
                    alter.new_name.trim(),
                    EngineKind::Sqlite,
                ));
            } else {
                let col_ai = col
                    .extra
                    .as_deref()
                    .is_some_and(|e| e.to_lowercase().contains("auto_increment"));
                updated_cols.push(ColumnDefInput {
                    name: col.name.clone(),
                    data_type: if col.data_type.trim().is_empty() {
                        "TEXT".to_string()
                    } else {
                        col.data_type.clone()
                    },
                    nullable: col.nullable,
                    default_value: col.default_value.clone(),
                    is_primary_key: col.is_primary_key,
                    auto_increment: col_ai,
                    auto_uuid: false,
                    comment: None,
                });
                let q = dbdeck_sql::quote_identifier(&col.name, EngineKind::Sqlite);
                copy_select_exprs.push(q.clone());
                copy_target_cols.push(q);
            }
        }

        if !found {
            return Err(DbError::InvalidConfig(format!(
                "Column '{}' not found on table '{}'",
                alter.old_name, table
            )));
        }

        // Rebuild table inside a transaction so SQLite cleanly updates type, nullability, default, and name.
        let temp_name = format!(
            "__dbdeck_rebuild_{}_{}",
            table,
            chrono::Utc::now().timestamp_millis() % 100000
        );
        let create_temp = dbdeck_sql::builders::build_create_table_sql(
            EngineKind::Sqlite,
            None,
            &temp_name,
            &updated_cols,
        )?;
        let q_orig = dbdeck_sql::quote_identifier(table, EngineKind::Sqlite);
        let q_temp = dbdeck_sql::quote_identifier(&temp_name, EngineKind::Sqlite);
        let copy_sql = format!(
            "INSERT INTO {q_temp} ({}) SELECT {} FROM {q_orig}",
            copy_target_cols.join(", "),
            copy_select_exprs.join(", ")
        );
        let drop_orig = format!("DROP TABLE {q_orig}");
        let rename_temp = format!("ALTER TABLE {q_temp} RENAME TO {q_orig}");

        let had_tx = entry.session.transaction_status().await.active;
        if !had_tx {
            entry
                .session
                .begin_transaction(IsolationLevel::Default)
                .await?;
        }

        for sql in [&create_temp, &copy_sql, &drop_orig, &rename_temp] {
            if let Err(err) = entry.session.execute(sql, 1).await {
                if !had_tx {
                    let _ = entry.session.rollback_transaction().await;
                }
                return Err(err);
            }
        }

        if !had_tx {
            entry.session.commit_transaction().await?;
        }

        Ok(format!(
            "{create_temp};\n{copy_sql};\n{drop_orig};\n{rename_temp};"
        ))
    }

    pub async fn rename_table(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        new_name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "rename table").await?;
        let sql = dbdeck_sql::builders::build_rename_table_sql(
            entry.session.kind(),
            schema,
            table,
            new_name,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn duplicate_table(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        new_name: &str,
        copy_data: bool,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "duplicate table").await?;
        let stmts = dbdeck_sql::builders::build_duplicate_table_sql(
            entry.session.kind(),
            schema,
            table,
            new_name,
            copy_data,
        )?;
        for sql in &stmts {
            entry.session.execute(sql, 1).await?;
        }
        Ok(stmts.join(";\n"))
    }

    pub async fn set_primary_key(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        columns: Vec<String>,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "edit primary key").await?;
        let details = entry.session.describe_table(schema, table).await?;
        let existing_pk = details
            .constraints
            .iter()
            .find(|c| c.kind.eq_ignore_ascii_case("PRIMARY KEY"))
            .map(|c| c.name.as_str());
        let stmts = dbdeck_sql::builders::build_set_primary_key_sql(
            entry.session.kind(),
            schema,
            table,
            existing_pk,
            &columns,
        )?;
        for sql in &stmts {
            entry.session.execute(sql, 1).await?;
        }
        Ok(stmts.join(";\n"))
    }

    pub async fn set_table_comment(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        comment: Option<&str>,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "set table comment").await?;
        let sql = dbdeck_sql::builders::build_set_table_comment_sql(
            entry.session.kind(),
            schema,
            table,
            comment,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn export_table_data(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        format: &str,
        limit: usize,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        let kind = entry.session.kind();
        let fmt = format.trim().to_lowercase();
        if fmt == "schema_ddl" {
            let details = entry.session.describe_table(schema, table).await?;
            if let Some(ddl) = details.ddl.filter(|s| !s.trim().is_empty()) {
                return Ok(format!("{};\n", ddl.trim_end_matches(';')));
            }
            // Synthesize CREATE TABLE DDL from metadata (e.g. Postgres)
            let col_defs: Vec<ColumnDefInput> = details
                .columns
                .iter()
                .map(|c| ColumnDefInput {
                    name: c.name.clone(),
                    data_type: c.data_type.clone(),
                    nullable: c.nullable,
                    default_value: c.default_value.clone(),
                    is_primary_key: c.is_primary_key,
                    auto_increment: c
                        .extra
                        .as_deref()
                        .is_some_and(|e| e.to_lowercase().contains("auto_increment")),
                    auto_uuid: false,
                    comment: c.comment.clone(),
                })
                .collect();
            let create_sql =
                dbdeck_sql::builders::build_create_table_sql(kind, schema, table, &col_defs)?;
            return Ok(format!("{create_sql};\n"));
        }

        let target = dbdeck_sql::quote_table_ref(schema, table, kind);
        let safe_limit = limit.clamp(1, 50_000);
        let sql = format!("SELECT * FROM {target} LIMIT {safe_limit}");
        let res = entry.session.execute(&sql, safe_limit).await?;
        match res.payload {
            QueryPayload::Tabular { columns, rows, .. } => match fmt.as_str() {
                "csv" => Ok(dbdeck_sql::builders::format_export_csv(&columns, &rows)),
                "json" => Ok(dbdeck_sql::builders::format_export_json(&columns, &rows)),
                "sql_insert" => Ok(dbdeck_sql::builders::format_export_sql_inserts(
                    kind, schema, table, &columns, &rows,
                )),
                other => Err(DbError::InvalidConfig(format!(
                    "Unsupported export format: {other}"
                ))),
            },
            _ => Err(DbError::query("Table export did not return tabular rows")),
        }
    }

    pub async fn import_rows(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        rows: Vec<Vec<ColumnValueInput>>,
    ) -> DbResult<CommitChangesReport> {
        self.apply_staged_changes(
            session_id,
            StagedTableChanges {
                schema: schema.map(ToOwned::to_owned),
                table: table.to_string(),
                inserts: rows,
                updates: Vec::new(),
                deletes: Vec::new(),
            },
        )
        .await
    }

    pub async fn execute_sql_script(
        &self,
        session_id: &str,
        script: &str,
    ) -> DbResult<SqlScriptReport> {
        let entry = self.get_session(session_id).await?;
        let kind = entry.session.kind();
        let mode = entry.session.access_mode().await;
        let statements = dbdeck_sql::builders::split_sql_statements(script);
        if statements.is_empty() {
            return Err(DbError::InvalidConfig(
                "SQL script contains no executable statements".to_string(),
            ));
        }

        // Validate every statement against the active AccessMode before running anything.
        for stmt in &statements {
            dbdeck_sql::enforce_access_mode(stmt, kind, mode)?;
        }

        let start = Instant::now();
        let mut executed = 0u64;
        let mut total_affected = 0u64;
        for (idx, stmt) in statements.iter().enumerate() {
            match entry.session.execute(stmt, 100).await {
                Ok(res) => {
                    executed += 1;
                    if let QueryPayload::CommandResult { affected_rows, .. } = res.payload {
                        total_affected = total_affected.saturating_add(affected_rows);
                    }
                }
                Err(err) => {
                    return Err(DbError::query(format!(
                        "Script failed at statement #{}: {err}",
                        idx + 1
                    )));
                }
            }
        }
        let elapsed_ms = start.elapsed().as_millis() as u64;
        Ok(SqlScriptReport {
            executed_statements: executed,
            total_affected_rows: total_affected,
            elapsed_ms,
            summary: format!(
                "Executed {executed} statement(s) ({total_affected} affected rows) in {elapsed_ms}ms"
            ),
        })
    }

    pub async fn get_view_definition(
        &self,
        session_id: &str,
        schema: Option<&str>,
        name: &str,
        is_materialized: bool,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        let kind = entry.session.kind();
        let sql = match kind {
            EngineKind::Postgres => {
                let sch = schema.unwrap_or("public");
                if is_materialized {
                    format!(
                        "SELECT definition FROM pg_matviews WHERE schemaname = {} AND matviewname = {}",
                        dbdeck_sql::builders::quote_string_literal(sch),
                        dbdeck_sql::builders::quote_string_literal(name),
                    )
                } else {
                    format!(
                        "SELECT definition FROM pg_views WHERE schemaname = {} AND viewname = {}",
                        dbdeck_sql::builders::quote_string_literal(sch),
                        dbdeck_sql::builders::quote_string_literal(name),
                    )
                }
            }
            EngineKind::Mysql | EngineKind::MariaDb => {
                let sch = schema.unwrap_or("");
                format!(
                    "SELECT VIEW_DEFINITION FROM information_schema.VIEWS WHERE TABLE_SCHEMA = {} AND TABLE_NAME = {}",
                    dbdeck_sql::builders::quote_string_literal(sch),
                    dbdeck_sql::builders::quote_string_literal(name),
                )
            }
            EngineKind::Sqlite => format!(
                "SELECT sql FROM sqlite_master WHERE type = 'view' AND name = {}",
                dbdeck_sql::builders::quote_string_literal(name),
            ),
            EngineKind::DuckDb => format!(
                "SELECT sql FROM duckdb_views() WHERE view_name = {}",
                dbdeck_sql::builders::quote_string_literal(name),
            ),
            EngineKind::MongoDb | EngineKind::Redis => {
                return Err(DbError::UnsupportedCapability(format!(
                    "{} does not support SQL view definitions.",
                    kind.display_name()
                )));
            }
        };
        let res = entry.session.execute(&sql, 1).await?;
        if let QueryPayload::Tabular { rows, .. } = res.payload {
            if let Some(first_row) = rows.first() {
                if let Some(cell) = first_row.first() {
                    let raw = cell.to_display_string();
                    // Strip `CREATE VIEW ... AS` prefix for SQLite (handling newlines/tabs after AS).
                    if kind == EngineKind::Sqlite {
                        let bytes = raw.as_bytes();
                        for idx in 1..bytes.len().saturating_sub(2) {
                            let prev_ws = bytes[idx - 1].is_ascii_whitespace();
                            let is_as = (bytes[idx] == b'A' || bytes[idx] == b'a')
                                && (bytes[idx + 1] == b'S' || bytes[idx + 1] == b's');
                            let next_ws = bytes[idx + 2].is_ascii_whitespace();
                            if prev_ws && is_as && next_ws {
                                return Ok(raw[idx + 2..].trim().to_string());
                            }
                        }
                    }
                    return Ok(raw.trim().to_string());
                }
            }
        }
        Ok(String::new())
    }

    pub async fn create_or_replace_view(
        &self,
        session_id: &str,
        schema: Option<&str>,
        name: &str,
        query_sql: &str,
        is_materialized: bool,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "create or replace view")
            .await?;
        let stmts = dbdeck_sql::builders::build_create_view_sql(
            entry.session.kind(),
            schema,
            name,
            query_sql,
            is_materialized,
        )?;
        for sql in &stmts {
            entry.session.execute(sql, 1).await?;
        }
        Ok(stmts.join(";\n"))
    }

    pub async fn drop_view(
        &self,
        session_id: &str,
        schema: Option<&str>,
        name: &str,
        is_materialized: bool,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop view").await?;
        let sql = dbdeck_sql::builders::build_drop_view_sql(
            entry.session.kind(),
            schema,
            name,
            is_materialized,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn refresh_materialized_view(
        &self,
        session_id: &str,
        schema: Option<&str>,
        name: &str,
        concurrently: bool,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "refresh materialized view")
            .await?;
        let sql = dbdeck_sql::builders::build_refresh_materialized_view_sql(
            entry.session.kind(),
            schema,
            name,
            concurrently,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn list_database_objects(
        &self,
        session_id: &str,
    ) -> DbResult<DatabaseObjectsInfo> {
        let entry = self.get_session(session_id).await?;
        if entry.session.kind() != EngineKind::Postgres {
            return Ok(DatabaseObjectsInfo::default());
        }

        let mut enums: Vec<EnumTypeInfo> = Vec::new();
        if let Ok(res) = entry
            .session
            .execute(
                "SELECT n.nspname::text, t.typname::text, e.enumlabel::text
                 FROM pg_type t
                 JOIN pg_enum e ON t.oid = e.enumtypid
                 JOIN pg_namespace n ON n.oid = t.typnamespace
                 WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
                 ORDER BY n.nspname, t.typname, e.enumsortorder",
                2000,
            )
            .await
        {
            if let QueryPayload::Tabular { rows, .. } = res.payload {
                let mut grouped: std::collections::BTreeMap<(String, String), Vec<String>> =
                    std::collections::BTreeMap::new();
                for row in rows {
                    if row.len() >= 3 {
                        let sch = row[0].to_display_string();
                        let name = row[1].to_display_string();
                        let label = row[2].to_display_string();
                        grouped.entry((sch, name)).or_default().push(label);
                    }
                }
                for ((sch, name), values) in grouped {
                    enums.push(EnumTypeInfo {
                        schema: Some(sch),
                        name,
                        values,
                    });
                }
            }
        }

        let mut sequences: Vec<SequenceInfo> = Vec::new();
        if let Ok(res) = entry
            .session
            .execute(
                "SELECT schemaname::text, sequencename::text, last_value, increment_by
                 FROM pg_sequences
                 WHERE schemaname NOT IN ('pg_catalog', 'information_schema')
                 ORDER BY schemaname, sequencename",
                500,
            )
            .await
        {
            if let QueryPayload::Tabular { rows, .. } = res.payload {
                for row in rows {
                    if row.len() >= 4 {
                        let sch = row[0].to_display_string();
                        let name = row[1].to_display_string();
                        let last_value = match &row[2] {
                            CellValue::Null => None,
                            CellValue::Int(v) => Some(*v),
                            other => other.to_display_string().parse::<i64>().ok(),
                        };
                        let increment_by = match &row[3] {
                            CellValue::Int(v) => *v,
                            other => other.to_display_string().parse::<i64>().unwrap_or(1),
                        };
                        sequences.push(SequenceInfo {
                            schema: Some(sch),
                            name,
                            last_value,
                            increment_by,
                        });
                    }
                }
            }
        }

        Ok(DatabaseObjectsInfo { enums, sequences })
    }

    pub async fn create_enum_type(
        &self,
        session_id: &str,
        schema: Option<&str>,
        name: &str,
        values: Vec<String>,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "create enum type").await?;
        let sql = dbdeck_sql::builders::build_create_enum_sql(
            entry.session.kind(),
            schema,
            name,
            &values,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn add_enum_value(
        &self,
        session_id: &str,
        schema: Option<&str>,
        name: &str,
        value: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "add enum value").await?;
        let sql = dbdeck_sql::builders::build_add_enum_value_sql(
            entry.session.kind(),
            schema,
            name,
            value,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn drop_enum_type(
        &self,
        session_id: &str,
        schema: Option<&str>,
        name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop enum type").await?;
        let sql =
            dbdeck_sql::builders::build_drop_enum_sql(entry.session.kind(), schema, name)?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn set_sequence_value(
        &self,
        session_id: &str,
        schema: Option<&str>,
        name: &str,
        value: i64,
        is_called: bool,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "set sequence value").await?;
        let sql = dbdeck_sql::builders::build_set_sequence_value_sql(
            entry.session.kind(),
            schema,
            name,
            value,
            is_called,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn create_namespace(&self, session_id: &str, name: &str) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "create schema/database")
            .await?;
        let sql = dbdeck_sql::builders::build_create_namespace_sql(entry.session.kind(), name)?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn drop_namespace(
        &self,
        session_id: &str,
        name: &str,
        cascade: bool,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop schema/database")
            .await?;
        let sql =
            dbdeck_sql::builders::build_drop_namespace_sql(entry.session.kind(), name, cascade)?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn create_partition(
        &self,
        session_id: &str,
        schema: Option<&str>,
        parent_table: &str,
        partition_name: &str,
        bound_clause: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "create partition").await?;
        let sql = dbdeck_sql::builders::build_create_partition_sql(
            entry.session.kind(),
            schema,
            parent_table,
            partition_name,
            bound_clause,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn detach_partition(
        &self,
        session_id: &str,
        schema: Option<&str>,
        parent_table: &str,
        partition_name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "detach partition").await?;
        let sql = dbdeck_sql::builders::build_detach_partition_sql(
            entry.session.kind(),
            schema,
            parent_table,
            partition_name,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn drop_partition(
        &self,
        session_id: &str,
        schema: Option<&str>,
        parent_table: &str,
        partition_name: &str,
    ) -> DbResult<String> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "drop partition").await?;
        let sql = dbdeck_sql::builders::build_drop_partition_sql(
            entry.session.kind(),
            schema,
            parent_table,
            partition_name,
        )?;
        entry.session.execute(&sql, 1).await?;
        Ok(sql)
    }

    pub async fn get_schema_er_diagram(
        &self,
        session_id: &str,
        schema_filter: Option<&str>,
    ) -> DbResult<ErDiagramData> {
        let entry = self.get_session(session_id).await?;
        let tree = entry.session.list_schema_tree().await?;
        let mut target_tables: Vec<(Option<String>, String)> = Vec::new();
        fn collect_tables(
            nodes: &[SchemaNode],
            schema_filter: Option<&str>,
            out: &mut Vec<(Option<String>, String)>,
        ) {
            for node in nodes {
                if node.kind == SchemaNodeKind::Table {
                    let matches_schema = match schema_filter.filter(|s| !s.trim().is_empty()) {
                        Some(f) => node.schema.as_deref() == Some(f),
                        None => true,
                    };
                    if matches_schema {
                        out.push((node.schema.clone(), node.name.clone()));
                    }
                }
                if !node.children.is_empty() {
                    collect_tables(&node.children, schema_filter, out);
                }
            }
        }
        collect_tables(&tree, schema_filter, &mut target_tables);
        target_tables.truncate(60);

        let mut tables = Vec::with_capacity(target_tables.len());
        let mut relations = Vec::new();
        for (sch, tbl) in target_tables {
            if let Ok(details) = entry.session.describe_table(sch.as_deref(), &tbl).await {
                for fk in details.foreign_keys {
                    relations.push(ErRelationEdge {
                        name: fk.name,
                        from_schema: details.schema.clone(),
                        from_table: details.name.clone(),
                        from_columns: fk.columns,
                        to_schema: fk.ref_schema,
                        to_table: fk.ref_table,
                        to_columns: fk.ref_columns,
                        on_delete: fk.on_delete,
                        on_update: fk.on_update,
                    });
                }
                tables.push(ErTableNode {
                    schema: details.schema,
                    name: details.name,
                    columns: details.columns,
                });
            }
        }

        Ok(ErDiagramData { tables, relations })
    }

    pub async fn run_maintenance(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: Option<&str>,
        operation: &str,
    ) -> DbResult<MaintenanceReport> {
        let entry = self.get_session(session_id).await?;
        self.require_full_mode(&entry, "run maintenance").await?;
        let sql = dbdeck_sql::builders::build_maintenance_sql(
            entry.session.kind(),
            schema,
            table,
            operation,
        )?;
        let start = Instant::now();
        let res = entry.session.execute(&sql, 50).await?;
        let output = match res.payload {
            QueryPayload::Tabular { rows, .. } => {
                if rows.is_empty() {
                    "OK".to_string()
                } else {
                    rows.iter()
                        .map(|r| {
                            r.iter()
                                .map(|c| c.to_display_string())
                                .collect::<Vec<_>>()
                                .join(" · ")
                        })
                        .collect::<Vec<_>>()
                        .join("\n")
                }
            }
            QueryPayload::CommandResult { message, .. } => {
                if message.trim().is_empty() {
                    "Completed successfully".to_string()
                } else {
                    message
                }
            }
            _ => "Completed".to_string(),
        };
        Ok(MaintenanceReport {
            operation: operation.to_string(),
            executed_sql: sql,
            output,
            elapsed_ms: start.elapsed().as_millis() as u64,
        })
    }

    async fn require_full_mode(&self, entry: &ActiveSession, action: &str) -> DbResult<()> {
        let mode = entry.session.access_mode().await;
        if mode != AccessMode::Full {
            return Err(DbError::AccessModeViolation {
                mode: mode.display_name().to_string(),
                reason: format!(
                    "Cannot {action} in '{}' mode. Switch session access mode to 'Full'.",
                    mode.display_name()
                ),
            });
        }
        Ok(())
    }

    pub async fn begin_transaction(
        &self,
        session_id: &str,
        isolation: IsolationLevel,
    ) -> DbResult<TransactionStatus> {
        let entry = self.get_session(session_id).await?;
        entry.session.begin_transaction(isolation).await
    }

    pub async fn commit_transaction(&self, session_id: &str) -> DbResult<TransactionStatus> {
        let entry = self.get_session(session_id).await?;
        entry.session.commit_transaction().await
    }

    pub async fn rollback_transaction(&self, session_id: &str) -> DbResult<TransactionStatus> {
        let entry = self.get_session(session_id).await?;
        entry.session.rollback_transaction().await
    }

    pub async fn create_savepoint(
        &self,
        session_id: &str,
        name: &str,
    ) -> DbResult<TransactionStatus> {
        let entry = self.get_session(session_id).await?;
        entry.session.create_savepoint(name).await
    }

    pub async fn rollback_to_savepoint(
        &self,
        session_id: &str,
        name: &str,
    ) -> DbResult<TransactionStatus> {
        let entry = self.get_session(session_id).await?;
        entry.session.rollback_to_savepoint(name).await
    }

    pub async fn release_savepoint(
        &self,
        session_id: &str,
        name: &str,
    ) -> DbResult<TransactionStatus> {
        let entry = self.get_session(session_id).await?;
        entry.session.release_savepoint(name).await
    }

    pub async fn transaction_status(&self, session_id: &str) -> DbResult<TransactionStatus> {
        let entry = self.get_session(session_id).await?;
        Ok(entry.session.transaction_status().await)
    }

    async fn get_session(&self, session_id: &str) -> DbResult<Arc<ActiveSession>> {
        self.sessions
            .read()
            .await
            .get(session_id)
            .cloned()
            .ok_or_else(|| DbError::SessionNotFound(session_id.to_string()))
    }
}

fn quote_redis_arg(s: &str) -> String {
    let escaped = s.replace('\\', "\\\\").replace('"', "\\\"");
    format!("\"{escaped}\"")
}

async fn apply_redis_staged_changes(
    entry: &ActiveSession,
    changes: &StagedTableChanges,
    start: Instant,
) -> DbResult<CommitChangesReport> {
    let mut inserted = 0u64;
    let mut updated = 0u64;
    let mut deleted = 0u64;

    for row in &changes.inserts {
        let key = row
            .iter()
            .find(|c| c.column.eq_ignore_ascii_case("key"))
            .and_then(|c| c.value.as_deref())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| DbError::InvalidConfig("Redis key name is required".to_string()))?;
        let val = row
            .iter()
            .find(|c| c.column.eq_ignore_ascii_case("value"))
            .and_then(|c| c.value.as_deref())
            .unwrap_or("");
        let ttl = row
            .iter()
            .find(|c| c.column.eq_ignore_ascii_case("ttl"))
            .and_then(|c| c.value.as_deref())
            .and_then(|s| s.trim().parse::<i64>().ok());

        let cmd = match ttl {
            Some(secs) if secs > 0 => format!(
                "SET {} {} EX {secs}",
                quote_redis_arg(key),
                quote_redis_arg(val)
            ),
            _ => format!("SET {} {}", quote_redis_arg(key), quote_redis_arg(val)),
        };
        entry.session.execute(&cmd, 1).await?;
        inserted += 1;
    }

    for upd in &changes.updates {
        let key = upd
            .match_columns
            .iter()
            .find(|c| c.column.eq_ignore_ascii_case("key"))
            .and_then(|c| c.value.as_deref())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| DbError::InvalidConfig("Missing Redis key to update".to_string()))?;

        if let Some(val_col) = upd
            .set_columns
            .iter()
            .find(|c| c.column.eq_ignore_ascii_case("value"))
        {
            let val = val_col.value.as_deref().unwrap_or("");
            let cmd = format!("SET {} {}", quote_redis_arg(key), quote_redis_arg(val));
            entry.session.execute(&cmd, 1).await?;
        }
        if let Some(ttl_col) = upd
            .set_columns
            .iter()
            .find(|c| c.column.eq_ignore_ascii_case("ttl"))
        {
            let ttl = ttl_col
                .value
                .as_deref()
                .and_then(|s| s.trim().parse::<i64>().ok())
                .unwrap_or(-1);
            let cmd = if ttl > 0 {
                format!("EXPIRE {} {ttl}", quote_redis_arg(key))
            } else {
                format!("PERSIST {}", quote_redis_arg(key))
            };
            entry.session.execute(&cmd, 1).await?;
        }
        updated += 1;
    }

    for del in &changes.deletes {
        let key = del
            .match_columns
            .iter()
            .find(|c| c.column.eq_ignore_ascii_case("key"))
            .and_then(|c| c.value.as_deref())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| DbError::InvalidConfig("Missing Redis key to delete".to_string()))?;
        let cmd = format!("DEL {}", quote_redis_arg(key));
        entry.session.execute(&cmd, 1).await?;
        deleted += 1;
    }

    Ok(CommitChangesReport {
        inserted,
        updated,
        deleted,
        elapsed_ms: start.elapsed().as_millis() as u64,
    })
}

fn parse_json_field_value(raw: Option<&str>) -> serde_json::Value {
    let Some(s) = raw else {
        return serde_json::Value::Null;
    };
    let trimmed = s.trim();
    if (trimmed.starts_with('{') && trimmed.ends_with('}'))
        || (trimmed.starts_with('[') && trimmed.ends_with(']'))
    {
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(trimmed) {
            return v;
        }
    }
    serde_json::Value::String(s.to_string())
}

async fn apply_mongodb_staged_changes(
    entry: &ActiveSession,
    collection: &str,
    changes: &StagedTableChanges,
    start: Instant,
) -> DbResult<CommitChangesReport> {
    let mut inserted = 0u64;
    let mut updated = 0u64;
    let mut deleted = 0u64;

    for row in &changes.inserts {
        let mut map = serde_json::Map::new();
        for c in row {
            if c.column == "_id" && c.value.as_deref().map(str::trim).unwrap_or("").is_empty() {
                continue;
            }
            map.insert(c.column.clone(), parse_json_field_value(c.value.as_deref()));
        }
        let json = serde_json::to_string(&serde_json::Value::Object(map))
            .map_err(|e| DbError::Internal(e.to_string()))?;
        entry
            .session
            .execute(&format!("db.{collection}.insertOne({json})"), 1)
            .await?;
        inserted += 1;
    }

    for upd in &changes.updates {
        let mut filter = serde_json::Map::new();
        for m in &upd.match_columns {
            filter.insert(m.column.clone(), parse_json_field_value(m.value.as_deref()));
        }
        let mut set_map = serde_json::Map::new();
        for s in &upd.set_columns {
            set_map.insert(s.column.clone(), parse_json_field_value(s.value.as_deref()));
        }
        let mut update_doc = serde_json::Map::new();
        update_doc.insert("$set".to_string(), serde_json::Value::Object(set_map));

        let f_json = serde_json::to_string(&serde_json::Value::Object(filter))
            .map_err(|e| DbError::Internal(e.to_string()))?;
        let u_json = serde_json::to_string(&serde_json::Value::Object(update_doc))
            .map_err(|e| DbError::Internal(e.to_string()))?;
        entry
            .session
            .execute(&format!("db.{collection}.updateOne({f_json}, {u_json})"), 1)
            .await?;
        updated += 1;
    }

    for del in &changes.deletes {
        let mut filter = serde_json::Map::new();
        for m in &del.match_columns {
            filter.insert(m.column.clone(), parse_json_field_value(m.value.as_deref()));
        }
        let f_json = serde_json::to_string(&serde_json::Value::Object(filter))
            .map_err(|e| DbError::Internal(e.to_string()))?;
        entry
            .session
            .execute(&format!("db.{collection}.deleteOne({f_json})"), 1)
            .await?;
        deleted += 1;
    }

    Ok(CommitChangesReport {
        inserted,
        updated,
        deleted,
        elapsed_ms: start.elapsed().as_millis() as u64,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use dbdeck_core::{CellValue, QueryPayload};

    #[tokio::test]
    async fn sqlite_demo_schema_query_and_transactions_work() {
        let engine = DbDeckEngine::new();
        let info = engine.connect_demo_sqlite().await.expect("demo connect");
        assert_eq!(info.engine, EngineKind::Sqlite);
        assert!(!info.transaction.active);

        // Introspect schema tree
        let tree = engine
            .list_schema_tree(&info.session_id)
            .await
            .expect("schema tree");
        assert_eq!(tree.len(), 1);
        assert!(tree[0].children.len() >= 4);

        // Describe table (verify columns, indexes, foreign keys, constraints, and demo trigger)
        let details = engine
            .describe_table(&info.session_id, Some("main"), "orders")
            .await
            .expect("describe orders");
        assert!(details.columns.iter().any(|c| c.name == "order_code"));
        assert!(!details.indexes.is_empty());
        assert!(details.foreign_keys.iter().any(|fk| fk.ref_table == "users"));
        assert!(!details.constraints.is_empty());
        assert!(details
            .triggers
            .iter()
            .any(|t| t.name == "trg_orders_non_negative"));

        // Start transaction -> insert -> savepoint -> insert -> rollback to savepoint -> commit
        let tx = engine
            .begin_transaction(&info.session_id, IsolationLevel::Default)
            .await
            .expect("begin tx");
        assert!(tx.active);

        engine
            .execute(
                &info.session_id,
                "INSERT INTO workspaces (slug, name, plan) VALUES ('tx-keep', 'Tx Keep', 'pro')",
                100,
            )
            .await
            .expect("insert 1");

        let tx_sp = engine
            .create_savepoint(&info.session_id, "sp_one")
            .await
            .expect("savepoint");
        assert_eq!(tx_sp.savepoints, vec!["sp_one"]);

        engine
            .execute(
                &info.session_id,
                "INSERT INTO workspaces (slug, name, plan) VALUES ('tx-drop', 'Tx Drop', 'starter')",
                100,
            )
            .await
            .expect("insert 2");

        engine
            .rollback_to_savepoint(&info.session_id, "sp_one")
            .await
            .expect("rollback to savepoint");

        let tx_end = engine
            .commit_transaction(&info.session_id)
            .await
            .expect("commit");
        assert!(!tx_end.active);

        let verify = engine
            .execute(
                &info.session_id,
                "SELECT slug FROM workspaces WHERE slug IN ('tx-keep', 'tx-drop') ORDER BY slug",
                100,
            )
            .await
            .expect("verify query");

        match verify.payload {
            QueryPayload::Tabular { rows, .. } => {
                assert_eq!(rows.len(), 1);
                assert_eq!(rows[0][0], CellValue::Text("tx-keep".to_string()));
            }
            other => panic!("unexpected payload: {other:?}"),
        }

        // Test full rollback
        engine
            .begin_transaction(&info.session_id, IsolationLevel::Serializable)
            .await
            .expect("begin rollback tx");
        engine
            .execute(
                &info.session_id,
                "DELETE FROM workspaces WHERE slug = 'tx-keep'",
                100,
            )
            .await
            .expect("delete in tx");
        engine
            .rollback_transaction(&info.session_id)
            .await
            .expect("rollback");

        let still_there = engine
            .execute(
                &info.session_id,
                "SELECT COUNT(*) FROM workspaces WHERE slug = 'tx-keep'",
                10,
            )
            .await
            .expect("count");
        match still_there.payload {
            QueryPayload::Tabular { rows, .. } => {
                assert_eq!(rows[0][0], CellValue::Int(1));
            }
            other => panic!("unexpected payload: {other:?}"),
        }

        engine
            .disconnect(&info.session_id)
            .await
            .expect("disconnect");
    }

    #[tokio::test]
    async fn access_modes_enforce_read_readwrite_and_full() {
        let engine = DbDeckEngine::new();

        // 1. Read mode: SELECT succeeds, INSERT and CREATE TABLE fail
        let mut read_cfg = ConnectionConfig::sqlite_memory("Read DB");
        read_cfg.access_mode = AccessMode::Read;
        read_cfg
            .options
            .insert("seed_demo".to_string(), "true".to_string());
        let read_session = engine.connect(read_cfg).await.expect("connect read");
        assert_eq!(read_session.access_mode, AccessMode::Read);
        assert!(
            engine
                .execute(&read_session.session_id, "SELECT * FROM workspaces", 10)
                .await
                .is_ok()
        );
        assert!(
            engine
                .execute(
                    &read_session.session_id,
                    "INSERT INTO workspaces (slug, name, plan) VALUES ('nope', 'Nope', 'free')",
                    10
                )
                .await
                .is_err()
        );
        assert!(
            engine
                .execute(&read_session.session_id, "DROP TABLE workspaces", 10)
                .await
                .is_err()
        );

        // 2. ReadWrite mode: SELECT + INSERT succeed, ALTER/DROP/CREATE fail
        let mut rw_cfg = ConnectionConfig::sqlite_memory("RW DB");
        rw_cfg.access_mode = AccessMode::ReadWrite;
        rw_cfg
            .options
            .insert("seed_demo".to_string(), "true".to_string());
        let rw_session = engine.connect(rw_cfg).await.expect("connect rw");
        assert!(
            engine
                .execute(
                    &rw_session.session_id,
                    "INSERT INTO workspaces (slug, name, plan) VALUES ('ok-rw', 'OK RW', 'pro')",
                    10
                )
                .await
                .is_ok()
        );
        assert!(
            engine
                .execute(
                    &rw_session.session_id,
                    "ALTER TABLE workspaces ADD COLUMN notes TEXT",
                    10
                )
                .await
                .is_err()
        );
        assert!(
            engine
                .execute(&rw_session.session_id, "DROP TABLE workspaces", 10)
                .await
                .is_err()
        );

        // 3. Full mode: DDL succeeds
        let mut full_cfg = ConnectionConfig::sqlite_memory("Full DB");
        full_cfg.access_mode = AccessMode::Full;
        let full_session = engine.connect(full_cfg).await.expect("connect full");
        assert!(
            engine
                .execute(
                    &full_session.session_id,
                    "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)",
                    10
                )
                .await
                .is_ok()
        );

        // 4. Live mode switching on an open session (Read -> ReadWrite -> Full -> Read)
        let switched_rw = engine
            .set_access_mode(&read_session.session_id, AccessMode::ReadWrite)
            .await
            .expect("elevate to read-write");
        assert_eq!(switched_rw, AccessMode::ReadWrite);
        assert!(
            engine
                .execute(
                    &read_session.session_id,
                    "INSERT INTO workspaces (slug, name, plan) VALUES ('live-rw', 'Live RW', 'pro')",
                    10
                )
                .await
                .is_ok()
        );
        // DDL still blocked in ReadWrite
        assert!(
            engine
                .execute(
                    &read_session.session_id,
                    "CREATE TABLE live_ddl (id INTEGER)",
                    10
                )
                .await
                .is_err()
        );
        // Elevate to Full -> DDL succeeds
        engine
            .set_access_mode(&read_session.session_id, AccessMode::Full)
            .await
            .expect("elevate to full");
        assert!(
            engine
                .execute(
                    &read_session.session_id,
                    "CREATE TABLE live_ddl (id INTEGER)",
                    10
                )
                .await
                .is_ok()
        );
        // Switching mode during an active transaction must be blocked
        engine
            .begin_transaction(&read_session.session_id, IsolationLevel::Default)
            .await
            .expect("begin tx");
        assert!(
            engine
                .set_access_mode(&read_session.session_id, AccessMode::Read)
                .await
                .is_err()
        );
        engine
            .rollback_transaction(&read_session.session_id)
            .await
            .expect("rollback tx");
        // Downgrade back to Read -> INSERT blocked again
        engine
            .set_access_mode(&read_session.session_id, AccessMode::Read)
            .await
            .expect("downgrade to read");
        assert!(
            engine
                .execute(
                    &read_session.session_id,
                    "INSERT INTO workspaces (slug, name, plan) VALUES ('blocked-again', 'No', 'free')",
                    10
                )
                .await
                .is_err()
        );
    }

    #[tokio::test]
    async fn table_paging_staged_commit_and_full_ddl_work() {
        use dbdeck_core::{
            ColumnValueInput, FilterOperator, RowDeleteInput, RowUpdateInput, TableFilterSpec,
            TableSortSpec,
        };

        let engine = DbDeckEngine::new();
        let session = engine.connect_demo_sqlite().await.expect("demo");

        // 1. Paginated, filtered, sorted table query
        let page = engine
            .query_table_page(
                &session.session_id,
                TableQuerySpec {
                    schema: Some("main".to_string()),
                    table: "orders".to_string(),
                    limit: 2,
                    offset: 0,
                    sort: Some(TableSortSpec {
                        column: "total_cents".to_string(),
                        ascending: false,
                    }),
                    filters: vec![TableFilterSpec {
                        column: "status".to_string(),
                        operator: FilterOperator::Eq,
                        value: Some("paid".to_string()),
                    }],
                },
            )
            .await
            .expect("query page");
        assert_eq!(page.total_rows, Some(3));
        assert!(page.executed_sql.contains("ORDER BY \"total_cents\" DESC"));

        // 2. Staged commit (insert + update + delete) in ReadWrite mode
        engine
            .set_access_mode(&session.session_id, AccessMode::ReadWrite)
            .await
            .expect("set rw");

        let report = engine
            .apply_staged_changes(
                &session.session_id,
                StagedTableChanges {
                    schema: Some("main".to_string()),
                    table: "workspaces".to_string(),
                    inserts: vec![vec![
                        ColumnValueInput {
                            column: "slug".to_string(),
                            value: Some("staged-co".to_string()),
                        },
                        ColumnValueInput {
                            column: "name".to_string(),
                            value: Some("Staged Co".to_string()),
                        },
                        ColumnValueInput {
                            column: "plan".to_string(),
                            value: Some("pro".to_string()),
                        },
                    ]],
                    updates: vec![RowUpdateInput {
                        match_columns: vec![ColumnValueInput {
                            column: "slug".to_string(),
                            value: Some("indie-forge".to_string()),
                        }],
                        set_columns: vec![ColumnValueInput {
                            column: "plan".to_string(),
                            value: Some("enterprise".to_string()),
                        }],
                    }],
                    deletes: vec![RowDeleteInput {
                        match_columns: vec![ColumnValueInput {
                            column: "slug".to_string(),
                            value: Some("staged-co".to_string()),
                        }],
                    }],
                },
            )
            .await
            .expect("apply staged");
        assert_eq!(report.inserted, 1);
        assert_eq!(report.updated, 1);
        assert_eq!(report.deleted, 1);

        // DDL blocked in ReadWrite
        assert!(
            engine
                .create_table(
                    &session.session_id,
                    None,
                    "blocked_tbl",
                    vec![ColumnDefInput {
                        name: "id".to_string(),
                        data_type: "INTEGER".to_string(),
                        nullable: false,
                        default_value: None,
                        is_primary_key: true,
                        auto_increment: true,
                        auto_uuid: false,
                        comment: None,
                    }],
                )
                .await
                .is_err()
        );

        // 3. Full mode DDL: create table -> add column -> alter column -> drop column -> truncate -> drop table
        engine
            .set_access_mode(&session.session_id, AccessMode::Full)
            .await
            .expect("set full");

        engine
            .create_table(
                &session.session_id,
                None,
                "audit_logs",
                vec![
                    ColumnDefInput {
                        name: "id".to_string(),
                        data_type: "INTEGER".to_string(),
                        nullable: false,
                        default_value: None,
                        is_primary_key: true,
                        auto_increment: true,
                        auto_uuid: false,
                        comment: None,
                    },
                    ColumnDefInput {
                        name: "uid".to_string(),
                        data_type: "TEXT".to_string(),
                        nullable: false,
                        default_value: None,
                        is_primary_key: false,
                        auto_increment: false,
                        auto_uuid: true,
                        comment: None,
                    },
                    ColumnDefInput {
                        name: "msg".to_string(),
                        data_type: "TEXT".to_string(),
                        nullable: true,
                        default_value: None,
                        is_primary_key: false,
                        auto_increment: false,
                        auto_uuid: false,
                        comment: None,
                    },
                ],
            )
            .await
            .expect("create table");

        engine
            .add_column(
                &session.session_id,
                None,
                "audit_logs",
                ColumnDefInput {
                    name: "severity".to_string(),
                    data_type: "TEXT".to_string(),
                    nullable: true,
                    default_value: Some("'info'".to_string()),
                    is_primary_key: false,
                    auto_increment: false,
                    auto_uuid: false,
                    comment: None,
                },
            )
            .await
            .expect("add col");

        engine
            .alter_column(
                &session.session_id,
                None,
                "audit_logs",
                AlterColumnInput {
                    old_name: "msg".to_string(),
                    new_name: "message".to_string(),
                    data_type: "VARCHAR(255)".to_string(),
                    nullable: false,
                    default_value: Some("''".to_string()),
                    auto_increment: false,
                    auto_uuid: false,
                    comment: None,
                },
            )
            .await
            .expect("alter col");

        let details = engine
            .describe_table(&session.session_id, None, "audit_logs")
            .await
            .expect("describe");
        assert!(details
            .columns
            .iter()
            .any(|c| c.name == "message" && c.data_type == "VARCHAR(255)"));
        assert!(details.columns.iter().any(|c| {
            c.name == "id"
                && c.extra
                    .as_deref()
                    .is_some_and(|e| e.contains("auto_increment"))
        }));

        // Verify Auto Increment + Auto UUID generate values automatically on INSERT
        engine
            .execute(
                &session.session_id,
                "INSERT INTO \"audit_logs\" (\"message\") VALUES ('hello uuid')",
                10,
            )
            .await
            .expect("insert auto values");
        let inserted_row = engine
            .execute(
                &session.session_id,
                "SELECT \"id\", \"uid\", \"message\" FROM \"audit_logs\"",
                10,
            )
            .await
            .expect("select auto values");
        match inserted_row.payload {
            QueryPayload::Tabular { rows, .. } => {
                assert_eq!(rows.len(), 1);
                assert_eq!(rows[0][0], CellValue::Int(1));
                let uid_str = rows[0][1].display_preview();
                assert_eq!(uid_str.len(), 36, "expected RFC-4122 UUID, got {uid_str}");
            }
            other => panic!("unexpected payload: {other:?}"),
        }

        engine
            .drop_column(&session.session_id, None, "audit_logs", "severity")
            .await
            .expect("drop col");

        engine
            .create_index(
                &session.session_id,
                None,
                "audit_logs",
                CreateIndexInput {
                    name: "idx_audit_uid".to_string(),
                    columns: vec!["uid".to_string()],
                    is_unique: true,
                },
            )
            .await
            .expect("create index");

        engine
            .drop_index(&session.session_id, None, "audit_logs", "idx_audit_uid")
            .await
            .expect("drop index");

        engine
            .create_trigger(
                &session.session_id,
                "CREATE TRIGGER trg_audit_noop AFTER INSERT ON \"audit_logs\" BEGIN SELECT 1; END;",
            )
            .await
            .expect("create trigger");

        engine
            .drop_trigger(&session.session_id, None, "audit_logs", "trg_audit_noop")
            .await
            .expect("drop trigger");

        engine
            .truncate_table(&session.session_id, None, "audit_logs")
            .await
            .expect("truncate");

        engine
            .drop_table(&session.session_id, None, "audit_logs")
            .await
            .expect("drop table");
    }

    #[tokio::test]
    async fn full_mode_advanced_features_work_end_to_end() {
        let engine = DbDeckEngine::new();
        let session = engine.connect_demo_sqlite().await.expect("demo sqlite");

        // Duplicate table (with data) + rename table
        engine
            .duplicate_table(&session.session_id, Some("main"), "orders", "orders_copy", true)
            .await
            .expect("duplicate table");
        engine
            .rename_table(&session.session_id, Some("main"), "orders_copy", "orders_backup")
            .await
            .expect("rename table");

        // Export CSV, JSON, SQL Insert, Schema DDL
        let csv = engine
            .export_table_data(&session.session_id, Some("main"), "orders_backup", "csv", 100)
            .await
            .expect("export csv");
        assert!(csv.contains("order_code"));
        let json = engine
            .export_table_data(&session.session_id, Some("main"), "orders_backup", "json", 100)
            .await
            .expect("export json");
        assert!(json.starts_with('['));
        let ddl = engine
            .export_table_data(&session.session_id, Some("main"), "orders_backup", "schema_ddl", 100)
            .await
            .expect("export ddl");
        assert!(ddl.to_uppercase().contains("CREATE TABLE"));

        // Execute multi-statement SQL script + Create/Drop View
        let report = engine
            .execute_sql_script(
                &session.session_id,
                "CREATE TABLE script_demo (id INTEGER PRIMARY KEY, label TEXT);\nINSERT INTO script_demo (label) VALUES ('alpha'), ('beta');",
            )
            .await
            .expect("run sql script");
        assert_eq!(report.executed_statements, 2);

        engine
            .create_or_replace_view(
                &session.session_id,
                Some("main"),
                "v_script_demo",
                "SELECT id, label FROM script_demo",
                false,
            )
            .await
            .expect("create view");
        let view_def = engine
            .get_view_definition(&session.session_id, Some("main"), "v_script_demo", false)
            .await
            .expect("view def");
        assert!(view_def.to_uppercase().contains("SELECT"));
        engine
            .drop_view(&session.session_id, Some("main"), "v_script_demo", false)
            .await
            .expect("drop view");

        // Visual ER Diagram introspection
        let er = engine
            .get_schema_er_diagram(&session.session_id, Some("main"))
            .await
            .expect("er diagram");
        assert!(er.tables.iter().any(|t| t.name == "orders"));
        assert!(er.relations.iter().any(|r| r.from_table == "orders" && r.to_table == "users"));

        // Maintenance (SQLite integrity_check)
        let maint = engine
            .run_maintenance(&session.session_id, Some("main"), None, "integrity_check")
            .await
            .expect("integrity check");
        assert!(maint.output.to_lowercase().contains("ok"));
    }

    #[tokio::test]
    async fn native_backup_and_restore_roundtrip_plain_gzip_and_sqlite_binary() {
        let engine = DbDeckEngine::new();
        let session = engine.connect_demo_sqlite().await.expect("demo sqlite");

        let tmp_dir = std::env::temp_dir().join(format!(
            "dbdeck_backup_test_{}",
            chrono::Utc::now().timestamp_millis()
        ));
        std::fs::create_dir_all(&tmp_dir).expect("mkdir tmp");

        // 1. Gzipped Structure + Data backup of full database
        let gz_path = tmp_dir.join("demo_full.sql.gz");
        let rep = engine
            .backup_database(
                &session.session_id,
                dbdeck_core::BackupConfig {
                    schema: Some("main".to_string()),
                    tables: vec![],
                    mode: dbdeck_core::BackupMode::StructureAndData,
                    include_drop_table: true,
                    wrap_in_transaction: true,
                    disable_fk_checks: true,
                    compress_gzip: true,
                    batch_size: 200,
                    output_path: gz_path.to_string_lossy().into_owned(),
                },
            )
            .await
            .expect("gzip backup");
        assert!(rep.tables_backed_up >= 3);
        assert!(rep.rows_backed_up >= 3);
        assert!(rep.compressed);
        assert!(rep.bytes_written > 0);

        // 2. Inspect gzip backup metadata
        let preview = engine
            .inspect_backup_file(&rep.output_path)
            .expect("inspect gz");
        assert!(preview.is_gzip);
        assert!(!preview.is_sqlite_binary);
        assert_eq!(preview.detected_engine.as_deref(), Some("SQLite"));

        // 3. Drop orders table, restore from gzip backup, verify rows are back!
        engine
            .drop_table(&session.session_id, Some("main"), "orders")
            .await
            .expect("drop orders");
        let restore_rep = engine
            .restore_backup(&session.session_id, &rep.output_path)
            .await
            .expect("restore gz");
        assert!(restore_rep.executed_statements >= 4);

        let restored = engine
            .execute(&session.session_id, "SELECT COUNT(*) FROM \"orders\"", 10)
            .await
            .expect("count restored orders");
        match restored.payload {
            QueryPayload::Tabular { rows, .. } => {
                assert_ne!(rows[0][0], CellValue::Int(0));
            }
            other => panic!("unexpected payload: {other:?}"),
        }

        // 4. SQLite binary snapshot via VACUUM INTO
        let bin_path = tmp_dir.join("demo_snapshot.db");
        let bin_rep = engine
            .backup_database(
                &session.session_id,
                dbdeck_core::BackupConfig {
                    schema: None,
                    tables: vec![],
                    mode: dbdeck_core::BackupMode::SqliteBinary,
                    include_drop_table: false,
                    wrap_in_transaction: false,
                    disable_fk_checks: false,
                    compress_gzip: false,
                    batch_size: 200,
                    output_path: bin_path.to_string_lossy().into_owned(),
                },
            )
            .await
            .expect("sqlite binary backup");
        assert!(bin_rep.bytes_written > 1000);
        let bin_preview = engine
            .inspect_backup_file(&bin_rep.output_path)
            .expect("inspect binary");
        assert!(bin_preview.is_sqlite_binary);

        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[tokio::test]
    async fn dry_run_query_counts_affected_rows_and_rolls_back() {
        let engine = DbDeckEngine::new();
        let session = engine.connect_demo_sqlite().await.expect("demo sqlite");
        engine
            .set_access_mode(&session.session_id, AccessMode::ReadWrite)
            .await
            .expect("rw mode");

        let before = engine
            .execute(&session.session_id, "SELECT COUNT(*) FROM \"orders\"", 10)
            .await
            .expect("count before");

        let dry = engine
            .dry_run_query(&session.session_id, "DELETE FROM \"orders\"")
            .await
            .expect("dry run delete");
        assert!(dry.rolled_back);
        assert!(dry.affected_rows >= 2);

        let after = engine
            .execute(&session.session_id, "SELECT COUNT(*) FROM \"orders\"", 10)
            .await
            .expect("count after");
        assert_eq!(before.payload, after.payload);
    }

    #[tokio::test]
    async fn read_mode_diagnostics_explain_column_stats_and_monitor_work() {
        let engine = DbDeckEngine::new();
        let session = engine.connect_demo_sqlite().await.expect("demo sqlite");
        engine
            .set_access_mode(&session.session_id, AccessMode::Read)
            .await
            .expect("read mode");

        // 1. Visual EXPLAIN QUERY PLAN in Read mode
        let plan = engine
            .explain_query(&session.session_id, "SELECT * FROM orders")
            .await
            .expect("explain");
        assert!(!plan.steps.is_empty());
        assert!(plan.has_full_scan);

        // 2. Column Quick Stats in Read mode
        let stats = engine
            .get_column_stats(&session.session_id, Some("main"), "orders", "total_cents")
            .await
            .expect("col stats");
        assert!(stats.total_rows >= 2);
        assert!(stats.avg_value.is_some());
        assert!(!stats.top_values.is_empty());

        // 3. Server Monitor in Read mode
        let monitor = engine
            .get_server_monitor(&session.session_id)
            .await
            .expect("monitor");
        assert!(!monitor.server_version.is_empty());
        assert!(!monitor.table_sizes.is_empty());
    }

    #[tokio::test]
    async fn sqlite_and_duckdb_file_creation_open_existing_and_binary_snapshot() {
        let engine = DbDeckEngine::new();
        let tmp_dir = std::env::temp_dir().join(format!(
            "dbdeck_file_create_test_{}",
            uuid::Uuid::new_v4()
        ));

        // 1. Open Existing fails when file does not exist and does NOT create file
        let missing_sqlite = tmp_dir.join("missing.db");
        let mut open_missing =
            ConnectionConfig::sqlite_file("Missing SQLite", missing_sqlite.to_string_lossy());
        open_missing
            .options
            .insert("create_if_missing".to_string(), "false".to_string());
        assert!(engine.connect(open_missing.clone()).await.is_err());
        assert!(!missing_sqlite.exists());
        assert!(engine.test_connection(open_missing).await.is_err());

        // 2. Test Connection for Create New File succeeds WITHOUT creating junk file on disk
        let nested_sqlite = tmp_dir.join("nested").join("new_app.db");
        let mut create_sqlite =
            ConnectionConfig::sqlite_file("New SQLite", nested_sqlite.to_string_lossy());
        create_sqlite
            .options
            .insert("create_if_missing".to_string(), "true".to_string());
        let _ = engine
            .test_connection(create_sqlite.clone())
            .await
            .expect("test create sqlite");
        assert!(
            !nested_sqlite.exists(),
            "test_connection must not leave an empty file behind"
        );

        // 3. Connect creates parent directory + valid SQLite 3 header immediately
        let s1 = engine
            .connect(create_sqlite)
            .await
            .expect("create new sqlite file");
        assert!(nested_sqlite.exists());
        let preview = engine
            .inspect_backup_file(&nested_sqlite.to_string_lossy())
            .expect("inspect new sqlite");
        assert!(preview.is_sqlite_binary);

        engine
            .execute(
                &s1.session_id,
                "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)",
                10,
            )
            .await
            .expect("create table");
        engine
            .execute(
                &s1.session_id,
                "INSERT INTO notes VALUES (1, 'persisted')",
                10,
            )
            .await
            .expect("insert");
        engine
            .disconnect(&s1.session_id)
            .await
            .expect("disconnect s1");

        // Reopen with create_if_missing = false and confirm persistence
        let mut reopen_sqlite =
            ConnectionConfig::sqlite_file("Reopen SQLite", nested_sqlite.to_string_lossy());
        reopen_sqlite
            .options
            .insert("create_if_missing".to_string(), "false".to_string());
        let s2 = engine
            .connect(reopen_sqlite)
            .await
            .expect("reopen sqlite");
        let rows = engine
            .execute(&s2.session_id, "SELECT body FROM notes WHERE id = 1", 10)
            .await
            .expect("select persisted");
        match rows.payload {
            QueryPayload::Tabular { rows, .. } => {
                assert_eq!(rows[0][0], CellValue::Text("persisted".to_string()));
            }
            other => panic!("unexpected payload: {other:?}"),
        }
        engine.disconnect(&s2.session_id).await.expect("disconnect s2");

        // 4. DuckDB: missing file with create_if_missing=false fails
        let missing_duck = tmp_dir.join("missing.duckdb");
        let mut open_missing_duck =
            ConnectionConfig::duckdb_file("Missing DuckDB", missing_duck.to_string_lossy());
        open_missing_duck
            .options
            .insert("create_if_missing".to_string(), "false".to_string());
        assert!(engine.connect(open_missing_duck).await.is_err());
        assert!(!missing_duck.exists());

        // 5. DuckDB: create new file (even when a 0-byte placeholder stub exists!)
        let nested_duck = tmp_dir.join("analytics").join("sales.duckdb");
        std::fs::create_dir_all(nested_duck.parent().unwrap()).unwrap();
        std::fs::File::create(&nested_duck).unwrap(); // 0-byte stub
        let mut create_duck =
            ConnectionConfig::duckdb_file("New DuckDB", nested_duck.to_string_lossy());
        create_duck
            .options
            .insert("create_if_missing".to_string(), "true".to_string());
        let d1 = engine
            .connect(create_duck)
            .await
            .expect("create duckdb over 0-byte stub");
        engine
            .execute(
                &d1.session_id,
                "CREATE TABLE events (id INTEGER, label VARCHAR)",
                10,
            )
            .await
            .expect("duck create table");
        engine
            .execute(&d1.session_id, "INSERT INTO events VALUES (42, 'launch')", 10)
            .await
            .expect("duck insert");
        engine
            .disconnect(&d1.session_id)
            .await
            .expect("disconnect d1");

        // Reopen DuckDB with create_if_missing = false and verify data persisted
        let mut reopen_duck =
            ConnectionConfig::duckdb_file("Reopen DuckDB", nested_duck.to_string_lossy());
        reopen_duck
            .options
            .insert("create_if_missing".to_string(), "false".to_string());
        let d2 = engine
            .connect(reopen_duck)
            .await
            .expect("reopen duckdb");
        let d_rows = engine
            .execute(&d2.session_id, "SELECT label FROM events WHERE id = 42", 10)
            .await
            .expect("select duck persisted");
        match d_rows.payload {
            QueryPayload::Tabular { rows, .. } => {
                assert_eq!(rows[0][0], CellValue::Text("launch".to_string()));
            }
            other => panic!("unexpected payload: {other:?}"),
        }

        // 6. DuckDB Binary Snapshot (e.g. export/save copy of in-memory or file DB)
        let duck_mem = engine
            .connect(ConnectionConfig::duckdb_memory("Mem Duck"))
            .await
            .expect("connect mem duck");
        engine
            .execute(
                &duck_mem.session_id,
                "CREATE TABLE kpi (metric VARCHAR, val DOUBLE); INSERT INTO kpi VALUES ('arr', 123.5);",
                10,
            )
            .await
            .expect("seed mem duck");
        let duck_snap_path = tmp_dir.join("exported_mem.duckdb");
        let snap_rep = engine
            .backup_database(
                &duck_mem.session_id,
                dbdeck_core::BackupConfig {
                    schema: None,
                    tables: vec![],
                    mode: dbdeck_core::BackupMode::DuckDbBinary,
                    include_drop_table: false,
                    wrap_in_transaction: false,
                    disable_fk_checks: false,
                    compress_gzip: false,
                    batch_size: 200,
                    output_path: duck_snap_path.to_string_lossy().into_owned(),
                },
            )
            .await
            .expect("duckdb binary snapshot");
        assert!(snap_rep.bytes_written > 0);
        let duck_preview = engine
            .inspect_backup_file(&snap_rep.output_path)
            .expect("inspect duck binary");
        assert!(duck_preview.is_duckdb_binary);
        assert_eq!(duck_preview.detected_engine.as_deref(), Some("DuckDB"));
        engine.disconnect(&duck_mem.session_id).await.unwrap();
        engine.disconnect(&d2.session_id).await.unwrap();

        // Open the exported .duckdb snapshot directly and verify row exists!
        let snap_session = engine
            .connect(ConnectionConfig::duckdb_file(
                "Opened Snapshot",
                duck_snap_path.to_string_lossy(),
            ))
            .await
            .expect("open duckdb snapshot");
        let snap_rows = engine
            .execute(&snap_session.session_id, "SELECT metric, val FROM kpi", 10)
            .await
            .expect("select snapshot");
        match snap_rows.payload {
            QueryPayload::Tabular { rows, .. } => {
                assert_eq!(rows[0][0], CellValue::Text("arr".to_string()));
            }
            other => panic!("unexpected payload: {other:?}"),
        }
        engine.disconnect(&snap_session.session_id).await.unwrap();

        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[tokio::test]
    async fn sqlite_cancel_query_interrupts_long_running_cte() {
        let engine = Arc::new(DbDeckEngine::new());
        let info = engine.connect_demo_sqlite().await.expect("connect demo");
        assert!(info.capabilities.supports_cancel);

        let sid = info.session_id.clone();
        let engine_for_query = Arc::clone(&engine);
        let query_task = tokio::spawn(async move {
            engine_for_query
                .execute(
                    &sid,
                    "WITH RECURSIVE cnt(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM cnt WHERE x < 50000000) SELECT SUM(x) FROM cnt",
                    10,
                )
                .await
        });

        // Give SQLite worker a brief moment to start executing, then interrupt it.
        tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        engine
            .cancel_query(&info.session_id)
            .await
            .expect("cancel_query succeeds");

        let res = query_task.await.expect("join query task");
        assert!(
            res.is_err(),
            "expected interrupted query to return an error, got: {res:?}"
        );

        // Session must remain healthy for subsequent queries after cancellation.
        let ping = engine.ping(&info.session_id).await;
        assert!(ping.is_ok(), "session should stay alive after cancel");
        engine.disconnect(&info.session_id).await.unwrap();
    }
}
