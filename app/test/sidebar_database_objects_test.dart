import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dbdeck/src/core/theme/dbdeck_theme.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/connection_sidebar.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/create_database_object_dialog.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/database_object_inspector_dialog.dart';

ActiveSessionModel _session(DbEngineKind engine) => ActiveSessionModel(
  sessionId: 'sess_${engine.name}',
  connectionId: 'conn_${engine.name}',
  connectionName: 'Test ${engine.label}',
  engine: engine,
  environment: DbEnvironmentTag.local,
  accessMode: DbAccessMode.full,
  viaSshTunnel: false,
  supportsTransactions: engine.isSql,
  supportsSavepoints: engine.isSql,
  supportsForeignKeys: engine.isSql,
  supportsTriggers: engine.isSql,
  supportsPartitions: engine == DbEngineKind.postgres,
);

Widget _wrapSidebar({
  required DbEngineKind engine,
  required List<SchemaNodeModel> schemaTree,
  String filterQuery = '',
  ValueChanged<SchemaNodeModel>? onSelectTable,
  ValueChanged<SchemaNodeModel>? onSelectObject,
  void Function(CreateDatabaseObjectKind kind, {String? schema})?
  onCreateObject,
}) {
  return MaterialApp(
    theme: DbDeckTheme.dark(),
    home: Scaffold(
      body: SizedBox(
        width: 300,
        height: 820,
        child: ConnectionSidebar(
          activeSession: _session(engine),
          schemaTree: schemaTree,
          savedProfiles: const [],
          loadingSchema: false,
          filterQuery: filterQuery,
          onFilterChanged: (_) {},
          onRefreshSchema: () {},
          onPing: () {},
          onChangeAccessMode: (_, {autoDowngradeMinutes}) {},
          onDisconnect: () {},
          onSelectTable: onSelectTable ?? (_) {},
          onSelectObject: onSelectObject,
          onCreateTable: () {},
          onCreateObject: onCreateObject,
          onNewConnection: () {},
          onOpenDemo: () {},
          onConnectSaved: (_) {},
          onEditSaved: (_) {},
          onDeleteSaved: (_) {},
        ),
      ),
    ),
  );
}

void main() {
  group('Engine-adaptive sidebar object categories', () {
    testWidgets(
      'PostgreSQL groups tables, views, functions, procedures, aggregates, sequences, types, triggers & extensions',
      (tester) async {
        SchemaNodeModel? tappedObject;
        const pgTree = [
          SchemaNodeModel(
            id: 'schema.public',
            name: 'public',
            schema: 'public',
            kind: 'schema',
            children: [
              SchemaNodeModel(
                id: 'public.personel',
                name: 'personel',
                schema: 'public',
                kind: 'table',
                rowCountEstimate: 42,
              ),
              SchemaNodeModel(
                id: 'public.v_active',
                name: 'v_active',
                schema: 'public',
                kind: 'view',
              ),
              SchemaNodeModel(
                id: 'public.mv_stats',
                name: 'mv_stats',
                schema: 'public',
                kind: 'materialized_view',
              ),
              SchemaNodeModel(
                id: 'public.f.101',
                name: 'calc_bonus(integer)',
                schema: 'public',
                kind: 'function',
              ),
              SchemaNodeModel(
                id: 'public.p.102',
                name: 'archive_rows()',
                schema: 'public',
                kind: 'procedure',
              ),
              SchemaNodeModel(
                id: 'public.a.103',
                name: 'median(numeric)',
                schema: 'public',
                kind: 'aggregate',
              ),
              SchemaNodeModel(
                id: 'public.sequence.personel_id_seq',
                name: 'personel_id_seq',
                schema: 'public',
                kind: 'sequence',
              ),
              SchemaNodeModel(
                id: 'public.type.rank_enum',
                name: 'rank_enum',
                schema: 'public',
                kind: 'data_type',
              ),
              SchemaNodeModel(
                id: 'public.trigger.personel.trg_audit',
                name: 'trg_audit (personel)',
                schema: 'public',
                kind: 'trigger',
              ),
            ],
          ),
          SchemaNodeModel(
            id: 'folder.extensions',
            name: 'Extensions',
            kind: 'folder',
            children: [
              SchemaNodeModel(
                id: 'ext.uuid-ossp',
                name: 'uuid-ossp (1.1)',
                kind: 'extension',
              ),
            ],
          ),
        ];

        await tester.pumpWidget(
          _wrapSidebar(
            engine: DbEngineKind.postgres,
            schemaTree: pgTree,
            onSelectObject: (n) => tappedObject = n,
          ),
        );

        // Primary category is expanded by default, showing table immediately
        expect(find.text('Tables'), findsOneWidget);
        expect(find.text('personel'), findsOneWidget);

        // Secondary categories are listed cleanly
        expect(find.text('Views'), findsOneWidget);
        expect(find.text('Materialized Views'), findsOneWidget);
        expect(find.text('Functions'), findsOneWidget);
        expect(find.text('Procedures'), findsOneWidget);
        expect(find.text('Aggregate Functions'), findsOneWidget);
        expect(find.text('Sequences'), findsOneWidget);
        expect(find.text('Types'), findsOneWidget);
        expect(find.text('Triggers'), findsOneWidget);

        // Scroll down to Extensions root folder
        await tester.scrollUntilVisible(
          find.text('Extensions'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Extensions'), findsOneWidget);

        // Scroll back up to Functions, expand, and tap calc_bonus(integer)
        await tester.scrollUntilVisible(
          find.text('Functions'),
          -120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Functions'));
        await tester.pumpAndSettle();
        expect(find.text('calc_bonus(integer)'), findsOneWidget);
        await tester.tap(find.text('calc_bonus(integer)'));
        await tester.pump();
        expect(tappedObject?.kind, 'function');
        expect(tappedObject?.name, 'calc_bonus(integer)');

        // Filtering auto-expands Extensions folder
        await tester.pumpWidget(
          _wrapSidebar(
            engine: DbEngineKind.postgres,
            schemaTree: pgTree,
            filterQuery: 'uuid',
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('uuid-ossp (1.1)'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('uuid-ossp (1.1)'), findsOneWidget);
      },
    );

    testWidgets('MongoDB groups Collections and Views', (tester) async {
      const mongoTree = [
        SchemaNodeModel(
          id: 'db.appdb',
          name: 'appdb',
          schema: 'appdb',
          kind: 'database',
          children: [
            SchemaNodeModel(
              id: 'appdb.table.users',
              name: 'users',
              schema: 'appdb',
              kind: 'table',
              rowCountEstimate: 10,
            ),
            SchemaNodeModel(
              id: 'appdb.view.active_users',
              name: 'active_users',
              schema: 'appdb',
              kind: 'view',
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        _wrapSidebar(engine: DbEngineKind.mongoDb, schemaTree: mongoTree),
      );
      expect(find.text('Collections'), findsOneWidget);
      expect(find.text('users'), findsOneWidget);
      expect(find.text('Views'), findsOneWidget);
    });

    testWidgets('Redis shows populated databases, Modules, and Lua Functions', (
      tester,
    ) async {
      const redisTree = [
        SchemaNodeModel(
          id: 'db.db0',
          name: 'db0',
          schema: 'db0',
          kind: 'database',
          children: [
            SchemaNodeModel(
              id: 'db0.table.*',
              name: '*',
              schema: 'db0',
              kind: 'table',
              rowCountEstimate: 12,
            ),
          ],
        ),
        SchemaNodeModel(
          id: 'folder.modules',
          name: 'Modules',
          kind: 'folder',
          children: [
            SchemaNodeModel(
              id: 'module.ReJSON',
              name: 'ReJSON (v20600)',
              kind: 'module',
            ),
          ],
        ),
        SchemaNodeModel(
          id: 'folder.functions',
          name: 'Functions',
          kind: 'folder',
          children: [
            SchemaNodeModel(
              id: 'redis_fn.mylib.incr_safe',
              name: 'mylib.incr_safe',
              kind: 'function',
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        _wrapSidebar(engine: DbEngineKind.redis, schemaTree: redisTree),
      );
      expect(find.text('db0'), findsOneWidget);
      expect(find.text('Modules'), findsOneWidget);
      expect(find.text('Functions'), findsOneWidget);
    });
  });

  group('DatabaseObjectInspectorDialog & catalog query builders', () {
    test('builds engine-appropriate read-only inspect queries', () {
      expect(
        buildObjectInspectQuery(
          engine: DbEngineKind.postgres,
          node: const SchemaNodeModel(
            id: 'public.f.12345',
            name: 'calc_bonus(integer)',
            schema: 'public',
            kind: 'function',
          ),
        ),
        contains('pg_get_functiondef(p.oid)'),
      );
      expect(
        buildObjectInspectQuery(
          engine: DbEngineKind.postgres,
          node: const SchemaNodeModel(
            id: 'ext.uuid-ossp',
            name: 'uuid-ossp (1.1)',
            kind: 'extension',
          ),
        ),
        contains("e.extname = 'uuid-ossp'"),
      );
      expect(
        buildObjectInspectQuery(
          engine: DbEngineKind.mysql,
          node: const SchemaNodeModel(
            id: 'app.PROCEDURE.sp_sync',
            name: 'sp_sync',
            schema: 'app',
            kind: 'procedure',
          ),
        ),
        'SHOW CREATE PROCEDURE `app`.`sp_sync`',
      );
      expect(
        buildObjectInspectQuery(
          engine: DbEngineKind.sqlite,
          node: const SchemaNodeModel(
            id: 'main.trigger.trg_audit',
            name: 'trg_audit (orders)',
            schema: 'main',
            kind: 'trigger',
          ),
        ),
        contains("WHERE name = 'trg_audit'"),
      );
      expect(
        buildObjectInspectQuery(
          engine: DbEngineKind.duckDb,
          node: const SchemaNodeModel(
            id: 'ext.httpfs',
            name: 'httpfs (loaded)',
            kind: 'extension',
          ),
        ),
        contains("WHERE extension_name = 'httpfs'"),
      );
      expect(
        buildObjectInspectQuery(
          engine: DbEngineKind.redis,
          node: const SchemaNodeModel(
            id: 'module.ReJSON',
            name: 'ReJSON (v20600)',
            kind: 'module',
          ),
        ),
        'MODULE LIST',
      );
    });

    testWidgets('DatabaseObjectInspectorDialog renders DDL and opens in editor', (
      tester,
    ) async {
      String? openedSql;
      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder:
                  (ctx) => ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: ctx,
                        builder:
                            (_) => DatabaseObjectInspectorDialog(
                              engine: DbEngineKind.postgres,
                              node: const SchemaNodeModel(
                                id: 'public.f.12345',
                                name: 'calc_bonus(integer)',
                                schema: 'public',
                                kind: 'function',
                              ),
                              onRunInspectQuery:
                                  (_) async => const QueryResultModel(
                                    isTabular: true,
                                    columns: [
                                      ColumnModel(
                                        name: 'language',
                                        dataType: 'TEXT',
                                      ),
                                      ColumnModel(
                                        name: 'definition',
                                        dataType: 'TEXT',
                                      ),
                                    ],
                                    rows: [
                                      [
                                        CellModel(
                                          kind: 'text',
                                          displayText: 'plpgsql',
                                          isNull: false,
                                        ),
                                        CellModel(
                                          kind: 'text',
                                          displayText:
                                              'CREATE OR REPLACE FUNCTION public.calc_bonus(x integer) RETURNS integer AS \$\$ BEGIN RETURN x * 2; END; \$\$ LANGUAGE plpgsql;',
                                          isNull: false,
                                        ),
                                      ],
                                    ],
                                    truncated: false,
                                    affectedRows: 0,
                                    message: '',
                                    elapsedMs: 3,
                                  ),
                              onOpenInEditor: (sql) => openedSql = sql,
                            ),
                      );
                    },
                    child: const Text('Inspect'),
                  ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Inspect'));
      await tester.pumpAndSettle();

      expect(find.text('FUNCTION'), findsOneWidget);
      expect(find.text('plpgsql'), findsOneWidget);
      expect(find.text('DEFINITION / DDL'), findsOneWidget);

      await tester.tap(find.byKey(const Key('object_inspector_open_editor_btn')));
      await tester.pumpAndSettle();
      expect(openedSql, contains('CREATE OR REPLACE FUNCTION public.calc_bonus'));
    });

    testWidgets('DatabaseObjectInspectorDialog supports Drop with confirmation', (
      tester,
    ) async {
      List<String>? droppedStatements;
      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder:
                  (ctx) => ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: ctx,
                        builder:
                            (_) => DatabaseObjectInspectorDialog(
                              engine: DbEngineKind.postgres,
                              node: const SchemaNodeModel(
                                id: 'public.f.12345',
                                name: 'calc_bonus(integer)',
                                schema: 'public',
                                kind: 'function',
                              ),
                              canDrop: true,
                              onDropObject: (stmts, _) async {
                                droppedStatements = stmts;
                              },
                              onRunInspectQuery:
                                  (_) async => const QueryResultModel(
                                    isTabular: true,
                                    columns: [],
                                    rows: [],
                                    truncated: false,
                                    affectedRows: 0,
                                    message: '',
                                    elapsedMs: 1,
                                  ),
                              onOpenInEditor: (_) {},
                            ),
                      );
                    },
                    child: const Text('Inspect'),
                  ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Inspect'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('object_inspector_drop_btn')));
      await tester.pumpAndSettle();
      expect(
        find.text('DROP FUNCTION "public"."calc_bonus"(integer);'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('object_inspector_confirm_drop_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        droppedStatements,
        ['DROP FUNCTION "public"."calc_bonus"(integer);'],
      );
    });
  });

  group('Engine-aware Create & Drop object DDL builders and dialog', () {
    test('lists engine-specific creatable object kinds accurately', () {
      expect(
        supportedCreateObjectKindsForEngine(DbEngineKind.postgres),
        containsAll([
          CreateDatabaseObjectKind.function,
          CreateDatabaseObjectKind.procedure,
          CreateDatabaseObjectKind.aggregate,
          CreateDatabaseObjectKind.sequence,
          CreateDatabaseObjectKind.dataType,
          CreateDatabaseObjectKind.extension,
        ]),
      );
      expect(
        supportedCreateObjectKindsForEngine(DbEngineKind.mysql),
        isNot(contains(CreateDatabaseObjectKind.sequence)),
      );
      expect(
        supportedCreateObjectKindsForEngine(DbEngineKind.mariaDb),
        contains(CreateDatabaseObjectKind.sequence),
      );
      expect(
        supportedCreateObjectKindsForEngine(DbEngineKind.sqlite),
        equals([
          CreateDatabaseObjectKind.tableIndex,
          CreateDatabaseObjectKind.trigger,
        ]),
      );
      expect(
        supportedCreateObjectKindsForEngine(DbEngineKind.duckDb),
        containsAll([
          CreateDatabaseObjectKind.macro,
          CreateDatabaseObjectKind.sequence,
          CreateDatabaseObjectKind.dataType,
          CreateDatabaseObjectKind.extension,
        ]),
      );
      expect(
        supportedCreateObjectKindsForEngine(DbEngineKind.mongoDb),
        equals([CreateDatabaseObjectKind.mongoView]),
      );
      expect(
        supportedCreateObjectKindsForEngine(DbEngineKind.redis),
        equals([CreateDatabaseObjectKind.redisFunction]),
      );
    });

    test('builds dialect-accurate CREATE and DROP statements across engines', () {
      expect(
        buildCreateObjectStatements(
          engine: DbEngineKind.postgres,
          kind: CreateDatabaseObjectKind.dataType,
          schema: 'public',
          name: 'status_enum',
          subType: 'enum',
          typeSpec: 'active, suspended',
        ).single,
        'CREATE TYPE "public"."status_enum" AS ENUM (\'active\', \'suspended\');',
      );
      expect(
        buildCreateObjectStatements(
          engine: DbEngineKind.postgres,
          kind: CreateDatabaseObjectKind.extension,
          name: 'uuid-ossp',
          extIfNotExists: true,
        ).single,
        'CREATE EXTENSION IF NOT EXISTS "uuid-ossp";',
      );
      expect(
        buildCreateObjectStatements(
          engine: DbEngineKind.duckDb,
          kind: CreateDatabaseObjectKind.extension,
          name: 'httpfs',
        ),
        equals(['INSTALL httpfs;', 'LOAD httpfs;']),
      );
      expect(
        buildCreateObjectStatements(
          engine: DbEngineKind.mongoDb,
          kind: CreateDatabaseObjectKind.mongoView,
          schema: 'hrdb',
          name: 'active_personel',
          mongoSourceCollection: 'personel',
          mongoPipelineJson: '[{"\$match":{"active":true}}]',
        ),
        equals([
          'use hrdb',
          '{"create":"active_personel","viewOn":"personel","pipeline":[{"\$match":{"active":true}}]}',
        ]),
      );
      expect(
        buildCreateObjectStatements(
          engine: DbEngineKind.redis,
          kind: CreateDatabaseObjectKind.redisFunction,
          name: 'my_fn',
          redisLibName: 'mylib',
        ).single,
        startsWith('FUNCTION LOAD REPLACE '),
      );
      expect(
        buildDropObjectStatements(
          engine: DbEngineKind.postgres,
          node: const SchemaNodeModel(
            id: 'ext.uuid-ossp',
            name: 'uuid-ossp (1.1)',
            kind: 'extension',
          ),
          cascade: true,
        ),
        equals(['DROP EXTENSION "uuid-ossp" CASCADE;']),
      );
    });

    testWidgets('CreateDatabaseObjectDialog creates a PostgreSQL ENUM type', (
      tester,
    ) async {
      List<String>? executed;
      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder:
                  (ctx) => ElevatedButton(
                    onPressed: () {
                      showDialog<bool>(
                        context: ctx,
                        builder:
                            (_) => CreateDatabaseObjectDialog(
                              engine: DbEngineKind.postgres,
                              kind: CreateDatabaseObjectKind.dataType,
                              availableSchemas: const ['public'],
                              onExecuteStatements: (stmts, _) async {
                                executed = stmts;
                              },
                              onOpenInEditor: (_) {},
                            ),
                      );
                    },
                    child: const Text('New Type'),
                  ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('New Type'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('create_obj_name_field')),
        'pangkat_enum',
      );
      await tester.enterText(
        find.byKey(const Key('create_obj_type_spec_field')),
        'bripda, briptu, brigadir',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('create_obj_submit_btn')));
      await tester.pumpAndSettle();

      expect(
        executed,
        equals([
          'CREATE TYPE "public"."pangkat_enum" AS ENUM (\'bripda\', \'briptu\', \'brigadir\');',
        ]),
      );
    });

    testWidgets('Sidebar folder + button invokes onCreateObject with schema', (
      tester,
    ) async {
      CreateDatabaseObjectKind? requestedKind;
      String? requestedSchema;

      await tester.pumpWidget(
        _wrapSidebar(
          engine: DbEngineKind.postgres,
          schemaTree: const [
            SchemaNodeModel(
              id: 'schema.public',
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
                  id: 'public.f.1',
                  name: 'calc_bonus()',
                  schema: 'public',
                  kind: 'function',
                ),
              ],
            ),
          ],
          onCreateObject: (kind, {schema}) {
            requestedKind = kind;
            requestedSchema = schema;
          },
        ),
      );

      await tester.tap(
        find.byKey(const Key('sidebar_folder_add_public_function')),
      );
      await tester.pump();
      expect(requestedKind, CreateDatabaseObjectKind.function);
      expect(requestedSchema, 'public');
    });
  });
}
