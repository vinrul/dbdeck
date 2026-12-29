pub mod dto;

use std::sync::OnceLock;

use dbdeck_engine::DbDeckEngine;
pub use dto::*;

static ENGINE: OnceLock<DbDeckEngine> = OnceLock::new();

fn engine() -> &'static DbDeckEngine {
    ENGINE.get_or_init(DbDeckEngine::new)
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
    let _ = engine();
}

pub async fn list_supported_engines() -> Vec<EngineCapabilityDto> {
    engine()
        .supported_engines()
        .await
        .into_iter()
        .map(|(kind, caps)| EngineCapabilityDto {
            engine: kind.into(),
            display_name: kind.display_name().to_string(),
            default_port: kind.default_port(),
            capabilities: caps.into(),
        })
        .collect()
}

pub async fn connect_demo_sqlite() -> Result<SessionInfoDto, String> {
    engine()
        .connect_demo_sqlite()
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn connect_database(config: ConnectionConfigDto) -> Result<SessionInfoDto, String> {
    engine()
        .connect(config.into())
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn test_connection(config: ConnectionConfigDto) -> Result<u64, String> {
    engine()
        .test_connection(config.into())
        .await
        .map_err(|e| e.to_string())
}

pub async fn list_active_sessions() -> Vec<SessionInfoDto> {
    engine()
        .list_sessions()
        .await
        .into_iter()
        .map(Into::into)
        .collect()
}

pub async fn disconnect_session(session_id: String) -> Result<(), String> {
    engine()
        .disconnect(&session_id)
        .await
        .map_err(|e| e.to_string())
}

pub async fn ping_session(session_id: String) -> Result<u64, String> {
    engine().ping(&session_id).await.map_err(|e| e.to_string())
}

pub async fn set_session_access_mode(
    session_id: String,
    mode: AccessModeDto,
) -> Result<AccessModeDto, String> {
    engine()
        .set_access_mode(&session_id, mode.into())
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn list_schema_tree(session_id: String) -> Result<Vec<SchemaNodeDto>, String> {
    engine()
        .list_schema_tree(&session_id)
        .await
        .map(|nodes| nodes.into_iter().map(Into::into).collect())
        .map_err(|e| e.to_string())
}

pub async fn describe_table(
    session_id: String,
    schema: Option<String>,
    table: String,
) -> Result<TableDetailsDto, String> {
    engine()
        .describe_table(&session_id, schema.as_deref(), &table)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn preview_table(
    session_id: String,
    schema: Option<String>,
    table: String,
    limit: u32,
    offset: u32,
) -> Result<QueryResultDto, String> {
    engine()
        .preview_table(
            &session_id,
            schema.as_deref(),
            &table,
            limit as usize,
            offset as usize,
        )
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn analyze_query_safety(sql: String, engine_kind: EngineKindDto) -> QuerySafetyDto {
    engine().analyze_query(&sql, engine_kind.into()).into()
}

pub async fn execute_query(
    session_id: String,
    sql: String,
    max_rows: u32,
) -> Result<QueryResultDto, String> {
    engine()
        .execute(&session_id, &sql, max_rows as usize)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn cancel_query(session_id: String) -> Result<(), String> {
    engine()
        .cancel_query(&session_id)
        .await
        .map_err(|e| e.to_string())
}

pub async fn begin_transaction(
    session_id: String,
    isolation: IsolationLevelDto,
) -> Result<TransactionStatusDto, String> {
    engine()
        .begin_transaction(&session_id, isolation.into())
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn commit_transaction(session_id: String) -> Result<TransactionStatusDto, String> {
    engine()
        .commit_transaction(&session_id)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn rollback_transaction(session_id: String) -> Result<TransactionStatusDto, String> {
    engine()
        .rollback_transaction(&session_id)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn create_savepoint(
    session_id: String,
    name: String,
) -> Result<TransactionStatusDto, String> {
    engine()
        .create_savepoint(&session_id, &name)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn rollback_to_savepoint(
    session_id: String,
    name: String,
) -> Result<TransactionStatusDto, String> {
    engine()
        .rollback_to_savepoint(&session_id, &name)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn release_savepoint(
    session_id: String,
    name: String,
) -> Result<TransactionStatusDto, String> {
    engine()
        .release_savepoint(&session_id, &name)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn get_transaction_status(session_id: String) -> Result<TransactionStatusDto, String> {
    engine()
        .transaction_status(&session_id)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn query_table_page(
    session_id: String,
    spec: TableQuerySpecDto,
) -> Result<TablePageResultDto, String> {
    engine()
        .query_table_page(&session_id, spec.into())
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn apply_staged_changes(
    session_id: String,
    changes: StagedTableChangesDto,
) -> Result<CommitChangesReportDto, String> {
    engine()
        .apply_staged_changes(&session_id, changes.into())
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn create_table(
    session_id: String,
    schema: Option<String>,
    table: String,
    columns: Vec<ColumnDefInputDto>,
) -> Result<String, String> {
    engine()
        .create_table(
            &session_id,
            schema.as_deref(),
            &table,
            columns.into_iter().map(Into::into).collect(),
        )
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_table(
    session_id: String,
    schema: Option<String>,
    table: String,
) -> Result<String, String> {
    engine()
        .drop_table(&session_id, schema.as_deref(), &table)
        .await
        .map_err(|e| e.to_string())
}

pub async fn truncate_table(
    session_id: String,
    schema: Option<String>,
    table: String,
) -> Result<String, String> {
    engine()
        .truncate_table(&session_id, schema.as_deref(), &table)
        .await
        .map_err(|e| e.to_string())
}

pub async fn add_column(
    session_id: String,
    schema: Option<String>,
    table: String,
    column: ColumnDefInputDto,
) -> Result<String, String> {
    engine()
        .add_column(&session_id, schema.as_deref(), &table, column.into())
        .await
        .map_err(|e| e.to_string())
}

pub async fn alter_column(
    session_id: String,
    schema: Option<String>,
    table: String,
    alter: AlterColumnInputDto,
) -> Result<String, String> {
    engine()
        .alter_column(&session_id, schema.as_deref(), &table, alter.into())
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_column(
    session_id: String,
    schema: Option<String>,
    table: String,
    column_name: String,
) -> Result<String, String> {
    engine()
        .drop_column(&session_id, schema.as_deref(), &table, &column_name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn create_index(
    session_id: String,
    schema: Option<String>,
    table: String,
    input: CreateIndexInputDto,
) -> Result<String, String> {
    engine()
        .create_index(&session_id, schema.as_deref(), &table, input.into())
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_index(
    session_id: String,
    schema: Option<String>,
    table: String,
    index_name: String,
) -> Result<String, String> {
    engine()
        .drop_index(&session_id, schema.as_deref(), &table, &index_name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn add_foreign_key(
    session_id: String,
    schema: Option<String>,
    table: String,
    input: AddForeignKeyInputDto,
) -> Result<String, String> {
    engine()
        .add_foreign_key(&session_id, schema.as_deref(), &table, input.into())
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_foreign_key(
    session_id: String,
    schema: Option<String>,
    table: String,
    fk_name: String,
) -> Result<String, String> {
    engine()
        .drop_foreign_key(&session_id, schema.as_deref(), &table, &fk_name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn add_constraint(
    session_id: String,
    schema: Option<String>,
    table: String,
    input: AddConstraintInputDto,
) -> Result<String, String> {
    engine()
        .add_constraint(&session_id, schema.as_deref(), &table, input.into())
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_constraint(
    session_id: String,
    schema: Option<String>,
    table: String,
    constraint_name: String,
) -> Result<String, String> {
    engine()
        .drop_constraint(&session_id, schema.as_deref(), &table, &constraint_name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn create_trigger(session_id: String, ddl_sql: String) -> Result<String, String> {
    engine()
        .create_trigger(&session_id, &ddl_sql)
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_trigger(
    session_id: String,
    schema: Option<String>,
    table: String,
    trigger_name: String,
) -> Result<String, String> {
    engine()
        .drop_trigger(&session_id, schema.as_deref(), &table, &trigger_name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn rename_table(
    session_id: String,
    schema: Option<String>,
    table: String,
    new_name: String,
) -> Result<String, String> {
    engine()
        .rename_table(&session_id, schema.as_deref(), &table, &new_name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn duplicate_table(
    session_id: String,
    schema: Option<String>,
    table: String,
    new_name: String,
    copy_data: bool,
) -> Result<String, String> {
    engine()
        .duplicate_table(&session_id, schema.as_deref(), &table, &new_name, copy_data)
        .await
        .map_err(|e| e.to_string())
}

pub async fn set_primary_key(
    session_id: String,
    schema: Option<String>,
    table: String,
    columns: Vec<String>,
) -> Result<String, String> {
    engine()
        .set_primary_key(&session_id, schema.as_deref(), &table, columns)
        .await
        .map_err(|e| e.to_string())
}

pub async fn set_table_comment(
    session_id: String,
    schema: Option<String>,
    table: String,
    comment: Option<String>,
) -> Result<String, String> {
    engine()
        .set_table_comment(&session_id, schema.as_deref(), &table, comment.as_deref())
        .await
        .map_err(|e| e.to_string())
}

pub async fn export_table_data(
    session_id: String,
    schema: Option<String>,
    table: String,
    format: String,
    limit: u32,
) -> Result<String, String> {
    engine()
        .export_table_data(&session_id, schema.as_deref(), &table, &format, limit as usize)
        .await
        .map_err(|e| e.to_string())
}

pub async fn import_rows(
    session_id: String,
    schema: Option<String>,
    table: String,
    rows: Vec<Vec<ColumnValueInputDto>>,
) -> Result<CommitChangesReportDto, String> {
    engine()
        .import_rows(
            &session_id,
            schema.as_deref(),
            &table,
            rows.into_iter()
                .map(|r| r.into_iter().map(Into::into).collect())
                .collect(),
        )
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn execute_sql_script(
    session_id: String,
    script: String,
) -> Result<SqlScriptReportDto, String> {
    engine()
        .execute_sql_script(&session_id, &script)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn get_view_definition(
    session_id: String,
    schema: Option<String>,
    name: String,
    is_materialized: bool,
) -> Result<String, String> {
    engine()
        .get_view_definition(&session_id, schema.as_deref(), &name, is_materialized)
        .await
        .map_err(|e| e.to_string())
}

pub async fn create_or_replace_view(
    session_id: String,
    schema: Option<String>,
    name: String,
    query_sql: String,
    is_materialized: bool,
) -> Result<String, String> {
    engine()
        .create_or_replace_view(
            &session_id,
            schema.as_deref(),
            &name,
            &query_sql,
            is_materialized,
        )
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_view(
    session_id: String,
    schema: Option<String>,
    name: String,
    is_materialized: bool,
) -> Result<String, String> {
    engine()
        .drop_view(&session_id, schema.as_deref(), &name, is_materialized)
        .await
        .map_err(|e| e.to_string())
}

pub async fn refresh_materialized_view(
    session_id: String,
    schema: Option<String>,
    name: String,
    concurrently: bool,
) -> Result<String, String> {
    engine()
        .refresh_materialized_view(&session_id, schema.as_deref(), &name, concurrently)
        .await
        .map_err(|e| e.to_string())
}

pub async fn list_database_objects(session_id: String) -> Result<DatabaseObjectsInfoDto, String> {
    engine()
        .list_database_objects(&session_id)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn create_enum_type(
    session_id: String,
    schema: Option<String>,
    name: String,
    values: Vec<String>,
) -> Result<String, String> {
    engine()
        .create_enum_type(&session_id, schema.as_deref(), &name, values)
        .await
        .map_err(|e| e.to_string())
}

pub async fn add_enum_value(
    session_id: String,
    schema: Option<String>,
    name: String,
    value: String,
) -> Result<String, String> {
    engine()
        .add_enum_value(&session_id, schema.as_deref(), &name, &value)
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_enum_type(
    session_id: String,
    schema: Option<String>,
    name: String,
) -> Result<String, String> {
    engine()
        .drop_enum_type(&session_id, schema.as_deref(), &name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn set_sequence_value(
    session_id: String,
    schema: Option<String>,
    name: String,
    value: i64,
    is_called: bool,
) -> Result<String, String> {
    engine()
        .set_sequence_value(&session_id, schema.as_deref(), &name, value, is_called)
        .await
        .map_err(|e| e.to_string())
}

pub async fn create_namespace(session_id: String, name: String) -> Result<String, String> {
    engine()
        .create_namespace(&session_id, &name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_namespace(
    session_id: String,
    name: String,
    cascade: bool,
) -> Result<String, String> {
    engine()
        .drop_namespace(&session_id, &name, cascade)
        .await
        .map_err(|e| e.to_string())
}

pub async fn create_partition(
    session_id: String,
    schema: Option<String>,
    parent_table: String,
    partition_name: String,
    bound_clause: String,
) -> Result<String, String> {
    engine()
        .create_partition(
            &session_id,
            schema.as_deref(),
            &parent_table,
            &partition_name,
            &bound_clause,
        )
        .await
        .map_err(|e| e.to_string())
}

pub async fn detach_partition(
    session_id: String,
    schema: Option<String>,
    parent_table: String,
    partition_name: String,
) -> Result<String, String> {
    engine()
        .detach_partition(&session_id, schema.as_deref(), &parent_table, &partition_name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn drop_partition(
    session_id: String,
    schema: Option<String>,
    parent_table: String,
    partition_name: String,
) -> Result<String, String> {
    engine()
        .drop_partition(&session_id, schema.as_deref(), &parent_table, &partition_name)
        .await
        .map_err(|e| e.to_string())
}

pub async fn get_schema_er_diagram(
    session_id: String,
    schema_filter: Option<String>,
) -> Result<ErDiagramDataDto, String> {
    engine()
        .get_schema_er_diagram(&session_id, schema_filter.as_deref())
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn run_maintenance(
    session_id: String,
    schema: Option<String>,
    table: Option<String>,
    operation: String,
) -> Result<MaintenanceReportDto, String> {
    engine()
        .run_maintenance(&session_id, schema.as_deref(), table.as_deref(), &operation)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn backup_database(
    session_id: String,
    config: BackupConfigDto,
) -> Result<BackupReportDto, String> {
    engine()
        .backup_database(&session_id, config.into())
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn inspect_backup_file(source_path: String) -> Result<BackupFilePreviewDto, String> {
    engine()
        .inspect_backup_file(&source_path)
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn restore_backup(
    session_id: String,
    source_path: String,
) -> Result<RestoreReportDto, String> {
    engine()
        .restore_backup(&session_id, &source_path)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn dry_run_query(
    session_id: String,
    sql: String,
) -> Result<DryRunReportDto, String> {
    engine()
        .dry_run_query(&session_id, &sql)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn explain_query(
    session_id: String,
    sql: String,
) -> Result<ExplainPlanReportDto, String> {
    engine()
        .explain_query(&session_id, &sql)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn get_column_stats(
    session_id: String,
    schema: Option<String>,
    table: String,
    column: String,
) -> Result<ColumnStatsReportDto, String> {
    engine()
        .get_column_stats(&session_id, schema.as_deref(), &table, &column)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}

pub async fn get_server_monitor(session_id: String) -> Result<ServerMonitorReportDto, String> {
    engine()
        .get_server_monitor(&session_id)
        .await
        .map(Into::into)
        .map_err(|e| e.to_string())
}
