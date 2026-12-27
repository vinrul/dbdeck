use std::collections::BTreeMap;
use std::sync::{Arc, Mutex as StdMutex};
use std::time::Instant;

use async_trait::async_trait;
use dbdeck_core::{
    AccessMode, CellValue, ColumnMeta, ConnectionConfig, DatabaseDriver, DatabaseSession, DbError,
    DbResult, DriverCapabilities, EngineKind, IsolationLevel, QueryExecutionResult, QueryLanguage,
    QueryPayload, SchemaNode, SchemaNodeKind, SslMode, TableColumnInfo, TableDetails,
    TransactionStatus,
};
use redis::aio::MultiplexedConnection;
use redis::Value as RedisValue;
use tokio::sync::Mutex as TokioMutex;

pub struct RedisDriver;

impl RedisDriver {
    pub fn new() -> Self {
        Self
    }
}

impl Default for RedisDriver {
    fn default() -> Self {
        Self::new()
    }
}

#[async_trait]
impl DatabaseDriver for RedisDriver {
    fn kind(&self) -> EngineKind {
        EngineKind::Redis
    }

    fn capabilities(&self) -> DriverCapabilities {
        DriverCapabilities {
            query_language: QueryLanguage::Command,
            supports_transactions: false,
            supports_savepoints: false,
            supports_schemas: false,
            supports_explain: false,
            supports_ssh_tunnel: true,
            supports_tls: true,
            supports_cancel: false,
            supports_foreign_keys: false,
            supports_triggers: false,
            supports_partitions: false,
        }
    }

    async fn connect(
        &self,
        config: &ConnectionConfig,
        resolved_host: Option<&str>,
        resolved_port: Option<u16>,
    ) -> DbResult<Box<dyn DatabaseSession>> {
        let host = resolved_host
            .unwrap_or_else(|| config.effective_host())
            .trim()
            .to_string();
        let port = resolved_port.unwrap_or_else(|| {
            let p = config.effective_port();
            if p == 0 { 6379 } else { p }
        });

        let db_index: i64 = config
            .database
            .as_deref()
            .map(str::trim)
            .and_then(|s| s.strip_prefix("db").or(Some(s)))
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(0);

        let use_tls = matches!(config.ssl_mode, SslMode::Require | SslMode::VerifyFull);
        let scheme = if use_tls { "rediss" } else { "redis" };

        let auth_part = match (
            config.username.as_deref().filter(|u| !u.trim().is_empty()),
            config.password.as_deref().filter(|p| !p.is_empty()),
        ) {
            (Some(u), Some(p)) => format!("{}:{}@", url_encode(u), url_encode(p)),
            (None, Some(p)) => format!(":{}@", url_encode(p)),
            (Some(u), None) => format!("{}@", url_encode(u)),
            (None, None) => String::new(),
        };

        let url = format!("{scheme}://{auth_part}{host}:{port}/{db_index}");
        let client = redis::Client::open(url)
            .map_err(|e| DbError::ConnectionFailed(format!("Invalid Redis configuration: {e}")))?;

        let timeout = std::time::Duration::from_secs(config.connect_timeout_secs.max(5));
        let conn = tokio::time::timeout(timeout, client.get_multiplexed_async_connection())
            .await
            .map_err(|_| DbError::ConnectionFailed("Redis connection timed out".to_string()))?
            .map_err(|e| DbError::ConnectionFailed(format!("Redis connect failed: {e}")))?;

        Ok(Box::new(RedisSession {
            conn: Arc::new(TokioMutex::new(conn)),
            db_index: Arc::new(StdMutex::new(db_index)),
            access_mode: Arc::new(StdMutex::new(config.access_mode)),
            capabilities: self.capabilities(),
        }))
    }
}

struct RedisSession {
    conn: Arc<TokioMutex<MultiplexedConnection>>,
    db_index: Arc<StdMutex<i64>>,
    access_mode: Arc<StdMutex<AccessMode>>,
    capabilities: DriverCapabilities,
}

impl RedisSession {
    fn current_db_index(&self) -> i64 {
        self.db_index.lock().map(|g| *g).unwrap_or(0)
    }

    fn set_db_index(&self, idx: i64) {
        if let Ok(mut g) = self.db_index.lock() {
            *g = idx;
        }
    }
    async fn run_raw(&self, args: &[String]) -> DbResult<RedisValue> {
        if args.is_empty() {
            return Err(DbError::query("Redis command is empty"));
        }
        let mut cmd = redis::cmd(&args[0]);
        for arg in &args[1..] {
            cmd.arg(arg);
        }
        let mut conn = self.conn.lock().await;
        cmd.query_async::<RedisValue>(&mut *conn)
            .await
            .map_err(|e| DbError::query(format!("Redis error: {e}")))
    }

    async fn scan_keys(&self, pattern: &str, max_keys: usize) -> DbResult<Vec<String>> {
        let mut cursor: u64 = 0;
        let mut keys = Vec::new();
        let mut iterations = 0usize;

        loop {
            let mut cmd = redis::cmd("SCAN");
            cmd.arg(cursor).arg("MATCH").arg(pattern).arg("COUNT").arg(200);
            let val: RedisValue = {
                let mut conn = self.conn.lock().await;
                cmd.query_async(&mut *conn)
                    .await
                    .map_err(|e| DbError::query(format!("Redis SCAN failed: {e}")))?
            };

            if let RedisValue::Array(parts) = val {
                if parts.len() >= 2 {
                    cursor = redis_value_to_string(&parts[0]).parse::<u64>().unwrap_or(0);
                    if let RedisValue::Array(batch) = &parts[1] {
                        for k in batch {
                            keys.push(redis_value_to_string(k));
                            if keys.len() >= max_keys {
                                break;
                            }
                        }
                    }
                } else {
                    break;
                }
            } else {
                break;
            }

            iterations += 1;
            if cursor == 0 || keys.len() >= max_keys || iterations >= 25 {
                break;
            }
        }
        keys.sort();
        Ok(keys)
    }

    async fn fetch_key_row(&self, key: &str) -> Vec<CellValue> {
        let key_type = self
            .run_raw(&["TYPE".to_string(), key.to_string()])
            .await
            .map(|v| redis_value_to_string(&v))
            .unwrap_or_else(|_| "unknown".to_string());

        let ttl = self
            .run_raw(&["TTL".to_string(), key.to_string()])
            .await
            .map(|v| match v {
                RedisValue::Int(i) => i,
                _ => -1,
            })
            .unwrap_or(-1);

        let value_cell = match key_type.as_str() {
            "string" => match self.run_raw(&["GET".to_string(), key.to_string()]).await {
                Ok(v) => {
                    let s = redis_value_to_string(&v);
                    let tr = s.trim();
                    if (tr.starts_with('{') && tr.ends_with('}'))
                        || (tr.starts_with('[') && tr.ends_with(']'))
                    {
                        CellValue::Json(s)
                    } else {
                        CellValue::Text(s)
                    }
                }
                Err(e) => CellValue::Text(format!("<error: {e}>")),
            },
            "hash" => match self.run_raw(&["HGETALL".to_string(), key.to_string()]).await {
                Ok(v) => CellValue::Json(redis_pairs_to_json(&v)),
                Err(e) => CellValue::Text(format!("<error: {e}>")),
            },
            "list" => match self
                .run_raw(&[
                    "LRANGE".to_string(),
                    key.to_string(),
                    "0".to_string(),
                    "49".to_string(),
                ])
                .await
            {
                Ok(v) => CellValue::Json(redis_array_to_json(&v)),
                Err(e) => CellValue::Text(format!("<error: {e}>")),
            },
            "set" => match self.run_raw(&["SMEMBERS".to_string(), key.to_string()]).await {
                Ok(v) => CellValue::Json(redis_array_to_json(&v)),
                Err(e) => CellValue::Text(format!("<error: {e}>")),
            },
            "zset" => match self
                .run_raw(&[
                    "ZRANGE".to_string(),
                    key.to_string(),
                    "0".to_string(),
                    "99".to_string(),
                    "WITHSCORES".to_string(),
                ])
                .await
            {
                Ok(v) => CellValue::Json(redis_pairs_to_json(&v)),
                Err(e) => CellValue::Text(format!("<error: {e}>")),
            },
            "stream" => match self
                .run_raw(&[
                    "XRANGE".to_string(),
                    key.to_string(),
                    "-".to_string(),
                    "+".to_string(),
                    "COUNT".to_string(),
                    "25".to_string(),
                ])
                .await
            {
                Ok(v) => CellValue::Json(redis_value_to_string(&v)),
                Err(e) => CellValue::Text(format!("<error: {e}>")),
            },
            _ => CellValue::Text(format!("<{key_type}>")),
        };

        vec![
            CellValue::Text(key.to_string()),
            CellValue::Text(key_type),
            CellValue::Int(ttl),
            value_cell,
        ]
    }
}

#[async_trait]
impl DatabaseSession for RedisSession {
    fn kind(&self) -> EngineKind {
        EngineKind::Redis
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
        if let Ok(mut guard) = self.access_mode.lock() {
            *guard = mode;
        }
        Ok(mode)
    }

    async fn ping(&self) -> DbResult<u64> {
        let start = Instant::now();
        self.run_raw(&["PING".to_string()]).await?;
        Ok(start.elapsed().as_millis() as u64)
    }

    async fn execute(&self, query: &str, max_rows: usize) -> DbResult<QueryExecutionResult> {
        let trimmed = normalize_redis_command(query);
        if trimmed.is_empty() {
            return Err(DbError::query("Redis command is empty"));
        }

        let current_mode = self.access_mode().await;
        dbdeck_sql::enforce_access_mode(trimmed, EngineKind::Redis, current_mode)?;

        let args = tokenize_redis_command(trimmed)?;
        let start = Instant::now();
        let val = self.run_raw(&args).await?;
        let elapsed_ms = start.elapsed().as_millis() as u64;

        let cmd_upper = args[0].to_uppercase();
        if cmd_upper == "SELECT" {
            if let Some(idx) = args.get(1).and_then(|s| s.parse::<i64>().ok()) {
                self.set_db_index(idx);
            }
        }
        let payload = format_redis_result(&cmd_upper, val, max_rows.max(1));

        Ok(QueryExecutionResult {
            payload,
            elapsed_ms,
            warnings: Vec::new(),
        })
    }

    async fn list_schema_tree(&self) -> DbResult<Vec<SchemaNode>> {
        let active_db_idx = self.current_db_index();
        let active_db_name = format!("db{active_db_idx}");
        let dbsize = self
            .run_raw(&["DBSIZE".to_string()])
            .await
            .ok()
            .and_then(|v| match v {
                RedisValue::Int(n) => u64::try_from(n).ok(),
                _ => None,
            });

        // Discover all populated Redis databases from INFO keyspace (e.g. db0:keys=12,...)
        let mut keyspace_dbs: BTreeMap<i64, u64> = BTreeMap::new();
        if let Ok(info_val) = self
            .run_raw(&["INFO".to_string(), "keyspace".to_string()])
            .await
        {
            let info_text = redis_value_to_string(&info_val);
            for line in info_text.lines() {
                let trimmed = line.trim();
                if let Some(rest) = trimmed.strip_prefix("db") {
                    if let Some((idx_str, stats)) = rest.split_once(':') {
                        if let Ok(idx) = idx_str.parse::<i64>() {
                            let keys_count = stats
                                .split(',')
                                .find_map(|part| part.strip_prefix("keys="))
                                .and_then(|v| v.parse::<u64>().ok())
                                .unwrap_or(0);
                            keyspace_dbs.insert(idx, keys_count);
                        }
                    }
                }
            }
        }
        keyspace_dbs
            .entry(active_db_idx)
            .or_insert_with(|| dbsize.unwrap_or(0));

        // Safe SCAN sample to discover key namespace prefixes (e.g. `user:*`, `session:*`)
        let sample_keys = self.scan_keys("*", 400).await.unwrap_or_default();
        let mut prefix_counts: BTreeMap<String, u64> = BTreeMap::new();
        for k in &sample_keys {
            if let Some((prefix, _)) = k.split_once(':') {
                if !prefix.is_empty() {
                    *prefix_counts.entry(format!("{prefix}:*")).or_insert(0) += 1;
                }
            }
        }

        let mut active_children = vec![SchemaNode {
            id: format!("{active_db_name}.table.*"),
            name: "*".to_string(),
            schema: Some(active_db_name.clone()),
            kind: SchemaNodeKind::Table,
            row_count_estimate: dbsize.or(Some(sample_keys.len() as u64)),
            children: Vec::new(),
        }];

        for (prefix, count) in prefix_counts.into_iter().take(50) {
            active_children.push(SchemaNode {
                id: format!("{active_db_name}.table.{prefix}"),
                name: prefix,
                schema: Some(active_db_name.clone()),
                kind: SchemaNodeKind::Table,
                row_count_estimate: Some(count),
                children: Vec::new(),
            });
        }

        let mut roots = Vec::new();
        for (idx, count) in keyspace_dbs {
            let db_label = format!("db{idx}");
            let children = if idx == active_db_idx {
                active_children.clone()
            } else {
                vec![SchemaNode {
                    id: format!("{db_label}.table.*"),
                    name: "*".to_string(),
                    schema: Some(db_label.clone()),
                    kind: SchemaNodeKind::Table,
                    row_count_estimate: Some(count),
                    children: Vec::new(),
                }]
            };
            roots.push(SchemaNode {
                id: format!("db.{db_label}"),
                name: db_label.clone(),
                schema: Some(db_label),
                kind: SchemaNodeKind::Database,
                row_count_estimate: Some(count),
                children,
            });
        }

        // Loaded Redis Modules (e.g. ReJSON, search, bf, timeseries)
        if let Ok(mod_val) = self
            .run_raw(&["MODULE".to_string(), "LIST".to_string()])
            .await
        {
            let modules = parse_redis_module_names(&mod_val);
            if !modules.is_empty() {
                roots.push(SchemaNode {
                    id: "folder.modules".to_string(),
                    name: "Modules".to_string(),
                    schema: None,
                    kind: SchemaNodeKind::Folder,
                    row_count_estimate: None,
                    children: modules
                        .into_iter()
                        .map(|m| SchemaNode {
                            id: format!("module.{m}"),
                            name: m,
                            schema: None,
                            kind: SchemaNodeKind::Module,
                            row_count_estimate: None,
                            children: Vec::new(),
                        })
                        .collect(),
                });
            }
        }

        // Redis 7+ Server-Side Lua Functions (`FUNCTION LIST`)
        if let Ok(fn_val) = self
            .run_raw(&["FUNCTION".to_string(), "LIST".to_string()])
            .await
        {
            let funcs = parse_redis_function_names(&fn_val);
            if !funcs.is_empty() {
                roots.push(SchemaNode {
                    id: "folder.functions".to_string(),
                    name: "Functions".to_string(),
                    schema: None,
                    kind: SchemaNodeKind::Folder,
                    row_count_estimate: None,
                    children: funcs
                        .into_iter()
                        .map(|f| SchemaNode {
                            id: format!("redis_fn.{f}"),
                            name: f,
                            schema: None,
                            kind: SchemaNodeKind::Function,
                            row_count_estimate: None,
                            children: Vec::new(),
                        })
                        .collect(),
                });
            }
        }

        Ok(roots)
    }

    async fn describe_table(&self, schema: Option<&str>, table: &str) -> DbResult<TableDetails> {
        Ok(TableDetails {
            schema: schema
                .map(ToOwned::to_owned)
                .or_else(|| Some(format!("db{}", self.current_db_index()))),
            name: table.to_string(),
            columns: vec![
                TableColumnInfo {
                    name: "key".to_string(),
                    data_type: "STRING".to_string(),
                    nullable: false,
                    default_value: None,
                    is_primary_key: true,
                    extra: Some("Redis Key".to_string()),
                    comment: None,
                },
                TableColumnInfo {
                    name: "type".to_string(),
                    data_type: "REDIS_TYPE".to_string(),
                    nullable: false,
                    default_value: None,
                    is_primary_key: false,
                    extra: None,
                    comment: None,
                },
                TableColumnInfo {
                    name: "ttl".to_string(),
                    data_type: "INTEGER".to_string(),
                    nullable: false,
                    default_value: Some("-1".to_string()),
                    is_primary_key: false,
                    extra: Some("Seconds (-1 = no expiry)".to_string()),
                    comment: None,
                },
                TableColumnInfo {
                    name: "value".to_string(),
                    data_type: "JSON/TEXT".to_string(),
                    nullable: true,
                    default_value: None,
                    is_primary_key: false,
                    extra: None,
                    comment: None,
                },
            ],
            indexes: Vec::new(),
            foreign_keys: Vec::new(),
            constraints: Vec::new(),
            triggers: Vec::new(),
            partitions: Vec::new(),
            ddl: Some(format!(
                "-- Redis Keyspace Pattern: {table}\n-- Run commands like: GET <key>, HGETALL <key>, SET <key> <value>, TTL <key>"
            )),
            table_comment: Some("Redis Keyspace".to_string()),
        })
    }

    async fn preview_table(
        &self,
        schema: Option<&str>,
        table: &str,
        limit: usize,
        offset: usize,
    ) -> DbResult<QueryExecutionResult> {
        let start = Instant::now();
        if let Some(s) = schema {
            if let Some(idx) = s
                .trim()
                .strip_prefix("db")
                .and_then(|rest| rest.parse::<i64>().ok())
            {
                if idx != self.current_db_index() {
                    let _ = self
                        .run_raw(&["SELECT".to_string(), idx.to_string()])
                        .await;
                    self.set_db_index(idx);
                }
            }
        }
        let pattern = if table.trim().is_empty() || table.trim() == "*" {
            "*".to_string()
        } else if table.contains('*') {
            table.trim().to_string()
        } else {
            format!("{}*", table.trim())
        };

        let needed = (offset + limit).min(2000).max(limit);
        let keys = self.scan_keys(&pattern, needed + 1).await?;
        let truncated = keys.len() > offset + limit;

        let page_keys: Vec<String> = keys.into_iter().skip(offset).take(limit).collect();
        let mut rows = Vec::with_capacity(page_keys.len());
        for key in &page_keys {
            rows.push(self.fetch_key_row(key).await);
        }

        Ok(QueryExecutionResult {
            payload: QueryPayload::Tabular {
                columns: vec![
                    ColumnMeta {
                        name: "key".to_string(),
                        data_type: "STRING".to_string(),
                        nullable: Some(false),
                    },
                    ColumnMeta {
                        name: "type".to_string(),
                        data_type: "REDIS_TYPE".to_string(),
                        nullable: Some(false),
                    },
                    ColumnMeta {
                        name: "ttl".to_string(),
                        data_type: "INTEGER".to_string(),
                        nullable: Some(false),
                    },
                    ColumnMeta {
                        name: "value".to_string(),
                        data_type: "JSON/TEXT".to_string(),
                        nullable: Some(true),
                    },
                ],
                rows,
                truncated,
                total_hint: None,
            },
            elapsed_ms: start.elapsed().as_millis() as u64,
            warnings: Vec::new(),
        })
    }

    async fn begin_transaction(&self, _isolation: IsolationLevel) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "Redis uses atomic commands / MULTI-EXEC pipelines rather than SQL transactions."
                .to_string(),
        ))
    }

    async fn commit_transaction(&self) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "No SQL transaction active on Redis.".to_string(),
        ))
    }

    async fn rollback_transaction(&self) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "No SQL transaction active on Redis.".to_string(),
        ))
    }

    async fn create_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "Savepoints are not supported on Redis.".to_string(),
        ))
    }

    async fn rollback_to_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "Savepoints are not supported on Redis.".to_string(),
        ))
    }

    async fn release_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "Savepoints are not supported on Redis.".to_string(),
        ))
    }

    async fn transaction_status(&self) -> TransactionStatus {
        TransactionStatus::inactive()
    }

    async fn close(&self) -> DbResult<()> {
        Ok(())
    }
}

/// Parses a Redis CLI-style command respecting single & double quotes and backslash escapes.
pub fn tokenize_redis_command(input: &str) -> DbResult<Vec<String>> {
    let mut args = Vec::new();
    let mut current = String::new();
    let mut in_single = false;
    let mut in_double = false;
    let mut escape = false;
    let mut has_token = false;

    for ch in input.chars() {
        if escape {
            current.push(ch);
            escape = false;
            has_token = true;
            continue;
        }
        if ch == '\\' && !in_single {
            escape = true;
            continue;
        }
        if ch == '\'' && !in_double {
            in_single = !in_single;
            has_token = true;
            continue;
        }
        if ch == '"' && !in_single {
            in_double = !in_double;
            has_token = true;
            continue;
        }
        if ch.is_whitespace() && !in_single && !in_double {
            if has_token {
                args.push(std::mem::take(&mut current));
                has_token = false;
            }
            continue;
        }
        current.push(ch);
        has_token = true;
    }

    if in_single || in_double {
        return Err(DbError::query("Unterminated quote in Redis command"));
    }
    if has_token {
        args.push(current);
    }
    if args.is_empty() {
        return Err(DbError::query("Redis command is empty"));
    }
    Ok(args)
}

fn normalize_redis_command(query: &str) -> &str {
    query.trim().trim_end_matches(';').trim()
}

fn col_meta(name: &str, data_type: &str) -> ColumnMeta {
    ColumnMeta {
        name: name.to_string(),
        data_type: data_type.to_string(),
        nullable: None,
    }
}

fn format_redis_result(cmd: &str, val: RedisValue, max_rows: usize) -> QueryPayload {
    match val {
        RedisValue::Nil => QueryPayload::Tabular {
            columns: vec![col_meta("result", "NIL")],
            rows: vec![vec![CellValue::Null]],
            truncated: false,
            total_hint: Some(1),
        },
        RedisValue::Int(i) => QueryPayload::Tabular {
            columns: vec![col_meta("result", "INTEGER")],
            rows: vec![vec![CellValue::Int(i)]],
            truncated: false,
            total_hint: Some(1),
        },
        RedisValue::Okay => QueryPayload::CommandResult {
            affected_rows: 1,
            message: "OK".to_string(),
        },
        RedisValue::SimpleString(s) => QueryPayload::Tabular {
            columns: vec![col_meta("result", "STRING")],
            rows: vec![vec![CellValue::Text(s)]],
            truncated: false,
            total_hint: Some(1),
        },
        RedisValue::BulkString(bytes) => {
            let s = String::from_utf8_lossy(&bytes).to_string();
            if cmd == "INFO" {
                let mut rows = Vec::new();
                for line in s.lines() {
                    let l = line.trim();
                    if l.is_empty() || l.starts_with('#') {
                        continue;
                    }
                    if let Some((k, v)) = l.split_once(':') {
                        rows.push(vec![
                            CellValue::Text(k.to_string()),
                            CellValue::Text(v.to_string()),
                        ]);
                    }
                }
                let count = rows.len() as u64;
                return QueryPayload::Tabular {
                    columns: vec![col_meta("property", "TEXT"), col_meta("value", "TEXT")],
                    rows,
                    truncated: false,
                    total_hint: Some(count),
                };
            }
            let tr = s.trim();
            let cell = if (tr.starts_with('{') && tr.ends_with('}'))
                || (tr.starts_with('[') && tr.ends_with(']'))
            {
                CellValue::Json(s)
            } else {
                CellValue::Text(s)
            };
            QueryPayload::Tabular {
                columns: vec![col_meta("value", "STRING")],
                rows: vec![vec![cell]],
                truncated: false,
                total_hint: Some(1),
            }
        }
        RedisValue::Array(items) => {
            if cmd == "SCAN" && items.len() == 2 {
                let next_cursor = redis_value_to_string(&items[0]);
                if let RedisValue::Array(keys) = &items[1] {
                    if keys.is_empty() {
                        return QueryPayload::CommandResult {
                            affected_rows: 0,
                            message: format!(
                                "SCAN complete (next cursor: {next_cursor}) — 0 matching keys"
                            ),
                        };
                    }
                    let total_keys = keys.len() as u64;
                    let truncated = keys.len() > max_rows;
                    let rows = keys
                        .iter()
                        .take(max_rows)
                        .map(|k| {
                            vec![
                                CellValue::Text(next_cursor.clone()),
                                CellValue::Text(redis_value_to_string(k)),
                            ]
                        })
                        .collect();
                    return QueryPayload::Tabular {
                        columns: vec![
                            col_meta("next_cursor", "STRING"),
                            col_meta("key", "STRING"),
                        ],
                        rows,
                        truncated,
                        total_hint: Some(total_keys),
                    };
                }
            }
            if cmd == "HGETALL" && items.len() % 2 == 0 {
                let total_pairs = (items.len() / 2) as u64;
                let mut rows = Vec::new();
                for pair in items.chunks_exact(2).take(max_rows) {
                    rows.push(vec![
                        CellValue::Text(redis_value_to_string(&pair[0])),
                        CellValue::Text(redis_value_to_string(&pair[1])),
                    ]);
                }
                return QueryPayload::Tabular {
                    columns: vec![col_meta("field", "STRING"), col_meta("value", "STRING")],
                    rows,
                    truncated: items.len() / 2 > max_rows,
                    total_hint: Some(total_pairs),
                };
            }
            let total_items = items.len() as u64;
            let truncated = items.len() > max_rows;
            let rows: Vec<Vec<CellValue>> = items
                .into_iter()
                .take(max_rows)
                .enumerate()
                .map(|(i, item)| {
                    vec![
                        CellValue::Int(i as i64),
                        CellValue::Text(redis_value_to_string(&item)),
                    ]
                })
                .collect();
            QueryPayload::Tabular {
                columns: vec![col_meta("index", "INTEGER"), col_meta("value", "STRING")],
                rows,
                truncated,
                total_hint: Some(total_items),
            }
        }
        RedisValue::Map(entries) => {
            let total_entries = entries.len() as u64;
            let truncated = entries.len() > max_rows;
            let rows = entries
                .into_iter()
                .take(max_rows)
                .map(|(k, v)| {
                    vec![
                        CellValue::Text(redis_value_to_string(&k)),
                        CellValue::Text(redis_value_to_string(&v)),
                    ]
                })
                .collect();
            QueryPayload::Tabular {
                columns: vec![col_meta("field", "STRING"), col_meta("value", "STRING")],
                rows,
                truncated,
                total_hint: Some(total_entries),
            }
        }
        other => QueryPayload::Tabular {
            columns: vec![col_meta("result", "TEXT")],
            rows: vec![vec![CellValue::Text(redis_value_to_string(&other))]],
            truncated: false,
            total_hint: Some(1),
        },
    }
}

fn redis_value_to_string(v: &RedisValue) -> String {
    match v {
        RedisValue::Nil => "NULL".to_string(),
        RedisValue::Int(i) => i.to_string(),
        RedisValue::Double(f) => f.to_string(),
        RedisValue::Boolean(b) => b.to_string(),
        RedisValue::Okay => "OK".to_string(),
        RedisValue::SimpleString(s) => s.clone(),
        RedisValue::BulkString(b) => String::from_utf8_lossy(b).to_string(),
        RedisValue::Array(arr) => {
            let elems: Vec<String> = arr.iter().map(redis_value_to_string).collect();
            serde_json::to_string(&elems).unwrap_or_else(|_| format!("{elems:?}"))
        }
        RedisValue::Set(arr) => {
            let elems: Vec<String> = arr.iter().map(redis_value_to_string).collect();
            serde_json::to_string(&elems).unwrap_or_else(|_| format!("{elems:?}"))
        }
        other => format!("{other:?}"),
    }
}

fn redis_pairs_to_json(v: &RedisValue) -> String {
    let mut map = serde_json::Map::new();
    match v {
        RedisValue::Array(arr) => {
            for pair in arr.chunks_exact(2) {
                map.insert(
                    redis_value_to_string(&pair[0]),
                    serde_json::Value::String(redis_value_to_string(&pair[1])),
                );
            }
        }
        RedisValue::Map(entries) => {
            for (k, val) in entries {
                map.insert(
                    redis_value_to_string(k),
                    serde_json::Value::String(redis_value_to_string(val)),
                );
            }
        }
        _ => {}
    }
    serde_json::to_string(&serde_json::Value::Object(map)).unwrap_or_else(|_| "{}".to_string())
}

fn redis_array_to_json(v: &RedisValue) -> String {
    match v {
        RedisValue::Array(arr) | RedisValue::Set(arr) => {
            let vals: Vec<serde_json::Value> = arr
                .iter()
                .map(|x| serde_json::Value::String(redis_value_to_string(x)))
                .collect();
            serde_json::to_string(&serde_json::Value::Array(vals))
                .unwrap_or_else(|_| "[]".to_string())
        }
        _ => "[]".to_string(),
    }
}

fn url_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            use std::fmt::Write;
            let _ = write!(&mut out, "%{b:02X}");
        }
    }
    out
}

fn parse_redis_module_names(val: &RedisValue) -> Vec<String> {
    let mut out = Vec::new();
    let RedisValue::Array(items) = val else {
        return out;
    };
    for item in items {
        let mut name: Option<String> = None;
        let mut ver: Option<String> = None;
        match item {
            RedisValue::Array(fields) => {
                for pair in fields.chunks_exact(2) {
                    let k = redis_value_to_string(&pair[0]).to_lowercase();
                    let v = redis_value_to_string(&pair[1]);
                    if k == "name" {
                        name = Some(v);
                    } else if k == "ver" {
                        ver = Some(v);
                    }
                }
            }
            RedisValue::Map(entries) => {
                for (k_val, v_val) in entries {
                    let k = redis_value_to_string(k_val).to_lowercase();
                    let v = redis_value_to_string(v_val);
                    if k == "name" {
                        name = Some(v);
                    } else if k == "ver" {
                        ver = Some(v);
                    }
                }
            }
            _ => {}
        }
        if let Some(n) = name {
            if let Some(v) = ver {
                out.push(format!("{n} (v{v})"));
            } else {
                out.push(n);
            }
        }
    }
    out.sort();
    out
}

fn parse_redis_function_names(val: &RedisValue) -> Vec<String> {
    let mut out = Vec::new();
    let RedisValue::Array(libs) = val else {
        return out;
    };
    for lib in libs {
        let mut lib_name = String::new();
        let mut fn_names = Vec::new();
        let pairs: Vec<(String, &RedisValue)> = match lib {
            RedisValue::Array(fields) => fields
                .chunks_exact(2)
                .map(|p| (redis_value_to_string(&p[0]).to_lowercase(), &p[1]))
                .collect(),
            RedisValue::Map(entries) => entries
                .iter()
                .map(|(k, v)| (redis_value_to_string(k).to_lowercase(), v))
                .collect(),
            _ => Vec::new(),
        };
        for (k, v) in pairs {
            if k == "library_name" {
                lib_name = redis_value_to_string(v);
            } else if k == "functions" {
                if let RedisValue::Array(fns) = v {
                    for f in fns {
                        let f_pairs: Vec<(String, String)> = match f {
                            RedisValue::Array(ff) => ff
                                .chunks_exact(2)
                                .map(|p| {
                                    (
                                        redis_value_to_string(&p[0]).to_lowercase(),
                                        redis_value_to_string(&p[1]),
                                    )
                                })
                                .collect(),
                            RedisValue::Map(mm) => mm
                                .iter()
                                .map(|(fk, fv)| {
                                    (
                                        redis_value_to_string(fk).to_lowercase(),
                                        redis_value_to_string(fv),
                                    )
                                })
                                .collect(),
                            _ => Vec::new(),
                        };
                        for (fk, fv) in f_pairs {
                            if fk == "name" && !fv.is_empty() {
                                fn_names.push(fv);
                            }
                        }
                    }
                }
            }
        }
        if fn_names.is_empty() && !lib_name.is_empty() {
            out.push(lib_name);
        } else {
            for f in fn_names {
                if lib_name.is_empty() {
                    out.push(f);
                } else {
                    out.push(format!("{lib_name}.{f}"));
                }
            }
        }
    }
    out.sort();
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redis_tokenizer_handles_quotes_and_spaces() {
        let args = tokenize_redis_command(r#"SET "user:100" '{"name": "Budi"}' EX 60"#)
            .expect("tokenize");
        assert_eq!(
            args,
            vec!["SET", "user:100", r#"{"name": "Budi"}"#, "EX", "60"]
        );
    }

    #[test]
    fn redis_normalizer_strips_trailing_semicolons() {
        let normalized = normalize_redis_command("  SCAN 0 MATCH * COUNT 100;  ");
        assert_eq!(normalized, "SCAN 0 MATCH * COUNT 100");
        let args = tokenize_redis_command(normalized).expect("tokenize");
        assert_eq!(args, vec!["SCAN", "0", "MATCH", "*", "COUNT", "100"]);
    }

    #[test]
    fn redis_scan_formatter_unpacks_keys_and_handles_empty() {
        let empty = RedisValue::Array(vec![
            RedisValue::BulkString(b"0".to_vec()),
            RedisValue::Array(vec![]),
        ]);
        match format_redis_result("SCAN", empty, 100) {
            QueryPayload::CommandResult { message, .. } => {
                assert!(message.contains("0 matching keys"));
            }
            other => panic!("expected CommandResult, got {other:?}"),
        }

        let non_empty = RedisValue::Array(vec![
            RedisValue::BulkString(b"42".to_vec()),
            RedisValue::Array(vec![
                RedisValue::BulkString(b"session:1".to_vec()),
                RedisValue::BulkString(b"user:2".to_vec()),
            ]),
        ]);
        match format_redis_result("SCAN", non_empty, 100) {
            QueryPayload::Tabular { columns, rows, .. } => {
                assert_eq!(columns[0].name, "next_cursor");
                assert_eq!(columns[1].name, "key");
                assert_eq!(rows.len(), 2);
            }
            other => panic!("expected Tabular, got {other:?}"),
        }
    }

    #[test]
    fn redis_access_mode_guardrails_work() {
        assert!(dbdeck_sql::enforce_access_mode("GET user:1", EngineKind::Redis, AccessMode::Read).is_ok());
        assert!(dbdeck_sql::enforce_access_mode("SET user:1 ok", EngineKind::Redis, AccessMode::Read).is_err());
        assert!(dbdeck_sql::enforce_access_mode("SET user:1 ok", EngineKind::Redis, AccessMode::ReadWrite).is_ok());
        assert!(dbdeck_sql::enforce_access_mode("FLUSHDB", EngineKind::Redis, AccessMode::ReadWrite).is_err());
        assert!(dbdeck_sql::enforce_access_mode("FLUSHDB", EngineKind::Redis, AccessMode::Full).is_ok());
    }
}
