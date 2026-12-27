use std::collections::{BTreeMap, BTreeSet};
use std::sync::{Arc, Mutex as StdMutex};
use std::time::Instant;

use async_trait::async_trait;
use dbdeck_core::{
    AccessMode, CellValue, ColumnMeta, ConnectionConfig, DatabaseDriver, DatabaseSession, DbError,
    DbResult, DriverCapabilities, EngineKind, IsolationLevel, QueryExecutionResult, QueryLanguage,
    QueryPayload, SchemaNode, SchemaNodeKind, SslMode, TableColumnInfo, TableDetails,
    TableIndexInfo, TransactionStatus,
};
use futures_util::TryStreamExt;
use mongodb::bson::{oid::ObjectId, Bson, Document, doc};
use mongodb::options::{
    ClientOptions, Credential, FindOptions, IndexOptions, ServerAddress, Tls, TlsOptions,
};
use mongodb::{Client, IndexModel};

pub struct MongoDbDriver;

impl MongoDbDriver {
    pub fn new() -> Self {
        Self
    }
}

impl Default for MongoDbDriver {
    fn default() -> Self {
        Self::new()
    }
}

#[async_trait]
impl DatabaseDriver for MongoDbDriver {
    fn kind(&self) -> EngineKind {
        EngineKind::MongoDb
    }

    fn capabilities(&self) -> DriverCapabilities {
        DriverCapabilities {
            query_language: QueryLanguage::DocumentJson,
            supports_transactions: false,
            supports_savepoints: false,
            supports_schemas: true,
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
        let timeout = std::time::Duration::from_secs(config.connect_timeout_secs.max(10));
        let default_db = config
            .database
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("admin")
            .to_string();

        let raw_host = config.host.as_deref().unwrap_or("127.0.0.1").trim();

        let mut opts = if resolved_host.is_none()
            && (raw_host.starts_with("mongodb://") || raw_host.starts_with("mongodb+srv://"))
        {
            ClientOptions::parse(raw_host)
                .await
                .map_err(|e| DbError::ConnectionFailed(format!("Invalid MongoDB URI: {e}")))?
        } else {
            let host = resolved_host
                .unwrap_or(raw_host)
                .trim()
                .to_string();
            let port = resolved_port.unwrap_or_else(|| {
                let p = config.effective_port();
                if p == 0 { 27017 } else { p }
            });
            let mut o = ClientOptions::builder()
                .hosts(vec![ServerAddress::Tcp {
                    host,
                    port: Some(port),
                }])
                .direct_connection(resolved_host.is_some())
                .build();
            o.default_database = Some(default_db.clone());
            o
        };

        opts.connect_timeout = Some(timeout);
        opts.server_selection_timeout = Some(timeout);

        if let Some(user) = config
            .username
            .as_deref()
            .map(str::trim)
            .filter(|u| !u.is_empty())
        {
            let auth_source = config
                .options
                .get("auth_source")
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| "admin".to_string());
            opts.credential = Some(
                Credential::builder()
                    .username(user.to_string())
                    .password(config.password.clone())
                    .source(auth_source)
                    .build(),
            );
        }

        if matches!(config.ssl_mode, SslMode::Require | SslMode::VerifyFull) {
            let tls_opts = TlsOptions::builder()
                .allow_invalid_certificates(config.ssl_mode != SslMode::VerifyFull)
                .build();
            opts.tls = Some(Tls::Enabled(tls_opts));
        }

        let client = Client::with_options(opts)
            .map_err(|e| DbError::ConnectionFailed(format!("MongoDB client init failed: {e}")))?;

        // Verify connectivity right away
        client
            .database(&default_db)
            .run_command(doc! { "ping": 1 })
            .await
            .map_err(|e| DbError::ConnectionFailed(format!("MongoDB ping failed: {e}")))?;

        Ok(Box::new(MongoDbSession {
            client,
            default_db: Arc::new(StdMutex::new(default_db)),
            access_mode: Arc::new(StdMutex::new(config.access_mode)),
            capabilities: self.capabilities(),
        }))
    }
}

struct MongoDbSession {
    client: Client,
    default_db: Arc<StdMutex<String>>,
    access_mode: Arc<StdMutex<AccessMode>>,
    capabilities: DriverCapabilities,
}

impl MongoDbSession {
    fn active_db_name(&self) -> String {
        self.default_db
            .lock()
            .map(|g| g.clone())
            .unwrap_or_else(|_| "admin".to_string())
    }

    fn set_active_db_name(&self, name: String) {
        if let Ok(mut g) = self.default_db.lock() {
            *g = name;
        }
    }
}

#[async_trait]
impl DatabaseSession for MongoDbSession {
    fn kind(&self) -> EngineKind {
        EngineKind::MongoDb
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
        let db_name = self.active_db_name();
        self.client
            .database(&db_name)
            .run_command(doc! { "ping": 1 })
            .await
            .map_err(|e| DbError::ConnectionFailed(e.to_string()))?;
        Ok(start.elapsed().as_millis() as u64)
    }

    async fn execute(&self, query: &str, max_rows: usize) -> DbResult<QueryExecutionResult> {
        let trimmed = query.trim().trim_end_matches(';').trim();
        if trimmed.is_empty() {
            return Err(DbError::query("MongoDB query is empty"));
        }

        let current_mode = self.access_mode().await;
        dbdeck_sql::enforce_access_mode(trimmed, EngineKind::MongoDb, current_mode)?;

        let start = Instant::now();
        let max_rows = max_rows.max(1);

        // 0. Database switch: `use <dbName>`
        if let Some(rest) = trimmed
            .strip_prefix("use ")
            .or_else(|| trimmed.strip_prefix("USE "))
        {
            let target_db = rest.trim().trim_matches('"').trim_matches('\'');
            if target_db.is_empty() {
                return Err(DbError::query("Database name is required for 'use <db>'"));
            }
            self.set_active_db_name(target_db.to_string());
            return Ok(QueryExecutionResult {
                payload: QueryPayload::CommandResult {
                    affected_rows: 0,
                    message: format!("Switched active database to \"{target_db}\""),
                },
                elapsed_ms: start.elapsed().as_millis() as u64,
                warnings: Vec::new(),
            });
        }

        let db_name = self.active_db_name();
        let db = self.client.database(&db_name);

        // 1. Raw JSON database command: e.g. `{"ping": 1}`, `{"dbStats": 1}`
        if trimmed.starts_with('{') {
            let doc_cmd = parse_json_to_doc(trimmed)?;
            let reply = db
                .run_command(doc_cmd)
                .await
                .map_err(|e| DbError::query(format!("MongoDB command failed: {e}")))?;
            return Ok(QueryExecutionResult {
                payload: docs_to_tabular(vec![reply], false),
                elapsed_ms: start.elapsed().as_millis() as u64,
                warnings: Vec::new(),
            });
        }

        // 2. Shell-like syntax: `db.createCollection("name")` or `db.<coll>.<op>(args...)`
        let parsed = parse_mongo_shell_call(trimmed)?;
        match parsed {
            MongoShellCall::CreateCollection(name) => {
                db.create_collection(&name)
                    .await
                    .map_err(|e| DbError::query(format!("createCollection failed: {e}")))?;
                Ok(QueryExecutionResult {
                    payload: QueryPayload::CommandResult {
                        affected_rows: 1,
                        message: format!("Collection \"{name}\" created"),
                    },
                    elapsed_ms: start.elapsed().as_millis() as u64,
                    warnings: Vec::new(),
                })
            }
            MongoShellCall::CollectionOp {
                collection,
                method,
                args_raw,
            } => {
                let coll = db.collection::<Document>(&collection);
                match method.as_str() {
                    "find" | "findone" => {
                        let args = if args_raw.trim().is_empty() {
                            Vec::new()
                        } else {
                            split_top_level_args(&args_raw)
                        };
                        let filter = args
                            .first()
                            .filter(|s| !s.trim().is_empty())
                            .map(|s| parse_json_to_doc(s))
                            .transpose()?
                            .unwrap_or_default();
                        let projection = args
                            .get(1)
                            .filter(|s| !s.trim().is_empty() && s.trim() != "{}")
                            .map(|s| parse_json_to_doc(s))
                            .transpose()?;
                        let sort = args
                            .get(2)
                            .filter(|s| !s.trim().is_empty() && s.trim() != "{}")
                            .map(|s| parse_json_to_doc(s))
                            .transpose()?;

                        let limit = if method == "findone" {
                            1
                        } else {
                            (max_rows + 1) as i64
                        };
                        let mut opts = FindOptions::builder().limit(limit).build();
                        opts.projection = projection;
                        opts.sort = sort;
                        let mut cursor = coll
                            .find(filter)
                            .with_options(opts)
                            .await
                            .map_err(|e| DbError::query(format!("MongoDB find failed: {e}")))?;
                        let mut docs = Vec::new();
                        while let Some(d) = cursor
                            .try_next()
                            .await
                            .map_err(|e| DbError::query(e.to_string()))?
                        {
                            docs.push(d);
                        }
                        let truncated = method != "findone" && docs.len() > max_rows;
                        if truncated {
                            docs.truncate(max_rows);
                        }
                        Ok(QueryExecutionResult {
                            payload: docs_to_tabular(docs, truncated),
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "aggregate" => {
                        let pipeline_val: serde_json::Value = serde_json::from_str(&args_raw)
                            .map_err(|e| {
                                DbError::query(format!("Invalid aggregate pipeline JSON: {e}"))
                            })?;
                        let stages = pipeline_val.as_array().ok_or_else(|| {
                            DbError::query("aggregate(...) requires a JSON array of stages")
                        })?;
                        let mut pipeline = Vec::with_capacity(stages.len());
                        for stage in stages {
                            let d = mongodb::bson::to_document(stage)
                                .map_err(|e| DbError::query(format!("Invalid stage BSON: {e}")))?;
                            pipeline.push(d);
                        }
                        let mut cursor = coll
                            .aggregate(pipeline)
                            .await
                            .map_err(|e| DbError::query(format!("aggregate failed: {e}")))?;
                        let mut docs = Vec::new();
                        let mut truncated = false;
                        while let Some(d) = cursor
                            .try_next()
                            .await
                            .map_err(|e| DbError::query(e.to_string()))?
                        {
                            if docs.len() >= max_rows {
                                truncated = true;
                                break;
                            }
                            docs.push(d);
                        }
                        Ok(QueryExecutionResult {
                            payload: docs_to_tabular(docs, truncated),
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "countdocuments" | "count" | "estimateddocumentcount" => {
                        let filter = if args_raw.trim().is_empty() {
                            Document::new()
                        } else {
                            parse_json_to_doc(&args_raw)?
                        };
                        let count = coll
                            .count_documents(filter)
                            .await
                            .map_err(|e| DbError::query(format!("countDocuments failed: {e}")))?;
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::Tabular {
                                columns: vec![ColumnMeta {
                                    name: "count".to_string(),
                                    data_type: "INT64".to_string(),
                                    nullable: Some(false),
                                }],
                                rows: vec![vec![CellValue::Int(count as i64)]],
                                truncated: false,
                                total_hint: Some(1),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "insertone" => {
                        let doc_val = parse_json_to_doc(&args_raw)?;
                        let res = coll
                            .insert_one(doc_val)
                            .await
                            .map_err(|e| DbError::query(format!("insertOne failed: {e}")))?;
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: 1,
                                message: format!("Inserted document _id={}", res.inserted_id),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "insertmany" => {
                        let arr_val: serde_json::Value = serde_json::from_str(&args_raw)
                            .map_err(|e| DbError::query(format!("Invalid JSON array: {e}")))?;
                        let arr = arr_val.as_array().ok_or_else(|| {
                            DbError::query("insertMany(...) requires a JSON array of documents")
                        })?;
                        let mut docs = Vec::with_capacity(arr.len());
                        for item in arr {
                            docs.push(
                                mongodb::bson::to_document(item)
                                    .map_err(|e| DbError::query(e.to_string()))?,
                            );
                        }
                        let res = coll
                            .insert_many(docs)
                            .await
                            .map_err(|e| DbError::query(format!("insertMany failed: {e}")))?;
                        let count = res.inserted_ids.len() as u64;
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: count,
                                message: format!("Inserted {count} document(s)"),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "updateone" | "updatemany" => {
                        let args = split_top_level_args(&args_raw);
                        if args.len() < 2 {
                            return Err(DbError::query(
                                "updateOne/updateMany requires (filterJson, updateJson)",
                            ));
                        }
                        let filter = parse_json_to_doc(&args[0])?;
                        let update = parse_json_to_doc(&args[1])?;
                        let mut res = if method == "updateone" {
                            coll.update_one(filter.clone(), update.clone()).await
                        } else {
                            coll.update_many(filter.clone(), update.clone()).await
                        }
                        .map_err(|e| DbError::query(format!("{method} failed: {e}")))?;
                        if res.matched_count == 0 {
                            if let Some(oid_filter) = with_object_id_fallback(&filter) {
                                res = if method == "updateone" {
                                    coll.update_one(oid_filter, update).await
                                } else {
                                    coll.update_many(oid_filter, update).await
                                }
                                .map_err(|e| DbError::query(format!("{method} failed: {e}")))?;
                            }
                        }
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: res.modified_count,
                                message: format!(
                                    "Matched {}, modified {} document(s)",
                                    res.matched_count, res.modified_count
                                ),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "replaceone" => {
                        let args = split_top_level_args(&args_raw);
                        if args.len() < 2 {
                            return Err(DbError::query(
                                "replaceOne requires (filterJson, replacementDocJson)",
                            ));
                        }
                        let filter = parse_json_to_doc(&args[0])?;
                        let mut replacement = parse_json_to_doc(&args[1])?;
                        replacement.remove("_id");
                        let mut res = coll
                            .replace_one(filter.clone(), replacement.clone())
                            .await
                            .map_err(|e| DbError::query(format!("replaceOne failed: {e}")))?;
                        if res.matched_count == 0 {
                            if let Some(oid_filter) = with_object_id_fallback(&filter) {
                                res = coll
                                    .replace_one(oid_filter, replacement)
                                    .await
                                    .map_err(|e| {
                                        DbError::query(format!("replaceOne failed: {e}"))
                                    })?;
                            }
                        }
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: res.modified_count,
                                message: format!(
                                    "Matched {}, replaced {} document(s)",
                                    res.matched_count, res.modified_count
                                ),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "deleteone" | "deletemany" => {
                        let filter = if args_raw.trim().is_empty() {
                            Document::new()
                        } else {
                            parse_json_to_doc(&args_raw)?
                        };
                        let mut res = if method == "deleteone" {
                            coll.delete_one(filter.clone()).await
                        } else {
                            coll.delete_many(filter.clone()).await
                        }
                        .map_err(|e| DbError::query(format!("{method} failed: {e}")))?;
                        if res.deleted_count == 0 {
                            if let Some(oid_filter) = with_object_id_fallback(&filter) {
                                res = if method == "deleteone" {
                                    coll.delete_one(oid_filter).await
                                } else {
                                    coll.delete_many(oid_filter).await
                                }
                                .map_err(|e| DbError::query(format!("{method} failed: {e}")))?;
                            }
                        }
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: res.deleted_count,
                                message: format!("Deleted {} document(s)", res.deleted_count),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "createindex" => {
                        let args = split_top_level_args(&args_raw);
                        if args.is_empty() {
                            return Err(DbError::query(
                                "createIndex requires (keysJson[, optionsJson])",
                            ));
                        }
                        let keys = parse_json_to_doc(&args[0])?;
                        let mut idx_opts = IndexOptions::default();
                        if let Some(raw_opts) = args.get(1).filter(|s| !s.trim().is_empty()) {
                            let opts_doc = parse_json_to_doc(raw_opts)?;
                            if let Ok(name) = opts_doc.get_str("name") {
                                idx_opts.name = Some(name.to_string());
                            }
                            if let Ok(unique) = opts_doc.get_bool("unique") {
                                idx_opts.unique = Some(unique);
                            }
                        }
                        let model = IndexModel::builder()
                            .keys(keys)
                            .options(idx_opts)
                            .build();
                        let created = coll
                            .create_index(model)
                            .await
                            .map_err(|e| DbError::query(format!("createIndex failed: {e}")))?;
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: 1,
                                message: format!("Created index \"{}\"", created.index_name),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "dropindex" => {
                        let name = args_raw.trim().trim_matches('"').trim_matches('\'');
                        if name.is_empty() {
                            return Err(DbError::query("dropIndex requires index name"));
                        }
                        coll.drop_index(name)
                            .await
                            .map_err(|e| DbError::query(format!("dropIndex failed: {e}")))?;
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: 1,
                                message: format!("Dropped index \"{name}\""),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "stats" => {
                        let reply = db
                            .run_command(doc! { "collStats": &collection })
                            .await
                            .map_err(|e| DbError::query(format!("collStats failed: {e}")))?;
                        Ok(QueryExecutionResult {
                            payload: docs_to_tabular(vec![reply], false),
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    "drop" => {
                        coll.drop()
                            .await
                            .map_err(|e| DbError::query(format!("drop failed: {e}")))?;
                        Ok(QueryExecutionResult {
                            payload: QueryPayload::CommandResult {
                                affected_rows: 1,
                                message: format!("Dropped collection \"{collection}\""),
                            },
                            elapsed_ms: start.elapsed().as_millis() as u64,
                            warnings: Vec::new(),
                        })
                    }
                    other => Err(DbError::query(format!(
                        "Unsupported MongoDB method '.{other}()'. Supported: find, findOne, aggregate, countDocuments, insertOne, insertMany, updateOne, updateMany, replaceOne, deleteOne, deleteMany, createIndex, dropIndex, stats, drop, or raw JSON runCommand."
                    ))),
                }
            }
        }
    }

    async fn list_schema_tree(&self) -> DbResult<Vec<SchemaNode>> {
        let active_db = self.active_db_name();
        let db_names = match self.client.list_database_names().await {
            Ok(names) if !names.is_empty() => names
                .into_iter()
                .filter(|n| n != "local" && n != "config")
                .collect::<Vec<_>>(),
            _ => vec![active_db],
        };

        let mut roots = Vec::new();
        for db_name in db_names {
            let db = self.client.database(&db_name);
            let mut children = Vec::new();
            if let Ok(mut cursor) = db.list_collections().await {
                while let Ok(Some(spec)) = cursor.try_next().await {
                    let coll = spec.name;
                    let is_view = matches!(
                        spec.collection_type,
                        mongodb::results::CollectionType::View
                    );
                    let est = if is_view {
                        None
                    } else {
                        db.collection::<Document>(&coll)
                            .estimated_document_count()
                            .await
                            .ok()
                    };
                    children.push(SchemaNode {
                        id: format!(
                            "{db_name}.{}.{coll}",
                            if is_view { "view" } else { "table" }
                        ),
                        name: coll,
                        schema: Some(db_name.clone()),
                        kind: if is_view {
                            SchemaNodeKind::View
                        } else {
                            SchemaNodeKind::Table
                        },
                        row_count_estimate: est,
                        children: Vec::new(),
                    });
                }
            } else {
                let coll_names = db.list_collection_names().await.unwrap_or_default();
                for coll in coll_names {
                    let est = db
                        .collection::<Document>(&coll)
                        .estimated_document_count()
                        .await
                        .ok();
                    children.push(SchemaNode {
                        id: format!("{db_name}.table.{coll}"),
                        name: coll,
                        schema: Some(db_name.clone()),
                        kind: SchemaNodeKind::Table,
                        row_count_estimate: est,
                        children: Vec::new(),
                    });
                }
            }
            children.sort_by(|a, b| a.name.cmp(&b.name));
            roots.push(SchemaNode {
                id: format!("db.{db_name}"),
                name: db_name.clone(),
                schema: Some(db_name),
                kind: SchemaNodeKind::Database,
                row_count_estimate: None,
                children,
            });
        }
        Ok(roots)
    }

    async fn describe_table(&self, schema: Option<&str>, table: &str) -> DbResult<TableDetails> {
        let active_db = self.active_db_name();
        let db_name = schema
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&active_db);
        let db = self.client.database(db_name);
        let coll = db.collection::<Document>(table);

        // Infer schema fields from a sample of up to 25 documents
        let opts = FindOptions::builder().limit(25).build();
        let mut cursor = coll
            .find(Document::new())
            .with_options(opts)
            .await
            .map_err(|e| DbError::query(e.to_string()))?;

        let mut field_types: BTreeMap<String, String> = BTreeMap::new();
        while let Some(doc) = cursor
            .try_next()
            .await
            .map_err(|e| DbError::query(e.to_string()))?
        {
            for (k, v) in doc {
                field_types
                    .entry(k)
                    .or_insert_with(|| bson_type_name(&v).to_string());
            }
        }

        let mut columns = Vec::new();
        if let Some(id_ty) = field_types.remove("_id") {
            columns.push(TableColumnInfo {
                name: "_id".to_string(),
                data_type: id_ty,
                nullable: false,
                default_value: None,
                is_primary_key: true,
                extra: Some("Document ID".to_string()),
                comment: None,
            });
        }
        for (name, data_type) in field_types {
            columns.push(TableColumnInfo {
                name,
                data_type,
                nullable: true,
                default_value: None,
                is_primary_key: false,
                extra: None,
                comment: None,
            });
        }

        // Real collection indexes
        let mut indexes = Vec::new();
        if let Ok(mut idx_cursor) = coll.list_indexes().await {
            while let Ok(Some(idx)) = idx_cursor.try_next().await {
                let name = idx
                    .options
                    .as_ref()
                    .and_then(|o| o.name.clone())
                    .unwrap_or_else(|| "index".to_string());
                let is_unique = idx
                    .options
                    .as_ref()
                    .and_then(|o| o.unique)
                    .unwrap_or(false);
                let cols: Vec<String> = idx.keys.keys().cloned().collect();
                let is_primary = name == "_id_";
                indexes.push(TableIndexInfo {
                    name,
                    columns: cols,
                    is_unique: is_unique || is_primary,
                    is_primary,
                });
            }
        }

        Ok(TableDetails {
            schema: Some(db_name.to_string()),
            name: table.to_string(),
            columns,
            indexes,
            foreign_keys: Vec::new(),
            constraints: Vec::new(),
            triggers: Vec::new(),
            partitions: Vec::new(),
            ddl: Some(format!(
                "// MongoDB Collection: {db_name}.{table}\ndb.{table}.find({{}})"
            )),
            table_comment: Some("MongoDB Document Collection".to_string()),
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
        let active_db = self.active_db_name();
        let db_name = schema
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&active_db);
        let coll = self.client.database(db_name).collection::<Document>(table);
        let opts = FindOptions::builder()
            .skip(offset as u64)
            .limit((limit + 1) as i64)
            .build();
        let mut cursor = coll
            .find(Document::new())
            .with_options(opts)
            .await
            .map_err(|e| DbError::query(format!("MongoDB preview failed: {e}")))?;

        let mut docs = Vec::new();
        while let Some(d) = cursor
            .try_next()
            .await
            .map_err(|e| DbError::query(e.to_string()))?
        {
            docs.push(d);
        }
        let truncated = docs.len() > limit;
        if truncated {
            docs.truncate(limit);
        }
        Ok(QueryExecutionResult {
            payload: docs_to_tabular(docs, truncated),
            elapsed_ms: start.elapsed().as_millis() as u64,
            warnings: Vec::new(),
        })
    }

    async fn begin_transaction(&self, _isolation: IsolationLevel) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "Manual SQL-style transactions are not enabled for MongoDB sessions.".to_string(),
        ))
    }

    async fn commit_transaction(&self) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "No active transaction on MongoDB.".to_string(),
        ))
    }

    async fn rollback_transaction(&self) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "No active transaction on MongoDB.".to_string(),
        ))
    }

    async fn create_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "Savepoints are not supported on MongoDB.".to_string(),
        ))
    }

    async fn rollback_to_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "Savepoints are not supported on MongoDB.".to_string(),
        ))
    }

    async fn release_savepoint(&self, _name: &str) -> DbResult<TransactionStatus> {
        Err(DbError::UnsupportedCapability(
            "Savepoints are not supported on MongoDB.".to_string(),
        ))
    }

    async fn transaction_status(&self) -> TransactionStatus {
        TransactionStatus::inactive()
    }

    async fn close(&self) -> DbResult<()> {
        Ok(())
    }
}

#[derive(Debug, PartialEq, Eq)]
enum MongoShellCall {
    CreateCollection(String),
    CollectionOp {
        collection: String,
        method: String,
        args_raw: String,
    },
}

fn parse_mongo_shell_call(input: &str) -> DbResult<MongoShellCall> {
    let trimmed = input.trim();
    let rest = trimmed
        .strip_prefix("db.")
        .ok_or_else(|| {
            DbError::query(
                "MongoDB query must start with 'db.<collection>.<method>(...)' or be a JSON command like {\"ping\": 1}",
            )
        })?;

    if let Some(after_cc) = rest.strip_prefix("createCollection(") {
        let inner = after_cc
            .trim()
            .strip_suffix(')')
            .ok_or_else(|| DbError::query("Missing closing ')' in db.createCollection(...)"))?
            .trim()
            .trim_matches('"')
            .trim_matches('\'');
        if inner.is_empty() {
            return Err(DbError::query("Collection name is required"));
        }
        return Ok(MongoShellCall::CreateCollection(inner.to_string()));
    }

    let paren_idx = rest
        .find('(')
        .ok_or_else(|| DbError::query("Expected method call '(...)' in MongoDB query"))?;
    let head = &rest[..paren_idx];
    let dot_idx = head
        .rfind('.')
        .ok_or_else(|| DbError::query("Expected 'db.<collection>.<method>(...)'"))?;
    let collection = head[..dot_idx].trim().trim_matches('"').trim_matches('\'');
    let method = head[dot_idx + 1..].trim().to_lowercase();

    let after_paren = &rest[paren_idx + 1..];
    let close_idx = after_paren
        .rfind(')')
        .ok_or_else(|| DbError::query("Missing closing ')' in MongoDB query"))?;
    let args_raw = after_paren[..close_idx].trim().to_string();

    if collection.is_empty() || method.is_empty() {
        return Err(DbError::query("Collection and method name are required"));
    }

    Ok(MongoShellCall::CollectionOp {
        collection: collection.to_string(),
        method,
        args_raw,
    })
}

fn split_top_level_args(input: &str) -> Vec<String> {
    let mut args = Vec::new();
    let mut depth = 0i32;
    let mut in_str = false;
    let mut esc = false;
    let mut start = 0usize;

    for (idx, ch) in input.char_indices() {
        if esc {
            esc = false;
            continue;
        }
        if ch == '\\' && in_str {
            esc = true;
            continue;
        }
        if ch == '"' {
            in_str = !in_str;
            continue;
        }
        if in_str {
            continue;
        }
        match ch {
            '{' | '[' | '(' => depth += 1,
            '}' | ']' | ')' => depth -= 1,
            ',' if depth == 0 => {
                args.push(input[start..idx].trim().to_string());
                start = idx + 1;
            }
            _ => {}
        }
    }
    let tail = input[start..].trim();
    if !tail.is_empty() {
        args.push(tail.to_string());
    }
    args
}

fn parse_json_to_doc(raw: &str) -> DbResult<Document> {
    if let Ok(doc) = serde_json::from_str::<Document>(raw) {
        return Ok(doc);
    }
    let val: serde_json::Value = serde_json::from_str(raw)
        .map_err(|e| DbError::query(format!("Invalid MongoDB JSON document: {e}")))?;
    mongodb::bson::to_document(&val)
        .map_err(|e| DbError::query(format!("BSON conversion error: {e}")))
}

fn with_object_id_fallback(filter: &Document) -> Option<Document> {
    let raw_id = filter.get_str("_id").ok()?;
    let oid = ObjectId::parse_str(raw_id).ok()?;
    let mut cloned = filter.clone();
    cloned.insert("_id", Bson::ObjectId(oid));
    Some(cloned)
}

fn docs_to_tabular(docs: Vec<Document>, truncated: bool) -> QueryPayload {
    if docs.is_empty() {
        return QueryPayload::Tabular {
            columns: vec![ColumnMeta {
                name: "_id".to_string(),
                data_type: "OBJECT_ID".to_string(),
                nullable: Some(false),
            }],
            rows: Vec::new(),
            truncated: false,
            total_hint: Some(0),
        };
    }

    let mut key_set = BTreeSet::new();
    let mut type_map: BTreeMap<String, String> = BTreeMap::new();
    for doc in &docs {
        for (k, v) in doc {
            key_set.insert(k.clone());
            type_map
                .entry(k.clone())
                .or_insert_with(|| bson_type_name(v).to_string());
        }
    }

    let mut ordered_keys = Vec::with_capacity(key_set.len());
    if key_set.remove("_id") {
        ordered_keys.push("_id".to_string());
    }
    ordered_keys.extend(key_set);

    let columns: Vec<ColumnMeta> = ordered_keys
        .iter()
        .map(|k| ColumnMeta {
            name: k.clone(),
            data_type: type_map
                .get(k)
                .cloned()
                .unwrap_or_else(|| "BSON".to_string()),
            nullable: Some(k != "_id"),
        })
        .collect();

    let rows: Vec<Vec<CellValue>> = docs
        .into_iter()
        .map(|doc| {
            ordered_keys
                .iter()
                .map(|k| match doc.get(k) {
                    Some(v) => bson_to_cell(v),
                    None => CellValue::Null,
                })
                .collect()
        })
        .collect();

    QueryPayload::Tabular {
        columns,
        rows,
        truncated,
        total_hint: None,
    }
}

fn bson_type_name(v: &Bson) -> &'static str {
    match v {
        Bson::Double(_) => "DOUBLE",
        Bson::String(_) => "STRING",
        Bson::Array(_) => "ARRAY",
        Bson::Document(_) => "OBJECT",
        Bson::Boolean(_) => "BOOL",
        Bson::Null => "NULL",
        Bson::Int32(_) => "INT32",
        Bson::Int64(_) => "INT64",
        Bson::DateTime(_) => "DATETIME",
        Bson::ObjectId(_) => "OBJECT_ID",
        Bson::Binary(_) => "BINARY",
        Bson::Decimal128(_) => "DECIMAL128",
        _ => "BSON",
    }
}

fn bson_to_cell(v: &Bson) -> CellValue {
    match v {
        Bson::Null | Bson::Undefined => CellValue::Null,
        Bson::Boolean(b) => CellValue::Bool(*b),
        Bson::Int32(i) => CellValue::Int(i64::from(*i)),
        Bson::Int64(i) => CellValue::Int(*i),
        Bson::Double(f) => CellValue::Float(*f),
        Bson::String(s) => CellValue::Text(s.clone()),
        Bson::ObjectId(oid) => CellValue::Text(oid.to_hex()),
        Bson::DateTime(dt) => CellValue::Timestamp(
            dt.try_to_rfc3339_string()
                .unwrap_or_else(|_| dt.timestamp_millis().to_string()),
        ),
        Bson::Binary(bin) => CellValue::Bytes(bin.bytes.clone()),
        Bson::Document(_) | Bson::Array(_) => {
            let json = serde_json::to_string(&v.clone().into_relaxed_extjson())
                .unwrap_or_else(|_| v.to_string());
            CellValue::Json(json)
        }
        other => CellValue::Text(other.to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mongo_shell_parser_parses_find_and_update() {
        let call = parse_mongo_shell_call(r#"db.users.find({"active": true})"#).expect("parse");
        assert_eq!(
            call,
            MongoShellCall::CollectionOp {
                collection: "users".to_string(),
                method: "find".to_string(),
                args_raw: r#"{"active": true}"#.to_string(),
            }
        );

        let args = split_top_level_args(r#"{"_id": 1}, {"$set": {"plan": "pro"}}"#);
        assert_eq!(args.len(), 2);
        assert_eq!(args[0], r#"{"_id": 1}"#);
        assert_eq!(args[1], r#"{"$set": {"plan": "pro"}}"#);
    }

    #[test]
    fn mongo_docs_map_to_tabular_with_id_first() {
        let payload = docs_to_tabular(
            vec![doc! { "name": "Budi", "_id": "u1", "meta": { "role": "admin" } }],
            false,
        );
        if let QueryPayload::Tabular { columns, rows, .. } = payload {
            assert_eq!(columns[0].name, "_id");
            assert_eq!(columns[1].name, "meta");
            assert_eq!(columns[2].name, "name");
            assert_eq!(rows.len(), 1);
            assert!(matches!(rows[0][1], CellValue::Json(_)));
        } else {
            panic!("expected tabular payload");
        }
    }

    #[test]
    fn mongo_object_id_fallback_and_multi_arg_find_work() {
        let call = parse_mongo_shell_call(
            r#"db.orders.find({"status": "paid"}, {"total": 1}, {"_id": -1})"#,
        )
        .expect("parse");
        if let MongoShellCall::CollectionOp { args_raw, .. } = call {
            let args = split_top_level_args(&args_raw);
            assert_eq!(args.len(), 3);
            assert_eq!(args[0], r#"{"status": "paid"}"#);
            assert_eq!(args[1], r#"{"total": 1}"#);
            assert_eq!(args[2], r#"{"_id": -1}"#);
        } else {
            panic!("expected CollectionOp");
        }

        let oid_hex = "507f1f77bcf86cd799439011";
        let f = parse_json_to_doc(&format!(r#"{{"_id": "{oid_hex}"}}"#)).expect("doc");
        let fb = with_object_id_fallback(&f).expect("oid fallback");
        assert!(matches!(fb.get("_id"), Some(Bson::ObjectId(_))));
    }
}
