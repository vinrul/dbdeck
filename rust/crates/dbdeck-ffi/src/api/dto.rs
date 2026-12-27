use std::collections::BTreeMap;

use dbdeck_core::{
    AccessMode, ActiveQueryInfo, AddConstraintInput, AddForeignKeyInput, AlterColumnInput,
    BackupConfig, BackupFilePreview, BackupMode, BackupReport, CellValue, ColumnDefInput,
    ColumnMeta, ColumnStatsReport, ColumnTopValue, ColumnValueInput, CommitChangesReport,
    ConnectionConfig, CreateIndexInput, DatabaseObjectsInfo, DriverCapabilities, DryRunReport,
    EngineKind, EnumTypeInfo, EnvironmentTag, ErDiagramData, ErRelationEdge, ErTableNode,
    ExplainPlanReport, ExplainStepInfo, FilterOperator, IsolationLevel, MaintenanceReport,
    QueryExecutionResult, QueryLanguage, QueryPayload, RestoreReport, RowDeleteInput,
    RowUpdateInput, SchemaNode, SchemaNodeKind, SequenceInfo, ServerMonitorReport, SqlScriptReport,
    SshAuth, SshTunnelConfig, SslMode, StagedTableChanges, TableColumnInfo, TableConstraintInfo,
    TableDetails, TableFilterSpec, TableForeignKeyInfo, TableIndexInfo, TablePageResult,
    TablePartitionInfo, TableQuerySpec, TableSizeInfo, TableSortSpec, TableTriggerInfo,
    TransactionStatus,
};
use dbdeck_engine::SessionInfo;
use dbdeck_sql::{QuerySafetyReport, SafetyLevel, StatementCategory};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EngineKindDto {
    Sqlite,
    DuckDb,
    Postgres,
    Mysql,
    MariaDb,
    MongoDb,
    Redis,
}

impl From<EngineKind> for EngineKindDto {
    fn from(v: EngineKind) -> Self {
        match v {
            EngineKind::Sqlite => Self::Sqlite,
            EngineKind::DuckDb => Self::DuckDb,
            EngineKind::Postgres => Self::Postgres,
            EngineKind::Mysql => Self::Mysql,
            EngineKind::MariaDb => Self::MariaDb,
            EngineKind::MongoDb => Self::MongoDb,
            EngineKind::Redis => Self::Redis,
        }
    }
}

impl From<EngineKindDto> for EngineKind {
    fn from(v: EngineKindDto) -> Self {
        match v {
            EngineKindDto::Sqlite => Self::Sqlite,
            EngineKindDto::DuckDb => Self::DuckDb,
            EngineKindDto::Postgres => Self::Postgres,
            EngineKindDto::Mysql => Self::Mysql,
            EngineKindDto::MariaDb => Self::MariaDb,
            EngineKindDto::MongoDb => Self::MongoDb,
            EngineKindDto::Redis => Self::Redis,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EnvironmentTagDto {
    Local,
    Development,
    Staging,
    Production,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AccessModeDto {
    Read,
    ReadWrite,
    Full,
}

impl From<AccessMode> for AccessModeDto {
    fn from(v: AccessMode) -> Self {
        match v {
            AccessMode::Read => Self::Read,
            AccessMode::ReadWrite => Self::ReadWrite,
            AccessMode::Full => Self::Full,
        }
    }
}

impl From<AccessModeDto> for AccessMode {
    fn from(v: AccessModeDto) -> Self {
        match v {
            AccessModeDto::Read => Self::Read,
            AccessModeDto::ReadWrite => Self::ReadWrite,
            AccessModeDto::Full => Self::Full,
        }
    }
}

impl From<EnvironmentTag> for EnvironmentTagDto {
    fn from(v: EnvironmentTag) -> Self {
        match v {
            EnvironmentTag::Local => Self::Local,
            EnvironmentTag::Development => Self::Development,
            EnvironmentTag::Staging => Self::Staging,
            EnvironmentTag::Production => Self::Production,
        }
    }
}

impl From<EnvironmentTagDto> for EnvironmentTag {
    fn from(v: EnvironmentTagDto) -> Self {
        match v {
            EnvironmentTagDto::Local => Self::Local,
            EnvironmentTagDto::Development => Self::Development,
            EnvironmentTagDto::Staging => Self::Staging,
            EnvironmentTagDto::Production => Self::Production,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SslModeDto {
    Disable,
    Prefer,
    Require,
    VerifyFull,
}

impl From<SslModeDto> for SslMode {
    fn from(v: SslModeDto) -> Self {
        match v {
            SslModeDto::Disable => Self::Disable,
            SslModeDto::Prefer => Self::Prefer,
            SslModeDto::Require => Self::Require,
            SslModeDto::VerifyFull => Self::VerifyFull,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IsolationLevelDto {
    Default,
    ReadUncommitted,
    ReadCommitted,
    RepeatableRead,
    Serializable,
}

impl From<IsolationLevel> for IsolationLevelDto {
    fn from(v: IsolationLevel) -> Self {
        match v {
            IsolationLevel::Default => Self::Default,
            IsolationLevel::ReadUncommitted => Self::ReadUncommitted,
            IsolationLevel::ReadCommitted => Self::ReadCommitted,
            IsolationLevel::RepeatableRead => Self::RepeatableRead,
            IsolationLevel::Serializable => Self::Serializable,
        }
    }
}

impl From<IsolationLevelDto> for IsolationLevel {
    fn from(v: IsolationLevelDto) -> Self {
        match v {
            IsolationLevelDto::Default => Self::Default,
            IsolationLevelDto::ReadUncommitted => Self::ReadUncommitted,
            IsolationLevelDto::ReadCommitted => Self::ReadCommitted,
            IsolationLevelDto::RepeatableRead => Self::RepeatableRead,
            IsolationLevelDto::Serializable => Self::Serializable,
        }
    }
}

#[derive(Debug, Clone)]
pub struct SshTunnelConfigDto {
    pub host: String,
    pub port: u16,
    pub username: String,
    pub use_private_key: bool,
    pub password: Option<String>,
    pub private_key_pem: Option<String>,
    pub passphrase: Option<String>,
    pub expected_host_fingerprint: Option<String>,
    pub keepalive_secs: u64,
}

impl From<SshTunnelConfigDto> for SshTunnelConfig {
    fn from(v: SshTunnelConfigDto) -> Self {
        let auth = if v.use_private_key {
            SshAuth::PrivateKey {
                pem: v.private_key_pem.unwrap_or_default(),
                passphrase: v.passphrase.filter(|s| !s.is_empty()),
            }
        } else {
            SshAuth::Password {
                password: v.password.unwrap_or_default(),
            }
        };
        Self {
            host: v.host,
            port: v.port,
            username: v.username,
            auth,
            expected_host_fingerprint: v.expected_host_fingerprint.filter(|s| !s.is_empty()),
            keepalive_secs: v.keepalive_secs,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ConnectionConfigDto {
    pub id: String,
    pub name: String,
    pub engine: EngineKindDto,
    pub environment: EnvironmentTagDto,
    pub host: Option<String>,
    pub port: Option<u16>,
    pub database: Option<String>,
    pub username: Option<String>,
    pub password: Option<String>,
    pub file_path: Option<String>,
    /// When `false`, file-based engines (SQLite / DuckDB) refuse to auto-create
    /// a missing file on disk. Defaults to `true` when omitted.
    pub create_if_missing: Option<bool>,
    pub ssl_mode: SslModeDto,
    pub ssh_tunnel: Option<SshTunnelConfigDto>,
    pub access_mode: AccessModeDto,
    pub connect_timeout_secs: u64,
}

impl From<ConnectionConfigDto> for ConnectionConfig {
    fn from(v: ConnectionConfigDto) -> Self {
        let mut options = BTreeMap::new();
        if let Some(create_flag) = v.create_if_missing {
            options.insert(
                "create_if_missing".to_string(),
                if create_flag { "true" } else { "false" }.to_string(),
            );
        }
        Self {
            id: if v.id.is_empty() {
                uuid::Uuid::new_v4().to_string()
            } else {
                v.id
            },
            name: v.name,
            engine: v.engine.into(),
            environment: v.environment.into(),
            host: v.host.filter(|s| !s.trim().is_empty()),
            port: v.port,
            database: v.database.filter(|s| !s.trim().is_empty()),
            username: v.username.filter(|s| !s.trim().is_empty()),
            password: v.password,
            file_path: v.file_path.filter(|s| !s.trim().is_empty()),
            ssl_mode: v.ssl_mode.into(),
            ssh_tunnel: v.ssh_tunnel.map(Into::into),
            access_mode: v.access_mode.into(),
            connect_timeout_secs: v.connect_timeout_secs.max(5),
            options,
        }
    }
}

#[derive(Debug, Clone)]
pub struct DriverCapabilitiesDto {
    pub query_language: String,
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

impl From<DriverCapabilities> for DriverCapabilitiesDto {
    fn from(c: DriverCapabilities) -> Self {
        Self {
            query_language: match c.query_language {
                QueryLanguage::Sql => "sql".to_string(),
                QueryLanguage::DocumentJson => "document_json".to_string(),
                QueryLanguage::Command => "command".to_string(),
            },
            supports_transactions: c.supports_transactions,
            supports_savepoints: c.supports_savepoints,
            supports_schemas: c.supports_schemas,
            supports_explain: c.supports_explain,
            supports_ssh_tunnel: c.supports_ssh_tunnel,
            supports_tls: c.supports_tls,
            supports_cancel: c.supports_cancel,
            supports_foreign_keys: c.supports_foreign_keys,
            supports_triggers: c.supports_triggers,
            supports_partitions: c.supports_partitions,
        }
    }
}

#[derive(Debug, Clone)]
pub struct EngineCapabilityDto {
    pub engine: EngineKindDto,
    pub display_name: String,
    pub default_port: Option<u16>,
    pub capabilities: DriverCapabilitiesDto,
}

#[derive(Debug, Clone)]
pub struct TransactionStatusDto {
    pub active: bool,
    pub started_at_unix_ms: Option<i64>,
    pub statement_count: u32,
    pub savepoints: Vec<String>,
    pub isolation_level: Option<IsolationLevelDto>,
}

impl From<TransactionStatus> for TransactionStatusDto {
    fn from(t: TransactionStatus) -> Self {
        Self {
            active: t.active,
            started_at_unix_ms: t.started_at_unix_ms,
            statement_count: t.statement_count,
            savepoints: t.savepoints,
            isolation_level: t.isolation_level.map(Into::into),
        }
    }
}

#[derive(Debug, Clone)]
pub struct SessionInfoDto {
    pub session_id: String,
    pub connection_id: String,
    pub connection_name: String,
    pub engine: EngineKindDto,
    pub environment: EnvironmentTagDto,
    pub access_mode: AccessModeDto,
    pub via_ssh_tunnel: bool,
    pub ssh_host_fingerprint: Option<String>,
    pub capabilities: DriverCapabilitiesDto,
    pub transaction: TransactionStatusDto,
}

impl From<SessionInfo> for SessionInfoDto {
    fn from(s: SessionInfo) -> Self {
        Self {
            session_id: s.session_id,
            connection_id: s.connection_id,
            connection_name: s.connection_name,
            engine: s.engine.into(),
            environment: s.environment.into(),
            access_mode: s.access_mode.into(),
            via_ssh_tunnel: s.via_ssh_tunnel,
            ssh_host_fingerprint: s.ssh_host_fingerprint,
            capabilities: s.capabilities.into(),
            transaction: s.transaction.into(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct CellValueDto {
    pub kind: String,
    pub display_text: String,
    pub is_null: bool,
}

impl From<CellValue> for CellValueDto {
    fn from(v: CellValue) -> Self {
        let kind = match &v {
            CellValue::Null => "null",
            CellValue::Bool(_) => "bool",
            CellValue::Int(_) => "int",
            CellValue::Float(_) => "float",
            CellValue::Text(_) => "text",
            CellValue::Bytes(_) => "bytes",
            CellValue::Json(_) => "json",
            CellValue::Timestamp(_) => "timestamp",
        }
        .to_string();
        let is_null = v.is_null();
        let display_text = v.display_preview();
        Self {
            kind,
            display_text,
            is_null,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ColumnMetaDto {
    pub name: String,
    pub data_type: String,
    pub nullable: Option<bool>,
}

impl From<ColumnMeta> for ColumnMetaDto {
    fn from(c: ColumnMeta) -> Self {
        Self {
            name: c.name,
            data_type: c.data_type,
            nullable: c.nullable,
        }
    }
}

#[derive(Debug, Clone)]
pub struct QueryResultDto {
    pub is_tabular: bool,
    pub columns: Vec<ColumnMetaDto>,
    pub rows: Vec<Vec<CellValueDto>>,
    pub truncated: bool,
    pub affected_rows: u64,
    pub message: String,
    pub elapsed_ms: u64,
    pub warnings: Vec<String>,
}

impl From<QueryExecutionResult> for QueryResultDto {
    fn from(r: QueryExecutionResult) -> Self {
        match r.payload {
            QueryPayload::Tabular {
                columns,
                rows,
                truncated,
                ..
            } => Self {
                is_tabular: true,
                columns: columns.into_iter().map(Into::into).collect(),
                rows: rows
                    .into_iter()
                    .map(|row| row.into_iter().map(Into::into).collect())
                    .collect(),
                truncated,
                affected_rows: 0,
                message: String::new(),
                elapsed_ms: r.elapsed_ms,
                warnings: r.warnings,
            },
            QueryPayload::CommandResult {
                affected_rows,
                message,
            } => Self {
                is_tabular: false,
                columns: Vec::new(),
                rows: Vec::new(),
                truncated: false,
                affected_rows,
                message,
                elapsed_ms: r.elapsed_ms,
                warnings: r.warnings,
            },
            QueryPayload::DocumentList { documents } => Self {
                is_tabular: true,
                columns: vec![ColumnMetaDto {
                    name: "document".to_string(),
                    data_type: "json".to_string(),
                    nullable: Some(false),
                }],
                rows: documents
                    .into_iter()
                    .map(|doc| {
                        vec![CellValueDto {
                            kind: "json".to_string(),
                            display_text: doc,
                            is_null: false,
                        }]
                    })
                    .collect(),
                truncated: false,
                affected_rows: 0,
                message: String::new(),
                elapsed_ms: r.elapsed_ms,
                warnings: r.warnings,
            },
            QueryPayload::KeyValueList { entries } => Self {
                is_tabular: true,
                columns: vec![
                    ColumnMetaDto {
                        name: "key".to_string(),
                        data_type: "text".to_string(),
                        nullable: Some(false),
                    },
                    ColumnMetaDto {
                        name: "value".to_string(),
                        data_type: "text".to_string(),
                        nullable: Some(true),
                    },
                ],
                rows: entries
                    .into_iter()
                    .map(|e| {
                        vec![
                            CellValueDto {
                                kind: "text".to_string(),
                                display_text: e.key,
                                is_null: false,
                            },
                            CellValueDto {
                                kind: "text".to_string(),
                                display_text: e.value,
                                is_null: false,
                            },
                        ]
                    })
                    .collect(),
                truncated: false,
                affected_rows: 0,
                message: String::new(),
                elapsed_ms: r.elapsed_ms,
                warnings: r.warnings,
            },
        }
    }
}

#[derive(Debug, Clone)]
pub struct SchemaNodeDto {
    pub id: String,
    pub name: String,
    pub schema: Option<String>,
    pub kind: String,
    pub row_count_estimate: Option<u64>,
    pub children: Vec<SchemaNodeDto>,
}

impl From<SchemaNode> for SchemaNodeDto {
    fn from(n: SchemaNode) -> Self {
        let kind = match n.kind {
            SchemaNodeKind::Database => "database",
            SchemaNodeKind::Schema => "schema",
            SchemaNodeKind::Folder => "folder",
            SchemaNodeKind::Table => "table",
            SchemaNodeKind::View => "view",
            SchemaNodeKind::MaterializedView => "materialized_view",
            SchemaNodeKind::Collection => "collection",
            SchemaNodeKind::Index => "index",
            SchemaNodeKind::Trigger => "trigger",
            SchemaNodeKind::Function => "function",
            SchemaNodeKind::Procedure => "procedure",
            SchemaNodeKind::Aggregate => "aggregate",
            SchemaNodeKind::Sequence => "sequence",
            SchemaNodeKind::DataType => "data_type",
            SchemaNodeKind::Extension => "extension",
            SchemaNodeKind::Event => "event",
            SchemaNodeKind::Macro => "macro",
            SchemaNodeKind::Module => "module",
            SchemaNodeKind::KeyNamespace => "key_namespace",
        }
        .to_string();
        Self {
            id: n.id,
            name: n.name,
            schema: n.schema,
            kind,
            row_count_estimate: n.row_count_estimate,
            children: n.children.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableColumnInfoDto {
    pub name: String,
    pub data_type: String,
    pub nullable: bool,
    pub default_value: Option<String>,
    pub is_primary_key: bool,
    pub extra: Option<String>,
    pub comment: Option<String>,
}

impl From<TableColumnInfo> for TableColumnInfoDto {
    fn from(c: TableColumnInfo) -> Self {
        Self {
            name: c.name,
            data_type: c.data_type,
            nullable: c.nullable,
            default_value: c.default_value,
            is_primary_key: c.is_primary_key,
            extra: c.extra,
            comment: c.comment,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableIndexInfoDto {
    pub name: String,
    pub columns: Vec<String>,
    pub is_unique: bool,
    pub is_primary: bool,
}

impl From<TableIndexInfo> for TableIndexInfoDto {
    fn from(i: TableIndexInfo) -> Self {
        Self {
            name: i.name,
            columns: i.columns,
            is_unique: i.is_unique,
            is_primary: i.is_primary,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableForeignKeyInfoDto {
    pub name: String,
    pub columns: Vec<String>,
    pub ref_schema: Option<String>,
    pub ref_table: String,
    pub ref_columns: Vec<String>,
    pub on_update: String,
    pub on_delete: String,
}

impl From<TableForeignKeyInfo> for TableForeignKeyInfoDto {
    fn from(f: TableForeignKeyInfo) -> Self {
        Self {
            name: f.name,
            columns: f.columns,
            ref_schema: f.ref_schema,
            ref_table: f.ref_table,
            ref_columns: f.ref_columns,
            on_update: f.on_update,
            on_delete: f.on_delete,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableConstraintInfoDto {
    pub name: String,
    pub kind: String,
    pub definition: String,
}

impl From<TableConstraintInfo> for TableConstraintInfoDto {
    fn from(c: TableConstraintInfo) -> Self {
        Self {
            name: c.name,
            kind: c.kind,
            definition: c.definition,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableTriggerInfoDto {
    pub name: String,
    pub timing: String,
    pub event: String,
    pub definition: String,
}

impl From<TableTriggerInfo> for TableTriggerInfoDto {
    fn from(t: TableTriggerInfo) -> Self {
        Self {
            name: t.name,
            timing: t.timing,
            event: t.event,
            definition: t.definition,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TablePartitionInfoDto {
    pub name: String,
    pub method: String,
    pub expression: String,
    pub bound: String,
    pub row_count_estimate: Option<u64>,
}

impl From<TablePartitionInfo> for TablePartitionInfoDto {
    fn from(p: TablePartitionInfo) -> Self {
        Self {
            name: p.name,
            method: p.method,
            expression: p.expression,
            bound: p.bound,
            row_count_estimate: p.row_count_estimate,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableDetailsDto {
    pub schema: Option<String>,
    pub name: String,
    pub columns: Vec<TableColumnInfoDto>,
    pub indexes: Vec<TableIndexInfoDto>,
    pub foreign_keys: Vec<TableForeignKeyInfoDto>,
    pub constraints: Vec<TableConstraintInfoDto>,
    pub triggers: Vec<TableTriggerInfoDto>,
    pub partitions: Vec<TablePartitionInfoDto>,
    pub ddl: Option<String>,
    pub table_comment: Option<String>,
}

impl From<TableDetails> for TableDetailsDto {
    fn from(d: TableDetails) -> Self {
        Self {
            schema: d.schema,
            name: d.name,
            columns: d.columns.into_iter().map(Into::into).collect(),
            indexes: d.indexes.into_iter().map(Into::into).collect(),
            foreign_keys: d.foreign_keys.into_iter().map(Into::into).collect(),
            constraints: d.constraints.into_iter().map(Into::into).collect(),
            triggers: d.triggers.into_iter().map(Into::into).collect(),
            partitions: d.partitions.into_iter().map(Into::into).collect(),
            ddl: d.ddl,
            table_comment: d.table_comment,
        }
    }
}

#[derive(Debug, Clone)]
pub struct QuerySafetyDto {
    pub level: String,
    pub category: String,
    pub is_write: bool,
    pub is_ddl_or_admin: bool,
    pub statement_count: u32,
    pub reasons: Vec<String>,
}

impl From<QuerySafetyReport> for QuerySafetyDto {
    fn from(r: QuerySafetyReport) -> Self {
        Self {
            level: match r.level {
                SafetyLevel::Safe => "safe".to_string(),
                SafetyLevel::Caution => "caution".to_string(),
                SafetyLevel::Destructive => "destructive".to_string(),
            },
            category: match r.category {
                StatementCategory::Read => "read".to_string(),
                StatementCategory::Transaction => "transaction".to_string(),
                StatementCategory::DataWrite => "data_write".to_string(),
                StatementCategory::SchemaOrAdmin => "schema_admin".to_string(),
            },
            is_write: r.is_write,
            is_ddl_or_admin: r.is_ddl_or_admin,
            statement_count: r.statement_count as u32,
            reasons: r.reasons,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FilterOperatorDto {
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

impl From<FilterOperatorDto> for FilterOperator {
    fn from(v: FilterOperatorDto) -> Self {
        match v {
            FilterOperatorDto::Eq => Self::Eq,
            FilterOperatorDto::Neq => Self::Neq,
            FilterOperatorDto::Contains => Self::Contains,
            FilterOperatorDto::StartsWith => Self::StartsWith,
            FilterOperatorDto::Gt => Self::Gt,
            FilterOperatorDto::Gte => Self::Gte,
            FilterOperatorDto::Lt => Self::Lt,
            FilterOperatorDto::Lte => Self::Lte,
            FilterOperatorDto::IsNull => Self::IsNull,
            FilterOperatorDto::IsNotNull => Self::IsNotNull,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableFilterDto {
    pub column: String,
    pub operator: FilterOperatorDto,
    pub value: Option<String>,
}

impl From<TableFilterDto> for TableFilterSpec {
    fn from(f: TableFilterDto) -> Self {
        Self {
            column: f.column,
            operator: f.operator.into(),
            value: f.value,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableSortDto {
    pub column: String,
    pub ascending: bool,
}

impl From<TableSortDto> for TableSortSpec {
    fn from(s: TableSortDto) -> Self {
        Self {
            column: s.column,
            ascending: s.ascending,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableQuerySpecDto {
    pub schema: Option<String>,
    pub table: String,
    pub limit: u32,
    pub offset: u32,
    pub sort: Option<TableSortDto>,
    pub filters: Vec<TableFilterDto>,
}

impl From<TableQuerySpecDto> for TableQuerySpec {
    fn from(q: TableQuerySpecDto) -> Self {
        Self {
            schema: q.schema,
            table: q.table,
            limit: q.limit as usize,
            offset: q.offset as usize,
            sort: q.sort.map(Into::into),
            filters: q.filters.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct TablePageResultDto {
    pub result: QueryResultDto,
    pub total_rows: Option<u64>,
    pub executed_sql: String,
}

impl From<TablePageResult> for TablePageResultDto {
    fn from(p: TablePageResult) -> Self {
        Self {
            result: p.result.into(),
            total_rows: p.total_rows,
            executed_sql: p.executed_sql,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ColumnValueInputDto {
    pub column: String,
    pub value: Option<String>,
}

impl From<ColumnValueInputDto> for ColumnValueInput {
    fn from(c: ColumnValueInputDto) -> Self {
        Self {
            column: c.column,
            value: c.value,
        }
    }
}

#[derive(Debug, Clone)]
pub struct RowUpdateInputDto {
    pub match_columns: Vec<ColumnValueInputDto>,
    pub set_columns: Vec<ColumnValueInputDto>,
}

impl From<RowUpdateInputDto> for RowUpdateInput {
    fn from(u: RowUpdateInputDto) -> Self {
        Self {
            match_columns: u.match_columns.into_iter().map(Into::into).collect(),
            set_columns: u.set_columns.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct RowDeleteInputDto {
    pub match_columns: Vec<ColumnValueInputDto>,
}

impl From<RowDeleteInputDto> for RowDeleteInput {
    fn from(d: RowDeleteInputDto) -> Self {
        Self {
            match_columns: d.match_columns.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct StagedTableChangesDto {
    pub schema: Option<String>,
    pub table: String,
    pub inserts: Vec<Vec<ColumnValueInputDto>>,
    pub updates: Vec<RowUpdateInputDto>,
    pub deletes: Vec<RowDeleteInputDto>,
}

impl From<StagedTableChangesDto> for StagedTableChanges {
    fn from(s: StagedTableChangesDto) -> Self {
        Self {
            schema: s.schema,
            table: s.table,
            inserts: s
                .inserts
                .into_iter()
                .map(|r| r.into_iter().map(Into::into).collect())
                .collect(),
            updates: s.updates.into_iter().map(Into::into).collect(),
            deletes: s.deletes.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct CommitChangesReportDto {
    pub inserted: u64,
    pub updated: u64,
    pub deleted: u64,
    pub elapsed_ms: u64,
}

impl From<CommitChangesReport> for CommitChangesReportDto {
    fn from(r: CommitChangesReport) -> Self {
        Self {
            inserted: r.inserted,
            updated: r.updated,
            deleted: r.deleted,
            elapsed_ms: r.elapsed_ms,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ColumnDefInputDto {
    pub name: String,
    pub data_type: String,
    pub nullable: bool,
    pub default_value: Option<String>,
    pub is_primary_key: bool,
    pub auto_increment: bool,
    pub auto_uuid: bool,
    pub comment: Option<String>,
}

impl From<ColumnDefInputDto> for ColumnDefInput {
    fn from(c: ColumnDefInputDto) -> Self {
        Self {
            name: c.name,
            data_type: c.data_type,
            nullable: c.nullable,
            default_value: c.default_value,
            is_primary_key: c.is_primary_key,
            auto_increment: c.auto_increment,
            auto_uuid: c.auto_uuid,
            comment: c.comment,
        }
    }
}

#[derive(Debug, Clone)]
pub struct AlterColumnInputDto {
    pub old_name: String,
    pub new_name: String,
    pub data_type: String,
    pub nullable: bool,
    pub default_value: Option<String>,
    pub auto_increment: bool,
    pub auto_uuid: bool,
    pub comment: Option<String>,
}

impl From<AlterColumnInputDto> for AlterColumnInput {
    fn from(a: AlterColumnInputDto) -> Self {
        Self {
            old_name: a.old_name,
            new_name: a.new_name,
            data_type: a.data_type,
            nullable: a.nullable,
            default_value: a.default_value,
            auto_increment: a.auto_increment,
            auto_uuid: a.auto_uuid,
            comment: a.comment,
        }
    }
}

#[derive(Debug, Clone)]
pub struct CreateIndexInputDto {
    pub name: String,
    pub columns: Vec<String>,
    pub is_unique: bool,
}

impl From<CreateIndexInputDto> for CreateIndexInput {
    fn from(i: CreateIndexInputDto) -> Self {
        Self {
            name: i.name,
            columns: i.columns,
            is_unique: i.is_unique,
        }
    }
}

#[derive(Debug, Clone)]
pub struct AddForeignKeyInputDto {
    pub name: String,
    pub columns: Vec<String>,
    pub ref_schema: Option<String>,
    pub ref_table: String,
    pub ref_columns: Vec<String>,
    pub on_delete: String,
    pub on_update: String,
}

impl From<AddForeignKeyInputDto> for AddForeignKeyInput {
    fn from(f: AddForeignKeyInputDto) -> Self {
        Self {
            name: f.name,
            columns: f.columns,
            ref_schema: f.ref_schema,
            ref_table: f.ref_table,
            ref_columns: f.ref_columns,
            on_delete: f.on_delete,
            on_update: f.on_update,
        }
    }
}

#[derive(Debug, Clone)]
pub struct AddConstraintInputDto {
    pub name: String,
    pub kind: String,
    pub columns: Vec<String>,
    pub check_expression: Option<String>,
}

impl From<AddConstraintInputDto> for AddConstraintInput {
    fn from(c: AddConstraintInputDto) -> Self {
        Self {
            name: c.name,
            kind: c.kind,
            columns: c.columns,
            check_expression: c.check_expression,
        }
    }
}

#[derive(Debug, Clone)]
pub struct EnumTypeInfoDto {
    pub schema: Option<String>,
    pub name: String,
    pub values: Vec<String>,
}

impl From<EnumTypeInfo> for EnumTypeInfoDto {
    fn from(e: EnumTypeInfo) -> Self {
        Self {
            schema: e.schema,
            name: e.name,
            values: e.values,
        }
    }
}

#[derive(Debug, Clone)]
pub struct SequenceInfoDto {
    pub schema: Option<String>,
    pub name: String,
    pub last_value: Option<i64>,
    pub increment_by: i64,
}

impl From<SequenceInfo> for SequenceInfoDto {
    fn from(s: SequenceInfo) -> Self {
        Self {
            schema: s.schema,
            name: s.name,
            last_value: s.last_value,
            increment_by: s.increment_by,
        }
    }
}

#[derive(Debug, Clone)]
pub struct DatabaseObjectsInfoDto {
    pub enums: Vec<EnumTypeInfoDto>,
    pub sequences: Vec<SequenceInfoDto>,
}

impl From<DatabaseObjectsInfo> for DatabaseObjectsInfoDto {
    fn from(d: DatabaseObjectsInfo) -> Self {
        Self {
            enums: d.enums.into_iter().map(Into::into).collect(),
            sequences: d.sequences.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct ErTableNodeDto {
    pub schema: Option<String>,
    pub name: String,
    pub columns: Vec<TableColumnInfoDto>,
}

impl From<ErTableNode> for ErTableNodeDto {
    fn from(t: ErTableNode) -> Self {
        Self {
            schema: t.schema,
            name: t.name,
            columns: t.columns.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct ErRelationEdgeDto {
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

impl From<ErRelationEdge> for ErRelationEdgeDto {
    fn from(r: ErRelationEdge) -> Self {
        Self {
            name: r.name,
            from_schema: r.from_schema,
            from_table: r.from_table,
            from_columns: r.from_columns,
            to_schema: r.to_schema,
            to_table: r.to_table,
            to_columns: r.to_columns,
            on_delete: r.on_delete,
            on_update: r.on_update,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ErDiagramDataDto {
    pub tables: Vec<ErTableNodeDto>,
    pub relations: Vec<ErRelationEdgeDto>,
}

impl From<ErDiagramData> for ErDiagramDataDto {
    fn from(d: ErDiagramData) -> Self {
        Self {
            tables: d.tables.into_iter().map(Into::into).collect(),
            relations: d.relations.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct SqlScriptReportDto {
    pub executed_statements: u64,
    pub total_affected_rows: u64,
    pub elapsed_ms: u64,
    pub summary: String,
}

impl From<SqlScriptReport> for SqlScriptReportDto {
    fn from(r: SqlScriptReport) -> Self {
        Self {
            executed_statements: r.executed_statements,
            total_affected_rows: r.total_affected_rows,
            elapsed_ms: r.elapsed_ms,
            summary: r.summary,
        }
    }
}

#[derive(Debug, Clone)]
pub struct MaintenanceReportDto {
    pub operation: String,
    pub executed_sql: String,
    pub output: String,
    pub elapsed_ms: u64,
}

impl From<MaintenanceReport> for MaintenanceReportDto {
    fn from(r: MaintenanceReport) -> Self {
        Self {
            operation: r.operation,
            executed_sql: r.executed_sql,
            output: r.output,
            elapsed_ms: r.elapsed_ms,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BackupModeDto {
    StructureAndData,
    StructureOnly,
    DataOnly,
    SqliteBinary,
    DuckDbBinary,
}

impl From<BackupModeDto> for BackupMode {
    fn from(v: BackupModeDto) -> Self {
        match v {
            BackupModeDto::StructureAndData => Self::StructureAndData,
            BackupModeDto::StructureOnly => Self::StructureOnly,
            BackupModeDto::DataOnly => Self::DataOnly,
            BackupModeDto::SqliteBinary => Self::SqliteBinary,
            BackupModeDto::DuckDbBinary => Self::DuckDbBinary,
        }
    }
}

#[derive(Debug, Clone)]
pub struct BackupConfigDto {
    pub schema: Option<String>,
    pub tables: Vec<String>,
    pub mode: BackupModeDto,
    pub include_drop_table: bool,
    pub wrap_in_transaction: bool,
    pub disable_fk_checks: bool,
    pub compress_gzip: bool,
    pub batch_size: u32,
    pub output_path: String,
}

impl From<BackupConfigDto> for BackupConfig {
    fn from(c: BackupConfigDto) -> Self {
        Self {
            schema: c.schema,
            tables: c.tables,
            mode: c.mode.into(),
            include_drop_table: c.include_drop_table,
            wrap_in_transaction: c.wrap_in_transaction,
            disable_fk_checks: c.disable_fk_checks,
            compress_gzip: c.compress_gzip,
            batch_size: c.batch_size,
            output_path: c.output_path,
        }
    }
}

#[derive(Debug, Clone)]
pub struct BackupReportDto {
    pub output_path: String,
    pub tables_backed_up: u64,
    pub rows_backed_up: u64,
    pub bytes_written: u64,
    pub compressed: bool,
    pub elapsed_ms: u64,
    pub summary: String,
    pub warnings: Vec<String>,
}

impl From<BackupReport> for BackupReportDto {
    fn from(r: BackupReport) -> Self {
        Self {
            output_path: r.output_path,
            tables_backed_up: r.tables_backed_up,
            rows_backed_up: r.rows_backed_up,
            bytes_written: r.bytes_written,
            compressed: r.compressed,
            elapsed_ms: r.elapsed_ms,
            summary: r.summary,
            warnings: r.warnings,
        }
    }
}

#[derive(Debug, Clone)]
pub struct BackupFilePreviewDto {
    pub path: String,
    pub file_size_bytes: u64,
    pub is_gzip: bool,
    pub is_sqlite_binary: bool,
    pub is_duckdb_binary: bool,
    pub header_preview: String,
    pub detected_engine: Option<String>,
}

impl From<BackupFilePreview> for BackupFilePreviewDto {
    fn from(p: BackupFilePreview) -> Self {
        Self {
            path: p.path,
            file_size_bytes: p.file_size_bytes,
            is_gzip: p.is_gzip,
            is_sqlite_binary: p.is_sqlite_binary,
            is_duckdb_binary: p.is_duckdb_binary,
            header_preview: p.header_preview,
            detected_engine: p.detected_engine,
        }
    }
}

#[derive(Debug, Clone)]
pub struct RestoreReportDto {
    pub source_path: String,
    pub executed_statements: u64,
    pub total_affected_rows: u64,
    pub elapsed_ms: u64,
    pub summary: String,
}

impl From<RestoreReport> for RestoreReportDto {
    fn from(r: RestoreReport) -> Self {
        Self {
            source_path: r.source_path,
            executed_statements: r.executed_statements,
            total_affected_rows: r.total_affected_rows,
            elapsed_ms: r.elapsed_ms,
            summary: r.summary,
        }
    }
}

#[derive(Debug, Clone)]
pub struct DryRunReportDto {
    pub affected_rows: u64,
    pub returned_rows: u64,
    pub elapsed_ms: u64,
    pub message: String,
    pub rolled_back: bool,
}

impl From<DryRunReport> for DryRunReportDto {
    fn from(r: DryRunReport) -> Self {
        Self {
            affected_rows: r.affected_rows,
            returned_rows: r.returned_rows,
            elapsed_ms: r.elapsed_ms,
            message: r.message,
            rolled_back: r.rolled_back,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ExplainStepInfoDto {
    pub label: String,
    pub detail: String,
    pub is_full_scan: bool,
    pub is_index_scan: bool,
    pub estimated_rows: Option<u64>,
}

impl From<ExplainStepInfo> for ExplainStepInfoDto {
    fn from(s: ExplainStepInfo) -> Self {
        Self {
            label: s.label,
            detail: s.detail,
            is_full_scan: s.is_full_scan,
            is_index_scan: s.is_index_scan,
            estimated_rows: s.estimated_rows,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ExplainPlanReportDto {
    pub engine: EngineKindDto,
    pub executed_sql: String,
    pub steps: Vec<ExplainStepInfoDto>,
    pub raw_plan: String,
    pub has_full_scan: bool,
    pub elapsed_ms: u64,
}

impl From<ExplainPlanReport> for ExplainPlanReportDto {
    fn from(r: ExplainPlanReport) -> Self {
        Self {
            engine: r.engine.into(),
            executed_sql: r.executed_sql,
            steps: r.steps.into_iter().map(Into::into).collect(),
            raw_plan: r.raw_plan,
            has_full_scan: r.has_full_scan,
            elapsed_ms: r.elapsed_ms,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ColumnTopValueDto {
    pub value: String,
    pub count: u64,
}

impl From<ColumnTopValue> for ColumnTopValueDto {
    fn from(v: ColumnTopValue) -> Self {
        Self {
            value: v.value,
            count: v.count,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ColumnStatsReportDto {
    pub column: String,
    pub total_rows: u64,
    pub non_null_rows: u64,
    pub null_rows: u64,
    pub distinct_count: u64,
    pub min_value: Option<String>,
    pub max_value: Option<String>,
    pub avg_value: Option<String>,
    pub top_values: Vec<ColumnTopValueDto>,
    pub elapsed_ms: u64,
}

impl From<ColumnStatsReport> for ColumnStatsReportDto {
    fn from(r: ColumnStatsReport) -> Self {
        Self {
            column: r.column,
            total_rows: r.total_rows,
            non_null_rows: r.non_null_rows,
            null_rows: r.null_rows,
            distinct_count: r.distinct_count,
            min_value: r.min_value,
            max_value: r.max_value,
            avg_value: r.avg_value,
            top_values: r.top_values.into_iter().map(Into::into).collect(),
            elapsed_ms: r.elapsed_ms,
        }
    }
}

#[derive(Debug, Clone)]
pub struct TableSizeInfoDto {
    pub schema: Option<String>,
    pub name: String,
    pub row_count_estimate: Option<u64>,
    pub data_bytes: u64,
    pub index_bytes: u64,
    pub total_bytes: u64,
}

impl From<TableSizeInfo> for TableSizeInfoDto {
    fn from(t: TableSizeInfo) -> Self {
        Self {
            schema: t.schema,
            name: t.name,
            row_count_estimate: t.row_count_estimate,
            data_bytes: t.data_bytes,
            index_bytes: t.index_bytes,
            total_bytes: t.total_bytes,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ActiveQueryInfoDto {
    pub pid: String,
    pub user: String,
    pub state: String,
    pub duration_secs: Option<i64>,
    pub query: String,
}

impl From<ActiveQueryInfo> for ActiveQueryInfoDto {
    fn from(q: ActiveQueryInfo) -> Self {
        Self {
            pid: q.pid,
            user: q.user,
            state: q.state,
            duration_secs: q.duration_secs,
            query: q.query,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ServerMonitorReportDto {
    pub engine: EngineKindDto,
    pub server_version: String,
    pub database_size_bytes: Option<u64>,
    pub table_sizes: Vec<TableSizeInfoDto>,
    pub active_queries: Vec<ActiveQueryInfoDto>,
    pub elapsed_ms: u64,
}

impl From<ServerMonitorReport> for ServerMonitorReportDto {
    fn from(r: ServerMonitorReport) -> Self {
        Self {
            engine: r.engine.into(),
            server_version: r.server_version,
            database_size_bytes: r.database_size_bytes,
            table_sizes: r.table_sizes.into_iter().map(Into::into).collect(),
            active_queries: r.active_queries.into_iter().map(Into::into).collect(),
            elapsed_ms: r.elapsed_ms,
        }
    }
}
