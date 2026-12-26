use std::time::Instant;

use dbdeck_core::{
    ActiveQueryInfo, CellValue, ColumnStatsReport, ColumnTopValue, DbError, DbResult, EngineKind,
    ExplainPlanReport, ExplainStepInfo, QueryPayload, ServerMonitorReport, TableSizeInfo,
};

use crate::DbDeckEngine;

fn cell_to_u64(cell: &CellValue) -> Option<u64> {
    match cell {
        CellValue::Int(v) => u64::try_from(*v).ok(),
        CellValue::Float(f) if *f >= 0.0 => Some(*f as u64),
        CellValue::Text(s) => s.trim().parse::<u64>().ok(),
        _ => None,
    }
}

fn cell_to_i64(cell: &CellValue) -> Option<i64> {
    match cell {
        CellValue::Int(v) => Some(*v),
        CellValue::Float(f) => Some(*f as i64),
        CellValue::Text(s) => s.trim().parse::<i64>().ok(),
        _ => None,
    }
}

fn cell_to_opt_string(cell: &CellValue) -> Option<String> {
    match cell {
        CellValue::Null => None,
        other => Some(other.to_display_string()),
    }
}

impl DbDeckEngine {
    /// Runs a safe read-only `EXPLAIN` (or `EXPLAIN QUERY PLAN` on SQLite) and parses scan hints.
    pub async fn explain_query(
        &self,
        session_id: &str,
        sql: &str,
    ) -> DbResult<ExplainPlanReport> {
        let entry = self.get_session(session_id).await?;
        let trimmed = sql.trim().trim_end_matches(';').trim();
        if trimmed.is_empty() {
            return Err(DbError::query("Query is empty"));
        }

        let kind = entry.session.kind();
        let mode = entry.session.access_mode().await;
        // Enforce the active access mode on the underlying query before explaining it.
        dbdeck_sql::enforce_access_mode(trimmed, kind, mode)?;

        let explain_sql = match kind {
            EngineKind::Postgres | EngineKind::DuckDb => format!("EXPLAIN {trimmed}"),
            EngineKind::Mysql | EngineKind::MariaDb => format!("EXPLAIN {trimmed}"),
            EngineKind::Sqlite => format!("EXPLAIN QUERY PLAN {trimmed}"),
            EngineKind::MongoDb | EngineKind::Redis => {
                return Err(DbError::UnsupportedCapability(format!(
                    "Visual SQL EXPLAIN is not supported on {}.",
                    kind.display_name()
                )));
            }
        };

        let start = Instant::now();
        let res = entry.session.execute(&explain_sql, 500).await?;
        let elapsed_ms = start.elapsed().as_millis() as u64;

        let mut steps = Vec::new();
        let mut raw_lines = Vec::new();
        let mut has_full_scan = false;

        if let QueryPayload::Tabular { columns, rows, .. } = res.payload {
            match kind {
                EngineKind::Postgres | EngineKind::DuckDb => {
                    for row in rows {
                        let line = row
                            .last()
                            .map(|c| c.to_display_string())
                            .unwrap_or_default();
                        raw_lines.push(line.clone());
                        let upper = line.to_uppercase();
                        let is_full = upper.contains("SEQ SCAN") || upper.contains("SEQ_SCAN");
                        let is_idx = upper.contains("INDEX SCAN")
                            || upper.contains("INDEX ONLY SCAN")
                            || upper.contains("BITMAP INDEX SCAN")
                            || upper.contains("INDEX_SCAN");
                        if is_full {
                            has_full_scan = true;
                        }
                        let est_rows = extract_pg_rows(&line);
                        steps.push(ExplainStepInfo {
                            label: if is_full {
                                "Sequential Scan".to_string()
                            } else if is_idx {
                                "Index Scan".to_string()
                            } else {
                                "Plan Node".to_string()
                            },
                            detail: line,
                            is_full_scan: is_full,
                            is_index_scan: is_idx,
                            estimated_rows: est_rows,
                        });
                    }
                }
                EngineKind::Sqlite => {
                    for row in rows {
                        let detail = row
                            .last()
                            .map(|c| c.to_display_string())
                            .unwrap_or_default();
                        raw_lines.push(detail.clone());
                        let upper = detail.to_uppercase();
                        let is_idx = upper.contains("USING INDEX")
                            || upper.contains("USING COVERING INDEX")
                            || upper.contains("USING INTEGER PRIMARY KEY");
                        let is_full = upper.starts_with("SCAN ") && !is_idx;
                        if is_full {
                            has_full_scan = true;
                        }
                        steps.push(ExplainStepInfo {
                            label: if is_full {
                                "Full Table Scan".to_string()
                            } else if is_idx {
                                "Index Search".to_string()
                            } else {
                                "Query Step".to_string()
                            },
                            detail,
                            is_full_scan: is_full,
                            is_index_scan: is_idx,
                            estimated_rows: None,
                        });
                    }
                }
                EngineKind::Mysql | EngineKind::MariaDb => {
                    let col_idx = |name: &str| {
                        columns
                            .iter()
                            .position(|c| c.name.eq_ignore_ascii_case(name))
                    };
                    let tbl_i = col_idx("table");
                    let type_i = col_idx("type");
                    let key_i = col_idx("key");
                    let rows_i = col_idx("rows");
                    let extra_i = col_idx("Extra");

                    for row in rows {
                        let tbl = tbl_i
                            .and_then(|i| row.get(i))
                            .map(|c| c.to_display_string())
                            .unwrap_or_else(|| "?".to_string());
                        let access_type = type_i
                            .and_then(|i| row.get(i))
                            .map(|c| c.to_display_string())
                            .unwrap_or_default();
                        let key = key_i
                            .and_then(|i| row.get(i))
                            .and_then(cell_to_opt_string)
                            .unwrap_or_else(|| "none".to_string());
                        let est_rows = rows_i.and_then(|i| row.get(i)).and_then(cell_to_u64);
                        let extra = extra_i
                            .and_then(|i| row.get(i))
                            .and_then(cell_to_opt_string)
                            .unwrap_or_default();

                        let is_full = access_type.eq_ignore_ascii_case("ALL");
                        let is_idx = !is_full && key != "none" && !key.is_empty();
                        if is_full {
                            has_full_scan = true;
                        }
                        let summary = format!(
                            "table={tbl} · type={access_type} · key={key}{}",
                            if extra.is_empty() {
                                String::new()
                            } else {
                                format!(" · {extra}")
                            }
                        );
                        raw_lines.push(summary.clone());
                        steps.push(ExplainStepInfo {
                            label: if is_full {
                                format!("Full Scan ({tbl})")
                            } else if is_idx {
                                format!("Index ({key})")
                            } else {
                                format!("{access_type} ({tbl})")
                            },
                            detail: summary,
                            is_full_scan: is_full,
                            is_index_scan: is_idx,
                            estimated_rows: est_rows,
                        });
                    }
                }
                EngineKind::MongoDb | EngineKind::Redis => {}
            }
        }

        Ok(ExplainPlanReport {
            engine: kind,
            executed_sql: explain_sql,
            steps,
            raw_plan: raw_lines.join("\n"),
            has_full_scan,
            elapsed_ms,
        })
    }

    /// Computes quick read-only profiling statistics for a single column.
    pub async fn get_column_stats(
        &self,
        session_id: &str,
        schema: Option<&str>,
        table: &str,
        column: &str,
    ) -> DbResult<ColumnStatsReport> {
        let entry = self.get_session(session_id).await?;
        let kind = entry.session.kind();
        if !kind.is_sql() {
            return Err(DbError::UnsupportedCapability(format!(
                "SQL column profiling stats are not supported on {}.",
                kind.display_name()
            )));
        }
        let target = dbdeck_sql::quote_table_ref(
            if kind == EngineKind::Sqlite {
                None
            } else {
                schema
            },
            table,
            kind,
        );
        let col_ident = dbdeck_sql::quote_identifier(column, kind);
        let start = Instant::now();

        let agg_sql = format!(
            "SELECT COUNT(*), COUNT({col_ident}), COUNT(DISTINCT {col_ident}), MIN({col_ident}), MAX({col_ident}) FROM {target}"
        );
        let agg_res = entry.session.execute(&agg_sql, 1).await?;

        let mut total_rows = 0u64;
        let mut non_null_rows = 0u64;
        let mut distinct_count = 0u64;
        let mut min_value = None;
        let mut max_value = None;

        if let QueryPayload::Tabular { rows, .. } = agg_res.payload {
            if let Some(row) = rows.first() {
                if row.len() >= 5 {
                    total_rows = cell_to_u64(&row[0]).unwrap_or(0);
                    non_null_rows = cell_to_u64(&row[1]).unwrap_or(0);
                    distinct_count = cell_to_u64(&row[2]).unwrap_or(0);
                    min_value = cell_to_opt_string(&row[3]);
                    max_value = cell_to_opt_string(&row[4]);
                }
            }
        }
        let null_rows = total_rows.saturating_sub(non_null_rows);

        // Try AVG separately so non-numeric columns (TEXT, UUID, JSON, DATE) never fail the stats call.
        let avg_sql = format!("SELECT AVG({col_ident}) FROM {target}");
        let avg_value = match entry.session.execute(&avg_sql, 1).await {
            Ok(res) => match res.payload {
                QueryPayload::Tabular { rows, .. } => rows.first().and_then(|r| {
                    r.first().and_then(|c| match c {
                        CellValue::Null => None,
                        CellValue::Float(f) if f.is_finite() => Some(format!("{f:.2}")),
                        CellValue::Int(i) => Some(i.to_string()),
                        CellValue::Text(s) => s
                            .trim()
                            .parse::<f64>()
                            .ok()
                            .filter(|f| f.is_finite())
                            .map(|f| format!("{f:.2}")),
                        _ => None,
                    })
                }),
                _ => None,
            },
            Err(_) => None,
        };

        // Top 5 most frequent non-null values
        let top_sql = format!(
            "SELECT {col_ident}, COUNT(*) AS freq FROM {target} WHERE {col_ident} IS NOT NULL GROUP BY {col_ident} ORDER BY freq DESC LIMIT 5"
        );
        let mut top_values = Vec::new();
        if let Ok(top_res) = entry.session.execute(&top_sql, 5).await {
            if let QueryPayload::Tabular { rows, .. } = top_res.payload {
                for row in rows {
                    if row.len() >= 2 {
                        top_values.push(ColumnTopValue {
                            value: row[0].to_display_string(),
                            count: cell_to_u64(&row[1]).unwrap_or(0),
                        });
                    }
                }
            }
        }

        Ok(ColumnStatsReport {
            column: column.to_string(),
            total_rows,
            non_null_rows,
            null_rows,
            distinct_count,
            min_value,
            max_value,
            avg_value,
            top_values,
            elapsed_ms: start.elapsed().as_millis() as u64,
        })
    }

    /// Collects read-only server version, table storage sizes, and active queries.
    pub async fn get_server_monitor(&self, session_id: &str) -> DbResult<ServerMonitorReport> {
        let entry = self.get_session(session_id).await?;
        let kind = entry.session.kind();
        let start = Instant::now();

        let version_sql = match kind {
            EngineKind::Postgres | EngineKind::DuckDb => Some("SELECT version()"),
            EngineKind::Mysql | EngineKind::MariaDb => Some("SELECT VERSION()"),
            EngineKind::Sqlite => Some("SELECT sqlite_version()"),
            EngineKind::Redis => None,
            EngineKind::MongoDb => None,
        };
        let mut server_version = if let Some(vsql) = version_sql {
            match entry.session.execute(vsql, 1).await {
                Ok(res) => match res.payload {
                    QueryPayload::Tabular { rows, .. } => rows
                        .first()
                        .and_then(|r| r.first())
                        .map(|c| c.to_display_string())
                        .unwrap_or_else(|| kind.display_name().to_string()),
                    _ => kind.display_name().to_string(),
                },
                Err(_) => kind.display_name().to_string(),
            }
        } else {
            kind.display_name().to_string()
        };

        let mut database_size_bytes: Option<u64> = None;
        let mut table_sizes: Vec<TableSizeInfo> = Vec::new();
        let mut active_queries: Vec<ActiveQueryInfo> = Vec::new();

        match kind {
            EngineKind::Postgres => {
                if let Ok(res) = entry
                    .session
                    .execute("SELECT pg_database_size(current_database())", 1)
                    .await
                {
                    if let QueryPayload::Tabular { rows, .. } = res.payload {
                        database_size_bytes =
                            rows.first().and_then(|r| r.first()).and_then(cell_to_u64);
                    }
                }

                if let Ok(res) = entry
                    .session
                    .execute(
                        "SELECT schemaname::text,
                                relname::text,
                                GREATEST(n_live_tup, 0),
                                pg_relation_size(relid),
                                pg_indexes_size(relid),
                                pg_total_relation_size(relid)
                         FROM pg_stat_user_tables
                         ORDER BY pg_total_relation_size(relid) DESC
                         LIMIT 50",
                        50,
                    )
                    .await
                {
                    if let QueryPayload::Tabular { rows, .. } = res.payload {
                        for r in rows {
                            if r.len() >= 6 {
                                table_sizes.push(TableSizeInfo {
                                    schema: cell_to_opt_string(&r[0]),
                                    name: r[1].to_display_string(),
                                    row_count_estimate: cell_to_u64(&r[2]),
                                    data_bytes: cell_to_u64(&r[3]).unwrap_or(0),
                                    index_bytes: cell_to_u64(&r[4]).unwrap_or(0),
                                    total_bytes: cell_to_u64(&r[5]).unwrap_or(0),
                                });
                            }
                        }
                    }
                }

                if let Ok(res) = entry
                    .session
                    .execute(
                        "SELECT pid::text,
                                COALESCE(usename::text, ''),
                                COALESCE(state::text, 'unknown'),
                                COALESCE(EXTRACT(EPOCH FROM (now() - query_start))::bigint, 0),
                                COALESCE(left(query, 300), '')
                         FROM pg_stat_activity
                         WHERE state IS NOT NULL
                         ORDER BY query_start DESC NULLS LAST
                         LIMIT 30",
                        30,
                    )
                    .await
                {
                    if let QueryPayload::Tabular { rows, .. } = res.payload {
                        for r in rows {
                            if r.len() >= 5 {
                                active_queries.push(ActiveQueryInfo {
                                    pid: r[0].to_display_string(),
                                    user: r[1].to_display_string(),
                                    state: r[2].to_display_string(),
                                    duration_secs: cell_to_i64(&r[3]),
                                    query: r[4].to_display_string(),
                                });
                            }
                        }
                    }
                }
            }
            EngineKind::Mysql | EngineKind::MariaDb => {
                if let Ok(res) = entry
                    .session
                    .execute(
                        "SELECT TABLE_SCHEMA, TABLE_NAME, TABLE_ROWS,
                                COALESCE(DATA_LENGTH, 0),
                                COALESCE(INDEX_LENGTH, 0),
                                COALESCE(DATA_LENGTH, 0) + COALESCE(INDEX_LENGTH, 0) AS total_bytes
                         FROM information_schema.TABLES
                         WHERE TABLE_SCHEMA NOT IN ('information_schema', 'mysql', 'performance_schema', 'sys')
                         ORDER BY total_bytes DESC
                         LIMIT 50",
                        50,
                    )
                    .await
                {
                    if let QueryPayload::Tabular { rows, .. } = res.payload {
                        let mut sum_bytes = 0u64;
                        for r in rows {
                            if r.len() >= 6 {
                                let total = cell_to_u64(&r[5]).unwrap_or(0);
                                sum_bytes = sum_bytes.saturating_add(total);
                                table_sizes.push(TableSizeInfo {
                                    schema: cell_to_opt_string(&r[0]),
                                    name: r[1].to_display_string(),
                                    row_count_estimate: cell_to_u64(&r[2]),
                                    data_bytes: cell_to_u64(&r[3]).unwrap_or(0),
                                    index_bytes: cell_to_u64(&r[4]).unwrap_or(0),
                                    total_bytes: total,
                                });
                            }
                        }
                        database_size_bytes = Some(sum_bytes);
                    }
                }

                if let Ok(res) = entry.session.execute("SHOW PROCESSLIST", 30).await {
                    if let QueryPayload::Tabular { rows, .. } = res.payload {
                        for r in rows {
                            if r.len() >= 8 {
                                active_queries.push(ActiveQueryInfo {
                                    pid: r[0].to_display_string(),
                                    user: r[1].to_display_string(),
                                    state: r[4].to_display_string(),
                                    duration_secs: cell_to_i64(&r[5]),
                                    query: cell_to_opt_string(&r[7]).unwrap_or_default(),
                                });
                            }
                        }
                    }
                }
            }
            EngineKind::Sqlite => {
                let page_count = entry
                    .session
                    .execute("PRAGMA page_count", 1)
                    .await
                    .ok()
                    .and_then(|r| match r.payload {
                        QueryPayload::Tabular { rows, .. } => {
                            rows.first().and_then(|row| row.first()).and_then(cell_to_u64)
                        }
                        _ => None,
                    });
                let page_size = entry
                    .session
                    .execute("PRAGMA page_size", 1)
                    .await
                    .ok()
                    .and_then(|r| match r.payload {
                        QueryPayload::Tabular { rows, .. } => {
                            rows.first().and_then(|row| row.first()).and_then(cell_to_u64)
                        }
                        _ => None,
                    });
                if let (Some(pc), Some(ps)) = (page_count, page_size) {
                    database_size_bytes = Some(pc.saturating_mul(ps));
                }

                if let Ok(tree) = entry.session.list_schema_tree().await {
                    for root in tree {
                        for child in root.children {
                            if child.kind == dbdeck_core::SchemaNodeKind::Table {
                                let est_rows = child.row_count_estimate.unwrap_or(0);
                                table_sizes.push(TableSizeInfo {
                                    schema: child.schema,
                                    name: child.name,
                                    row_count_estimate: Some(est_rows),
                                    data_bytes: 0,
                                    index_bytes: 0,
                                    total_bytes: 0,
                                });
                            }
                        }
                    }
                    table_sizes.sort_by(|a, b| {
                        b.row_count_estimate
                            .unwrap_or(0)
                            .cmp(&a.row_count_estimate.unwrap_or(0))
                    });
                }

                active_queries.push(ActiveQueryInfo {
                    pid: "local".to_string(),
                    user: "embedded".to_string(),
                    state: "active".to_string(),
                    duration_secs: Some(0),
                    query: "SQLite local embedded session".to_string(),
                });
            }
            EngineKind::DuckDb => {
                if let Ok(tree) = entry.session.list_schema_tree().await {
                    for root in tree {
                        for child in root.children {
                            if child.kind == dbdeck_core::SchemaNodeKind::Table {
                                table_sizes.push(TableSizeInfo {
                                    schema: child.schema,
                                    name: child.name,
                                    row_count_estimate: child.row_count_estimate,
                                    data_bytes: 0,
                                    index_bytes: 0,
                                    total_bytes: 0,
                                });
                            }
                        }
                    }
                }
                active_queries.push(ActiveQueryInfo {
                    pid: "local".to_string(),
                    user: "embedded".to_string(),
                    state: "active".to_string(),
                    duration_secs: Some(0),
                    query: "DuckDB embedded analytical session".to_string(),
                });
            }
            EngineKind::Redis => {
                if let Ok(res) = entry.session.execute("INFO", 200).await {
                    if let QueryPayload::Tabular { rows, .. } = res.payload {
                        for r in rows {
                            if r.len() >= 2 {
                                let k = r[0].to_display_string();
                                let v = r[1].to_display_string();
                                if k == "redis_version" {
                                    server_version = format!("Redis {v}");
                                } else if k == "used_memory" {
                                    database_size_bytes = v.parse::<u64>().ok();
                                } else if k == "connected_clients" {
                                    active_queries.push(ActiveQueryInfo {
                                        pid: "clients".to_string(),
                                        user: "redis".to_string(),
                                        state: "connected".to_string(),
                                        duration_secs: None,
                                        query: format!("Connected clients: {v}"),
                                    });
                                }
                            }
                        }
                    }
                }
                if let Ok(tree) = entry.session.list_schema_tree().await {
                    for root in tree {
                        for child in root.children {
                            table_sizes.push(TableSizeInfo {
                                schema: child.schema,
                                name: child.name,
                                row_count_estimate: child.row_count_estimate,
                                data_bytes: 0,
                                index_bytes: 0,
                                total_bytes: 0,
                            });
                        }
                    }
                }
            }
            EngineKind::MongoDb => {
                if let Ok(res) = entry.session.execute(r#"{"buildInfo": 1}"#, 1).await {
                    if let QueryPayload::Tabular { columns, rows, .. } = res.payload {
                        if let (Some(idx), Some(row)) = (
                            columns.iter().position(|c| c.name == "version"),
                            rows.first(),
                        ) {
                            if let Some(cell) = row.get(idx) {
                                server_version = format!("MongoDB {}", cell.to_display_string());
                            }
                        }
                    }
                }
                if let Ok(res) = entry.session.execute(r#"{"dbStats": 1}"#, 1).await {
                    if let QueryPayload::Tabular { columns, rows, .. } = res.payload {
                        if let (Some(idx), Some(row)) = (
                            columns.iter().position(|c| c.name == "storageSize" || c.name == "dataSize"),
                            rows.first(),
                        ) {
                            if let Some(cell) = row.get(idx) {
                                database_size_bytes = cell_to_u64(cell);
                            }
                        }
                    }
                }
                if let Ok(tree) = entry.session.list_schema_tree().await {
                    for root in tree {
                        for child in root.children {
                            table_sizes.push(TableSizeInfo {
                                schema: child.schema,
                                name: child.name,
                                row_count_estimate: child.row_count_estimate,
                                data_bytes: 0,
                                index_bytes: 0,
                                total_bytes: 0,
                            });
                        }
                    }
                }
            }
        }

        Ok(ServerMonitorReport {
            engine: kind,
            server_version,
            database_size_bytes,
            table_sizes,
            active_queries,
            elapsed_ms: start.elapsed().as_millis() as u64,
        })
    }
}

fn extract_pg_rows(plan_line: &str) -> Option<u64> {
    let idx = plan_line.find("rows=")?;
    let rest = &plan_line[idx + 5..];
    let digits: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
    digits.parse::<u64>().ok()
}
