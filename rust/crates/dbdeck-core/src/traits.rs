use async_trait::async_trait;

use crate::error::DbResult;
use crate::model::{
    AccessMode, ConnectionConfig, DriverCapabilities, EngineKind, IsolationLevel,
    QueryExecutionResult, SchemaNode, SshTunnelConfig, TableDetails, TransactionStatus,
};

/// Modular database driver factory. Adding MongoDB, Redis, ClickHouse, etc.
/// simply implements this trait and registers it in `DriverRegistry`.
#[async_trait]
pub trait DatabaseDriver: Send + Sync {
    fn kind(&self) -> EngineKind;

    fn capabilities(&self) -> DriverCapabilities;

    /// Opens a dedicated session. When an SSH tunnel is active, `resolved_host`
    /// and `resolved_port` point to the local forwarded endpoint.
    async fn connect(
        &self,
        config: &ConnectionConfig,
        resolved_host: Option<&str>,
        resolved_port: Option<u16>,
    ) -> DbResult<Box<dyn DatabaseSession>>;
}

/// Active connection pinned to a workspace tab so transactions, session
/// variables, and temporary tables stay deterministic.
#[async_trait]
pub trait DatabaseSession: Send + Sync {
    fn kind(&self) -> EngineKind;

    fn capabilities(&self) -> DriverCapabilities;

    async fn access_mode(&self) -> AccessMode;

    async fn set_access_mode(&self, mode: AccessMode) -> DbResult<AccessMode>;

    async fn ping(&self) -> DbResult<u64>;

    async fn execute(&self, query: &str, max_rows: usize) -> DbResult<QueryExecutionResult>;

    /// Requests cancellation of any currently running query on this session.
    /// Implementations must NOT wait on the main connection execution lock.
    async fn cancel_query(&self) -> DbResult<()> {
        Err(crate::error::DbError::UnsupportedCapability(format!(
            "Query cancellation is not supported on {}",
            self.kind().display_name()
        )))
    }

    async fn list_schema_tree(&self) -> DbResult<Vec<SchemaNode>>;

    async fn describe_table(&self, schema: Option<&str>, table: &str) -> DbResult<TableDetails>;

    async fn preview_table(
        &self,
        schema: Option<&str>,
        table: &str,
        limit: usize,
        offset: usize,
    ) -> DbResult<QueryExecutionResult>;

    async fn begin_transaction(&self, isolation: IsolationLevel) -> DbResult<TransactionStatus>;

    async fn commit_transaction(&self) -> DbResult<TransactionStatus>;

    async fn rollback_transaction(&self) -> DbResult<TransactionStatus>;

    async fn create_savepoint(&self, name: &str) -> DbResult<TransactionStatus>;

    async fn rollback_to_savepoint(&self, name: &str) -> DbResult<TransactionStatus>;

    async fn release_savepoint(&self, name: &str) -> DbResult<TransactionStatus>;

    async fn transaction_status(&self) -> TransactionStatus;

    async fn close(&self) -> DbResult<()>;
}

/// Running network tunnel instance (SSH today, SSM/WireGuard/etc. tomorrow).
#[async_trait]
pub trait TunnelHandle: Send + Sync {
    fn local_host(&self) -> &str;

    fn local_port(&self) -> u16;

    fn host_fingerprint(&self) -> Option<&str>;

    async fn is_alive(&self) -> bool;

    async fn close(&self) -> DbResult<()>;
}

#[async_trait]
pub trait TunnelProvider: Send + Sync {
    fn name(&self) -> &'static str;

    async fn open(
        &self,
        config: &SshTunnelConfig,
        target_host: &str,
        target_port: u16,
    ) -> DbResult<Box<dyn TunnelHandle>>;
}
