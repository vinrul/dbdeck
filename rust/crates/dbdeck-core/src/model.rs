use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// Supported database engines across Relational, Lightweight, and NoSQL categories.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EngineKind {
    Sqlite,
    DuckDb,
    Postgres,
    Mysql,
    MariaDb,
    MongoDb,
    Redis,
}

impl EngineKind {
    pub fn display_name(&self) -> &'static str {
        match self {
            EngineKind::Sqlite => "SQLite",
            EngineKind::DuckDb => "DuckDB",
            EngineKind::Postgres => "PostgreSQL",
            EngineKind::Mysql => "MySQL",
            EngineKind::MariaDb => "MariaDB",
            EngineKind::MongoDb => "MongoDB",
            EngineKind::Redis => "Redis",
        }
    }

    pub fn default_port(&self) -> Option<u16> {
        match self {
            EngineKind::Sqlite | EngineKind::DuckDb => None,
            EngineKind::Postgres => Some(5432),
            EngineKind::Mysql | EngineKind::MariaDb => Some(3306),
            EngineKind::MongoDb => Some(27017),
            EngineKind::Redis => Some(6379),
        }
    }

    pub fn is_sql(&self) -> bool {
        matches!(
            self,
            EngineKind::Sqlite
                | EngineKind::DuckDb
                | EngineKind::Postgres
                | EngineKind::Mysql
                | EngineKind::MariaDb
        )
    }

    pub fn is_file_based(&self) -> bool {
        matches!(self, EngineKind::Sqlite | EngineKind::DuckDb)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum EnvironmentTag {
    #[default]
    Local,
    Development,
    Staging,
    Production,
}

/// Client-side access guardrail enforced inside Rust Core before any query reaches the DB.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum AccessMode {
    /// Query / inspect only (SELECT, SHOW, DESCRIBE, EXPLAIN). Blocks DML & DDL.
    Read,
    /// Query + data manipulation (INSERT, UPDATE, DELETE, MERGE + transactions). Blocks DDL/schema changes.
    ReadWrite,
    /// Unrestricted access including DDL (CREATE, ALTER, DROP, TRUNCATE).
    #[default]
    Full,
}

impl AccessMode {
    pub fn display_name(&self) -> &'static str {
        match self {
            AccessMode::Read => "Read",
            AccessMode::ReadWrite => "Read-Write",
            AccessMode::Full => "Full",
        }
    }

    pub fn recommended_for(env: EnvironmentTag) -> Self {
        match env {
            EnvironmentTag::Production => AccessMode::Read,
            EnvironmentTag::Staging => AccessMode::ReadWrite,
            EnvironmentTag::Local | EnvironmentTag::Development => AccessMode::Full,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QueryLanguage {
    Sql,
    DocumentJson,
    Command,
}

/// Capability advertisement so the UI adapts automatically to SQL and future NoSQL engines.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DriverCapabilities {
    pub query_language: QueryLanguage,
    pub supports_transactions: bool,
    pub supports_savepoints: bool,
    pub supports_schemas: bool,
    pub supports_explain: bool,
    pub supports_ssh_tunnel: bool,
    pub supports_tls: bool,
    pub supports_cancel: bool,
    pub supports_foreign_keys: bool,
    pub supports_triggers: bool,
    pub supports_partitions: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum SslMode {
    Disable,
    #[default]
    Prefer,
    Require,
    VerifyFull,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum SshAuth {
    Password {
        password: String,
    },
    PrivateKey {
        pem: String,
        passphrase: Option<String>,
    },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SshTunnelConfig {
    pub host: String,
    pub port: u16,
    pub username: String,
    pub auth: SshAuth,
    /// Optional SHA-256 fingerprint ("SHA256:...") for strict host-key verification.
    pub expected_host_fingerprint: Option<String>,
    /// Keepalive interval in seconds to prevent mobile OS / NAT idle drops.
    pub keepalive_secs: u64,
}

impl Default for SshTunnelConfig {
    fn default() -> Self {
        Self {
            host: String::new(),
            port: 22,
            username: String::new(),
            auth: SshAuth::Password {
                password: String::new(),
            },
            expected_host_fingerprint: None,
            keepalive_secs: 20,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ConnectionConfig {
    pub id: String,
    pub name: String,
    pub engine: EngineKind,
    pub environment: EnvironmentTag,
    pub host: Option<String>,
    pub port: Option<u16>,
    pub database: Option<String>,
    pub username: Option<String>,
    pub password: Option<String>,
    /// Used by file-based engines like SQLite (supports ":memory:").
    pub file_path: Option<String>,
    pub ssl_mode: SslMode,
    pub ssh_tunnel: Option<SshTunnelConfig>,
    #[serde(default)]
    pub access_mode: AccessMode,
    pub connect_timeout_secs: u64,
    #[serde(default)]
    pub options: BTreeMap<String, String>,
}

impl ConnectionConfig {
    pub fn sqlite_memory(name: impl Into<String>) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.into(),
            engine: EngineKind::Sqlite,
            environment: EnvironmentTag::Local,
            host: None,
            port: None,
            database: Some("main".to_string()),
            username: None,
            password: None,
            file_path: Some(":memory:".to_string()),
            ssl_mode: SslMode::Disable,
            ssh_tunnel: None,
            access_mode: AccessMode::Full,
            connect_timeout_secs: 15,
            options: BTreeMap::new(),
        }
    }

    pub fn sqlite_file(name: impl Into<String>, path: impl Into<String>) -> Self {
        let mut cfg = Self::sqlite_memory(name);
        cfg.file_path = Some(path.into());
        cfg
    }

    pub fn duckdb_memory(name: impl Into<String>) -> Self {
        let mut cfg = Self::sqlite_memory(name);
        cfg.engine = EngineKind::DuckDb;
        cfg
    }

    pub fn duckdb_file(name: impl Into<String>, path: impl Into<String>) -> Self {
        let mut cfg = Self::duckdb_memory(name);
        cfg.file_path = Some(path.into());
        cfg
    }

    /// Whether file-based engines (SQLite / DuckDB) may create the database file
    /// when it does not yet exist on disk. Defaults to `true` unless explicitly
    /// set to `"false"` in `options["create_if_missing"]`.
    pub fn should_create_if_missing(&self) -> bool {
        self.options
            .get("create_if_missing")
            .map(|v| !v.eq_ignore_ascii_case("false"))
            .unwrap_or(true)
    }

    pub fn effective_host(&self) -> &str {
        self.host.as_deref().unwrap_or("127.0.0.1")
    }

    pub fn effective_port(&self) -> u16 {
        self.port
            .or_else(|| self.engine.default_port())
            .unwrap_or(0)
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", content = "value", rename_all = "snake_case")]
pub enum CellValue {
    Null,
    Bool(bool),
    Int(i64),
    Float(f64),
    Text(String),
    Bytes(Vec<u8>),
    Json(String),
    Timestamp(String),
}

impl CellValue {
    pub fn display_preview(&self) -> String {
        match self {
            CellValue::Null => "NULL".to_string(),
            CellValue::Bool(v) => v.to_string(),
            CellValue::Int(v) => v.to_string(),
            CellValue::Float(v) => v.to_string(),
            CellValue::Text(s) | CellValue::Json(s) | CellValue::Timestamp(s) => s.clone(),
            CellValue::Bytes(b) => {
                if b.len() <= 24 {
                    format!("0x{}", hex_preview(b))
                } else {
                    format!("0x{}... ({} bytes)", hex_preview(&b[..16]), b.len())
                }
            }
        }
    }

    pub fn to_display_string(&self) -> String {
        match self {
            CellValue::Null => "NULL".to_string(),
            CellValue::Bool(v) => v.to_string(),
            CellValue::Int(v) => v.to_string(),
            CellValue::Float(v) => v.to_string(),
            CellValue::Text(s) | CellValue::Json(s) | CellValue::Timestamp(s) => s.clone(),
            CellValue::Bytes(b) => format!("0x{}", hex_preview(b)),
        }
    }

    pub fn is_null(&self) -> bool {
        matches!(self, CellValue::Null)
    }
}

fn hex_preview(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        use std::fmt::Write;
        let _ = write!(&mut out, "{b:02x}");
    }
    out
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ColumnMeta {
    pub name: String,
    pub data_type: String,
    pub nullable: Option<bool>,
}

/// Polymorphic payload supporting SQL tables today and MongoDB/Redis tomorrow.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum QueryPayload {
    Tabular {
        columns: Vec<ColumnMeta>,
        rows: Vec<Vec<CellValue>>,
        truncated: bool,
        total_hint: Option<u64>,
    },
    CommandResult {
        affected_rows: u64,
        message: String,
    },
    DocumentList {
        documents: Vec<String>,
    },
    KeyValueList {
        entries: Vec<KeyValueEntry>,
    },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KeyValueEntry {
    pub key: String,
    pub value: String,
    pub value_type: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct QueryExecutionResult {
    pub payload: QueryPayload,
    pub elapsed_ms: u64,
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SchemaNodeKind {
    Database,
    Schema,
    Folder,
    Table,
    View,
    MaterializedView,
    Collection,
    Index,
    Trigger,
    Function,
    Procedure,
    Aggregate,
    Sequence,
    DataType,
    Extension,
    Event,
    Macro,
    Module,
    KeyNamespace,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SchemaNode {
    pub id: String,
    pub name: String,
    pub schema: Option<String>,
    pub kind: SchemaNodeKind,
    pub row_count_estimate: Option<u64>,
    pub children: Vec<SchemaNode>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableColumnInfo {
    pub name: String,
    pub data_type: String,
    pub nullable: bool,
    pub default_value: Option<String>,
    pub is_primary_key: bool,
    pub extra: Option<String>,
    #[serde(default)]
    pub comment: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableIndexInfo {
    pub name: String,
    pub columns: Vec<String>,
    pub is_unique: bool,
    pub is_primary: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableForeignKeyInfo {
    pub name: String,
    pub columns: Vec<String>,
    pub ref_schema: Option<String>,
    pub ref_table: String,
    pub ref_columns: Vec<String>,
    pub on_update: String,
    pub on_delete: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableConstraintInfo {
    pub name: String,
    pub kind: String,
    pub definition: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableTriggerInfo {
    pub name: String,
    pub timing: String,
    pub event: String,
    pub definition: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TablePartitionInfo {
    pub name: String,
    pub method: String,
    pub expression: String,
    pub bound: String,
    pub row_count_estimate: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableDetails {
    pub schema: Option<String>,
    pub name: String,
    pub columns: Vec<TableColumnInfo>,
    pub indexes: Vec<TableIndexInfo>,
    #[serde(default)]
    pub foreign_keys: Vec<TableForeignKeyInfo>,
    #[serde(default)]
    pub constraints: Vec<TableConstraintInfo>,
    #[serde(default)]
    pub triggers: Vec<TableTriggerInfo>,
    #[serde(default)]
    pub partitions: Vec<TablePartitionInfo>,
    pub ddl: Option<String>,
    #[serde(default)]
    pub table_comment: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum IsolationLevel {
    #[default]
    Default,
    ReadUncommitted,
    ReadCommitted,
    RepeatableRead,
    Serializable,
}

impl IsolationLevel {
    pub fn sql_clause(&self) -> Option<&'static str> {
        match self {
            IsolationLevel::Default => None,
            IsolationLevel::ReadUncommitted => Some("READ UNCOMMITTED"),
            IsolationLevel::ReadCommitted => Some("READ COMMITTED"),
            IsolationLevel::RepeatableRead => Some("REPEATABLE READ"),
            IsolationLevel::Serializable => Some("SERIALIZABLE"),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
pub struct TransactionStatus {
    pub active: bool,
    pub started_at_unix_ms: Option<i64>,
    pub statement_count: u32,
    pub savepoints: Vec<String>,
    pub isolation_level: Option<IsolationLevel>,
}

impl TransactionStatus {
    pub fn inactive() -> Self {
        Self::default()
    }

    pub fn started(isolation_level: IsolationLevel) -> Self {
        Self {
            active: true,
            started_at_unix_ms: Some(chrono::Utc::now().timestamp_millis()),
            statement_count: 0,
            savepoints: Vec::new(),
            isolation_level: Some(isolation_level),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FilterOperator {
    Eq,
    Neq,
    Contains,
    StartsWith,
    Gt,
    Gte,
    Lt,
    Lte,
    IsNull,
    IsNotNull,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableFilterSpec {
    pub column: String,
    pub operator: FilterOperator,
    pub value: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableSortSpec {
    pub column: String,
    pub ascending: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableQuerySpec {
    pub schema: Option<String>,
    pub table: String,
    pub limit: usize,
    pub offset: usize,
    pub sort: Option<TableSortSpec>,
    pub filters: Vec<TableFilterSpec>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TablePageResult {
    pub result: QueryExecutionResult,
    pub total_rows: Option<u64>,
    pub executed_sql: String,
}

/// Represents a cell value supplied from UI editing/staging.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ColumnValueInput {
    pub column: String,
    /// `None` encodes SQL `NULL`.
    pub value: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RowUpdateInput {
    /// Columns identifying the target row (primary keys, or full original row fallback).
    pub match_columns: Vec<ColumnValueInput>,
    /// Columns to update in SET clause.
    pub set_columns: Vec<ColumnValueInput>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RowDeleteInput {
    pub match_columns: Vec<ColumnValueInput>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StagedTableChanges {
    pub schema: Option<String>,
    pub table: String,
    pub inserts: Vec<Vec<ColumnValueInput>>,
    pub updates: Vec<RowUpdateInput>,
    pub deletes: Vec<RowDeleteInput>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommitChangesReport {
    pub inserted: u64,
    pub updated: u64,
    pub deleted: u64,
    pub elapsed_ms: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ColumnDefInput {
    pub name: String,
    pub data_type: String,
    pub nullable: bool,
    pub default_value: Option<String>,
    pub is_primary_key: bool,
    #[serde(default)]
    pub auto_increment: bool,
    #[serde(default)]
    pub auto_uuid: bool,
    #[serde(default)]
    pub comment: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AlterColumnInput {
    pub old_name: String,
    pub new_name: String,
    pub data_type: String,
    pub nullable: bool,
    pub default_value: Option<String>,
    #[serde(default)]
    pub auto_increment: bool,
    #[serde(default)]
    pub auto_uuid: bool,
    #[serde(default)]
    pub comment: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CreateIndexInput {
    pub name: String,
    pub columns: Vec<String>,
    pub is_unique: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AddForeignKeyInput {
    pub name: String,
    pub columns: Vec<String>,
    pub ref_schema: Option<String>,
    pub ref_table: String,
    pub ref_columns: Vec<String>,
    pub on_delete: String,
    pub on_update: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AddConstraintInput {
    pub name: String,
    /// `"CHECK"` or `"UNIQUE"`.
    pub kind: String,
    pub columns: Vec<String>,
    pub check_expression: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EnumTypeInfo {
    pub schema: Option<String>,
    pub name: String,
    pub values: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SequenceInfo {
    pub schema: Option<String>,
    pub name: String,
    pub last_value: Option<i64>,
    pub increment_by: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
pub struct DatabaseObjectsInfo {
    pub enums: Vec<EnumTypeInfo>,
    pub sequences: Vec<SequenceInfo>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ErTableNode {
    pub schema: Option<String>,
    pub name: String,
    pub columns: Vec<TableColumnInfo>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ErRelationEdge {
    pub name: String,
    pub from_schema: Option<String>,
    pub from_table: String,
    pub from_columns: Vec<String>,
    pub to_schema: Option<String>,
    pub to_table: String,
    pub to_columns: Vec<String>,
    pub on_delete: String,
    pub on_update: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
pub struct ErDiagramData {
    pub tables: Vec<ErTableNode>,
    pub relations: Vec<ErRelationEdge>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SqlScriptReport {
    pub executed_statements: u64,
    pub total_affected_rows: u64,
    pub elapsed_ms: u64,
    pub summary: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MaintenanceReport {
    pub operation: String,
    pub executed_sql: String,
    pub output: String,
    pub elapsed_ms: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum BackupMode {
    #[default]
    StructureAndData,
    StructureOnly,
    DataOnly,
    SqliteBinary,
    DuckDbBinary,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupConfig {
    pub schema: Option<String>,
    /// Empty list means all tables in the target schema (or database).
    #[serde(default)]
    pub tables: Vec<String>,
    pub mode: BackupMode,
    pub include_drop_table: bool,
    pub wrap_in_transaction: bool,
    pub disable_fk_checks: bool,
    pub compress_gzip: bool,
    pub batch_size: u32,
    pub output_path: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupReport {
    pub output_path: String,
    pub tables_backed_up: u64,
    pub rows_backed_up: u64,
    pub bytes_written: u64,
    pub compressed: bool,
    pub elapsed_ms: u64,
    pub summary: String,
    #[serde(default)]
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupFilePreview {
    pub path: String,
    pub file_size_bytes: u64,
    pub is_gzip: bool,
    pub is_sqlite_binary: bool,
    #[serde(default)]
    pub is_duckdb_binary: bool,
    pub header_preview: String,
    pub detected_engine: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RestoreReport {
    pub source_path: String,
    pub executed_statements: u64,
    pub total_affected_rows: u64,
    pub elapsed_ms: u64,
    pub summary: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DryRunReport {
    pub affected_rows: u64,
    pub returned_rows: u64,
    pub elapsed_ms: u64,
    pub message: String,
    pub rolled_back: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExplainStepInfo {
    pub label: String,
    pub detail: String,
    pub is_full_scan: bool,
    pub is_index_scan: bool,
    pub estimated_rows: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExplainPlanReport {
    pub engine: EngineKind,
    pub executed_sql: String,
    pub steps: Vec<ExplainStepInfo>,
    pub raw_plan: String,
    pub has_full_scan: bool,
    pub elapsed_ms: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ColumnTopValue {
    pub value: String,
    pub count: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ColumnStatsReport {
    pub column: String,
    pub total_rows: u64,
    pub non_null_rows: u64,
    pub null_rows: u64,
    pub distinct_count: u64,
    pub min_value: Option<String>,
    pub max_value: Option<String>,
    pub avg_value: Option<String>,
    pub top_values: Vec<ColumnTopValue>,
    pub elapsed_ms: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TableSizeInfo {
    pub schema: Option<String>,
    pub name: String,
    pub row_count_estimate: Option<u64>,
    pub data_bytes: u64,
    pub index_bytes: u64,
    pub total_bytes: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ActiveQueryInfo {
    pub pid: String,
    pub user: String,
    pub state: String,
    pub duration_secs: Option<i64>,
    pub query: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ServerMonitorReport {
    pub engine: EngineKind,
    pub server_version: String,
    pub database_size_bytes: Option<u64>,
    pub table_sizes: Vec<TableSizeInfo>,
    pub active_queries: Vec<ActiveQueryInfo>,
    pub elapsed_ms: u64,
}
