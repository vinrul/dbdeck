pub mod builders;

use dbdeck_core::{AccessMode, DbError, DbResult, EngineKind};
use serde::{Deserialize, Serialize};
use sqlparser::ast::{Statement, Update};
use sqlparser::dialect::{Dialect, MySqlDialect, PostgreSqlDialect, SQLiteDialect};
use sqlparser::parser::Parser;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SafetyLevel {
    Safe,
    Caution,
    Destructive,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StatementCategory {
    Read,
    Transaction,
    DataWrite,
    SchemaOrAdmin,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct QuerySafetyReport {
    pub level: SafetyLevel,
    pub category: StatementCategory,
    pub is_write: bool,
    pub is_ddl_or_admin: bool,
    pub statement_count: usize,
    pub reasons: Vec<String>,
}

/// Safely quotes a SQL identifier according to the target database dialect.
pub fn quote_identifier(ident: &str, engine: EngineKind) -> String {
    match engine {
        EngineKind::Mysql | EngineKind::MariaDb => {
            format!("`{}`", ident.replace('`', "``"))
        }
        EngineKind::Postgres
        | EngineKind::Sqlite
        | EngineKind::DuckDb
        | EngineKind::MongoDb
        | EngineKind::Redis => {
            format!("\"{}\"", ident.replace('"', "\"\""))
        }
    }
}

/// Builds a qualified `schema.table` or `table` identifier safely.
pub fn quote_table_ref(schema: Option<&str>, table: &str, engine: EngineKind) -> String {
    match schema.filter(|s| !s.trim().is_empty()) {
        Some(s) => format!(
            "{}.{}",
            quote_identifier(s, engine),
            quote_identifier(table, engine)
        ),
        None => quote_identifier(table, engine),
    }
}

/// Validates a SQL savepoint name to prevent SQL injection.
pub fn validate_savepoint_name(name: &str) -> Result<(), String> {
    if name.is_empty() || name.len() > 64 {
        return Err("Savepoint name must be 1..=64 characters".to_string());
    }
    let valid = name
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '_');
    if !valid || name.chars().next().is_some_and(|c| c.is_ascii_digit()) {
        return Err(
            "Savepoint name must start with a letter or '_' and contain only ASCII letters, digits, or '_'"
                .to_string(),
        );
    }
    Ok(())
}

/// Enforces `AccessMode` on a query/command batch before it reaches the database.
/// Supports SQL dialects (PostgreSQL, MySQL, MariaDB, SQLite, DuckDB) as well as
/// Redis commands and MongoDB document/shell queries.
pub fn enforce_access_mode(sql: &str, engine: EngineKind, mode: AccessMode) -> DbResult<()> {
    if mode == AccessMode::Full {
        return Ok(());
    }

    let trimmed = sql.trim();
    if trimmed.is_empty() {
        return Ok(());
    }

    match engine {
        EngineKind::Redis => {
            let report = analyze_redis_command(trimmed);
            validate_category(mode, report.category)
        }
        EngineKind::MongoDb => {
            let report = analyze_mongodb_query(trimmed);
            validate_category(mode, report.category)
        }
        _ => {
            let dialect = dialect_for(engine);
            match Parser::parse_sql(dialect.as_ref(), trimmed) {
                Ok(statements) => {
                    for stmt in &statements {
                        let category = classify_statement(stmt);
                        validate_category(mode, category)?;
                    }
                    Ok(())
                }
                Err(_) => {
                    // Fail-closed heuristic for dialect-specific syntax not recognized by sqlparser.
                    let category = heuristic_category(trimmed);
                    validate_category(mode, category)
                }
            }
        }
    }
}

fn validate_category(mode: AccessMode, category: StatementCategory) -> DbResult<()> {
    match (mode, category) {
        (AccessMode::Full, _) => Ok(()),
        (AccessMode::Read, StatementCategory::Read | StatementCategory::Transaction) => Ok(()),
        (AccessMode::Read, StatementCategory::DataWrite) => Err(DbError::AccessModeViolation {
            mode: mode.display_name().to_string(),
            reason: "Data modification statements (INSERT, UPDATE, DELETE, MERGE) require 'Read-Write' or 'Full' mode.".to_string(),
        }),
        (AccessMode::Read, StatementCategory::SchemaOrAdmin) => {
            Err(DbError::AccessModeViolation {
                mode: mode.display_name().to_string(),
                reason: "Schema or administrative statements (CREATE, ALTER, DROP, TRUNCATE) require 'Full' mode.".to_string(),
            })
        }
        (
            AccessMode::ReadWrite,
            StatementCategory::Read | StatementCategory::Transaction | StatementCategory::DataWrite,
        ) => Ok(()),
        (AccessMode::ReadWrite, StatementCategory::SchemaOrAdmin) => {
            Err(DbError::AccessModeViolation {
                mode: mode.display_name().to_string(),
                reason: "Schema or structural changes (CREATE, ALTER, DROP, TRUNCATE, GRANT) are blocked in 'Read-Write' mode. Switch to 'Full' mode to modify table structures.".to_string(),
            })
        }
    }
}

/// Inspects a query/command for write operations, DDL/admin changes, and potentially
/// destructive actions across SQL, Redis, and MongoDB engines.
pub fn analyze_sql(sql: &str, engine: EngineKind) -> QuerySafetyReport {
    let trimmed = sql.trim();
    if trimmed.is_empty() {
        return QuerySafetyReport {
            level: SafetyLevel::Safe,
            category: StatementCategory::Read,
            is_write: false,
            is_ddl_or_admin: false,
            statement_count: 0,
            reasons: Vec::new(),
        };
    }

    match engine {
        EngineKind::Redis => analyze_redis_command(trimmed),
        EngineKind::MongoDb => analyze_mongodb_query(trimmed),
        _ => {
            let dialect = dialect_for(engine);
            match Parser::parse_sql(dialect.as_ref(), trimmed) {
                Ok(statements) => evaluate_statements(&statements),
                Err(_) => heuristic_analyze(trimmed),
            }
        }
    }
}

/// Heuristic check for whether a SQL string looks like a query returning rows.
pub fn looks_like_row_query(sql: &str) -> bool {
    let first = first_keyword(sql);
    matches!(
        first.as_deref(),
        Some("SELECT")
            | Some("WITH")
            | Some("PRAGMA")
            | Some("SHOW")
            | Some("DESCRIBE")
            | Some("DESC")
            | Some("EXPLAIN")
            | Some("SUMMARIZE")
            | Some("TABLE")
            | Some("VALUES")
    )
}

fn dialect_for(engine: EngineKind) -> Box<dyn Dialect> {
    match engine {
        EngineKind::Postgres | EngineKind::DuckDb => Box::new(PostgreSqlDialect {}),
        EngineKind::Mysql | EngineKind::MariaDb => Box::new(MySqlDialect {}),
        EngineKind::Sqlite | EngineKind::MongoDb | EngineKind::Redis => Box::new(SQLiteDialect {}),
    }
}

/// Classifies a Redis command string (e.g. `GET key`, `HGETALL user:1`, `SET a b`, `FLUSHDB`).
pub fn analyze_redis_command(input: &str) -> QuerySafetyReport {
    let parts: Vec<&str> = input.split_whitespace().collect();
    if parts.is_empty() {
        return QuerySafetyReport {
            level: SafetyLevel::Safe,
            category: StatementCategory::Read,
            is_write: false,
            is_ddl_or_admin: false,
            statement_count: 0,
            reasons: Vec::new(),
        };
    }
    let cmd = parts[0].to_uppercase();
    let sub = parts.get(1).map(|s| s.to_uppercase()).unwrap_or_default();

    let is_read = matches!(
        cmd.as_str(),
        "GET"
            | "MGET"
            | "EXISTS"
            | "TTL"
            | "PTTL"
            | "TYPE"
            | "STRLEN"
            | "GETRANGE"
            | "HGET"
            | "HGETALL"
            | "HMGET"
            | "HKEYS"
            | "HVALS"
            | "HLEN"
            | "HEXISTS"
            | "LRANGE"
            | "LLEN"
            | "LINDEX"
            | "SMEMBERS"
            | "SCARD"
            | "SISMEMBER"
            | "SMISMEMBER"
            | "ZRANGE"
            | "ZREVRANGE"
            | "ZRANGEBYSCORE"
            | "ZCARD"
            | "ZSCORE"
            | "ZCOUNT"
            | "ZRANK"
            | "SCAN"
            | "HSCAN"
            | "SSCAN"
            | "ZSCAN"
            | "KEYS"
            | "DBSIZE"
            | "INFO"
            | "PING"
            | "ECHO"
            | "TIME"
            | "SELECT"
            | "OBJECT"
            | "MEMORY"
            | "SLOWLOG"
            | "XRANGE"
            | "XREVRANGE"
            | "XLEN"
            | "XINFO"
            | "JSON.GET"
            | "FT.SEARCH"
            | "FT.INFO"
            | "FT._LIST"
    ) || (cmd == "CONFIG" && sub == "GET")
        || (cmd == "CLIENT" && sub == "LIST");

    if is_read {
        return QuerySafetyReport {
            level: SafetyLevel::Safe,
            category: StatementCategory::Read,
            is_write: false,
            is_ddl_or_admin: false,
            statement_count: 1,
            reasons: Vec::new(),
        };
    }

    let is_destructive_admin = matches!(
        cmd.as_str(),
        "FLUSHDB"
            | "FLUSHALL"
            | "SHUTDOWN"
            | "SWAPDB"
            | "ACL"
            | "DEBUG"
            | "SLAVEOF"
            | "REPLICAOF"
            | "MODULE"
            | "EVAL"
            | "EVALSHA"
            | "SCRIPT"
            | "SAVE"
            | "BGSAVE"
            | "BGREWRITEAOF"
    ) || (cmd == "CONFIG" && sub != "GET");

    if is_destructive_admin {
        return QuerySafetyReport {
            level: SafetyLevel::Destructive,
            category: StatementCategory::SchemaOrAdmin,
            is_write: true,
            is_ddl_or_admin: true,
            statement_count: 1,
            reasons: vec![format!("Administrative / destructive Redis command: {cmd}")],
        };
    }

    QuerySafetyReport {
        level: SafetyLevel::Caution,
        category: StatementCategory::DataWrite,
        is_write: true,
        is_ddl_or_admin: false,
        statement_count: 1,
        reasons: vec![format!("Modifies Redis data: {cmd}")],
    }
}

/// Classifies a MongoDB shell-style query (`db.users.find({...})`) or JSON command (`{"ping": 1}`).
pub fn analyze_mongodb_query(input: &str) -> QuerySafetyReport {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return QuerySafetyReport {
            level: SafetyLevel::Safe,
            category: StatementCategory::Read,
            is_write: false,
            is_ddl_or_admin: false,
            statement_count: 0,
            reasons: Vec::new(),
        };
    }
    let lower = trimmed.to_lowercase();

    // Destructive / schema operations first
    if lower.contains(".drop(")
        || lower.contains("dropdatabase")
        || lower.contains("dropcollection")
        || lower.contains("\"drop\"")
    {
        return QuerySafetyReport {
            level: SafetyLevel::Destructive,
            category: StatementCategory::SchemaOrAdmin,
            is_write: true,
            is_ddl_or_admin: true,
            statement_count: 1,
            reasons: vec!["MongoDB DROP permanently removes collection or database".to_string()],
        };
    }

    if lower.contains("createcollection")
        || lower.contains("createindex")
        || lower.contains("dropindex")
        || lower.contains("renamecollection")
        || lower.contains("\"$out\"")
        || lower.contains("\"$merge\"")
    {
        return QuerySafetyReport {
            level: SafetyLevel::Caution,
            category: StatementCategory::SchemaOrAdmin,
            is_write: true,
            is_ddl_or_admin: true,
            statement_count: 1,
            reasons: vec!["MongoDB schema / index management operation".to_string()],
        };
    }

    if lower.contains(".deletemany(")
        || lower.contains(".deleteone(")
        || lower.contains(".insertone(")
        || lower.contains(".insertmany(")
        || lower.contains(".updateone(")
        || lower.contains(".updatemany(")
        || lower.contains(".replaceone(")
        || lower.contains("\"insert\"")
        || lower.contains("\"update\"")
        || lower.contains("\"delete\"")
    {
        let destructive_delete = lower.contains("deletemany({})")
            || lower.contains("deletemany( {} )")
            || lower.contains("deletemany()");
        return QuerySafetyReport {
            level: if destructive_delete {
                SafetyLevel::Destructive
            } else {
                SafetyLevel::Caution
            },
            category: StatementCategory::DataWrite,
            is_write: true,
            is_ddl_or_admin: false,
            statement_count: 1,
            reasons: vec![if destructive_delete {
                "deleteMany({}) removes all documents in the collection".to_string()
            } else {
                "Modifies MongoDB documents".to_string()
            }],
        };
    }

    if lower.starts_with("use ")
        || lower.contains(".find(")
        || lower.contains(".findone(")
        || lower.contains(".aggregate(")
        || lower.contains(".countdocuments(")
        || lower.contains(".estimateddocumentcount(")
        || lower.contains(".count(")
        || lower.contains(".distinct(")
        || lower.contains(".getindexes(")
        || lower.contains(".stats(")
        || lower.contains("\"find\"")
        || lower.contains("\"aggregate\"")
        || lower.contains("\"count\"")
        || lower.contains("\"distinct\"")
        || lower.contains("\"ping\"")
        || lower.contains("\"listcollections\"")
        || lower.contains("\"listdatabases\"")
        || lower.contains("\"dbstats\"")
        || lower.contains("\"collstats\"")
        || lower.contains("\"serverstatus\"")
    {
        return QuerySafetyReport {
            level: SafetyLevel::Safe,
            category: StatementCategory::Read,
            is_write: false,
            is_ddl_or_admin: false,
            statement_count: 1,
            reasons: Vec::new(),
        };
    }

    // Fail-closed for unrecognized MongoDB expressions
    QuerySafetyReport {
        level: SafetyLevel::Caution,
        category: StatementCategory::DataWrite,
        is_write: true,
        is_ddl_or_admin: false,
        statement_count: 1,
        reasons: vec!["Unrecognized MongoDB command (treated as write for safety)".to_string()],
    }
}

fn classify_statement(stmt: &Statement) -> StatementCategory {
    match stmt {
        Statement::Query(_)
        | Statement::Explain { .. }
        | Statement::ShowTables { .. }
        | Statement::ShowColumns { .. }
        | Statement::ShowDatabases { .. }
        | Statement::ShowCreate { .. }
        | Statement::ShowFunctions { .. }
        | Statement::ShowVariable { .. }
        | Statement::ShowVariables { .. }
        | Statement::ShowStatus { .. }
        | Statement::ShowCollation { .. } => StatementCategory::Read,

        Statement::StartTransaction { .. }
        | Statement::Commit { .. }
        | Statement::Rollback { .. }
        | Statement::Savepoint { .. }
        | Statement::ReleaseSavepoint { .. } => StatementCategory::Transaction,

        Statement::Insert(_)
        | Statement::Update(_)
        | Statement::Delete(_)
        | Statement::Merge { .. } => StatementCategory::DataWrite,

        // Everything else (CREATE, ALTER, DROP, TRUNCATE, GRANT, REVOKE, PRAGMA writes, etc.)
        // is treated as SchemaOrAdmin (fail-closed).
        _ => StatementCategory::SchemaOrAdmin,
    }
}

fn evaluate_statements(statements: &[Statement]) -> QuerySafetyReport {
    let mut level = SafetyLevel::Safe;
    let mut overall_category = StatementCategory::Read;
    let mut is_write = false;
    let mut is_ddl_or_admin = false;
    let mut reasons = Vec::new();

    for stmt in statements {
        let cat = classify_statement(stmt);
        overall_category = max_category(overall_category, cat);

        match stmt {
            Statement::Query(_)
            | Statement::Explain { .. }
            | Statement::ShowTables { .. }
            | Statement::ShowColumns { .. }
            | Statement::ShowDatabases { .. }
            | Statement::ShowCreate { .. }
            | Statement::ShowFunctions { .. }
            | Statement::ShowVariable { .. }
            | Statement::ShowVariables { .. }
            | Statement::ShowStatus { .. }
            | Statement::ShowCollation { .. }
            | Statement::StartTransaction { .. }
            | Statement::Commit { .. }
            | Statement::Rollback { .. }
            | Statement::Savepoint { .. }
            | Statement::ReleaseSavepoint { .. } => {}

            Statement::Drop { .. } => {
                is_write = true;
                is_ddl_or_admin = true;
                level = SafetyLevel::Destructive;
                reasons.push("Contains DROP statement (permanently removes objects)".to_string());
            }
            Statement::Truncate { .. } => {
                is_write = true;
                is_ddl_or_admin = true;
                level = SafetyLevel::Destructive;
                reasons.push("Contains TRUNCATE statement (removes all rows)".to_string());
            }
            Statement::Delete(del) => {
                is_write = true;
                if del.selection.is_none() {
                    level = SafetyLevel::Destructive;
                    reasons.push("DELETE statement without WHERE clause".to_string());
                } else {
                    promote(&mut level, SafetyLevel::Caution);
                    reasons.push("Modifies data with DELETE".to_string());
                }
            }
            Statement::Update(Update { selection, .. }) => {
                is_write = true;
                if selection.is_none() {
                    level = SafetyLevel::Destructive;
                    reasons.push("UPDATE statement without WHERE clause".to_string());
                } else {
                    promote(&mut level, SafetyLevel::Caution);
                    reasons.push("Modifies data with UPDATE".to_string());
                }
            }
            Statement::Insert(_) | Statement::Merge { .. } => {
                is_write = true;
                promote(&mut level, SafetyLevel::Caution);
            }
            Statement::AlterTable { .. }
            | Statement::AlterIndex { .. }
            | Statement::AlterView { .. } => {
                is_write = true;
                is_ddl_or_admin = true;
                promote(&mut level, SafetyLevel::Caution);
                reasons.push("Alters database schema".to_string());
            }
            Statement::CreateTable(_)
            | Statement::CreateIndex(_)
            | Statement::CreateView { .. }
            | Statement::CreateSchema { .. }
            | Statement::CreateDatabase { .. } => {
                is_write = true;
                is_ddl_or_admin = true;
                promote(&mut level, SafetyLevel::Caution);
                reasons.push("Creates database object (DDL)".to_string());
            }
            _ => {
                is_write = true;
                is_ddl_or_admin = true;
                promote(&mut level, SafetyLevel::Caution);
            }
        }
    }

    QuerySafetyReport {
        level,
        category: overall_category,
        is_write,
        is_ddl_or_admin,
        statement_count: statements.len(),
        reasons,
    }
}

fn heuristic_category(sql: &str) -> StatementCategory {
    let trimmed = sql.trim();
    // If multiple statements exist when parser fails, fail closed as SchemaOrAdmin.
    let without_trailing_semi = trimmed.trim_end_matches(';');
    if without_trailing_semi.contains(';') {
        return StatementCategory::SchemaOrAdmin;
    }

    let upper = trimmed.to_uppercase();
    // Read-only PRAGMA like `PRAGMA table_info(...)` without assignment `=`
    if upper.starts_with("PRAGMA ") && !upper.contains('=') {
        return StatementCategory::Read;
    }
    if matches!(
        first_keyword(trimmed).as_deref(),
        Some("SELECT") | Some("WITH") | Some("SHOW") | Some("DESCRIBE") | Some("DESC") | Some("EXPLAIN")
    ) {
        return StatementCategory::Read;
    }
    if matches!(
        first_keyword(trimmed).as_deref(),
        Some("BEGIN") | Some("START") | Some("COMMIT") | Some("ROLLBACK") | Some("SAVEPOINT") | Some("RELEASE")
    ) {
        return StatementCategory::Transaction;
    }
    if matches!(
        first_keyword(trimmed).as_deref(),
        Some("INSERT") | Some("UPDATE") | Some("DELETE") | Some("REPLACE") | Some("MERGE")
    ) {
        return StatementCategory::DataWrite;
    }
    StatementCategory::SchemaOrAdmin
}

fn heuristic_analyze(sql: &str) -> QuerySafetyReport {
    let upper = sql.to_uppercase();
    let category = heuristic_category(sql);
    let mut level = SafetyLevel::Safe;
    let mut is_write = matches!(
        category,
        StatementCategory::DataWrite | StatementCategory::SchemaOrAdmin
    );
    let mut is_ddl_or_admin = category == StatementCategory::SchemaOrAdmin;
    let mut reasons = Vec::new();

    for kw in ["DROP ", "TRUNCATE "] {
        if upper.contains(kw) {
            is_write = true;
            is_ddl_or_admin = true;
            level = SafetyLevel::Destructive;
            reasons.push(format!(
                "Detected potentially destructive keyword: {}",
                kw.trim()
            ));
        }
    }
    if upper.contains("DELETE ") && !upper.contains("WHERE ") {
        is_write = true;
        level = SafetyLevel::Destructive;
        reasons.push("Detected DELETE without WHERE".to_string());
    }
    if upper.contains("UPDATE ") && !upper.contains("WHERE ") {
        is_write = true;
        level = SafetyLevel::Destructive;
        reasons.push("Detected UPDATE without WHERE".to_string());
    }
    if is_write && level == SafetyLevel::Safe {
        promote(&mut level, SafetyLevel::Caution);
    }

    QuerySafetyReport {
        level,
        category,
        is_write,
        is_ddl_or_admin,
        statement_count: 1,
        reasons,
    }
}

fn max_category(a: StatementCategory, b: StatementCategory) -> StatementCategory {
    fn rank(c: StatementCategory) -> u8 {
        match c {
            StatementCategory::Read => 0,
            StatementCategory::Transaction => 1,
            StatementCategory::DataWrite => 2,
            StatementCategory::SchemaOrAdmin => 3,
        }
    }
    if rank(b) > rank(a) { b } else { a }
}

fn first_keyword(sql: &str) -> Option<String> {
    let mut rest = sql.trim_start();
    loop {
        if let Some(after) = rest.strip_prefix("--") {
            rest = after
                .split_once('\n')
                .map(|(_, tail)| tail.trim_start())
                .unwrap_or("");
        } else if let Some(after) = rest.strip_prefix("/*") {
            rest = after
                .split_once("*/")
                .map(|(_, tail)| tail.trim_start())
                .unwrap_or("");
        } else {
            break;
        }
    }
    let word: String = rest
        .chars()
        .take_while(|c| c.is_ascii_alphabetic())
        .collect();
    if word.is_empty() {
        None
    } else {
        Some(word.to_uppercase())
    }
}

fn promote(current: &mut SafetyLevel, target: SafetyLevel) {
    match (*current, target) {
        (SafetyLevel::Safe, SafetyLevel::Caution) => *current = SafetyLevel::Caution,
        (SafetyLevel::Safe | SafetyLevel::Caution, SafetyLevel::Destructive) => {
            *current = SafetyLevel::Destructive;
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_destructive_queries() {
        let rep = analyze_sql("DELETE FROM users;", EngineKind::Postgres);
        assert_eq!(rep.level, SafetyLevel::Destructive);
        assert_eq!(rep.category, StatementCategory::DataWrite);
        assert!(rep.is_write);
        assert!(!rep.is_ddl_or_admin);

        let safe_del = analyze_sql("DELETE FROM users WHERE id = 1;", EngineKind::Postgres);
        assert_eq!(safe_del.level, SafetyLevel::Caution);
        assert!(safe_del.is_write);

        let read = analyze_sql("SELECT * FROM users LIMIT 10;", EngineKind::Sqlite);
        assert_eq!(read.level, SafetyLevel::Safe);
        assert_eq!(read.category, StatementCategory::Read);
        assert!(!read.is_write);

        let ddl = analyze_sql("ALTER TABLE users ADD COLUMN bio TEXT;", EngineKind::Postgres);
        assert_eq!(ddl.category, StatementCategory::SchemaOrAdmin);
        assert!(ddl.is_ddl_or_admin);
    }

    #[test]
    fn enforces_read_readwrite_and_full_modes() {
        // Read mode allows SELECT, blocks INSERT & DDL
        assert!(enforce_access_mode("SELECT * FROM users;", EngineKind::Postgres, AccessMode::Read).is_ok());
        assert!(enforce_access_mode("INSERT INTO users VALUES (1);", EngineKind::Postgres, AccessMode::Read).is_err());
        assert!(enforce_access_mode("DROP TABLE users;", EngineKind::Postgres, AccessMode::Read).is_err());

        // Read-Write allows SELECT & DML, blocks DDL & multi-statement sneaky DROP
        assert!(enforce_access_mode("SELECT * FROM users;", EngineKind::Postgres, AccessMode::ReadWrite).is_ok());
        assert!(enforce_access_mode("INSERT INTO users (id) VALUES (1);", EngineKind::Postgres, AccessMode::ReadWrite).is_ok());
        assert!(enforce_access_mode("UPDATE users SET name = 'a' WHERE id = 1;", EngineKind::Postgres, AccessMode::ReadWrite).is_ok());
        assert!(enforce_access_mode("DELETE FROM users WHERE id = 1;", EngineKind::Postgres, AccessMode::ReadWrite).is_ok());
        assert!(enforce_access_mode("CREATE TABLE t (id INT);", EngineKind::Postgres, AccessMode::ReadWrite).is_err());
        assert!(enforce_access_mode("ALTER TABLE users ADD COLUMN x INT;", EngineKind::Postgres, AccessMode::ReadWrite).is_err());
        assert!(enforce_access_mode("DROP TABLE users;", EngineKind::Postgres, AccessMode::ReadWrite).is_err());
        assert!(enforce_access_mode("TRUNCATE TABLE users;", EngineKind::Postgres, AccessMode::ReadWrite).is_err());
        assert!(enforce_access_mode("SELECT 1; DROP TABLE users;", EngineKind::Postgres, AccessMode::ReadWrite).is_err());

        // Full allows everything
        assert!(enforce_access_mode("DROP TABLE users;", EngineKind::Postgres, AccessMode::Full).is_ok());
        assert!(enforce_access_mode("CREATE TABLE t (id INT);", EngineKind::Postgres, AccessMode::Full).is_ok());
    }

    #[test]
    fn quotes_identifiers_per_dialect() {
        assert_eq!(quote_identifier("orders", EngineKind::Postgres), "\"orders\"");
        assert_eq!(quote_identifier("orders", EngineKind::Mysql), "`orders`");
        assert_eq!(
            quote_table_ref(Some("public"), "user\"s", EngineKind::Postgres),
            "\"public\".\"user\"\"s\""
        );
    }
}
