import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dbdeck/src/core/services/connection_store.dart';
import 'package:dbdeck/src/core/services/dbdeck_backend.dart';
import 'package:dbdeck/src/core/services/secret_vault.dart';
import 'package:dbdeck/src/core/theme/dbdeck_theme.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/read_write_dialogs.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/result_grid_pane.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/sql_editor_pane.dart';
import 'package:dbdeck/src/features/workspace/services/query_edit_target.dart';
import 'package:dbdeck/src/features/workspace/services/query_syntax_highlighter.dart';
import 'package:dbdeck/src/features/workspace/state/workspace_controller.dart';

CellModel _cell(String text, {String kind = 'text', bool isNull = false}) =>
    CellModel(kind: kind, displayText: text, isNull: isNull);

QueryResultModel _tabular({
  required List<ColumnModel> columns,
  required List<List<CellModel>> rows,
  int elapsedMs = 2,
}) => QueryResultModel(
  isTabular: true,
  columns: columns,
  rows: rows,
  truncated: false,
  affectedRows: 0,
  message: '',
  elapsedMs: elapsedMs,
);

QueryResultModel _cmdResult({int affected = 1, String message = 'OK'}) =>
    QueryResultModel(
      isTabular: false,
      columns: const [],
      rows: const [],
      truncated: false,
      affectedRows: affected,
      message: message,
      elapsedMs: 2,
    );

class _EditableQueryFakeBackend implements DbDeckBackend {
  _EditableQueryFakeBackend({required this.engine});

  final DbEngineKind engine;

  final List<String> executedQueries = [];
  String? lastAppliedTable;
  String? lastAppliedSchema;
  List<({List<ColumnValueEntry> match, List<ColumnValueEntry> set})>
  lastUpdates = [];
  List<List<ColumnValueEntry>> lastDeletes = [];

  String personelNama = 'Budi Santoso';
  String mongoStatus = 'active';
  String redisUserName = 'Andi';
  String redisHashRole = 'admin';

  @override
  Future<void> initialize() async {}

  @override
  Future<void> cancelQuery(String sessionId) async {}

  @override
  Future<ActiveSessionModel> connectDemoSqlite() async => connectDatabase(
    ConnectionProfile(
      id: 'demo_1',
      name: 'Demo',
      engine: engine,
      environment: DbEnvironmentTag.local,
      accessMode: DbAccessMode.full,
    ),
  );

  @override
  Future<ActiveSessionModel> connectDatabase(ConnectionProfile profile) async {
    return ActiveSessionModel(
      sessionId: 'sess_test',
      connectionId: profile.id,
      connectionName: profile.name,
      engine: profile.engine,
      environment: profile.environment,
      accessMode: profile.accessMode,
      viaSshTunnel: false,
      supportsTransactions: profile.engine.isSql,
      supportsSavepoints: profile.engine.isSql,
      supportsForeignKeys: profile.engine.isSql,
      supportsTriggers: profile.engine.isSql,
      supportsPartitions: false,
    );
  }

  @override
  Future<List<SchemaNodeModel>> listSchemaTree(String sessionId) async {
    if (engine == DbEngineKind.mongoDb) {
      return const [
        SchemaNodeModel(
          id: 'hrdb',
          name: 'hrdb',
          schema: 'hrdb',
          kind: 'database',
          children: [
            SchemaNodeModel(
              id: 'hrdb.personel',
              name: 'personel',
              schema: 'hrdb',
              kind: 'table',
            ),
          ],
        ),
      ];
    }
    if (engine == DbEngineKind.redis) {
      return const [
        SchemaNodeModel(
          id: 'db0',
          name: 'db0',
          schema: 'db0',
          kind: 'database',
          children: [],
        ),
      ];
    }
    return const [
      SchemaNodeModel(
        id: 'public',
        name: 'public',
        schema: 'public',
        kind: 'schema',
        children: [
          SchemaNodeModel(
            id: 'public.personel',
            name: 'personel',
            schema: 'public',
            kind: 'table',
          ),
          SchemaNodeModel(
            id: 'public.v_personel',
            name: 'v_personel',
            schema: 'public',
            kind: 'view',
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
    return TableDetailsModel(
      name: table,
      schema: schema,
      columns: const [
        TableColumnModel(
          name: 'nrp',
          dataType: 'VARCHAR(20)',
          nullable: false,
          isPrimaryKey: true,
        ),
        TableColumnModel(
          name: 'nama',
          dataType: 'VARCHAR(100)',
          nullable: false,
          isPrimaryKey: false,
        ),
        TableColumnModel(
          name: 'pangkat',
          dataType: 'VARCHAR(50)',
          nullable: true,
          isPrimaryKey: false,
        ),
      ],
      indexes: const [],
    );
  }

  @override
  Future<QueryResultModel> executeQuery({
    required String sessionId,
    required String sql,
    int maxRows = 500,
  }) async {
    executedQueries.add(sql);

    if (engine == DbEngineKind.mongoDb) {
      if (sql.contains('.updateOne(')) {
        if (sql.contains('"inactive"')) mongoStatus = 'inactive';
        return _cmdResult(message: 'Updated 1 document');
      }
      if (sql.contains('.find(')) {
        return _tabular(
          columns: const [
            ColumnModel(name: '_id', dataType: 'STRING'),
            ColumnModel(name: 'nrp', dataType: 'STRING'),
            ColumnModel(name: 'status', dataType: 'STRING'),
          ],
          rows: [
            [_cell('doc_1'), _cell('00001'), _cell(mongoStatus)],
          ],
        );
      }
    }

    if (engine == DbEngineKind.redis) {
      final upper = sql.trim().toUpperCase();
      if (upper.startsWith('SET ')) {
        final args = tokenizeRedisArgs(sql.trim());
        if (args.length >= 3) redisUserName = args[2];
        return _cmdResult();
      }
      if (upper.startsWith('HSET ')) {
        final args = tokenizeRedisArgs(sql.trim());
        if (args.length >= 4 && args[2] == 'role') redisHashRole = args[3];
        return _cmdResult();
      }
      if (upper.startsWith('GET ')) {
        return _tabular(
          columns: const [ColumnModel(name: 'value', dataType: 'STRING')],
          rows: [
            [_cell(redisUserName)],
          ],
        );
      }
      if (upper.startsWith('HGETALL ')) {
        return _tabular(
          columns: const [
            ColumnModel(name: 'field', dataType: 'STRING'),
            ColumnModel(name: 'value', dataType: 'STRING'),
          ],
          rows: [
            [_cell('role'), _cell(redisHashRole)],
          ],
        );
      }
    }

    return _tabular(
      columns: const [
        ColumnModel(name: 'nrp', dataType: 'VARCHAR'),
        ColumnModel(name: 'nama', dataType: 'VARCHAR'),
        ColumnModel(name: 'upper_nama', dataType: 'VARCHAR'),
      ],
      rows: [
        [
          _cell('00001'),
          _cell(personelNama),
          _cell(personelNama.toUpperCase()),
        ],
      ],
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
    lastAppliedSchema = schema;
    lastAppliedTable = table;
    lastUpdates = updates;
    lastDeletes = deletes;
    for (final u in updates) {
      for (final s in u.set) {
        if (s.column == 'nama' && s.value != null) {
          personelNama = s.value!;
        }
      }
    }
    return CommitChangesReportModel(
      inserted: inserts.length,
      updated: updates.length,
      deleted: deletes.length,
      elapsedMs: 6,
    );
  }

  @override
  QuerySafetyModel analyzeQuerySafety({
    required String sql,
    required DbEngineKind engine,
  }) => const QuerySafetyModel(
    level: 'safe',
    isWrite: false,
    isDdlOrAdmin: false,
    statementCount: 1,
    reasons: [],
  );

  @override
  Future<TxStatusModel> getTransactionStatus(String sessionId) async =>
      const TxStatusModel();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Query syntax highlighting (SQL, MongoDB, Redis, JSON)', () {
    test('highlights SQL keywords, tables, columns, strings, functions & params', () {
      const sql =
          "SELECT id, nama, COUNT(*) FROM public.personel WHERE nrp = '00001' AND rank = :rank -- check";
      const meta = QuerySyntaxMetadata(
        schemas: {'public'},
        tables: {'personel'},
        columns: {'id', 'nama', 'nrp', 'rank'},
      );
      final tokens = tokenizeQuerySyntax(
        text: sql,
        mode: QuerySyntaxMode.sql,
        metadata: meta,
      );

      QueryTokenKind kindOf(String slice) {
        final idx = sql.indexOf(slice);
        final tok = tokens.firstWhere(
          (t) => t.start == idx && t.end == idx + slice.length,
        );
        return tok.kind;
      }

      expect(kindOf('SELECT'), QueryTokenKind.keyword);
      expect(kindOf('FROM'), QueryTokenKind.keyword);
      expect(kindOf('WHERE'), QueryTokenKind.keyword);
      expect(kindOf('COUNT'), QueryTokenKind.function);
      expect(kindOf('public'), QueryTokenKind.table);
      expect(kindOf('personel'), QueryTokenKind.table);
      expect(kindOf('nama'), QueryTokenKind.column);
      expect(kindOf('nrp'), QueryTokenKind.column);
      expect(kindOf("'00001'"), QueryTokenKind.string);
      expect(kindOf(':rank'), QueryTokenKind.parameter);
      expect(kindOf('-- check'), QueryTokenKind.comment);

      final span = buildHighlightedTextSpan(
        text: sql,
        mode: QuerySyntaxMode.sql,
        metadata: meta,
        palette: QuerySyntaxPalette.dark,
        baseStyle: const TextStyle(fontSize: 13),
      );
      expect(span.toPlainText(), sql);
    });

    test('highlights SQL tables and columns contextually even with empty metadata', () {
      const sql = "SELECT * FROM personel WHERE nrp='00001'";
      final tokens = tokenizeQuerySyntax(
        text: sql,
        mode: QuerySyntaxMode.sql,
      );

      QueryTokenKind kindOf(String slice) {
        final idx = sql.indexOf(slice);
        return tokens
            .firstWhere((t) => t.start == idx && t.end == idx + slice.length)
            .kind;
      }

      expect(kindOf('SELECT'), QueryTokenKind.keyword);
      expect(kindOf('FROM'), QueryTokenKind.keyword);
      expect(kindOf('personel'), QueryTokenKind.table);
      expect(kindOf('WHERE'), QueryTokenKind.keyword);
      expect(kindOf('nrp'), QueryTokenKind.column);
      expect(kindOf("'00001'"), QueryTokenKind.string);
    });

    test('highlights MongoDB shell queries and Compass JSON filters', () {
      const mongo =
          'db.personel.find({"nrp": "00001", "score": {"\$gt": 80}})';
      final tokens = tokenizeQuerySyntax(
        text: mongo,
        mode: QuerySyntaxMode.mongoShell,
      );

      QueryTokenKind kindOf(String slice) {
        final idx = mongo.indexOf(slice);
        return tokens
            .firstWhere((t) => t.start == idx && t.end == idx + slice.length)
            .kind;
      }

      expect(kindOf('db'), QueryTokenKind.keyword);
      expect(kindOf('personel'), QueryTokenKind.table);
      expect(kindOf('find'), QueryTokenKind.keyword);
      expect(kindOf('"nrp"'), QueryTokenKind.column);
      expect(kindOf('"00001"'), QueryTokenKind.string);
      expect(kindOf(r'"$gt"'), QueryTokenKind.function);
      expect(kindOf('80'), QueryTokenKind.number);

      const filter = '{"status": {"\$in": ["active"]}}';
      final jsonTokens = tokenizeQuerySyntax(
        text: filter,
        mode: QuerySyntaxMode.mongoJson,
      );
      final inIdx = filter.indexOf(r'"$in"');
      expect(
        jsonTokens.firstWhere((t) => t.start == inIdx).kind,
        QueryTokenKind.function,
      );
    });

    test('highlights Redis commands, keys, hash fields, flags & values', () {
      const redis =
          'HSET user:1001 nama "Budi Santoso"\nSCAN 0 MATCH user:* COUNT 250';
      final tokens = tokenizeQuerySyntax(
        text: redis,
        mode: QuerySyntaxMode.redis,
      );

      QueryTokenKind kindOf(String slice) {
        final idx = redis.indexOf(slice);
        return tokens
            .firstWhere((t) => t.start == idx && t.end == idx + slice.length)
            .kind;
      }

      expect(kindOf('HSET'), QueryTokenKind.keyword);
      expect(kindOf('user:1001'), QueryTokenKind.table);
      expect(kindOf('nama'), QueryTokenKind.column);
      expect(kindOf('"Budi Santoso"'), QueryTokenKind.string);
      expect(kindOf('SCAN'), QueryTokenKind.keyword);
      expect(kindOf('MATCH'), QueryTokenKind.function);
      expect(kindOf('user:*'), QueryTokenKind.parameter);
      expect(kindOf('COUNT'), QueryTokenKind.function);
      expect(kindOf('250'), QueryTokenKind.number);
    });

    testWidgets('SqlEditorPane renders syntax-highlighted TextSpan cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.dark(),
          home: Scaffold(
            body: SqlEditorPane(
              tabId: 'tab_1',
              sql: "SELECT * FROM personel WHERE nrp='00001'",
              isRunning: false,
              safety: const QuerySafetyModel(
                level: 'safe',
                isWrite: false,
                isDdlOrAdmin: false,
                statementCount: 1,
                reasons: [],
              ),
              accessMode: DbAccessMode.full,
              isProduction: false,
              onChanged: (_) {},
              onRun: ({overrideSql}) {},
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('sql_editor_textfield')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Custom query editable target resolution', () {
    final sampleSqlResult = _tabular(
      columns: const [
        ColumnModel(name: 'nrp', dataType: 'VARCHAR'),
        ColumnModel(name: 'nama', dataType: 'VARCHAR'),
      ],
      rows: [
        [_cell('00001'), _cell('Budi')],
      ],
    );

    const schemaTree = [
      SchemaNodeModel(
        id: 'public',
        name: 'public',
        schema: 'public',
        kind: 'schema',
        children: [
          SchemaNodeModel(
            id: 'public.personel',
            name: 'personel',
            schema: 'public',
            kind: 'table',
          ),
          SchemaNodeModel(
            id: 'public.v_personel',
            name: 'v_personel',
            schema: 'public',
            kind: 'view',
          ),
        ],
      ),
    ];

    test('resolves single-table SQL SELECT as editable', () {
      final res = resolveSqlEditTarget(
        sql: "SELECT * FROM personel WHERE nrp='00001';",
        result: sampleSqlResult,
        schemaTree: schemaTree,
      );
      expect(res.isEditable, isTrue);
      expect(res.target!.schema, 'public');
      expect(res.target!.targetName, 'personel');
    });

    test('marks JOIN, GROUP BY, UNION, DISTINCT and views as read-only', () {
      expect(
        resolveSqlEditTarget(
          sql: 'SELECT * FROM personel p JOIN unit u ON p.unit_id = u.id',
          result: sampleSqlResult,
          schemaTree: schemaTree,
        ).isEditable,
        isFalse,
      );
      expect(
        resolveSqlEditTarget(
          sql: 'SELECT pangkat, COUNT(*) FROM personel GROUP BY pangkat',
          result: sampleSqlResult,
          schemaTree: schemaTree,
        ).isEditable,
        isFalse,
      );
      expect(
        resolveSqlEditTarget(
          sql: 'SELECT * FROM personel UNION SELECT * FROM personel',
          result: sampleSqlResult,
          schemaTree: schemaTree,
        ).isEditable,
        isFalse,
      );
      expect(
        resolveSqlEditTarget(
          sql: 'SELECT DISTINCT nama FROM personel',
          result: sampleSqlResult,
          schemaTree: schemaTree,
        ).isEditable,
        isFalse,
      );
      expect(
        resolveSqlEditTarget(
          sql: 'SELECT * FROM v_personel',
          result: sampleSqlResult,
          schemaTree: schemaTree,
        ).isEditable,
        isFalse,
      );
    });

    test('resolves MongoDB find() with _id as editable and aggregate() as read-only', () {
      final mongoRes = _tabular(
        columns: const [
          ColumnModel(name: '_id', dataType: 'STRING'),
          ColumnModel(name: 'nrp', dataType: 'STRING'),
        ],
        rows: [
          [_cell('1'), _cell('00001')],
        ],
      );
      final ok = resolveMongoEditTarget(
        query: 'db.personel.find({"nrp": "00001"})',
        result: mongoRes,
        activeSchema: 'hrdb',
      );
      expect(ok.isEditable, isTrue);
      expect(ok.target!.targetName, 'personel');
      expect(ok.target!.canEditColumn('_id'), isFalse);
      expect(ok.target!.canEditColumn('nrp'), isTrue);

      final agg = resolveMongoEditTarget(
        query: 'db.personel.aggregate([{"\$match": {}}])',
        result: mongoRes,
      );
      expect(agg.isEditable, isFalse);
    });

    test('resolves Redis GET, HGETALL, LRANGE as editable and INFO as read-only', () {
      final getRes = resolveRedisEditTarget(
        query: 'GET user:1001',
        result: _tabular(
          columns: const [ColumnModel(name: 'value', dataType: 'STRING')],
          rows: [
            [_cell('Andi')],
          ],
        ),
      );
      expect(getRes.isEditable, isTrue);
      expect(getRes.target!.kind, QueryEditTargetKind.redisStringKey);

      final hgetallRes = resolveRedisEditTarget(
        query: 'HGETALL user:1001',
        result: _tabular(
          columns: const [
            ColumnModel(name: 'field', dataType: 'STRING'),
            ColumnModel(name: 'value', dataType: 'STRING'),
          ],
          rows: [
            [_cell('role'), _cell('admin')],
          ],
        ),
      );
      expect(hgetallRes.isEditable, isTrue);
      expect(hgetallRes.target!.kind, QueryEditTargetKind.redisHashKey);
      expect(hgetallRes.target!.canEditColumn('field'), isFalse);
      expect(hgetallRes.target!.canEditColumn('value'), isTrue);

      final infoRes = resolveRedisEditTarget(
        query: 'INFO',
        result: _tabular(
          columns: const [
            ColumnModel(name: 'property', dataType: 'TEXT'),
            ColumnModel(name: 'value', dataType: 'TEXT'),
          ],
          rows: const [],
        ),
      );
      expect(infoRes.isEditable, isFalse);
    });
  });

  group('End-to-end custom query edit & commit', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('SQL custom SELECT * FROM personel WHERE nrp=00001 can edit & commit', () async {
      final backend = _EditableQueryFakeBackend(engine: DbEngineKind.postgres);
      final ctrl = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      await ctrl.bootstrap();
      await ctrl.connectProfile(
        const ConnectionProfile(
          id: 'pg_1',
          name: 'Local PG',
          engine: DbEngineKind.postgres,
          environment: DbEnvironmentTag.local,
          accessMode: DbAccessMode.full,
        ),
        saveToLibrary: false,
      );

      ctrl.addNewTab();
      const query = "SELECT * FROM personel WHERE nrp='00001'";
      ctrl.updateActiveSql(query);
      await ctrl.runActiveQuery();

      final tab = ctrl.activeTab!;
      expect(tab.isTableTab, isFalse);
      expect(tab.isEditableQueryResult, isTrue);
      expect(tab.queryEditTarget!.targetName, 'personel');
      expect(tab.canEditColumn('nama'), isTrue);
      expect(tab.canEditColumn('upper_nama'), isFalse);

      ctrl.stageCellEdit(rowIndex: 0, columnName: 'nama', newValue: 'Budi Edited');
      expect(tab.hasPendingChanges, isTrue);
      expect(
        buildStagedChangesSqlPreview(engine: DbEngineKind.postgres, tab: tab),
        contains('UPDATE "public"."personel" SET "nama" = \'Budi Edited\''),
      );

      final ok = await ctrl.commitActiveTableChanges();
      expect(ok, isTrue);
      expect(backend.lastAppliedSchema, 'public');
      expect(backend.lastAppliedTable, 'personel');
      expect(backend.lastUpdates.length, 1);
      expect(backend.lastUpdates.first.match.single.column, 'nrp');
      expect(backend.lastUpdates.first.match.single.value, '00001');
      expect(backend.executedQueries.last, query);
      expect(ctrl.activeTab!.result!.rows.first[1].displayText, 'Budi Edited');
    });

    test('MongoDB custom db.personel.find() query can edit & commit via updateOne', () async {
      final backend = _EditableQueryFakeBackend(engine: DbEngineKind.mongoDb);
      final ctrl = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      await ctrl.bootstrap();
      await ctrl.connectProfile(
        const ConnectionProfile(
          id: 'mongo_1',
          name: 'Local Mongo',
          engine: DbEngineKind.mongoDb,
          environment: DbEnvironmentTag.local,
          accessMode: DbAccessMode.full,
        ),
        saveToLibrary: false,
      );

      ctrl.addNewTab();
      const query = 'db.personel.find({"nrp": "00001"})';
      ctrl.updateActiveSql(query);
      await ctrl.runActiveQuery();

      final tab = ctrl.activeTab!;
      expect(tab.isEditableQueryResult, isTrue);
      expect(tab.canEditColumn('_id'), isFalse);
      expect(tab.canEditColumn('status'), isTrue);

      ctrl.stageCellEdit(rowIndex: 0, columnName: 'status', newValue: 'inactive');
      final ok = await ctrl.commitActiveTableChanges();
      expect(ok, isTrue);
      expect(
        backend.executedQueries.any(
          (q) => q.contains('db.personel.updateOne({"_id":"doc_1"}'),
        ),
        isTrue,
      );
      expect(ctrl.activeTab!.result!.rows.first[2].displayText, 'inactive');
    });

    test('Redis custom GET and HGETALL commands can edit & commit via SET/HSET', () async {
      final backend = _EditableQueryFakeBackend(engine: DbEngineKind.redis);
      final ctrl = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      await ctrl.bootstrap();
      await ctrl.connectProfile(
        const ConnectionProfile(
          id: 'redis_1',
          name: 'Local Redis',
          engine: DbEngineKind.redis,
          environment: DbEnvironmentTag.local,
          accessMode: DbAccessMode.full,
        ),
        saveToLibrary: false,
      );

      ctrl.addNewTab();
      ctrl.updateActiveSql('GET user:1001');
      await ctrl.runActiveQuery();
      expect(ctrl.activeTab!.isEditableQueryResult, isTrue);
      ctrl.stageCellEdit(rowIndex: 0, columnName: 'value', newValue: 'Andi Updated');
      expect(await ctrl.commitActiveTableChanges(), isTrue);
      expect(
        backend.executedQueries.any(
          (q) => q == 'SET "user:1001" "Andi Updated"',
        ),
        isTrue,
      );
      expect(ctrl.activeTab!.result!.rows.first[0].displayText, 'Andi Updated');

      ctrl.updateActiveSql('HGETALL user:1001');
      await ctrl.runActiveQuery();
      expect(ctrl.activeTab!.isEditableQueryResult, isTrue);
      expect(ctrl.activeTab!.canEditColumn('field'), isFalse);
      ctrl.stageCellEdit(rowIndex: 0, columnName: 'value', newValue: 'superadmin');
      expect(await ctrl.commitActiveTableChanges(), isTrue);
      expect(
        backend.executedQueries.any(
          (q) => q == 'HSET "user:1001" "role" "superadmin"',
        ),
        isTrue,
      );
      expect(ctrl.activeTab!.result!.rows.first[1].displayText, 'superadmin');
    });

    testWidgets('ResultGridPane shows Editable badge and Commit button for custom SQL result', (
      tester,
    ) async {
      final backend = _EditableQueryFakeBackend(engine: DbEngineKind.postgres);
      final ctrl = WorkspaceController(
        backend: backend,
        connectionStore: ConnectionStore(secretVault: InMemorySecretVault()),
      );
      await ctrl.bootstrap();
      await ctrl.connectProfile(
        const ConnectionProfile(
          id: 'pg_widget',
          name: 'Local PG',
          engine: DbEngineKind.postgres,
          environment: DbEnvironmentTag.local,
          accessMode: DbAccessMode.full,
        ),
        saveToLibrary: false,
      );
      ctrl.addNewTab();
      ctrl.updateActiveSql("SELECT * FROM personel WHERE nrp='00001'");
      await ctrl.runActiveQuery();

      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.dark(),
          home: Scaffold(
            body: ResultGridPane(
              session: ctrl.activeSession!,
              tab: ctrl.activeTab!,
              defaultPageSize: 100,
              onChangeView: (_) {},
              onSelectCell: (_) {},
              onSelectRow: (_) {},
              onSelectNewRow: (_) {},
              onRefresh: () {},
              onSetAutoRefresh: (_) {},
              onAddRows: (_) {},
              onSetAddRowPlacement: (_) {},
              onDeleteSelectedRow: () {},
              onCommitChanges: () {},
              onRollbackChanges: () {},
              onInlineEditCell: (rowIdx, col, val) => ctrl.stageCellEdit(
                rowIndex: rowIdx,
                columnName: col,
                newValue: val,
              ),
              onInlineEditNewRowCell: (_, __, ___) {},
              onToggleSort: (_) {},
              onApplyFilter: (_) {},
              onClearFilter: (_) {},
              onClearAllFilters: () {},
              onGoToPage: (_) {},
              onChangePageSize: (
                _, {
                setGlobalDefault = false,
                setTableDefault = false,
              }) {},
              onAddColumn: (_) {},
              onAlterColumn: (_) {},
              onDropColumn: (_) {},
              onCreateIndex: (_) {},
              onDropIndex: (_) {},
              onAddForeignKey: (_) {},
              onDropForeignKey: (_) {},
              onAddConstraint: (_) {},
              onDropConstraint: (_) {},
              onCreateTrigger: (_) {},
              onDropTrigger: (_) {},
              onTruncateTable: () {},
              onDropTable: () {},
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('query_editable_target_badge')), findsOneWidget);
      expect(find.text('Editable: public.personel'), findsOneWidget);
      expect(find.byKey(const Key('table_commit_btn')), findsOneWidget);
      expect(find.byKey(const Key('table_delete_row_btn')), findsOneWidget);
      // Add Row remains scoped to full Table Browser tabs
      expect(find.byKey(const Key('table_add_row_btn')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
