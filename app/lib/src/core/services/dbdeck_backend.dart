import '../../features/workspace/models/workspace_models.dart';

/// Backend contract isolating Flutter UI from the Rust FFI layer.
/// Production uses `RustFrbBackend`; widget tests can inject an in-memory fake.
abstract class DbDeckBackend {
  Future<void> initialize();

  Future<ActiveSessionModel> connectDemoSqlite();

  Future<ActiveSessionModel> connectDatabase(ConnectionProfile profile);

  Future<int> testConnection(ConnectionProfile profile);

  Future<void> disconnectSession(String sessionId);

  Future<int> pingSession(String sessionId);

  Future<DbAccessMode> setSessionAccessMode({
    required String sessionId,
    required DbAccessMode mode,
  });

  Future<List<SchemaNodeModel>> listSchemaTree(String sessionId);

  Future<TableDetailsModel> describeTable({
    required String sessionId,
    String? schema,
    required String table,
  });

  Future<QueryResultModel> previewTable({
    required String sessionId,
    String? schema,
    required String table,
    int limit = 200,
    int offset = 0,
  });

  QuerySafetyModel analyzeQuerySafety({
    required String sql,
    required DbEngineKind engine,
  });

  Future<QueryResultModel> executeQuery({
    required String sessionId,
    required String sql,
    int maxRows = 500,
  });

  Future<void> cancelQuery(String sessionId);

  Future<TxStatusModel> beginTransaction({
    required String sessionId,
    DbIsolationLevel isolation = DbIsolationLevel.defaultLevel,
  });

  Future<TxStatusModel> commitTransaction(String sessionId);

  Future<TxStatusModel> rollbackTransaction(String sessionId);

  Future<TxStatusModel> createSavepoint({
    required String sessionId,
    required String name,
  });

  Future<TxStatusModel> rollbackToSavepoint({
    required String sessionId,
    required String name,
  });

  Future<TxStatusModel> releaseSavepoint({
    required String sessionId,
    required String name,
  });

  Future<TxStatusModel> getTransactionStatus(String sessionId);

  Future<TablePageModel> queryTablePage({
    required String sessionId,
    String? schema,
    required String table,
    required int limit,
    required int offset,
    TableSortModel? sort,
    List<TableFilterModel> filters = const [],
  });

  Future<CommitChangesReportModel> applyStagedChanges({
    required String sessionId,
    String? schema,
    required String table,
    required List<List<ColumnValueEntry>> inserts,
    required List<({List<ColumnValueEntry> match, List<ColumnValueEntry> set})>
    updates,
    required List<List<ColumnValueEntry>> deletes,
  });

  Future<String> createTable({
    required String sessionId,
    String? schema,
    required String table,
    required List<ColumnDefModel> columns,
  });

  Future<String> dropTable({
    required String sessionId,
    String? schema,
    required String table,
  });

  Future<String> truncateTable({
    required String sessionId,
    String? schema,
    required String table,
  });

  Future<String> addColumn({
    required String sessionId,
    String? schema,
    required String table,
    required ColumnDefModel column,
  });

  Future<String> alterColumn({
    required String sessionId,
    String? schema,
    required String table,
    required AlterColumnModel alter,
  });

  Future<String> dropColumn({
    required String sessionId,
    String? schema,
    required String table,
    required String columnName,
  });

  Future<String> createIndex({
    required String sessionId,
    String? schema,
    required String table,
    required CreateIndexModel input,
  });

  Future<String> dropIndex({
    required String sessionId,
    String? schema,
    required String table,
    required String indexName,
  });

  Future<String> addForeignKey({
    required String sessionId,
    String? schema,
    required String table,
    required AddForeignKeyModel input,
  });

  Future<String> dropForeignKey({
    required String sessionId,
    String? schema,
    required String table,
    required String fkName,
  });

  Future<String> addConstraint({
    required String sessionId,
    String? schema,
    required String table,
    required AddConstraintModel input,
  });

  Future<String> dropConstraint({
    required String sessionId,
    String? schema,
    required String table,
    required String constraintName,
  });

  Future<String> createTrigger({
    required String sessionId,
    required String ddlSql,
  });

  Future<String> dropTrigger({
    required String sessionId,
    String? schema,
    required String table,
    required String triggerName,
  });

  Future<String> renameTable({
    required String sessionId,
    String? schema,
    required String table,
    required String newName,
  });

  Future<String> duplicateTable({
    required String sessionId,
    String? schema,
    required String table,
    required String newName,
    required bool copyData,
  });

  Future<String> setPrimaryKey({
    required String sessionId,
    String? schema,
    required String table,
    required List<String> columns,
  });

  Future<String> setTableComment({
    required String sessionId,
    String? schema,
    required String table,
    String? comment,
  });

  Future<String> exportTableData({
    required String sessionId,
    String? schema,
    required String table,
    required String format,
    int limit = 10000,
  });

  Future<CommitChangesReportModel> importRows({
    required String sessionId,
    String? schema,
    required String table,
    required List<List<ColumnValueEntry>> rows,
  });

  Future<SqlScriptReportModel> executeSqlScript({
    required String sessionId,
    required String script,
  });

  Future<String> getViewDefinition({
    required String sessionId,
    String? schema,
    required String name,
    required bool isMaterialized,
  });

  Future<String> createOrReplaceView({
    required String sessionId,
    String? schema,
    required String name,
    required String querySql,
    required bool isMaterialized,
  });

  Future<String> dropView({
    required String sessionId,
    String? schema,
    required String name,
    required bool isMaterialized,
  });

  Future<String> refreshMaterializedView({
    required String sessionId,
    String? schema,
    required String name,
    required bool concurrently,
  });

  Future<DatabaseObjectsModel> listDatabaseObjects(String sessionId);

  Future<String> createEnumType({
    required String sessionId,
    String? schema,
    required String name,
    required List<String> values,
  });

  Future<String> addEnumValue({
    required String sessionId,
    String? schema,
    required String name,
    required String value,
  });

  Future<String> dropEnumType({
    required String sessionId,
    String? schema,
    required String name,
  });

  Future<String> setSequenceValue({
    required String sessionId,
    String? schema,
    required String name,
    required int value,
    required bool isCalled,
  });

  Future<String> createNamespace({
    required String sessionId,
    required String name,
  });

  Future<String> dropNamespace({
    required String sessionId,
    required String name,
    bool cascade = false,
  });

  Future<String> createPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
    required String boundClause,
  });

  Future<String> detachPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
  });

  Future<String> dropPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
  });

  Future<ErDiagramModel> getSchemaErDiagram({
    required String sessionId,
    String? schemaFilter,
  });

  Future<MaintenanceReportModel> runMaintenance({
    required String sessionId,
    String? schema,
    String? table,
    required String operation,
  });

  Future<BackupReportModel> backupDatabase({
    required String sessionId,
    required BackupConfigModel config,
  });

  Future<BackupFilePreviewModel> inspectBackupFile(String sourcePath);

  Future<RestoreReportModel> restoreBackup({
    required String sessionId,
    required String sourcePath,
  });

  Future<DryRunReportModel> dryRunQuery({
    required String sessionId,
    required String sql,
  });

  Future<ExplainPlanReportModel> explainQuery({
    required String sessionId,
    required String sql,
  });

  Future<ColumnStatsReportModel> getColumnStats({
    required String sessionId,
    String? schema,
    required String table,
    required String column,
  });

  Future<ServerMonitorReportModel> getServerMonitor(String sessionId);
}
