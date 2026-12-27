use std::collections::BTreeSet;
use std::fs::{self, File};
use std::io::{BufWriter, Read, Write};
use std::path::Path;
use std::time::Instant;

use dbdeck_core::{
    BackupConfig, BackupFilePreview, BackupMode, BackupReport, DbError, DbResult, EngineKind,
    IsolationLevel, QueryPayload, RestoreReport, SchemaNode, SchemaNodeKind, TableDetails,
};
use flate2::read::GzDecoder;
use flate2::write::GzEncoder;
use flate2::Compression;

use crate::{ActiveSession, DbDeckEngine};

enum DumpWriter {
    Plain(BufWriter<File>),
    Gzip(GzEncoder<BufWriter<File>>),
}

impl DumpWriter {
    fn create(path: &Path, compress_gzip: bool) -> DbResult<Self> {
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent).map_err(|e| {
                    DbError::Internal(format!("Failed to create backup directory: {e}"))
                })?;
            }
        }
        let file = File::create(path)
            .map_err(|e| DbError::Internal(format!("Failed to create backup file: {e}")))?;
        let buffered = BufWriter::with_capacity(64 * 1024, file);
        if compress_gzip {
            Ok(Self::Gzip(GzEncoder::new(buffered, Compression::default())))
        } else {
            Ok(Self::Plain(buffered))
        }
    }

    fn write_str(&mut self, s: &str) -> DbResult<()> {
        match self {
            Self::Plain(w) => w.write_all(s.as_bytes()),
            Self::Gzip(w) => w.write_all(s.as_bytes()),
        }
        .map_err(|e| DbError::Internal(format!("Failed writing backup stream: {e}")))
    }

    fn finish(self) -> DbResult<()> {
        match self {
            Self::Plain(mut w) => w
                .flush()
                .map_err(|e| DbError::Internal(format!("Failed flushing backup file: {e}"))),
            Self::Gzip(w) => {
                let mut inner = w
                    .finish()
                    .map_err(|e| DbError::Internal(format!("Failed finalizing gzip stream: {e}")))?;
                inner
                    .flush()
                    .map_err(|e| DbError::Internal(format!("Failed flushing gzip file: {e}")))
            }
        }
    }
}

fn collect_schema_objects(
    nodes: &[SchemaNode],
    schema_filter: Option<&str>,
    tables_out: &mut Vec<(Option<String>, String)>,
    views_out: &mut Vec<(Option<String>, String, bool)>,
) {
    for node in nodes {
        let matches_schema = match schema_filter.filter(|s| !s.trim().is_empty()) {
            Some(f) => node.schema.as_deref() == Some(f),
            None => true,
        };
        if matches_schema {
            match node.kind {
                SchemaNodeKind::Table => {
                    tables_out.push((node.schema.clone(), node.name.clone()));
                }
                SchemaNodeKind::View => {
                    views_out.push((node.schema.clone(), node.name.clone(), false));
                }
                SchemaNodeKind::MaterializedView => {
                    views_out.push((node.schema.clone(), node.name.clone(), true));
                }
                _ => {}
            }
        }
        if !node.children.is_empty() {
            collect_schema_objects(&node.children, schema_filter, tables_out, views_out);
        }
    }
}

impl DbDeckEngine {
    /// Streams a portable SQL (or gzipped `.sql.gz`, or SQLite binary `.db`) backup directly to disk.
    /// Logical SQL backups work in Read, Read-Write, and Full modes.
    pub async fn backup_database(
        &self,
        session_id: &str,
        config: BackupConfig,
    ) -> DbResult<BackupReport> {
        let entry = self.get_session(session_id).await?;
        let kind = entry.session.kind();
        if !kind.is_sql() {
            return Err(DbError::UnsupportedCapability(format!(
                "SQL logical backup is currently supported for SQL engines (PostgreSQL, MySQL, MariaDB, SQLite, DuckDB); {} uses native export.",
                kind.display_name()
            )));
        }
        let output_trimmed = config.output_path.trim();
        if output_trimmed.is_empty() {
            return Err(DbError::InvalidConfig(
                "Backup output file path is required".to_string(),
            ));
        }

        let start = Instant::now();
        let output_path = Path::new(output_trimmed);

        // Special mode: SQLite binary online snapshot via VACUUM INTO
        if config.mode == BackupMode::SqliteBinary {
            if kind != EngineKind::Sqlite {
                return Err(DbError::UnsupportedCapability(
                    "Binary .db snapshot is only supported for SQLite connections.".to_string(),
                ));
            }
            return self
                .backup_sqlite_binary(&entry, output_path, start)
                .await;
        }

        // Special mode: DuckDB binary snapshot via ATTACH + COPY FROM DATABASE
        if config.mode == BackupMode::DuckDbBinary {
            if kind != EngineKind::DuckDb {
                return Err(DbError::UnsupportedCapability(
                    "Binary .duckdb snapshot is only supported for DuckDB connections.".to_string(),
                ));
            }
            return self
                .backup_duckdb_binary(&entry, output_path, start)
                .await;
        }

        let tree = entry.session.list_schema_tree().await?;
        let mut all_tables = Vec::new();
        let mut all_views = Vec::new();
        collect_schema_objects(
            &tree,
            config.schema.as_deref(),
            &mut all_tables,
            &mut all_views,
        );

        let selected_set: BTreeSet<String> = config
            .tables
            .iter()
            .map(|t| t.trim().to_string())
            .filter(|t| !t.is_empty())
            .collect();
        let is_full_scope = selected_set.is_empty();

        let target_tables: Vec<(Option<String>, String)> = if is_full_scope {
            all_tables
        } else {
            all_tables
                .into_iter()
                .filter(|(_, name)| selected_set.contains(name))
                .collect()
        };

        if target_tables.is_empty() {
            return Err(DbError::InvalidConfig(
                "No matching tables selected for backup".to_string(),
            ));
        }

        // Gather metadata for every selected table so we can topologically sort by Foreign Keys.
        let mut details_map: std::collections::BTreeMap<String, TableDetails> =
            std::collections::BTreeMap::new();
        let mut fk_deps: Vec<(String, Vec<String>)> = Vec::with_capacity(target_tables.len());
        for (sch, tbl) in &target_tables {
            let details = entry.session.describe_table(sch.as_deref(), tbl).await?;
            let parents: Vec<String> = details
                .foreign_keys
                .iter()
                .map(|fk| fk.ref_table.clone())
                .collect();
            fk_deps.push((tbl.clone(), parents));
            details_map.insert(tbl.clone(), details);
        }

        let ordered_names = dbdeck_sql::builders::topological_sort_tables(&fk_deps);
        let include_structure = matches!(
            config.mode,
            BackupMode::StructureAndData | BackupMode::StructureOnly
        );
        let include_data = matches!(
            config.mode,
            BackupMode::StructureAndData | BackupMode::DataOnly
        );
        let batch_size = config.batch_size.clamp(1, 1000) as usize;

        let mut writer = DumpWriter::create(output_path, config.compress_gzip)?;
        let mut warnings = Vec::new();

        // Header metadata comments (used by Restore preview too!)
        let now_iso = chrono::Utc::now().to_rfc3339();
        writer.write_str(&format!(
            "-- ============================================================\n\
             -- DBDeck Native Logical Backup\n\
             -- Engine: {}\n\
             -- Mode: {:?}\n\
             -- Generated: {now_iso}\n\
             -- Tables: {}\n\
             -- ============================================================\n\n",
            kind.display_name(),
            config.mode,
            ordered_names.len()
        ))?;

        if config.wrap_in_transaction {
            match kind {
                EngineKind::Mysql | EngineKind::MariaDb => {
                    writer.write_str("START TRANSACTION;\n")?;
                }
                EngineKind::Postgres
                | EngineKind::Sqlite
                | EngineKind::DuckDb
                | EngineKind::MongoDb
                | EngineKind::Redis => {
                    writer.write_str("BEGIN;\n")?;
                }
            }
        }

        if config.disable_fk_checks {
            match kind {
                EngineKind::Postgres => {
                    writer.write_str("SET session_replication_role = 'replica';\n")?;
                }
                EngineKind::Mysql | EngineKind::MariaDb => {
                    writer.write_str("SET FOREIGN_KEY_CHECKS = 0;\n")?;
                }
                EngineKind::Sqlite => {
                    writer.write_str("PRAGMA foreign_keys = OFF;\n")?;
                }
                EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {}
            }
        }
        writer.write_str("\n")?;

        // Optionally start a consistent REPEATABLE READ snapshot for reading rows
        let had_tx = entry.session.transaction_status().await.active;
        let mut started_snapshot_tx = false;
        if include_data && !had_tx && kind != EngineKind::Sqlite {
            if entry
                .session
                .begin_transaction(IsolationLevel::RepeatableRead)
                .await
                .is_ok()
            {
                started_snapshot_tx = true;
            }
        }

        // PostgreSQL ENUM types when backing up full schema structure
        if include_structure && is_full_scope && kind == EngineKind::Postgres {
            if let Ok(objs) = self.list_database_objects(session_id).await {
                let matching_enums: Vec<_> = objs
                    .enums
                    .into_iter()
                    .filter(|e| {
                        config
                            .schema
                            .as_deref()
                            .filter(|s| !s.trim().is_empty())
                            .map(|f| e.schema.as_deref() == Some(f))
                            .unwrap_or(true)
                    })
                    .collect();
                if !matching_enums.is_empty() {
                    writer.write_str("-- Custom ENUM Types\n")?;
                    for en in matching_enums {
                        if let Ok(sql) = dbdeck_sql::builders::build_create_enum_sql(
                            kind,
                            en.schema.as_deref(),
                            &en.name,
                            &en.values,
                        ) {
                            writer.write_str(&format!("{sql};\n"))?;
                        }
                    }
                    writer.write_str("\n")?;
                }
            }
        }

        // DROP TABLE IF EXISTS in reverse topological order (children before parents)
        if include_structure && config.include_drop_table {
            writer.write_str("-- Drop existing tables (reverse FK order)\n")?;
            for tbl_name in ordered_names.iter().rev() {
                if let Some(details) = details_map.get(tbl_name) {
                    let target = dbdeck_sql::quote_table_ref(
                        if kind == EngineKind::Sqlite {
                            None
                        } else {
                            details.schema.as_deref()
                        },
                        &details.name,
                        kind,
                    );
                    let suffix = if kind == EngineKind::Postgres {
                        " CASCADE"
                    } else {
                        ""
                    };
                    writer.write_str(&format!("DROP TABLE IF EXISTS {target}{suffix};\n"))?;
                }
            }
            writer.write_str("\n")?;
        }

        // Emit CREATE TABLE statements (parent tables before child tables)
        let mut all_post_data_stmts: Vec<String> = Vec::new();
        if include_structure {
            for tbl_name in &ordered_names {
                if let Some(details) = details_map.get(tbl_name) {
                    writer.write_str(&format!("-- Table structure: {}\n", details.name))?;
                    match dbdeck_sql::builders::build_table_backup_ddl(kind, details) {
                        Ok((create_sql, post_stmts)) => {
                            writer.write_str(&create_sql)?;
                            writer.write_str("\n")?;
                            all_post_data_stmts.extend(post_stmts);
                        }
                        Err(err) => {
                            warnings.push(format!(
                                "Skipped DDL for '{}': {err}",
                                details.name
                            ));
                        }
                    }
                }
            }
        }

        // Stream table data in chunks to keep tablet RAM usage flat
        let mut total_rows_written = 0u64;
        if include_data {
            const FETCH_CHUNK: usize = 500;
            for tbl_name in &ordered_names {
                let Some(details) = details_map.get(tbl_name) else {
                    continue;
                };
                let effective_schema = if kind == EngineKind::Sqlite {
                    None
                } else {
                    details.schema.as_deref()
                };
                let target = dbdeck_sql::quote_table_ref(effective_schema, &details.name, kind);
                let pk_order: Vec<String> = details
                    .columns
                    .iter()
                    .filter(|c| c.is_primary_key)
                    .map(|c| dbdeck_sql::quote_identifier(&c.name, kind))
                    .collect();
                let order_clause = if pk_order.is_empty() {
                    String::new()
                } else {
                    format!(" ORDER BY {}", pk_order.join(", "))
                };

                writer.write_str(&format!("-- Data for table: {}\n", details.name))?;
                let mut offset = 0usize;
                let mut table_rows = 0u64;
                loop {
                    let select_sql = format!(
                        "SELECT * FROM {target}{order_clause} LIMIT {FETCH_CHUNK} OFFSET {offset}"
                    );
                    let res = entry.session.execute(&select_sql, FETCH_CHUNK).await;
                    let res = match res {
                        Ok(r) => r,
                        Err(err) => {
                            if started_snapshot_tx {
                                let _ = entry.session.rollback_transaction().await;
                            }
                            return Err(err);
                        }
                    };

                    let (columns, rows) = match res.payload {
                        QueryPayload::Tabular { columns, rows, .. } => (columns, rows),
                        _ => break,
                    };

                    if rows.is_empty() {
                        break;
                    }
                    let fetched = rows.len();
                    for chunk in rows.chunks(batch_size) {
                        let insert_sql = dbdeck_sql::builders::build_batched_insert_sql(
                            kind,
                            effective_schema,
                            &details.name,
                            &columns,
                            chunk,
                        );
                        writer.write_str(&insert_sql)?;
                    }
                    table_rows += fetched as u64;
                    total_rows_written += fetched as u64;
                    offset += fetched;
                    if fetched < FETCH_CHUNK {
                        break;
                    }
                }
                if table_rows == 0 {
                    writer.write_str("-- (empty table)\n")?;
                }
                writer.write_str("\n")?;
            }
        }

        // End snapshot transaction cleanly
        if started_snapshot_tx {
            let _ = entry.session.commit_transaction().await;
        }

        // Emit secondary indexes, FKs, constraints, and triggers AFTER data load
        if include_structure && !all_post_data_stmts.is_empty() {
            writer.write_str("-- Indexes, Foreign Keys, Constraints & Triggers\n")?;
            for stmt in &all_post_data_stmts {
                writer.write_str(stmt)?;
                writer.write_str("\n")?;
            }
            writer.write_str("\n")?;
        }

        // Emit Views when doing a full backup with structure
        if include_structure && is_full_scope && !all_views.is_empty() {
            writer.write_str("-- Views\n")?;
            for (v_schema, v_name, is_mat) in &all_views {
                if let Ok(def) = self
                    .get_view_definition(session_id, v_schema.as_deref(), v_name, *is_mat)
                    .await
                {
                    if !def.trim().is_empty() {
                        if let Ok(stmts) = dbdeck_sql::builders::build_create_view_sql(
                            kind,
                            if kind == EngineKind::Sqlite {
                                None
                            } else {
                                v_schema.as_deref()
                            },
                            v_name,
                            &def,
                            *is_mat,
                        ) {
                            for s in stmts {
                                writer.write_str(&format!("{s};\n"))?;
                            }
                        }
                    }
                }
            }
            writer.write_str("\n")?;
        }

        if config.disable_fk_checks {
            match kind {
                EngineKind::Postgres => {
                    writer.write_str("SET session_replication_role = 'origin';\n")?;
                }
                EngineKind::Mysql | EngineKind::MariaDb => {
                    writer.write_str("SET FOREIGN_KEY_CHECKS = 1;\n")?;
                }
                EngineKind::Sqlite => {
                    writer.write_str("PRAGMA foreign_keys = ON;\n")?;
                }
                EngineKind::DuckDb | EngineKind::MongoDb | EngineKind::Redis => {}
            }
        }
        if config.wrap_in_transaction {
            writer.write_str("COMMIT;\n")?;
        }

        writer.finish()?;

        let bytes_written = fs::metadata(output_path).map(|m| m.len()).unwrap_or(0);
        let elapsed_ms = start.elapsed().as_millis() as u64;
        let tables_count = ordered_names.len() as u64;
        Ok(BackupReport {
            output_path: output_trimmed.to_string(),
            tables_backed_up: tables_count,
            rows_backed_up: total_rows_written,
            bytes_written,
            compressed: config.compress_gzip,
            elapsed_ms,
            summary: format!(
                "Backed up {tables_count} table(s), {total_rows_written} row(s) ({} bytes) in {elapsed_ms}ms",
                bytes_written
            ),
            warnings,
        })
    }

    async fn backup_sqlite_binary(
        &self,
        entry: &ActiveSession,
        output_path: &Path,
        start: Instant,
    ) -> DbResult<BackupReport> {
        let mode = entry.session.access_mode().await;
        if mode != dbdeck_core::AccessMode::Full {
            return Err(DbError::AccessModeViolation {
                mode: mode.display_name().to_string(),
                reason: "SQLite binary snapshot (VACUUM INTO) requires 'Full' mode. Use 'Structure + Data (.sql)' to backup in Read mode.".to_string(),
            });
        }
        if let Some(parent) = output_path.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent).map_err(|e| {
                    DbError::Internal(format!("Failed to create backup directory: {e}"))
                })?;
            }
        }
        if output_path.exists() {
            fs::remove_file(output_path).map_err(|e| {
                DbError::Internal(format!("Failed to overwrite existing snapshot file: {e}"))
            })?;
        }
        let path_str = output_path.to_string_lossy();
        let sql = format!(
            "VACUUM INTO {}",
            dbdeck_sql::builders::quote_string_literal(&path_str)
        );
        entry.session.execute(&sql, 1).await?;

        let bytes_written = fs::metadata(output_path).map(|m| m.len()).unwrap_or(0);
        let elapsed_ms = start.elapsed().as_millis() as u64;
        Ok(BackupReport {
            output_path: path_str.into_owned(),
            tables_backed_up: 0,
            rows_backed_up: 0,
            bytes_written,
            compressed: false,
            elapsed_ms,
            summary: format!(
                "Created SQLite binary snapshot ({bytes_written} bytes) in {elapsed_ms}ms"
            ),
            warnings: Vec::new(),
        })
    }

    async fn backup_duckdb_binary(
        &self,
        entry: &ActiveSession,
        output_path: &Path,
        start: Instant,
    ) -> DbResult<BackupReport> {
        let mode = entry.session.access_mode().await;
        if mode != dbdeck_core::AccessMode::Full {
            return Err(DbError::AccessModeViolation {
                mode: mode.display_name().to_string(),
                reason: "DuckDB binary snapshot (.duckdb) requires 'Full' mode. Use 'Structure + Data (.sql)' to backup in Read mode.".to_string(),
            });
        }
        if let Some(parent) = output_path.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent).map_err(|e| {
                    DbError::Internal(format!("Failed to create backup directory: {e}"))
                })?;
            }
        }
        if output_path.exists() {
            fs::remove_file(output_path).map_err(|e| {
                DbError::Internal(format!("Failed to overwrite existing snapshot file: {e}"))
            })?;
        }
        let wal_path = Path::new(&format!("{}.wal", output_path.to_string_lossy())).to_path_buf();
        if wal_path.exists() {
            let _ = fs::remove_file(&wal_path);
        }

        // Determine the active DuckDB catalog name (e.g. "memory" or file stem).
        let current_db_res = entry
            .session
            .execute("SELECT current_database()", 1)
            .await?;
        let current_db = match current_db_res.payload {
            QueryPayload::Tabular { rows, .. } => rows
                .first()
                .and_then(|r| r.first())
                .map(|v| v.to_display_string())
                .filter(|s| !s.trim().is_empty() && s != "NULL")
                .unwrap_or_else(|| "memory".to_string()),
            _ => "memory".to_string(),
        };

        let path_str = output_path.to_string_lossy();
        let alias = "__dbdeck_export";
        let attach_sql = format!(
            "ATTACH {} AS {}",
            dbdeck_sql::builders::quote_string_literal(&path_str),
            dbdeck_sql::quote_identifier(alias, EngineKind::DuckDb)
        );
        entry.session.execute(&attach_sql, 1).await?;

        let copy_sql = format!(
            "COPY FROM DATABASE {} TO {}",
            dbdeck_sql::quote_identifier(&current_db, EngineKind::DuckDb),
            dbdeck_sql::quote_identifier(alias, EngineKind::DuckDb)
        );
        let copy_res = entry.session.execute(&copy_sql, 1).await;
        if copy_res.is_ok() {
            let checkpoint_sql = format!(
                "CHECKPOINT {}",
                dbdeck_sql::quote_identifier(alias, EngineKind::DuckDb)
            );
            let _ = entry.session.execute(&checkpoint_sql, 1).await;
        }
        let detach_sql = format!(
            "DETACH {}",
            dbdeck_sql::quote_identifier(alias, EngineKind::DuckDb)
        );
        let _ = entry.session.execute(&detach_sql, 1).await;
        copy_res?;

        let bytes_written = fs::metadata(output_path).map(|m| m.len()).unwrap_or(0);
        let elapsed_ms = start.elapsed().as_millis() as u64;
        Ok(BackupReport {
            output_path: path_str.into_owned(),
            tables_backed_up: 0,
            rows_backed_up: 0,
            bytes_written,
            compressed: false,
            elapsed_ms,
            summary: format!(
                "Created DuckDB binary snapshot ({bytes_written} bytes) in {elapsed_ms}ms"
            ),
            warnings: Vec::new(),
        })
    }

    /// Reads the header of a `.sql`, `.sql.gz`, `.db`, or `.duckdb` backup file so the user can verify
    /// metadata before running Restore.
    pub fn inspect_backup_file(&self, source_path: &str) -> DbResult<BackupFilePreview> {
        let path = Path::new(source_path.trim());
        let meta = fs::metadata(path)
            .map_err(|e| DbError::InvalidConfig(format!("Cannot read backup file: {e}")))?;
        let mut file = File::open(path)
            .map_err(|e| DbError::InvalidConfig(format!("Cannot open backup file: {e}")))?;

        let mut magic = [0u8; 16];
        let n = file
            .read(&mut magic)
            .map_err(|e| DbError::Internal(format!("Failed reading backup header: {e}")))?;
        let is_gzip = n >= 2 && magic[0] == 0x1f && magic[1] == 0x8b;
        let is_sqlite_binary = n >= 16 && &magic[..16] == b"SQLite format 3\0";
        let is_duckdb_binary = n >= 12 && &magic[8..12] == b"DUCK";

        let header_preview = if is_sqlite_binary {
            "SQLite 3 Binary Database Snapshot (.db)\nOpen this file directly as a SQLite connection to browse or copy it.".to_string()
        } else if is_duckdb_binary {
            "DuckDB Binary Database Snapshot (.duckdb)\nOpen this file directly as a DuckDB connection to browse or copy it.".to_string()
        } else {
            let mut reopen = File::open(path)
                .map_err(|e| DbError::Internal(format!("Cannot reopen backup file: {e}")))?;
            let mut buf = vec![0u8; 4096];
            let read_len = if is_gzip {
                let mut dec = GzDecoder::new(reopen);
                dec.read(&mut buf)
                    .map_err(|e| DbError::InvalidConfig(format!("Invalid gzip backup file: {e}")))?
            } else {
                reopen
                    .read(&mut buf)
                    .map_err(|e| DbError::Internal(format!("Failed reading SQL backup: {e}")))?
            };
            String::from_utf8_lossy(&buf[..read_len]).into_owned()
        };

        let detected_engine = if is_sqlite_binary {
            Some("SQLite".to_string())
        } else if is_duckdb_binary {
            Some("DuckDB".to_string())
        } else {
            header_preview
                .lines()
                .find_map(|line| line.strip_prefix("-- Engine:").map(|s| s.trim().to_string()))
        };

        Ok(BackupFilePreview {
            path: source_path.trim().to_string(),
            file_size_bytes: meta.len(),
            is_gzip,
            is_sqlite_binary,
            is_duckdb_binary,
            header_preview,
            detected_engine,
        })
    }

    /// Restores a `.sql` or `.sql.gz` backup file into the active session.
    /// Respects the session's AccessMode on every statement.
    pub async fn restore_backup(
        &self,
        session_id: &str,
        source_path: &str,
    ) -> DbResult<RestoreReport> {
        let preview = self.inspect_backup_file(source_path)?;
        if preview.is_sqlite_binary {
            return Err(DbError::InvalidConfig(
                "This is a SQLite binary (.db) snapshot. Open it directly as a SQLite connection instead of SQL restore.".to_string(),
            ));
        }
        if preview.is_duckdb_binary {
            return Err(DbError::InvalidConfig(
                "This is a DuckDB binary (.duckdb) snapshot. Open it directly as a DuckDB connection instead of SQL restore.".to_string(),
            ));
        }

        let file = File::open(source_path.trim())
            .map_err(|e| DbError::InvalidConfig(format!("Cannot open backup file: {e}")))?;
        let mut script = String::new();
        if preview.is_gzip {
            let mut dec = GzDecoder::new(file);
            dec.read_to_string(&mut script)
                .map_err(|e| DbError::InvalidConfig(format!("Failed decompressing gzip backup: {e}")))?;
        } else {
            let mut reader = file;
            reader
                .read_to_string(&mut script)
                .map_err(|e| DbError::InvalidConfig(format!("Failed reading SQL backup: {e}")))?;
        }

        let report = self.execute_sql_script(session_id, &script).await?;
        Ok(RestoreReport {
            source_path: source_path.trim().to_string(),
            executed_statements: report.executed_statements,
            total_affected_rows: report.total_affected_rows,
            elapsed_ms: report.elapsed_ms,
            summary: format!(
                "Restored {} statement(s) ({} affected rows) in {}ms",
                report.executed_statements, report.total_affected_rows, report.elapsed_ms
            ),
        })
    }
}
