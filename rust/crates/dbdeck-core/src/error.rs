use thiserror::Error;

pub type DbResult<T> = Result<T, DbError>;

#[derive(Debug, Error)]
pub enum DbError {
    #[error("Invalid configuration: {0}")]
    InvalidConfig(String),

    #[error("Connection failed: {0}")]
    ConnectionFailed(String),

    #[error("Authentication failed: {0}")]
    AuthenticationFailed(String),

    #[error("SSH tunnel error: {0}")]
    TunnelError(String),

    #[error("Query error: {message}")]
    QueryError {
        message: String,
        code: Option<String>,
        position: Option<u32>,
    },

    #[error("Transaction error: {0}")]
    TransactionError(String),

    #[error("Unsupported capability: {0}")]
    UnsupportedCapability(String),

    #[error("Session not found: {0}")]
    SessionNotFound(String),

    #[error("Operation cancelled")]
    Cancelled,

    #[error("Access mode '{mode}' blocked query: {reason}")]
    AccessModeViolation { mode: String, reason: String },

    #[error("Internal error: {0}")]
    Internal(String),
}

impl DbError {
    pub fn query(message: impl Into<String>) -> Self {
        Self::QueryError {
            message: message.into(),
            code: None,
            position: None,
        }
    }
}
