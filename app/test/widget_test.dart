import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dbdeck/app.dart';
import 'package:dbdeck/src/core/services/connection_store.dart';
import 'package:dbdeck/src/core/services/dbdeck_backend.dart';
import 'package:dbdeck/src/core/services/secret_vault.dart';
import 'package:dbdeck/src/core/theme/dbdeck_theme.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/connection_dialog.dart';
import 'package:dbdeck/src/features/workspace/state/workspace_controller.dart';

class _FakeBackend implements DbDeckBackend {
  TxStatusModel _tx = const TxStatusModel();
  ConnectionProfile? lastConnectedProfile;

  @override
  Future<void> initialize() async {}

  @override
  Future<ActiveSessionModel> connectDemoSqlite() async {
    _tx = const TxStatusModel();
    return const ActiveSessionModel(
      sessionId: 'sess_demo',
      connectionId: 'conn_demo',
      connectionName: 'DBDeck Demo Store (SQLite)',
      engine: DbEngineKind.sqlite,
      environment: DbEnvironmentTag.local,
      accessMode: DbAccessMode.full,
      viaSshTunnel: false,
      supportsTransactions: true,
      supportsSavepoints: true,
      supportsForeignKeys: true,
      supportsTriggers: true,
      supportsPartitions: false,
    );
  }

  @override
  Future<ActiveSessionModel> connectDatabase(ConnectionProfile profile) async {
    lastConnectedProfile = profile;
    return ActiveSessionModel(
      sessionId: 'sess_custom',
      connectionId: profile.id,
      connectionName: profile.name,
      engine: profile.engine,
      environment: profile.environment,
      accessMode: profile.accessMode,
      viaSshTunnel: profile.sshTunnel != null,
      supportsTransactions: true,
      supportsSavepoints: true,
      supportsForeignKeys: true,
      supportsTriggers: true,
      supportsPartitions: profile.engine != DbEngineKind.sqlite,
    );
  }

  @override
  Future<int> testConnection(ConnectionProfile profile) async => 12;

  @override
  Future<void> disconnectSession(String sessionId) async {}

  @override
  Future<int> pingSession(String sessionId) async => 4;

  @override
  Future<void> cancelQuery(String sessionId) async {}

  @override
  Future<DbAccessMode> setSessionAccessMode({
    required String sessionId,
    required DbAccessMode mode,
  }) async => mode;

  @override
  Future<List<SchemaNodeModel>> listSchemaTree(String sessionId) async {
    return const [
      SchemaNodeModel(
        id: 'main',
        name: 'main',
        schema: 'main',
        kind: 'database',
        children: [
          SchemaNodeModel(
            id: 'main.table.orders',
            name: 'orders',
            schema: 'main',
            kind: 'table',
            rowCountEstimate: 2,
          ),
          SchemaNodeModel(
            id: 'main.table.users',
            name: 'users',
            schema: 'main',
            kind: 'table',
            rowCountEstimate: 5,
          ),
        ],
      ),
    ];
  }

  @override
  Future<TableDetailsModel> describeTable({
    required String sessionId,
    String? schema,
    required String table,
  }) async {
    if (table == 'users') {
      return TableDetailsModel(
        schema: schema,
        name: table,
        columns: const [
          TableColumnModel(
            name: 'user_uuid',
            dataType: 'UUID',
            nullable: false,
            isPrimaryKey: true,
          ),
          TableColumnModel(
            name: 'email',
            dataType: 'TEXT',
            nullable: false,
            isPrimaryKey: false,
          ),
        ],
        indexes: const [],
        ddl: 'CREATE TABLE users (user_uuid UUID PRIMARY KEY, email TEXT);',
      );
    }
    return TableDetailsModel(
      schema: schema,
      name: table,
      columns: const [
        TableColumnModel(
          name: 'id',
          dataType: 'INTEGER',
          nullable: false,
          isPrimaryKey: true,
        ),
        TableColumnModel(
          name: 'payload',
          dataType: 'TEXT',
          nullable: true,
          isPrimaryKey: false,
        ),
      ],
      indexes: const [
        TableIndexModel(
          name: 'idx_orders_user',
          columns: ['id'],
          isUnique: false,
          isPrimary: false,
        ),
      ],
      foreignKeys: const [
        TableForeignKeyModel(
          name: 'fk_orders_user',
          columns: ['user_id'],
          refTable: 'users',
          refColumns: ['id'],
          onUpdate: 'NO ACTION',
          onDelete: 'CASCADE',
        ),
      ],
      constraints: const [
        TableConstraintModel(
          name: 'pk_orders',
          kind: 'PRIMARY KEY',
          definition: 'PRIMARY KEY (id)',
        ),
      ],
      triggers: const [
        TableTriggerModel(
          name: 'trg_orders_audit',
          timing: 'AFTER',
          event: 'INSERT',
          definition: 'CREATE TRIGGER trg_orders_audit ...',
        ),
      ],
      partitions: const [],
      ddl: 'CREATE TABLE orders (id INTEGER PRIMARY KEY, payload TEXT);',
    );
  }

  @override
  Future<QueryResultModel> previewTable({
    required String sessionId,
    String? schema,
    required String table,
    int limit = 200,
    int offset = 0,
  }) async {
    if (lastConnectedProfile?.engine == DbEngineKind.redis) {
      return const QueryResultModel(
        isTabular: true,
        columns: [
          ColumnModel(name: 'key', dataType: 'STRING'),
          ColumnModel(name: 'type', dataType: 'REDIS_TYPE'),
          ColumnModel(name: 'ttl', dataType: 'INTEGER'),
          ColumnModel(name: 'value', dataType: 'JSON/TEXT'),
        ],
        rows: [
          [
            CellModel(kind: 'text', displayText: 'user:100', isNull: false),
            CellModel(kind: 'text', displayText: 'string', isNull: false),
            CellModel(kind: 'int', displayText: '120', isNull: false),
            CellModel(
              kind: 'json',
              displayText: '{"name":"Budi","role":"admin"}',
              isNull: false,
            ),
          ],
          [
            CellModel(
              kind: 'text',
              displayText: 'session:active',
              isNull: false,
            ),
            CellModel(kind: 'text', displayText: 'hash', isNull: false),
            CellModel(kind: 'int', displayText: '-1', isNull: false),
            CellModel(
              kind: 'json',
              displayText: '{"token":"abc123","device":"iPad"}',
              isNull: false,
            ),
          ],
        ],
        truncated: false,
        affectedRows: 0,
        message: '',
        elapsedMs: 2,
      );
    }
    if (lastConnectedProfile?.engine == DbEngineKind.mongoDb) {
      return const QueryResultModel(
        isTabular: true,
        columns: [
          ColumnModel(name: '_id', dataType: 'OBJECT_ID'),
          ColumnModel(name: 'name', dataType: 'STRING'),
          ColumnModel(name: 'active', dataType: 'BOOL'),
          ColumnModel(name: 'meta', dataType: 'OBJECT'),
        ],
        rows: [
          [
            CellModel(
              kind: 'text',
              displayText: '507f1f77bcf86cd799439011',
              isNull: false,
            ),
            CellModel(kind: 'text', displayText: 'Siti', isNull: false),
            CellModel(kind: 'bool', displayText: 'true', isNull: false),
            CellModel(
              kind: 'json',
              displayText: '{"tier":"pro","seats":5}',
              isNull: false,
            ),
          ],
        ],
        truncated: false,
        affectedRows: 0,
        message: '',
        elapsedMs: 3,
      );
    }
    return const QueryResultModel(
      isTabular: true,
      columns: [
        ColumnModel(name: 'id', dataType: 'INTEGER'),
        ColumnModel(name: 'payload', dataType: 'TEXT'),
      ],
      rows: [
        [
          CellModel(kind: 'int', displayText: '1', isNull: false),
          CellModel(
            kind: 'json',
            displayText: '{"plan":"pro"}',
            isNull: false,
          ),
        ],
      ],
      truncated: false,
      affectedRows: 0,
      message: '',
      elapsedMs: 2,
    );
  }

  @override
  QuerySafetyModel analyzeQuerySafety({
    required String sql,
    required DbEngineKind engine,
  }) {
    final upper = sql.toUpperCase();
    if (upper.contains('DROP ') ||
        (upper.contains('DELETE ') && !upper.contains('WHERE '))) {
      return const QuerySafetyModel(
        level: 'destructive',
        isWrite: true,
        statementCount: 1,
        reasons: ['Destructive SQL detected'],
      );
    }
    return const QuerySafetyModel(
      level: 'safe',
      isWrite: false,
      statementCount: 1,
    );
  }

  String? lastExecutedSql;

  @override
  Future<QueryResultModel> executeQuery({
    required String sessionId,
    required String sql,
    int maxRows = 500,
  }) async {
    lastExecutedSql = sql;
    return previewTable(sessionId: sessionId, table: 'orders');
  }

  @override
  Future<TxStatusModel> beginTransaction({
    required String sessionId,
    DbIsolationLevel isolation = DbIsolationLevel.defaultLevel,
  }) async {
    _tx = TxStatusModel(active: true, isolationLevel: isolation);
    return _tx;
  }

  @override
  Future<TxStatusModel> commitTransaction(String sessionId) async {
    _tx = const TxStatusModel();
    return _tx;
  }

  @override
  Future<TxStatusModel> rollbackTransaction(String sessionId) async {
    _tx = const TxStatusModel();
    return _tx;
  }

  @override
  Future<TxStatusModel> createSavepoint({
    required String sessionId,
    required String name,
  }) async {
    _tx = TxStatusModel(
      active: true,
      savepoints: [..._tx.savepoints, name],
    );
    return _tx;
  }

  @override
  Future<TxStatusModel> rollbackToSavepoint({
    required String sessionId,
    required String name,
  }) async => _tx;

  @override
  Future<TxStatusModel> releaseSavepoint({
    required String sessionId,
    required String name,
  }) async => _tx;

  @override
  Future<TxStatusModel> getTransactionStatus(String sessionId) async => _tx;

  TableSortModel? lastSort;
  List<TableFilterModel> lastFilters = const [];
  int lastLimit = 100;
  int mockTotalRows = 1;
  int commitCalls = 0;
  String? lastCreatedTable;
  AddForeignKeyModel? lastAddedForeignKey;

  @override
  Future<TablePageModel> queryTablePage({
    required String sessionId,
    String? schema,
    required String table,
    required int limit,
    required int offset,
    TableSortModel? sort,
    List<TableFilterModel> filters = const [],
  }) async {
    lastSort = sort;
    lastFilters = filters;
    lastLimit = limit;
    final res = await previewTable(
      sessionId: sessionId,
      schema: schema,
      table: table,
      limit: limit,
      offset: offset,
    );
    return TablePageModel(
      result: res,
      totalRows: mockTotalRows,
      executedSql: 'SELECT * FROM "$table" LIMIT $limit OFFSET $offset',
    );
  }

  @override
  Future<CommitChangesReportModel> applyStagedChanges({
    required String sessionId,
    String? schema,
    required String table,
    required List<List<ColumnValueEntry>> inserts,
    required List<({List<ColumnValueEntry> match, List<ColumnValueEntry> set})>
    updates,
    required List<List<ColumnValueEntry>> deletes,
  }) async {
    commitCalls++;
    return CommitChangesReportModel(
      inserted: inserts.length,
      updated: updates.length,
      deleted: deletes.length,
      elapsedMs: 3,
    );
  }

  @override
  Future<String> createTable({
    required String sessionId,
    String? schema,
    required String table,
    required List<ColumnDefModel> columns,
  }) async {
    lastCreatedTable = table;
    return 'CREATE TABLE "$table" (...)';
  }

  @override
  Future<String> dropTable({
    required String sessionId,
    String? schema,
    required String table,
  }) async => 'DROP TABLE "$table"';

  @override
  Future<String> truncateTable({
    required String sessionId,
    String? schema,
    required String table,
  }) async => 'TRUNCATE TABLE "$table"';

  @override
  Future<String> addColumn({
    required String sessionId,
    String? schema,
    required String table,
    required ColumnDefModel column,
  }) async => 'ALTER TABLE "$table" ADD COLUMN "${column.name}"';

  @override
  Future<String> alterColumn({
    required String sessionId,
    String? schema,
    required String table,
    required AlterColumnModel alter,
  }) async => 'ALTER TABLE "$table" ALTER COLUMN "${alter.newName}"';

  @override
  Future<String> dropColumn({
    required String sessionId,
    String? schema,
    required String table,
    required String columnName,
  }) async => 'ALTER TABLE "$table" DROP COLUMN "$columnName"';

  @override
  Future<String> createIndex({
    required String sessionId,
    String? schema,
    required String table,
    required CreateIndexModel input,
  }) async => 'CREATE INDEX "${input.name}" ON "$table"';

  @override
  Future<String> dropIndex({
    required String sessionId,
    String? schema,
    required String table,
    required String indexName,
  }) async => 'DROP INDEX "$indexName"';

  @override
  Future<String> addForeignKey({
    required String sessionId,
    String? schema,
    required String table,
    required AddForeignKeyModel input,
  }) async {
    lastAddedForeignKey = input;
    return 'ALTER TABLE "$table" ADD CONSTRAINT "${input.name}" FOREIGN KEY';
  }

  @override
  Future<String> dropForeignKey({
    required String sessionId,
    String? schema,
    required String table,
    required String fkName,
  }) async => 'ALTER TABLE "$table" DROP CONSTRAINT "$fkName"';

  @override
  Future<String> addConstraint({
    required String sessionId,
    String? schema,
    required String table,
    required AddConstraintModel input,
  }) async => 'ALTER TABLE "$table" ADD CONSTRAINT "${input.name}"';

  @override
  Future<String> dropConstraint({
    required String sessionId,
    String? schema,
    required String table,
    required String constraintName,
  }) async => 'ALTER TABLE "$table" DROP CONSTRAINT "$constraintName"';

  @override
  Future<String> createTrigger({
    required String sessionId,
    required String ddlSql,
  }) async => ddlSql;

  @override
  Future<String> dropTrigger({
    required String sessionId,
    String? schema,
    required String table,
    required String triggerName,
  }) async => 'DROP TRIGGER "$triggerName"';

  String? lastRenamedTo;
  String? lastMaintenanceOp;

  @override
  Future<String> renameTable({
    required String sessionId,
    String? schema,
    required String table,
    required String newName,
  }) async {
    lastRenamedTo = newName;
    return 'ALTER TABLE "$table" RENAME TO "$newName"';
  }

  @override
  Future<String> duplicateTable({
    required String sessionId,
    String? schema,
    required String table,
    required String newName,
    required bool copyData,
  }) async => 'CREATE TABLE "$newName" AS SELECT * FROM "$table"';

  @override
  Future<String> setPrimaryKey({
    required String sessionId,
    String? schema,
    required String table,
    required List<String> columns,
  }) async => 'ALTER TABLE "$table" ADD PRIMARY KEY (${columns.join(", ")})';

  @override
  Future<String> setTableComment({
    required String sessionId,
    String? schema,
    required String table,
    String? comment,
  }) async => 'COMMENT ON TABLE "$table" IS \'${comment ?? ""}\'';

  @override
  Future<String> exportTableData({
    required String sessionId,
    String? schema,
    required String table,
    required String format,
    int limit = 10000,
  }) async {
    if (format == 'json') return '[{"id": 1, "payload": "pro"}]';
    if (format == 'sql_insert') {
      return 'INSERT INTO "$table" ("id") VALUES (1);';
    }
    if (format == 'schema_ddl') {
      return 'CREATE TABLE "$table" ("id" INTEGER PRIMARY KEY);';
    }
    return 'id,payload\n1,pro\n';
  }

  @override
  Future<CommitChangesReportModel> importRows({
    required String sessionId,
    String? schema,
    required String table,
    required List<List<ColumnValueEntry>> rows,
  }) async => CommitChangesReportModel(
    inserted: rows.length,
    updated: 0,
    deleted: 0,
    elapsedMs: 2,
  );

  @override
  Future<SqlScriptReportModel> executeSqlScript({
    required String sessionId,
    required String script,
  }) async => const SqlScriptReportModel(
    executedStatements: 2,
    totalAffectedRows: 1,
    elapsedMs: 4,
    summary: 'Executed 2 statement(s)',
  );

  @override
  Future<String> getViewDefinition({
    required String sessionId,
    String? schema,
    required String name,
    required bool isMaterialized,
  }) async => 'SELECT id FROM orders';

  @override
  Future<String> createOrReplaceView({
    required String sessionId,
    String? schema,
    required String name,
    required String querySql,
    required bool isMaterialized,
  }) async => 'CREATE VIEW "$name" AS $querySql';

  @override
  Future<String> dropView({
    required String sessionId,
    String? schema,
    required String name,
    required bool isMaterialized,
  }) async => 'DROP VIEW "$name"';

  @override
  Future<String> refreshMaterializedView({
    required String sessionId,
    String? schema,
    required String name,
    required bool concurrently,
  }) async => 'REFRESH MATERIALIZED VIEW "$name"';

  @override
  Future<DatabaseObjectsModel> listDatabaseObjects(String sessionId) async {
    return const DatabaseObjectsModel(
      enums: [
        EnumTypeModel(
          schema: 'public',
          name: 'order_status',
          values: ['pending', 'paid'],
        ),
      ],
      sequences: [
        SequenceModel(
          schema: 'public',
          name: 'orders_id_seq',
          lastValue: 42,
          incrementBy: 1,
        ),
      ],
    );
  }

  @override
  Future<String> createEnumType({
    required String sessionId,
    String? schema,
    required String name,
    required List<String> values,
  }) async => 'CREATE TYPE "$name" AS ENUM (...)';

  @override
  Future<String> addEnumValue({
    required String sessionId,
    String? schema,
    required String name,
    required String value,
  }) async => 'ALTER TYPE "$name" ADD VALUE \'$value\'';

  @override
  Future<String> dropEnumType({
    required String sessionId,
    String? schema,
    required String name,
  }) async => 'DROP TYPE "$name"';

  @override
  Future<String> setSequenceValue({
    required String sessionId,
    String? schema,
    required String name,
    required int value,
    required bool isCalled,
  }) async => 'SELECT setval(\'$name\', $value, $isCalled)';

  @override
  Future<String> createNamespace({
    required String sessionId,
    required String name,
  }) async => 'CREATE SCHEMA "$name"';

  @override
  Future<String> dropNamespace({
    required String sessionId,
    required String name,
    bool cascade = false,
  }) async => 'DROP SCHEMA "$name"';

  @override
  Future<String> createPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
    required String boundClause,
  }) async => 'CREATE TABLE "$partitionName" PARTITION OF "$parentTable"';

  @override
  Future<String> detachPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
  }) async => 'ALTER TABLE "$parentTable" DETACH PARTITION "$partitionName"';

  @override
  Future<String> dropPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
  }) async => 'DROP TABLE "$partitionName"';

  @override
  Future<ErDiagramModel> getSchemaErDiagram({
    required String sessionId,
    String? schemaFilter,
  }) async {
    return const ErDiagramModel(
      tables: [
        ErTableNodeModel(
          schema: 'main',
          name: 'orders',
          columns: [
            TableColumnModel(
              name: 'id',
              dataType: 'INTEGER',
              nullable: false,
              isPrimaryKey: true,
            ),
            TableColumnModel(
              name: 'user_id',
              dataType: 'UUID',
              nullable: false,
              isPrimaryKey: false,
            ),
          ],
        ),
        ErTableNodeModel(
          schema: 'main',
          name: 'users',
          columns: [
            TableColumnModel(
              name: 'user_uuid',
              dataType: 'UUID',
              nullable: false,
              isPrimaryKey: true,
            ),
          ],
        ),
      ],
      relations: [
        ErRelationEdgeModel(
          name: 'fk_orders_user',
          fromSchema: 'main',
          fromTable: 'orders',
          fromColumns: ['user_id'],
          toSchema: 'main',
          toTable: 'users',
          toColumns: ['user_uuid'],
          onDelete: 'CASCADE',
          onUpdate: 'NO ACTION',
        ),
      ],
    );
  }

  @override
  Future<MaintenanceReportModel> runMaintenance({
    required String sessionId,
    String? schema,
    String? table,
    required String operation,
  }) async {
    lastMaintenanceOp = operation;
    return MaintenanceReportModel(
      operation: operation,
      executedSql: operation.toUpperCase(),
      output: 'OK',
      elapsedMs: 5,
    );
  }

  BackupConfigModel? lastBackupConfig;
  String? lastRestoredPath;

  @override
  Future<BackupReportModel> backupDatabase({
    required String sessionId,
    required BackupConfigModel config,
  }) async {
    lastBackupConfig = config;
    return BackupReportModel(
      outputPath: config.outputPath,
      tablesBackedUp: config.tables.isEmpty ? 2 : config.tables.length,
      rowsBackedUp: 7,
      bytesWritten: 2048,
      compressed: config.compressGzip,
      elapsedMs: 14,
      summary: 'Backed up 2 table(s), 7 row(s) (2048 bytes) in 14ms',
    );
  }

  @override
  Future<BackupFilePreviewModel> inspectBackupFile(String sourcePath) async {
    return BackupFilePreviewModel(
      path: sourcePath,
      fileSizeBytes: 2048,
      isGzip: sourcePath.endsWith('.gz'),
      isSqliteBinary: sourcePath.endsWith('.db'),
      headerPreview:
          '-- DBDeck Native Logical Backup\n-- Engine: PostgreSQL\nBEGIN;\nCREATE TABLE "orders" ...',
      detectedEngine: 'PostgreSQL',
    );
  }

  @override
  Future<RestoreReportModel> restoreBackup({
    required String sessionId,
    required String sourcePath,
  }) async {
    lastRestoredPath = sourcePath;
    return RestoreReportModel(
      sourcePath: sourcePath,
      executedStatements: 8,
      totalAffectedRows: 7,
      elapsedMs: 19,
      summary: 'Restored 8 statement(s) (7 affected rows) in 19ms',
    );
  }

  String? lastDryRunSql;

  @override
  Future<DryRunReportModel> dryRunQuery({
    required String sessionId,
    required String sql,
  }) async {
    lastDryRunSql = sql;
    return const DryRunReportModel(
      affectedRows: 3,
      returnedRows: 0,
      elapsedMs: 4,
      message: 'Dry-Run (Rolled Back): 3 row(s) would be affected in 4ms',
      rolledBack: true,
    );
  }

  @override
  Future<ExplainPlanReportModel> explainQuery({
    required String sessionId,
    required String sql,
  }) async {
    return ExplainPlanReportModel(
      engine: DbEngineKind.postgres,
      executedSql: 'EXPLAIN $sql',
      steps: const [
        ExplainStepModel(
          label: 'Seq Scan',
          detail: 'Seq Scan on orders (cost=0.00..12.50 rows=250 width=48)',
          isFullScan: true,
          isIndexScan: false,
          estimatedRows: 250,
        ),
      ],
      rawPlan: 'Seq Scan on orders (cost=0.00..12.50 rows=250 width=48)',
      hasFullScan: true,
      elapsedMs: 3,
    );
  }

  @override
  Future<ColumnStatsReportModel> getColumnStats({
    required String sessionId,
    String? schema,
    required String table,
    required String column,
  }) async {
    return ColumnStatsReportModel(
      column: column,
      totalRows: 10,
      nonNullRows: 9,
      nullRows: 1,
      distinctCount: 4,
      minValue: '1',
      maxValue: '100',
      avgValue: '42.50',
      topValues: const [
        ColumnTopValueModel(value: 'pro', count: 5),
        ColumnTopValueModel(value: 'free', count: 4),
      ],
      elapsedMs: 2,
    );
  }

  @override
  Future<ServerMonitorReportModel> getServerMonitor(String sessionId) async {
    return const ServerMonitorReportModel(
      engine: DbEngineKind.postgres,
      serverVersion: 'PostgreSQL 16.4',
      databaseSizeBytes: 1048576,
      tableSizes: [
        TableSizeModel(
          schema: 'main',
          name: 'orders',
          rowCountEstimate: 250,
          totalBytes: 65536,
          dataBytes: 49152,
          indexBytes: 16384,
        ),
      ],
      activeQueries: [
        ActiveQueryModel(
          pid: '4120',
          user: 'analytics',
          state: 'active',
          durationSecs: 2,
          query: 'SELECT * FROM orders LIMIT 100',
        ),
      ],
      elapsedMs: 5,
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Tablet workspace launches demo DB, transactions, and inspector', (
    WidgetTester tester,
  ) async {
    // Emulate an 11-inch iPad / Android tablet landscape viewport.
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final controller = WorkspaceController(
      backend: _FakeBackend(),
      connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
    );
    await controller.bootstrap();

    await tester.pumpWidget(DbDeckApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Welcome to DBDeck'), findsOneWidget);

    // Launch Demo SQLite Workspace
    await tester.tap(find.text('Launch Demo SQLite Workspace'));
    await tester.pumpAndSettle();

    expect(find.text('DBDeck Demo Store (SQLite)'), findsOneWidget);
    expect(find.text('Auto-Commit (SQL)'), findsOneWidget);
    expect(find.text('{"plan":"pro"}'), findsOneWidget);

    // Start manual transaction -> Savepoint -> Commit
    await tester.tap(find.text('Begin Transaction'));
    await tester.pumpAndSettle();
    expect(find.text('TRANSACTION ACTIVE'), findsOneWidget);

    await tester.tap(find.text('Savepoint'));
    await tester.pumpAndSettle();
    expect(find.text('sp_1'), findsOneWidget);

    await tester.tap(find.text('Commit').first);
    await tester.pumpAndSettle();
    expect(find.text('Auto-Commit (SQL)'), findsOneWidget);

    // Tap JSON cell to open slide-over Cell Inspector
    await tester.tap(find.text('{"plan":"pro"}'));
    await tester.pumpAndSettle();
    expect(find.text('CELL VALUE'), findsOneWidget);

    // Live switch session Access Mode from Full -> Read -> Read-Write
    await tester.tap(find.byKey(const Key('live_mode_read')));
    await tester.pumpAndSettle();
    expect(controller.activeSession?.accessMode, DbAccessMode.read);

    await tester.tap(find.byKey(const Key('live_mode_readWrite')));
    await tester.pumpAndSettle();
    expect(controller.activeSession?.accessMode, DbAccessMode.readWrite);

    // Disconnect cleanly without deactivated ancestor assertion
    await tester.tap(find.byKey(const Key('session_disconnect_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to DBDeck'), findsOneWidget);
  });

  testWidgets(
    'ConnectionDialog supports show/hide password, SSH key file picker, and test success/error feedback',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      var shouldFailTest = true;

      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.light(),
          home: Scaffold(
            body: ConnectionDialog(
              onTestConnection: (_) async {
                if (shouldFailTest) {
                  throw Exception('Connection refused on 127.0.0.1:5432');
                }
                return 18;
              },
              onPickPrivateKeyFile:
                  () async => const PickedKeyFile(
                    fileName: 'bastion_ed25519.pem',
                    content: '-----BEGIN OPENSSH PRIVATE KEY-----\nDEMO_KEY',
                  ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1 (Wizard): Choose PostgreSQL (default) -> tap Next > to enter Step 2 form
      expect(find.text('Selected: PostgreSQL'), findsOneWidget);
      await tester.tap(find.byKey(const Key('wizard_next_btn')));
      await tester.pumpAndSettle();

      // 1. Verify DB password starts obscured and toggles to visible
      final dbPassTextFieldBefore = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('db_password_field')),
          matching: find.byType(TextField),
        ),
      );
      expect(dbPassTextFieldBefore.obscureText, isTrue);

      await tester.tap(find.byKey(const Key('db_password_toggle')));
      await tester.pumpAndSettle();

      final dbPassTextFieldAfter = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('db_password_field')),
          matching: find.byType(TextField),
        ),
      );
      expect(dbPassTextFieldAfter.obscureText, isFalse);

      // 2. Test Connection Error banner
      await tester.tap(find.text('Test Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Connection Failed'), findsOneWidget);
      expect(
        find.textContaining('Connection refused on 127.0.0.1:5432'),
        findsOneWidget,
      );

      // 3. Test Connection Success banner
      shouldFailTest = false;
      await tester.tap(find.text('Test Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Connection Successful'), findsOneWidget);
      expect(find.textContaining('Connected to PostgreSQL in 18 ms.'), findsOneWidget);

      // 4. Enable SSH Tunnel -> Private Key -> Choose File & Passphrase toggle
      final dialogScroll = find.byType(Scrollable).first;
      await tester.drag(dialogScroll, const Offset(0, -240));
      await tester.pumpAndSettle();

      await tester.tap(find.text('SSH Tunnel'));
      await tester.pumpAndSettle();

      await tester.drag(dialogScroll, const Offset(0, -320));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Private Key (PEM)'));
      await tester.pumpAndSettle();

      await tester.drag(dialogScroll, const Offset(0, -260));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('ssh_key_choose_file_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Loaded from bastion_ed25519.pem'), findsOneWidget);
      // Private key content stays masked by default to prevent shoulder-surfing
      expect(find.byKey(const Key('ssh_key_masked_card')), findsOneWidget);
      expect(find.textContaining('DEMO_KEY'), findsNothing);

      // Explicitly revealing the private key shows PEM content, and hiding masks it again
      await tester.tap(find.byKey(const Key('ssh_key_visibility_toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('DEMO_KEY'), findsOneWidget);

      await tester.tap(find.byKey(const Key('ssh_key_visibility_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ssh_key_masked_card')), findsOneWidget);
      expect(find.textContaining('DEMO_KEY'), findsNothing);

      await tester.drag(dialogScroll, const Offset(0, -220));
      await tester.pumpAndSettle();

      final passBefore = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('ssh_passphrase_field')),
          matching: find.byType(TextField),
        ),
      );
      expect(passBefore.obscureText, isTrue);

      await tester.tap(find.byKey(const Key('ssh_passphrase_toggle')));
      await tester.pumpAndSettle();

      final passAfter = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('ssh_passphrase_field')),
          matching: find.byType(TextField),
        ),
      );
      expect(passAfter.obscureText, isFalse);
    },
  );

  testWidgets(
    'Saved connection reconnects in 1 tap using hydrated OS vault password and SSH key',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final vault = InMemorySecretVault();
      final store = ConnectionStore(secretVault: vault);

      const savedProfile = ConnectionProfile(
        id: 'saved_ssh_pg',
        name: 'Staging Bastion PG',
        engine: DbEngineKind.postgres,
        environment: DbEnvironmentTag.staging,
        host: '127.0.0.1',
        port: 5432,
        database: 'staging_db',
        username: 'app_user',
        password: 'vault-db-password',
        sshTunnel: SshTunnelProfile(
          host: 'bastion.staging.internal',
          port: 22,
          username: 'deploy',
          usePrivateKey: true,
          privateKeyPem: '-----BEGIN OPENSSH PRIVATE KEY-----\nVAULT_KEY',
          privateKeyFileName: 'staging.pem',
          passphrase: 'vault-passphrase',
        ),
      );
      await store.saveProfileWithSecrets(savedProfile, const [savedProfile]);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: vault),
      );
      await controller.bootstrap();

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      expect(find.text('Vault Saved'), findsOneWidget);
      expect(find.text('Staging Bastion PG'), findsWidgets);

      // 1-tap connect directly from the welcome card without re-typing anything
      await tester.tap(find.text('Vault Saved'));
      await tester.pumpAndSettle();

      expect(backend.lastConnectedProfile, isNotNull);
      expect(backend.lastConnectedProfile!.password, 'vault-db-password');
      expect(
        backend.lastConnectedProfile!.sshTunnel?.privateKeyPem,
        '-----BEGIN OPENSSH PRIVATE KEY-----\nVAULT_KEY',
      );
      expect(
        backend.lastConnectedProfile!.sshTunnel?.passphrase,
        'vault-passphrase',
      );
      expect(find.text('Auto-Commit (SQL)'), findsOneWidget);
    },
  );

  testWidgets(
    'Production session asks confirmation before elevating access mode',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      await controller.connectProfile(
        const ConnectionProfile(
          id: 'prod_1',
          name: 'Prod Primary',
          engine: DbEngineKind.postgres,
          environment: DbEnvironmentTag.production,
          host: '10.0.0.10',
          accessMode: DbAccessMode.read,
        ),
        saveToLibrary: false,
      );

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      expect(controller.activeSession?.accessMode, DbAccessMode.read);

      // Attempt to elevate Prod session from Read -> Read-Write (with default 15m auto-downgrade)
      await tester.tap(find.byKey(const Key('live_mode_readWrite')));
      await tester.pumpAndSettle();

      expect(find.text('Elevate Production Access?'), findsOneWidget);
      await tester.tap(find.text('Switch to Read-Write'));
      await tester.pumpAndSettle();

      expect(controller.activeSession?.accessMode, DbAccessMode.readWrite);
      expect(find.byKey(const Key('prod_auto_downgrade_badge')), findsOneWidget);

      // Cleanly disconnect so periodic auto-downgrade timer is cancelled before teardown.
      await controller.disconnect();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Table toolbar supports staged add/edit/delete highlights, commit/rollback, sort, filter, and page size',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1360, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      await controller.bootstrap();
      await controller.connectDemoSqlite();
      await controller.changeActiveAccessMode(DbAccessMode.readWrite);

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      // Read-Write shows Manual Commit instead of Auto-Commit
      expect(find.text('Manual Commit (Read-Write)'), findsOneWidget);

      // Add Row (staged green) -> Rollback clears highlight
      await tester.tap(find.byKey(const Key('table_add_row_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.addedRows, hasLength(1));
      expect(find.text('Commit (1)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('table_rollback_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.hasPendingChanges, isFalse);

      // Stage edit via Inspector -> Commit clears staged highlights
      await tester.tap(find.text('{"plan":"pro"}'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('inspector_edit_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('inspector_edit_field')),
        '{"plan":"enterprise"}',
      );
      await tester.tap(find.byKey(const Key('inspector_apply_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.editedCells, isNotEmpty);

      await tester.tap(find.byKey(const Key('table_commit_btn')));
      await tester.pumpAndSettle();
      expect(backend.commitCalls, 1);
      expect(controller.activeTab!.hasPendingChanges, isFalse);

      // Sort & Filter in column header
      await tester.tap(find.byKey(const Key('col_sort_id')));
      await tester.pumpAndSettle();
      expect(backend.lastSort?.column, 'id');
      expect(backend.lastSort?.ascending, isTrue);

      await tester.tap(find.byKey(const Key('col_filter_payload')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('column_filter_value_field')),
        'pro',
      );
      await tester.tap(find.byKey(const Key('column_filter_apply_btn')));
      await tester.pumpAndSettle();
      expect(backend.lastFilters.any((f) => f.column == 'payload'), isTrue);

      // Page size dialog
      await tester.tap(find.byKey(const Key('page_size_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('500 rows'));
      await tester.pumpAndSettle();
      expect(backend.lastLimit, 500);
    },
  );

  testWidgets(
    'Structure view exposes Columns, Indexes, Foreign Keys, Constraints, Triggers, and Default presets',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1360, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      await controller.bootstrap();
      await controller.connectProfile(
        const ConnectionProfile(
          id: 'pg_full',
          name: 'Local PG',
          engine: DbEngineKind.postgres,
          host: '127.0.0.1',
          accessMode: DbAccessMode.full,
        ),
        saveToLibrary: false,
      );
      await controller.openTable(controller.availableTables.first);

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      // Switch to Structure tab
      await tester.tap(find.text('Structure'));
      await tester.pumpAndSettle();

      // All Postgres-compatible sub-tabs appear (including Partitions)
      expect(find.byKey(const Key('structure_tab_columns')), findsOneWidget);
      expect(find.byKey(const Key('structure_tab_indexes')), findsOneWidget);
      expect(find.byKey(const Key('structure_tab_foreign_keys')), findsOneWidget);
      expect(find.byKey(const Key('structure_tab_constraints')), findsOneWidget);
      expect(find.byKey(const Key('structure_tab_triggers')), findsOneWidget);
      expect(find.byKey(const Key('structure_tab_partitions')), findsOneWidget);

      // Verify Foreign Keys & Triggers render metadata
      await tester.tap(find.byKey(const Key('structure_tab_foreign_keys')));
      await tester.pumpAndSettle();
      expect(find.text('fk_orders_user'), findsOneWidget);

      await tester.tap(find.byKey(const Key('structure_tab_triggers')));
      await tester.pumpAndSettle();
      expect(find.text('trg_orders_audit'), findsOneWidget);

      // Verify Default Value preset dropdown (NOW()) in Add Field dialog
      await tester.tap(find.byKey(const Key('structure_tab_columns')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('structure_add_field_btn')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('column_editor_default_preset_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('NOW()'));
      await tester.pumpAndSettle();

      expect(find.text('NOW()'), findsOneWidget);

      // Close Add Field dialog and verify Add Foreign Key table + auto column dropdowns
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('structure_tab_foreign_keys')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('structure_add_fk_btn')));
      await tester.pumpAndSettle();

      // Referenced Table defaults to the other table ("users") and auto-loads its PK column ("user_uuid")
      expect(find.byKey(const Key('fk_ref_table_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('fk_ref_col_dropdown')), findsOneWidget);
      expect(find.text('users'), findsWidgets);
      expect(find.text('user_uuid'), findsOneWidget);

      // User can also switch Referenced Column from the auto-loaded dropdown (e.g. to "email")
      await tester.tap(find.byKey(const Key('fk_ref_col_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('email').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('fk_submit_btn')));
      await tester.pumpAndSettle();

      expect(backend.lastAddedForeignKey, isNotNull);
      expect(backend.lastAddedForeignKey!.refSchema, 'main');
      expect(backend.lastAddedForeignKey!.refTable, 'users');
      expect(backend.lastAddedForeignKey!.refColumns, ['email']);
    },
  );

  testWidgets(
    'Full mode advanced tools: Export, ER Diagram, PG Enums/Sequences, Maintenance, and DDL Audit History',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      await controller.connectProfile(
        const ConnectionProfile(
          id: 'pg_adv',
          name: 'PG Pro',
          engine: DbEngineKind.postgres,
          host: '127.0.0.1',
          accessMode: DbAccessMode.full,
        ),
        saveToLibrary: false,
      );
      await controller.openTable(controller.availableTables.first);

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      // 1. Export Table dialog (CSV -> JSON)
      await tester.tap(find.byKey(const Key('table_export_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('id,payload'), findsOneWidget);
      await tester.tap(find.byKey(const Key('export_fmt_json')));
      await tester.pumpAndSettle();
      expect(find.textContaining('"payload": "pro"'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // 2. Visual ER Diagram
      await tester.tap(find.byKey(const Key('sidebar_er_diagram_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Visual ER Diagram'), findsOneWidget);
      expect(find.byKey(const Key('er_table_card_orders')), findsOneWidget);
      expect(find.byKey(const Key('er_table_card_users')), findsOneWidget);
      await tester.tap(find.byTooltip('Close ER Diagram'));
      await tester.pumpAndSettle();

      // 3. PostgreSQL Enums & Sequences manager
      await tester.tap(find.byKey(const Key('sidebar_pg_objects_btn')));
      await tester.pumpAndSettle();
      expect(find.text('PostgreSQL Enums & Sequences'), findsOneWidget);
      expect(find.textContaining('order_status'), findsOneWidget);
      await tester.tap(find.text('Sequences (1)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('orders_id_seq'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pumpAndSettle();

      // 4. Rename Table (with live SQL Preview) -> records DDL Audit History
      await tester.tap(find.text('Structure'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('structure_table_actions_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename Table'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('rename_table_field')),
        'orders_v2',
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('ALTER TABLE "main"."orders" RENAME TO "orders_v2";'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('rename_table_submit_btn')));
      await tester.pumpAndSettle();
      expect(backend.lastRenamedTo, 'orders_v2');

      // 5. DDL Audit History shows the recorded Rename Table statement
      await tester.tap(find.byKey(const Key('sidebar_ddl_history_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Rename Table'), findsOneWidget);
      expect(find.byKey(const Key('ddl_history_export_btn')), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pumpAndSettle();

      // 6. Native Backup & Restore dialog (Backup gzip -> Inspect in Restore -> Restore)
      await tester.tap(find.byKey(const Key('sidebar_backup_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Backup & Restore'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup_start_btn')));
      await tester.pumpAndSettle();
      expect(backend.lastBackupConfig, isNotNull);
      expect(backend.lastBackupConfig!.compressGzip, isTrue);
      expect(find.byKey(const Key('backup_success_card')), findsOneWidget);

      // Jump straight to Restore tab using the freshly created backup file
      await tester.tap(find.text('Inspect in Restore'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('restore_preview_card')), findsOneWidget);
      expect(find.text('Origin: PostgreSQL'), findsOneWidget);

      await tester.tap(find.byKey(const Key('restore_start_btn')));
      await tester.pumpAndSettle();
      expect(backend.lastRestoredPath, isNotNull);
      expect(find.byKey(const Key('restore_success_card')), findsOneWidget);
    },
  );

  testWidgets(
    'Read-Write power features: Undo/Redo, Review Changes, Bulk Edit, Find/Replace, Saved Queries, :param & Dry-Run',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      await controller.connectDemoSqlite();
      await controller.changeActiveAccessMode(DbAccessMode.readWrite);

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      // 1. Multi-row checkbox -> Bulk Edit -> Undo -> Redo
      await tester.tap(find.byKey(const Key('grid_row_check_0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bulk_selection_bar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('bulk_edit_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bulk_edit_col_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('payload').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('bulk_edit_val_field')),
        '{"plan":"team"}',
      );
      await tester.tap(find.byKey(const Key('bulk_edit_apply_btn')));
      await tester.pumpAndSettle();
      expect(
        controller.activeTab!.editedCells[0]?['payload'],
        '{"plan":"team"}',
      );

      // Undo then Redo staged edit
      await tester.tap(find.byKey(const Key('table_undo_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.hasPendingChanges, isFalse);

      await tester.tap(find.byKey(const Key('table_redo_btn')));
      await tester.pumpAndSettle();
      expect(
        controller.activeTab!.editedCells[0]?['payload'],
        '{"plan":"team"}',
      );

      // 2. Review Staged Changes dialog -> shows SQL Preview & per-cell Revert
      await tester.tap(find.byKey(const Key('table_review_changes_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Review Staged Changes'), findsOneWidget);
      expect(find.byKey(const Key('sql_preview_text')), findsOneWidget);
      await tester.tap(find.byKey(const Key('review_revert_cell_0_payload')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.hasPendingChanges, isFalse);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // 3. Find & Replace in Grid (staged)
      await tester.tap(find.byKey(const Key('table_find_replace_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('find_replace_find_field')),
        'pro',
      );
      await tester.enterText(
        find.byKey(const Key('find_replace_with_field')),
        'starter',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('find_replace_submit_btn')));
      await tester.pumpAndSettle();
      expect(
        controller.activeTab!.editedCells[0]?['payload'],
        '{"plan":"starter"}',
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // 4. Paste as new rows from TSV text
      final pasted = controller.pasteRowsFromClipboardText(
        'id\tpayload\n99\t{"plan":"vip"}',
      );
      expect(pasted, 1);
      expect(
        controller.activeTab!.addedRows.last.values['payload'],
        '{"plan":"vip"}',
      );

      // 5. Named :param SQL + Save Snippet + Dry-Run
      await tester.enterText(
        find.byKey(const Key('sql_editor_textfield')),
        'UPDATE orders SET payload = :new_payload WHERE id = :target_id;',
      );
      await tester.pumpAndSettle();

      // Save snippet
      await tester.tap(find.byKey(const Key('sql_save_query_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('save_query_title_field')),
        'Update Order Payload',
      );
      await tester.tap(find.byKey(const Key('save_query_confirm_btn')));
      await tester.pumpAndSettle();
      expect(controller.savedQueries, hasLength(1));

      // Dry-Run triggers :param form -> executes dryRunQuery with substituted values
      await tester.tap(find.byKey(const Key('sql_dry_run_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Query Parameters'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('sql_param_new_payload')),
        'updated',
      );
      await tester.enterText(find.byKey(const Key('sql_param_target_id')), '1');
      await tester.tap(find.byKey(const Key('sql_params_run_btn')));
      await tester.pumpAndSettle();

      expect(backend.lastDryRunSql, contains("'updated'"));
      expect(find.textContaining('Dry-Run (Rolled Back)'), findsOneWidget);
    },
  );

  testWidgets(
    'Read mode analytics: Explain, Column Stats, Quick Chart, Pin/Hide Columns, Quick Search, JSON Tree, History & Monitor',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      await controller.connectProfile(
        const ConnectionProfile(
          id: 'pg_read',
          name: 'Analytics Read Replica',
          engine: DbEngineKind.postgres,
          host: '10.0.0.22',
          accessMode: DbAccessMode.read,
        ),
        saveToLibrary: false,
      );
      await controller.openTable(controller.availableTables.first);

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      // 1. Visual EXPLAIN Query Plan
      await tester.tap(find.byKey(const Key('sql_explain_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Visual Query Plan (EXPLAIN)'), findsOneWidget);
      expect(find.byKey(const Key('explain_summary_banner')), findsOneWidget);
      expect(find.text('Seq Scan'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // 2. 1-Tap Column Quick Stats from table column header
      await tester.tap(find.byKey(const Key('col_stats_id')));
      await tester.pumpAndSettle();
      expect(find.text('TOTAL ROWS'), findsOneWidget);
      expect(find.text('42.50'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // 3. Quick Chart tab (Bar -> Pie -> back to Data)
      await tester.tap(find.text('Chart'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quick_chart_canvas_bar')), findsOneWidget);
      await tester.tap(find.text('Pie'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quick_chart_canvas_pie')), findsOneWidget);
      await tester.tap(find.text('Data'));
      await tester.pumpAndSettle();

      // 4. Pin & Hide Columns dialog
      await tester.tap(find.byKey(const Key('grid_columns_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('col_vis_pin_payload')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Cols (1P/0H)'), findsOneWidget);

      // 5. Quick Cross-Column Search box
      await tester.enterText(
        find.byKey(const Key('grid_quick_search_field')),
        'nomatch',
      );
      await tester.pumpAndSettle();
      expect(find.text('No rows match "nomatch" on this page'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('grid_quick_search_field')),
        '',
      );
      await tester.pumpAndSettle();

      // 6. Rich Cell Inspector JSON Tree viewer
      await tester.tap(find.text('{"plan":"pro"}'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('inspector_json_tree_view')), findsOneWidget);

      // 7. Read-Only Server Health & Activity Monitor
      await tester.tap(find.byKey(const Key('sidebar_monitor_btn')));
      await tester.pumpAndSettle();
      expect(
        find.text('Server Health & Activity Monitor (Read-Only)'),
        findsOneWidget,
      );
      expect(find.text('PostgreSQL 16.4'), findsOneWidget);
      expect(find.text('Active Queries (1)'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pumpAndSettle();

      // 8. Execute custom SQL -> Query History records it
      await tester.enterText(
        find.byKey(const Key('sql_editor_textfield')),
        'SELECT id, payload FROM orders;',
      );
      await tester.tap(find.byKey(const Key('sql_run_query_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('sql_history_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Query History (1)'), findsOneWidget);
      expect(find.textContaining('SELECT id, payload FROM orders;'), findsWidgets);
    },
  );

  testWidgets(
    'Pagination input syncs on next/prev/last, column headers expose tooltips, and DB engine icons render in sidebar & dialog',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend()..mockTotalRows = 350; // 4 pages at 100 rows
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      await controller.connectProfile(
        const ConnectionProfile(
          id: 'pg_multi',
          name: 'VPS Absensi',
          engine: DbEngineKind.postgres,
          host: '10.0.0.5',
          accessMode: DbAccessMode.read,
        ),
        saveToLibrary: false,
      );

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      // Newly connected DB shows Connected Workspace Overview (0 auto-opened tabs)
      expect(controller.tabs, isEmpty);
      expect(find.byKey(const Key('connected_overview_panel')), findsOneWidget);
      expect(find.byKey(const Key('overview_table_orders')), findsOneWidget);

      // Tap Quick Open Table chip from Overview to open "orders"
      await tester.tap(find.byKey(const Key('overview_table_orders')));
      await tester.pumpAndSettle();
      expect(controller.activeTab?.selectedTable, 'orders');

      // 1. Sidebar displays PostgreSQL engine icon
      expect(find.byKey(const Key('db_engine_icon_postgres')), findsWidgets);

      // 2. Column header action tooltips exist for Stats, Sort & Filter
      expect(find.byTooltip('Column Quick Stats (id)'), findsOneWidget);
      expect(find.byTooltip('Sort by id'), findsOneWidget);
      expect(find.byTooltip('Filter id'), findsOneWidget);

      // 3. Pagination Next / Last / Prev / First updates page_number_input text!
      String currentPageText() {
        final tf = tester.widget<TextField>(
          find.byKey(const Key('page_number_input')),
        );
        return tf.controller!.text;
      }

      expect(currentPageText(), '1');

      await tester.tap(find.byKey(const Key('page_next_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.currentPage, 2);
      expect(currentPageText(), '2');

      await tester.tap(find.byKey(const Key('page_last_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.currentPage, 4);
      expect(currentPageText(), '4');

      await tester.tap(find.byKey(const Key('page_prev_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.currentPage, 3);
      expect(currentPageText(), '3');

      await tester.tap(find.byKey(const Key('page_first_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.currentPage, 1);
      expect(currentPageText(), '1');

      // 4. New Connection 2-step Wizard: Left categories + Right engine cards + Next >
      await tester.tap(find.text('New Connection').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('engine_category_all')), findsOneWidget);
      expect(find.byKey(const Key('engine_category_relational')), findsOneWidget);
      expect(find.byKey(const Key('engine_category_lightweight')), findsOneWidget);
      expect(find.byKey(const Key('engine_category_nosql')), findsOneWidget);
      expect(find.byKey(const Key('db_engine_icon_postgres')), findsWidgets);
      expect(find.byKey(const Key('db_engine_icon_mysql')), findsOneWidget);
      expect(find.byKey(const Key('db_engine_icon_mariaDb')), findsOneWidget);
      expect(find.byKey(const Key('db_engine_icon_sqlite')), findsWidgets);
      expect(find.byKey(const Key('db_engine_icon_duckDb')), findsOneWidget);
      expect(find.byKey(const Key('db_engine_icon_mongoDb')), findsOneWidget);
      expect(find.byKey(const Key('db_engine_icon_redis')), findsOneWidget);

      // Filter by NoSQL category -> select Redis -> Next > opens Redis config form
      await tester.tap(find.byKey(const Key('engine_category_nosql')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('engine_chip_redis')));
      await tester.pumpAndSettle();
      expect(find.text('Selected: Redis'), findsOneWidget);

      await tester.tap(find.byKey(const Key('wizard_next_btn')));
      await tester.pumpAndSettle();
      expect(find.text('New Redis Connection'), findsOneWidget);
      expect(find.text('DB Index (0–15)'), findsOneWidget);
      expect(find.byKey(const Key('wizard_back_btn')), findsOneWidget);
    },
  );

  testWidgets(
    'SQL Editor autocomplete suggests keywords (SELECT, WHERE), tables (orders), and columns (orders.payload)',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      await controller.connectProfile(
        const ConnectionProfile(
          id: 'pg_ac',
          name: 'Local PG',
          engine: DbEngineKind.postgres,
          host: '127.0.0.1',
          accessMode: DbAccessMode.read,
        ),
        saveToLibrary: false,
      );
      await controller.openTable(controller.availableTables.first);

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      final editorFinder = find.byKey(const Key('sql_editor_textfield'));

      // 1. Typing "se" opens autocomplete popup with SELECT -> tapping inserts "SELECT "
      await tester.enterText(editorFinder, 'se');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sql_autocomplete_popup')), findsOneWidget);
      await tester.tap(find.byKey(const Key('autocomplete_item_keyword_SELECT')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.sql, 'SELECT ');

      // 2. Typing "SELECT * FROM ord" suggests table "orders"
      await tester.enterText(editorFinder, 'SELECT * FROM ord');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('autocomplete_item_table_orders')), findsOneWidget);
      await tester.tap(find.byKey(const Key('autocomplete_item_table_orders')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.sql, 'SELECT * FROM orders');

      // 3. Typing "SELECT * FROM orders whe" suggests WHERE
      await tester.enterText(editorFinder, 'SELECT * FROM orders whe');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('autocomplete_item_keyword_WHERE')), findsOneWidget);
      await tester.tap(find.byKey(const Key('autocomplete_item_keyword_WHERE')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.sql, 'SELECT * FROM orders WHERE ');

      // 4. Typing "SELECT * FROM orders WHERE orders." suggests columns (payload)
      await tester.enterText(editorFinder, 'SELECT * FROM orders WHERE orders.');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('autocomplete_item_column_payload')), findsOneWidget);
      await tester.tap(find.byKey(const Key('autocomplete_item_column_payload')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.sql, 'SELECT * FROM orders WHERE orders.payload');

      // 5. Custom SQL tab: run query -> Clear SQL -> Refresh clears grid result
      controller.addNewTab();
      await tester.pumpAndSettle();
      await tester.enterText(editorFinder, 'SELECT * FROM orders WHERE id = 1;');
      await tester.tap(find.byKey(const Key('sql_run_query_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.result, isNotNull);

      await tester.tap(find.byKey(const Key('sql_clear_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.sql, isEmpty);

      await tester.tap(find.byKey(const Key('table_refresh_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeTab!.result, isNull);

      // 6. Closing all open tabs returns cleanly to Connected Workspace Overview
      while (controller.tabs.isNotEmpty) {
        await tester.tap(find.byKey(const Key('close_tab_0')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('connected_overview_panel')), findsOneWidget);

      // Tapping "New SQL Query" on Overview opens a blank SQL console tab
      await tester.tap(find.byKey(const Key('overview_new_query_btn')));
      await tester.pumpAndSettle();
      expect(controller.tabs, hasLength(1));
      expect(controller.activeTab!.sql, isEmpty);
    },
  );

  testWidgets(
    'Redis session hides SQL-only actions and provides Add Key dialog emitting SET command',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      await controller.connectProfile(
        const ConnectionProfile(
          id: 'redis_1',
          name: 'Prod Cache Redis',
          engine: DbEngineKind.redis,
          host: '127.0.0.1',
          port: 6379,
          database: '0',
          accessMode: DbAccessMode.full,
        ),
        saveToLibrary: false,
      );

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      // SQL-only tools are hidden on Redis
      expect(find.byKey(const Key('sidebar_er_diagram_btn')), findsNothing);
      expect(find.byKey(const Key('sidebar_backup_btn')), findsNothing);
      expect(find.byKey(const Key('sidebar_create_table_btn')), findsNothing);
      // Native Redis Add Key & Overview labels are shown
      expect(find.byKey(const Key('sidebar_add_redis_key_btn')), findsOneWidget);
      expect(find.text('New Redis Console'), findsOneWidget);
      expect(find.text('Keyspaces'), findsOneWidget);

      // Open Add Redis Key dialog -> enter key, value, TTL -> submits native SET command
      await tester.tap(find.byKey(const Key('overview_add_redis_key_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('redis_key_name_field')),
        'test_redis:1',
      );
      await tester.enterText(
        find.byKey(const Key('redis_key_value_field')),
        'hello',
      );
      await tester.enterText(
        find.byKey(const Key('redis_key_ttl_field')),
        '60',
      );
      await tester.pumpAndSettle();
      expect(
        find.text('SET "test_redis:1" "hello" EX 60'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('redis_add_key_submit_btn')));
      await tester.pumpAndSettle();
      expect(backend.lastExecutedSql, 'SET "test_redis:1" "hello" EX 60');

      // Open keyspace tab -> dedicated RedisWorkspacePane with Tree view, TTL editor, Hash editor & toggleable CLI
      await controller.openTable(controller.availableTables.first);
      await tester.pumpAndSettle();
      expect(controller.activeTab!.sql.endsWith(';'), isFalse);
      expect(find.byKey(const Key('redis_workspace_pane')), findsOneWidget);
      expect(find.byKey(const Key('redis_db_selector')), findsOneWidget);

      // Select HASH key "session:active" -> verify Hash fields table & Add Field button
      await tester.tap(find.byKey(const Key('redis_key_item_session:active')));
      await tester.pumpAndSettle();
      expect(find.text('HASH FIELDS (2)'), findsOneWidget);
      expect(find.text('abc123'), findsOneWidget);

      // Edit TTL via interactive TTL badge -> emits EXPIRE command
      await tester.tap(find.byKey(const Key('redis_ttl_badge_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('redis_ttl_input_field')),
        '300',
      );
      await tester.tap(find.byKey(const Key('redis_ttl_apply_btn')));
      await tester.pumpAndSettle();
      expect(backend.lastExecutedSql, 'EXPIRE "session:active" 300');

      // Toggle Redis CLI drawer open -> hides Explain/Dry-Run & shows Redis shortcuts
      await tester.tap(find.byKey(const Key('redis_cli_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sql_explain_btn')), findsNothing);
      expect(find.byKey(const Key('sql_dry_run_btn')), findsNothing);
      expect(find.text('HGETALL'), findsOneWidget);
      expect(find.text('SELECT'), findsNothing);
    },
  );

  testWidgets(
    'MongoDB session renders dedicated Compass-style Document UI with Filter/Sort/Projection, JSON/Indexes/Stats & Document Editor',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend();
      final controller = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      await controller.connectProfile(
        const ConnectionProfile(
          id: 'mongo_1',
          name: 'Local MongoDB',
          engine: DbEngineKind.mongoDb,
          host: '127.0.0.1',
          port: 27017,
          database: 'appdb',
          accessMode: DbAccessMode.full,
        ),
        saveToLibrary: false,
      );

      await tester.pumpWidget(DbDeckApp(controller: controller));
      await tester.pumpAndSettle();

      // Open collection tab -> dedicated MongoWorkspacePane renders Document Tree Cards
      await controller.openTable(controller.availableTables.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mongo_workspace_pane')), findsOneWidget);
      expect(find.byKey(const Key('mongo_doc_card_0')), findsOneWidget);
      expect(find.textContaining('ObjectId("507f1f77bcf86cd799439011")'), findsOneWidget);

      // Run Filter + Projection + Sort from Compass Query Bar
      await tester.enterText(
        find.byKey(const Key('mongo_filter_field')),
        '{"active": true}',
      );
      await tester.enterText(
        find.byKey(const Key('mongo_projection_field')),
        '{"name": 1}',
      );
      await tester.enterText(
        find.byKey(const Key('mongo_sort_field')),
        '{"_id": -1}',
      );
      await tester.tap(find.byKey(const Key('mongo_find_btn')));
      await tester.pumpAndSettle();
      expect(
        backend.lastExecutedSql,
        'db.orders.find({"active": true}, {"name": 1}, {"_id": -1})',
      );

      // Insert Document JSON dialog validates & submits db.orders.insertOne(...)
      await tester.tap(find.byKey(const Key('mongo_insert_doc_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('mongo_doc_json_editor')),
        '{"name": "Dewi", "active": true}',
      );
      await tester.pumpAndSettle();
      expect(find.text('Valid JSON Document'), findsOneWidget);
      await tester.tap(find.byKey(const Key('mongo_doc_submit_btn')));
      await tester.pumpAndSettle();
      expect(
        backend.lastExecutedSql,
        'db.orders.insertOne({"name":"Dewi","active":true})',
      );

      // Switch to Indexes tab and create a new MongoDB index
      await tester.tap(find.text('Indexes'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mongo_create_index_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('mongo_index_field_input')),
        'email',
      );
      await tester.tap(find.byKey(const Key('mongo_index_create_submit_btn')));
      await tester.pumpAndSettle();
      expect(
        backend.lastExecutedSql,
        'db.orders.createIndex({"email":1})',
      );
    },
  );
}
