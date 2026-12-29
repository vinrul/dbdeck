use std::error::Error;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use async_trait::async_trait;
use dbdeck_core::{
    AccessMode, CellValue, ColumnMeta, ConnectionConfig, DatabaseDriver, DatabaseSession, DbError,
    DbResult, DriverCapabilities, EngineKind, IsolationLevel, QueryExecutionResult, QueryLanguage,
    QueryPayload, SchemaNode, SchemaNodeKind, SslMode, TableColumnInfo, TableConstraintInfo,
    TableDetails, TableForeignKeyInfo, TableIndexInfo, TablePartitionInfo, TableTriggerInfo,
    TransactionStatus,
};
use dbdeck_sql::{quote_table_ref, validate_savepoint_name};
use tokio::sync::Mutex as AsyncMutex;
use tokio_postgres::types::{FromSql, Type};
use tokio_postgres::{Client, Config, NoTls, SimpleQueryMessage};

pub struct PostgresDriver;

impl PostgresDriver {
    pub fn new() -> Self {
        Self
    }
}

impl Default for PostgresDriver {
    fn default() -> Self {
        Self::new()
    }
}

#[async_trait]
impl DatabaseDriver for PostgresDriver {
    fn kind(&self) -> EngineKind {
        EngineKind::Postgres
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

        let mut pg_cfg = Config::new();
        pg_cfg.host(host);
        pg_cfg.port(port);
        pg_cfg.connect_timeout(Duration::from_secs(config.connect_timeout_secs.max(5)));
        pg_cfg.application_name("DBDeck");

        if let Some(user) = &config.username {
            pg_cfg.user(user);
        }
        if let Some(pass) = &config.password {
            pg_cfg.password(pass);
        }
        if let Some(db) = &config.database {
            if !db.trim().is_empty() {
                pg_cfg.dbname(db);
            }
        }

        let (client, used_tls) = connect_with_ssl_mode(&pg_cfg, config.ssl_mode).await?;
        let cancel_token = client.cancel_token();

        if config.access_mode == AccessMode::Read {
            // Defense-in-depth: also enforce read-only transactions at the PostgreSQL session level.
            if let Err(err) = client
                .batch_execute("SET SESSION CHARACTERISTICS AS TRANSACTION READ ONLY")
                .await
            {
                tracing::warn!(error = %err, "Failed to set PostgreSQL session read-only characteristic");
            }
        }

        Ok(Box::new(PostgresSession {
            client: Arc::new(AsyncMutex::new(Some(client))),
            cancel_token,
            used_tls,
            tx_status: Arc::new(Mutex::new(TransactionStatus::inactive())),
            access_mode: Arc::new(Mutex::new(config.access_mode)),
            capabilities: self.capabilities(),
        }))
    }
}

async fn connect_with_ssl_mode(pg_cfg: &Config, ssl_mode: SslMode) -> DbResult<(Client, bool)> {
    match ssl_mode {
        SslMode::Disable => Ok((connect_plain(pg_cfg).await?, false)),
        SslMode::Prefer => match connect_tls(pg_cfg).await {
            Ok(client) => Ok((client, true)),
            Err(tls_err) => {
                tracing::debug!(error = %tls_err, "PostgreSQL TLS preferred failed, falling back to plain TCP");
                Ok((connect_plain(pg_cfg).await?, false))
            }
        },
        SslMode::Require | SslMode::VerifyFull => Ok((connect_tls(pg_cfg).await?, true)),
    }
}

async fn connect_plain(pg_cfg: &Config) -> DbResult<Client> {
    let (client, connection) = pg_cfg
        .connect(NoTls)
        .await
        .map_err(|e| DbError::ConnectionFailed(format!("PostgreSQL connect failed: {e}")))?;

    tokio::spawn(async move {
        if let Err(err) = connection.await {
            tracing::warn!(error = %err, "PostgreSQL connection loop ended");
        }
    });
    Ok(client)
}

fn build_rustls_connect() -> DbResult<tokio_postgres_rustls::MakeRustlsConnect> {
    let mut root_store = rustls::RootCertStore::empty();
    root_store.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());

    #[allow(deprecated)]
    let tls_cfg = rustls::ClientConfig::builder_with_provider(Arc::new(
        rustls::crypto::ring::default_provider(),
    ))
    .with_safe_default_protocol_versions()
    .map_err(|e| DbError::ConnectionFailed(format!("TLS config error: {e}")))?
    .with_root_certificates(root_store)
    .with_no_client_auth();

    Ok(tokio_postgres_rustls::MakeRustlsConnect::new(tls_cfg))
}

async fn connect_tls(pg_cfg: &Config) -> DbResult<Client> {
    let tls = build_rustls_connect()?;
    let (client, connection) = pg_cfg
        .connect(tls)
        .await
        .map_err(|e| DbError::ConnectionFailed(format!("PostgreSQL TLS connect failed: {e}")))?;

    tokio::spawn(async move {
        if let Err(err) = connection.await {
            tracing::warn!(error = %err, "PostgreSQL TLS connection loop ended");
        }
    });
    Ok(client)
}

struct PostgresSession {
    client: Arc<AsyncMutex<Option<Client>>>,
    cancel_token: tokio_postgres::CancelToken,
    used_tls: bool,
    tx_status: Arc<Mutex<TransactionStatus>>,
    access_mode: Arc<Mutex<AccessMode>>,
    capabilities: DriverCapabilities,
}

impl PostgresSession {
    fn bump_tx_statement_count(&self) {
        if let Ok(mut guard) = self.tx_status.lock() {
            if guard.active {
                guard.statement_count = guard.statement_count.saturating_add(1);
            }
        }
    }
}

/// Dynamic PostgreSQL cell decoder supporting both native binary types and arbitrary text/custom types.
struct DynamicPgCell(CellValue);

impl<'a> FromSql<'a> for DynamicPgCell {
    fn from_sql(ty: &Type, raw: &'a [u8]) -> Result<Self, Box<dyn Error + Sync + Send>> {
        let val = match *ty {
            Type::BOOL => CellValue::Bool(<bool as FromSql>::from_sql(ty, raw)?),
            Type::INT2 => CellValue::Int(i64::from(<i16 as FromSql>::from_sql(ty, raw)?)),
            Type::INT4 => CellValue::Int(i64::from(<i32 as FromSql>::from_sql(ty, raw)?)),
            Type::INT8 => CellValue::Int(<i64 as FromSql>::from_sql(ty, raw)?),
            Type::FLOAT4 => CellValue::Float(f64::from(<f32 as FromSql>::from_sql(ty, raw)?)),
            Type::FLOAT8 => CellValue::Float(<f64 as FromSql>::from_sql(ty, raw)?),
            Type::BYTEA => CellValue::Bytes(raw.to_vec()),
            Type::JSON => CellValue::Json(String::from_utf8_lossy(raw).into_owned()),
            Type::JSONB => {
                // PostgreSQL JSONB binary payload starts with 1-byte version header (0x01).
                let slice = if raw.first() == Some(&1) { &raw[1..] } else { raw };
                CellValue::Json(String::from_utf8_lossy(slice).into_owned())
            }
            Type::TEXT | Type::VARCHAR | Type::BPCHAR | Type::NAME | Type::UNKNOWN => {
                CellValue::Text(String::from_utf8_lossy(raw).into_owned())
            }
            _ => match std::str::from_utf8(raw) {
                Ok(s) if s.chars().all(|c| !c.is_control() || c.is_whitespace()) => {
                    CellValue::Text(s.to_string())
                }
                _ => CellValue::Bytes(raw.to_vec()),
            },
        };
        Ok(Self(val))
    }

    fn from_sql_null(_ty: &Type) -> Result<Self, Box<dyn Error + Sync + Send>> {
        Ok(Self(CellValue::Null))
    }

    fn accepts(_ty: &Type) -> bool {
        true
    }
}

#[async_trait]
impl DatabaseSession for PostgresSession {
    fn kind(&self) -> EngineKind {
        EngineKind::Postgres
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
            "SET SESSION CHARACTERISTICS AS TRANSACTION READ ONLY"
        } else {
            "SET SESSION CHARACTERISTICS AS TRANSACTION READ WRITE"
        };
        let guard = self.client.lock().await;
        let client = guard.as_ref().ok_or_else(|| {
            DbError::ConnectionFailed("PostgreSQL session is closed".to_string())
        })?;
        client
            .batch_execute(sql)
            .await
            .map_err(map_pg_error)?;

        if let Ok(mut m) = self.access_mode.lock() {
            *m = mode;
        }
        Ok(mode)
    }

    async fn ping(&self) -> DbResult<u64> {
        let start = Instant::now();
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;
        client
            .simple_query("SELECT 1")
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
        dbdeck_sql::enforce_access_mode(trimmed, EngineKind::Postgres, current_mode)?;
        let safety = dbdeck_sql::analyze_sql(trimmed, EngineKind::Postgres);

        let start = Instant::now();
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;

        // Use simple_query for multi-statement scripts or types that format best in server text mode.
        let use_simple = safety.statement_count > 1;
        let result = if use_simple {
            execute_pg_simple(client, trimmed, max_rows, start).await?
        } else {
            match client.prepare(trimmed).await {
                Ok(stmt) => {
                    if stmt.columns().is_empty() {
                        let affected = client
                            .execute(&stmt, &[])
                            .await
                            .map_err(map_pg_error)?;
                        QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: affected,
                                message: format!("{affected} row(s) affected"),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        }
                    } else {
                        let columns: Vec<ColumnMeta> = stmt
                            .columns()
                            .iter()
                            .map(|c| ColumnMeta {
                                name: c.name().to_string(),
                                data_type: c.type_().name().to_string(),
                                nullable: None,
                            })
                            .collect();

                        // If any column has a complex binary-only type (timestamp/numeric/uuid/etc.),
                        // simple_query provides human-readable server formatting cleanly.
                        let has_complex_binary_col = stmt.columns().iter().any(|c| {
                            !matches!(
                                *c.type_(),
                                Type::BOOL
                                    | Type::INT2
                                    | Type::INT4
                                    | Type::INT8
                                    | Type::FLOAT4
                                    | Type::FLOAT8
                                    | Type::TEXT
                                    | Type::VARCHAR
                                    | Type::BPCHAR
                                    | Type::NAME
                                    | Type::JSON
                                    | Type::JSONB
                                    | Type::BYTEA
                            )
                        });

                        if has_complex_binary_col {
                            execute_pg_simple_with_meta(client, trimmed, columns, max_rows, start)
                                .await?
                        } else {
                            let rows = client.query(&stmt, &[]).await.map_err(map_pg_error)?;
                            let total = rows.len();
                            let truncated = total > max_rows;
                            let mut out_rows = Vec::with_capacity(total.min(max_rows));
                            for row in rows.into_iter().take(max_rows) {
                                let mut cells = Vec::with_capacity(columns.len());
                                for idx in 0..columns.len() {
                                    let cell: DynamicPgCell =
                                        row.try_get(idx).map_err(map_pg_error)?;
                                    cells.push(cell.0);
                                }
                                out_rows.push(cells);
                            }
                            QueryExecutionResult {
                                payload: QueryPayload::Tabular {
                                    columns,
                                    rows: out_rows,
                                    truncated,
                                    total_hint: Some(total as u64),
                                },
                                elapsed_ms: start.elapsed().as_millis() as u64,
                                warnings: Vec::new(),
                            }
                        }
                    }
                }
                Err(_) => execute_pg_simple(client, trimmed, max_rows, start).await?,
            }
        };

        self.bump_tx_statement_count();
        Ok(result)
    }

    async fn list_schema_tree(&self) -> DbResult<Vec<SchemaNode>> {
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;

        let rows = client
            .query(
                "SELECT n.nspname AS schema_name,
                        c.relname AS object_name,
                        c.relkind::text AS relkind,
                        GREATEST(c.reltuples::bigint, 0) AS row_est
                 FROM pg_catalog.pg_class c
                 JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                 WHERE c.relkind IN ('r', 'p', 'v', 'm')
                   AND n.nspname NOT IN ('pg_catalog', 'information_schema')
                   AND n.nspname NOT LIKE 'pg_toast%'
                 ORDER BY n.nspname, c.relkind, c.relname",
                &[],
            )
            .await
            .map_err(map_pg_error)?;

        let mut schemas: std::collections::BTreeMap<String, Vec<SchemaNode>> =
            std::collections::BTreeMap::new();

        // Include all non-system schemas even when empty (e.g. right after CREATE SCHEMA).
        if let Ok(ns_rows) = client
            .query(
                "SELECT nspname FROM pg_catalog.pg_namespace
                 WHERE nspname NOT IN ('pg_catalog', 'information_schema')
                   AND nspname NOT LIKE 'pg_toast%'
                   AND nspname NOT LIKE 'pg_temp%'
                 ORDER BY nspname",
                &[],
            )
            .await
        {
            for r in ns_rows {
                let ns: String = r.get(0);
                schemas.entry(ns).or_default();
            }
        }

        for row in rows {
            let schema_name: String = row.get(0);
            let object_name: String = row.get(1);
            let relkind: String = row.get(2);
            let row_est: i64 = row.get(3);

            let kind = match relkind.as_str() {
                "v" => SchemaNodeKind::View,
                "m" => SchemaNodeKind::MaterializedView,
                _ => SchemaNodeKind::Table,
            };

            schemas.entry(schema_name.clone()).or_default().push(SchemaNode {
                id: format!("{schema_name}.{object_name}"),
                name: object_name,
                schema: Some(schema_name),
                kind,
                row_count_estimate: u64::try_from(row_est).ok(),
                children: Vec::new(),
            });
        }

        // Functions, Procedures & Aggregate Functions (PostgreSQL 11+ prokind)
        if let Ok(proc_rows) = client
            .query(
                "SELECT n.nspname,
                        p.proname || '(' || pg_catalog.pg_get_function_identity_arguments(p.oid) || ')' AS sig,
                        p.prokind::text,
                        p.oid::bigint
                 FROM pg_catalog.pg_proc p
                 JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
                   AND n.nspname NOT LIKE 'pg_toast%'
                   AND n.nspname NOT LIKE 'pg_temp%'
                   AND p.prokind IN ('f', 'p', 'a')
                 ORDER BY n.nspname, p.prokind, p.proname",
                &[],
            )
            .await
        {
            for r in proc_rows {
                let ns: String = r.get(0);
                let sig: String = r.get(1);
                let prokind: String = r.get(2);
                let oid: i64 = r.get(3);
                let kind = match prokind.as_str() {
                    "p" => SchemaNodeKind::Procedure,
                    "a" => SchemaNodeKind::Aggregate,
                    _ => SchemaNodeKind::Function,
                };
                schemas.entry(ns.clone()).or_default().push(SchemaNode {
                    id: format!("{ns}.{prokind}.{oid}"),
                    name: sig,
                    schema: Some(ns),
                    kind,
                    row_count_estimate: None,
                    children: Vec::new(),
                });
            }
        }

        // Sequences
        if let Ok(seq_rows) = client
            .query(
                "SELECT n.nspname, c.relname
                 FROM pg_catalog.pg_class c
                 JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                 WHERE c.relkind = 'S'
                   AND n.nspname NOT IN ('pg_catalog', 'information_schema')
                   AND n.nspname NOT LIKE 'pg_toast%'
                 ORDER BY n.nspname, c.relname",
                &[],
            )
            .await
        {
            for r in seq_rows {
                let ns: String = r.get(0);
                let name: String = r.get(1);
                schemas.entry(ns.clone()).or_default().push(SchemaNode {
                    id: format!("{ns}.sequence.{name}"),
                    name,
                    schema: Some(ns),
                    kind: SchemaNodeKind::Sequence,
                    row_count_estimate: None,
                    children: Vec::new(),
                });
            }
        }

        // User-defined Types (ENUM, Domain, Range, Multirange, Composite)
        if let Ok(type_rows) = client
            .query(
                "SELECT n.nspname, t.typname
                 FROM pg_catalog.pg_type t
                 JOIN pg_catalog.pg_namespace n ON n.oid = t.typnamespace
                 LEFT JOIN pg_catalog.pg_class c ON c.oid = t.typrelid
                 WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
                   AND n.nspname NOT LIKE 'pg_toast%'
                   AND (t.typtype IN ('e', 'd', 'r', 'm') OR (t.typtype = 'c' AND c.relkind = 'c'))
                 ORDER BY n.nspname, t.typname",
                &[],
            )
            .await
        {
            for r in type_rows {
                let ns: String = r.get(0);
                let name: String = r.get(1);
                schemas.entry(ns.clone()).or_default().push(SchemaNode {
                    id: format!("{ns}.type.{name}"),
                    name,
                    schema: Some(ns),
                    kind: SchemaNodeKind::DataType,
                    row_count_estimate: None,
                    children: Vec::new(),
                });
            }
        }

        // Triggers (user-defined, non-internal)
        if let Ok(trig_rows) = client
            .query(
                "SELECT n.nspname, t.tgname, c.relname
                 FROM pg_catalog.pg_trigger t
                 JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid
                 JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                 WHERE NOT t.tgisinternal
                   AND n.nspname NOT IN ('pg_catalog', 'information_schema')
                 ORDER BY n.nspname, t.tgname",
                &[],
            )
            .await
        {
            for r in trig_rows {
                let ns: String = r.get(0);
                let tgname: String = r.get(1);
                let relname: String = r.get(2);
                schemas.entry(ns.clone()).or_default().push(SchemaNode {
                    id: format!("{ns}.trigger.{relname}.{tgname}"),
                    name: format!("{tgname} ({relname})"),
                    schema: Some(ns),
                    kind: SchemaNodeKind::Trigger,
                    row_count_estimate: None,
                    children: Vec::new(),
                });
            }
        }

        let mut tree: Vec<SchemaNode> = schemas
            .into_iter()
            .map(|(schema_name, children)| SchemaNode {
                id: format!("schema.{schema_name}"),
                name: schema_name.clone(),
                schema: Some(schema_name),
                kind: SchemaNodeKind::Schema,
                row_count_estimate: None,
                children,
            })
            .collect();

        // Database-level installed Extensions
        if let Ok(ext_rows) = client
            .query(
                "SELECT extname, extversion FROM pg_catalog.pg_extension ORDER BY extname",
                &[],
            )
            .await
        {
            if !ext_rows.is_empty() {
                let ext_children = ext_rows
                    .into_iter()
                    .map(|r| {
                        let name: String = r.get(0);
                        let ver: String = r.get(1);
                        SchemaNode {
                            id: format!("ext.{name}"),
                            name: format!("{name} ({ver})"),
                            schema: None,
                            kind: SchemaNodeKind::Extension,
                            row_count_estimate: None,
                            children: Vec::new(),
                        }
                    })
                    .collect();
                tree.push(SchemaNode {
                    id: "folder.extensions".to_string(),
                    name: "Extensions".to_string(),
                    schema: None,
                    kind: SchemaNodeKind::Folder,
                    row_count_estimate: None,
                    children: ext_children,
                });
            }
        }

        Ok(tree)
    }

    async fn describe_table(&self, schema: Option<&str>, table: &str) -> DbResult<TableDetails> {
        let schema_name = schema.unwrap_or("public");
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;

        let col_rows = client
            .query(
                "SELECT c.column_name,
                        c.data_type,
                        c.is_nullable = 'YES' AS nullable,
                        c.column_default,
                        EXISTS (
                            SELECT 1
                            FROM information_schema.table_constraints tc
                            JOIN information_schema.key_column_usage kcu
                              ON tc.constraint_name = kcu.constraint_name
                             AND tc.table_schema = kcu.table_schema
                            WHERE tc.constraint_type = 'PRIMARY KEY'
                              AND tc.table_schema = c.table_schema
                              AND tc.table_name = c.table_name
                              AND kcu.column_name = c.column_name
                        ) AS is_pk,
                        c.is_identity = 'YES' AS is_identity,
                        col_description(cls.oid, c.ordinal_position::int) AS col_comment
                 FROM information_schema.columns c
                 LEFT JOIN pg_catalog.pg_namespace ns ON ns.nspname = c.table_schema
                 LEFT JOIN pg_catalog.pg_class cls ON cls.relnamespace = ns.oid AND cls.relname = c.table_name
                 WHERE c.table_schema = $1 AND c.table_name = $2
                 ORDER BY c.ordinal_position",
                &[&schema_name, &table],
            )
            .await
            .map_err(map_pg_error)?;

        let columns = col_rows
            .into_iter()
            .map(|row| {
                let is_identity: bool = row.get(5);
                let default_value: Option<String> = row.get(3);
                let comment: Option<String> = row.get(6);
                let is_serial = default_value
                    .as_deref()
                    .is_some_and(|d| d.to_lowercase().contains("nextval("));
                TableColumnInfo {
                    name: row.get(0),
                    data_type: row.get(1),
                    nullable: row.get(2),
                    default_value,
                    is_primary_key: row.get(4),
                    extra: if is_identity || is_serial {
                        Some("auto_increment".to_string())
                    } else {
                        None
                    },
                    comment: comment.filter(|s| !s.trim().is_empty()),
                }
            })
            .collect();

        let table_comment: Option<String> = client
            .query_opt(
                "SELECT obj_description(c.oid, 'pg_class')
                 FROM pg_catalog.pg_class c
                 JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                 WHERE n.nspname = $1 AND c.relname = $2",
                &[&schema_name, &table],
            )
            .await
            .ok()
            .flatten()
            .and_then(|r| r.get::<_, Option<String>>(0))
            .filter(|s| !s.trim().is_empty());

        let idx_rows = client
            .query(
                "SELECT i.relname AS index_name,
                        ix.indisunique,
                        ix.indisprimary,
                        pg_get_indexdef(ix.indexrelid)
                 FROM pg_class t
                 JOIN pg_namespace n ON n.oid = t.relnamespace
                 JOIN pg_index ix ON t.oid = ix.indrelid
                 JOIN pg_class i ON i.oid = ix.indexrelid
                 WHERE n.nspname = $1 AND t.relname = $2
                 ORDER BY i.relname",
                &[&schema_name, &table],
            )
            .await
            .map_err(map_pg_error)?;

        let indexes = idx_rows
            .into_iter()
            .map(|row| TableIndexInfo {
                name: row.get(0),
                is_unique: row.get(1),
                is_primary: row.get(2),
                columns: vec![row.get::<_, String>(3)],
            })
            .collect();

        // Foreign keys
        let fk_rows = client
            .query(
                "SELECT c.conname,
                        array_agg(a.attname::text ORDER BY u.ord) AS local_cols,
                        fn.nspname::text AS ref_schema,
                        ft.relname::text AS ref_table,
                        array_agg(fa.attname::text ORDER BY u.ord) AS ref_cols,
                        c.confupdtype::text,
                        c.confdeltype::text
                 FROM pg_constraint c
                 JOIN pg_class t ON t.oid = c.conrelid
                 JOIN pg_namespace n ON n.oid = t.relnamespace
                 JOIN pg_class ft ON ft.oid = c.confrelid
                 JOIN pg_namespace fn ON fn.oid = ft.relnamespace
                 JOIN unnest(c.conkey, c.confkey) WITH ORDINALITY AS u(local_attnum, ref_attnum, ord) ON true
                 JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = u.local_attnum
                 JOIN pg_attribute fa ON fa.attrelid = ft.oid AND fa.attnum = u.ref_attnum
                 WHERE c.contype = 'f' AND n.nspname = $1 AND t.relname = $2
                 GROUP BY c.conname, fn.nspname, ft.relname, c.confupdtype, c.confdeltype
                 ORDER BY c.conname",
                &[&schema_name, &table],
            )
            .await
            .unwrap_or_default();

        let map_pg_action = |code: &str| match code {
            "a" => "NO ACTION",
            "r" => "RESTRICT",
            "c" => "CASCADE",
            "n" => "SET NULL",
            "d" => "SET DEFAULT",
            _ => "NO ACTION",
        };
        let foreign_keys = fk_rows
            .into_iter()
            .map(|row| {
                let upd: String = row.get(5);
                let del: String = row.get(6);
                TableForeignKeyInfo {
                    name: row.get(0),
                    columns: row.get(1),
                    ref_schema: Some(row.get(2)),
                    ref_table: row.get(3),
                    ref_columns: row.get(4),
                    on_update: map_pg_action(&upd).to_string(),
                    on_delete: map_pg_action(&del).to_string(),
                }
            })
            .collect();

        // Constraints (PK, UNIQUE, CHECK, EXCLUSION)
        let con_rows = client
            .query(
                "SELECT c.conname,
                        CASE c.contype
                            WHEN 'p' THEN 'PRIMARY KEY'
                            WHEN 'u' THEN 'UNIQUE'
                            WHEN 'c' THEN 'CHECK'
                            WHEN 'x' THEN 'EXCLUSION'
                            ELSE c.contype::text
                        END AS kind,
                        pg_get_constraintdef(c.oid)
                 FROM pg_constraint c
                 JOIN pg_class t ON t.oid = c.conrelid
                 JOIN pg_namespace n ON n.oid = t.relnamespace
                 WHERE c.contype IN ('p', 'u', 'c', 'x')
                   AND n.nspname = $1 AND t.relname = $2
                 ORDER BY c.contype, c.conname",
                &[&schema_name, &table],
            )
            .await
            .unwrap_or_default();

        let constraints = con_rows
            .into_iter()
            .map(|row| TableConstraintInfo {
                name: row.get(0),
                kind: row.get(1),
                definition: row.get(2),
            })
            .collect();

        // Triggers
        let trig_rows = client
            .query(
                "SELECT tg.tgname,
                        pg_get_triggerdef(tg.oid)
                 FROM pg_trigger tg
                 JOIN pg_class t ON t.oid = tg.tgrelid
                 JOIN pg_namespace n ON n.oid = t.relnamespace
                 WHERE NOT tg.tgisinternal
                   AND n.nspname = $1 AND t.relname = $2
                 ORDER BY tg.tgname",
                &[&schema_name, &table],
            )
            .await
            .unwrap_or_default();

        let triggers = trig_rows
            .into_iter()
            .map(|row| {
                let name: String = row.get(0);
                let def: String = row.get(1);
                let upper = def.to_uppercase();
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
                TableTriggerInfo {
                    name,
                    timing: timing.to_string(),
                    event: event.to_string(),
                    definition: def,
                }
            })
            .collect();

        // Partitions (child tables inheriting a partitioned parent)
        let part_rows = client
            .query(
                "SELECT child.relname::text AS part_name,
                        COALESCE(CASE pt.partstrat
                            WHEN 'r' THEN 'RANGE'
                            WHEN 'l' THEN 'LIST'
                            WHEN 'h' THEN 'HASH'
                            ELSE pt.partstrat::text
                        END, 'PARTITION') AS method,
                        COALESCE(pg_get_partkeydef(parent.oid), '') AS expr,
                        COALESCE(pg_get_expr(child.relpartbound, child.oid), '') AS bound,
                        GREATEST(child.reltuples::bigint, 0) AS row_est
                 FROM pg_inherits i
                 JOIN pg_class parent ON parent.oid = i.inhparent
                 JOIN pg_namespace pn ON pn.oid = parent.relnamespace
                 JOIN pg_class child ON child.oid = i.inhrelid
                 LEFT JOIN pg_partitioned_table pt ON pt.partrelid = parent.oid
                 WHERE pn.nspname = $1 AND parent.relname = $2
                 ORDER BY child.relname",
                &[&schema_name, &table],
            )
            .await
            .unwrap_or_default();

        let partitions = part_rows
            .into_iter()
            .map(|row| {
                let row_est: i64 = row.get(4);
                TablePartitionInfo {
                    name: row.get(0),
                    method: row.get(1),
                    expression: row.get(2),
                    bound: row.get(3),
                    row_count_estimate: u64::try_from(row_est).ok(),
                }
            })
            .collect();

        Ok(TableDetails {
            schema: Some(schema_name.to_string()),
            name: table.to_string(),
            columns,
            indexes,
            foreign_keys,
            constraints,
            triggers,
            partitions,
            ddl: None,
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
        let target = quote_table_ref(schema, table, EngineKind::Postgres);
        let sql = format!("SELECT * FROM {target} LIMIT {} OFFSET {offset}", limit.max(1));
        self.execute(&sql, limit.max(1)).await
    }

    async fn begin_transaction(&self, isolation: IsolationLevel) -> DbResult<TransactionStatus> {
        if self.transaction_status().await.active {
            return Err(DbError::TransactionError(
                "A transaction is already active in this session".to_string(),
            ));
        }

        let sql = match isolation.sql_clause() {
            Some(clause) => format!("BEGIN ISOLATION LEVEL {clause}"),
            None => "BEGIN".to_string(),
        };

        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;
        client
            .batch_execute(&sql)
            .await
            .map_err(|e| DbError::TransactionError(e.to_string()))?;

        let status = TransactionStatus::started(isolation);
        if let Ok(mut tx) = self.tx_status.lock() {
            *tx = status.clone();
        }
        Ok(status)
    }

    async fn commit_transaction(&self) -> DbResult<TransactionStatus> {
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;
        client
            .batch_execute("COMMIT")
            .await
            .map_err(|e| DbError::TransactionError(e.to_string()))?;

        let status = TransactionStatus::inactive();
        if let Ok(mut tx) = self.tx_status.lock() {
            *tx = status.clone();
        }
        Ok(status)
    }

    async fn rollback_transaction(&self) -> DbResult<TransactionStatus> {
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;
        client
            .batch_execute("ROLLBACK")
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
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;
        client
            .batch_execute(&format!("SAVEPOINT {name}"))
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
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;
        client
            .batch_execute(&format!("ROLLBACK TO SAVEPOINT {name}"))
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
        let guard = self.client.lock().await;
        let client = guard
            .as_ref()
            .ok_or_else(|| DbError::ConnectionFailed("PostgreSQL session is closed".to_string()))?;
        client
            .batch_execute(&format!("RELEASE SAVEPOINT {name}"))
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
        if self.used_tls {
            let tls = build_rustls_connect()?;
            self.cancel_token
                .cancel_query(tls)
                .await
                .map_err(map_pg_error)?;
        } else {
            self.cancel_token
                .cancel_query(NoTls)
                .await
                .map_err(map_pg_error)?;
        }
        Ok(())
    }

    async fn close(&self) -> DbResult<()> {
        let mut guard = self.client.lock().await;
        *guard = None;
        Ok(())
    }
}

async fn execute_pg_simple(
    client: &Client,
    sql: &str,
    max_rows: usize,
    start: Instant,
) -> DbResult<QueryExecutionResult> {
    let messages = client.simple_query(sql).await.map_err(map_pg_error)?;
    let mut columns: Vec<ColumnMeta> = Vec::new();
    let mut rows_out: Vec<Vec<CellValue>> = Vec::new();
    let mut truncated = false;
    let mut affected_total = 0u64;

    for msg in messages {
        match msg {
            SimpleQueryMessage::RowDescription(desc) => {
                columns = desc
                    .iter()
                    .map(|c| ColumnMeta {
                        name: c.name().to_string(),
                        data_type: "text".to_string(),
                        nullable: None,
                    })
                    .collect();
            }
            SimpleQueryMessage::Row(row) => {
                if columns.is_empty() {
                    columns = (0..row.len())
                        .map(|i| ColumnMeta {
                            name: format!("col_{i}"),
                            data_type: "text".to_string(),
                            nullable: None,
                        })
                        .collect();
                }
                if rows_out.len() >= max_rows {
                    truncated = true;
                    continue;
                }
                let mut cells = Vec::with_capacity(row.len());
                for i in 0..row.len() {
                    match row.get(i) {
                        None => cells.push(CellValue::Null),
                        Some(s) => cells.push(CellValue::Text(s.to_string())),
                    }
                }
                rows_out.push(cells);
            }
            SimpleQueryMessage::CommandComplete(affected) => {
                affected_total = affected_total.saturating_add(affected);
            }
            _ => {}
        }
    }

    let payload = if !columns.is_empty() || !rows_out.is_empty() {
        QueryPayload::Tabular {
            columns,
            rows: rows_out,
            truncated,
            total_hint: None,
        }
    } else {
        QueryPayload::CommandResult {
            affected_rows: affected_total,
            message: format!("{affected_total} row(s) affected"),
        }
    };

    Ok(QueryExecutionResult {
        payload,
        elapsed_ms: start.elapsed().as_millis() as u64,
        warnings: Vec::new(),
    })
}

async fn execute_pg_simple_with_meta(
    client: &Client,
    sql: &str,
    columns: Vec<ColumnMeta>,
    max_rows: usize,
    start: Instant,
) -> DbResult<QueryExecutionResult> {
    let mut res = execute_pg_simple(client, sql, max_rows, start).await?;
    if let QueryPayload::Tabular {
        columns: ref mut cols,
        ..
    } = res.payload
    {
        if cols.len() == columns.len() || cols.is_empty() {
            *cols = columns;
        }
    }
    Ok(res)
}

fn map_pg_error(err: tokio_postgres::Error) -> DbError {
    if let Some(db_err) = err.as_db_error() {
        DbError::QueryError {
            message: db_err.message().to_string(),
            code: Some(db_err.code().code().to_string()),
            position: db_err.position().map(|p| match p {
                tokio_postgres::error::ErrorPosition::Original(pos) => *pos,
                tokio_postgres::error::ErrorPosition::Internal { position, .. } => *position,
            }),
        }
    } else {
        DbError::query(err.to_string())
    }
}
