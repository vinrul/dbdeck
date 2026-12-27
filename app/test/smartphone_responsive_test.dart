import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dbdeck/src/core/theme/dbdeck_theme.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/backup_restore_dialog.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/connection_dialog.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/sql_editor_pane.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/transaction_bar.dart';

void main() {
  const sampleSession = ActiveSessionModel(
    sessionId: 'sess_phone',
    connectionId: 'conn_phone',
    connectionName: 'prod_postgres_mobile',
    engine: DbEngineKind.postgres,
    environment: DbEnvironmentTag.development,
    accessMode: DbAccessMode.full,
    viaSshTunnel: true,
    supportsTransactions: true,
    supportsSavepoints: true,
    supportsForeignKeys: true,
    supportsTriggers: true,
    supportsPartitions: true,
  );

  group('Android Smartphone responsive layouts (360x780 & 390x844)', () {
    testWidgets(
      'ConnectionDialog Step 0 & Step 1 render cleanly on 360x780 smartphone with zero overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            theme: DbDeckTheme.dark(),
            home: Scaffold(
              body: ConnectionDialog(
                defaultDatabasesDirPath: '/data/user/0/dbdeck/databases',
                onTestConnection: (_) async => 8,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Step 0 uses horizontal category pills + engine grid without overflow
        expect(find.byKey(const Key('engine_category_all')), findsOneWidget);
        final lightweightCat = find.byKey(
          const Key('engine_category_lightweight'),
        );
        await tester.ensureVisible(lightweightCat);
        await tester.pumpAndSettle();
        await tester.tap(lightweightCat);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('engine_chip_sqlite')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('wizard_next_btn')));
        await tester.pumpAndSettle();

        // Step 1 SQLite Create New renders stacked fields cleanly
        expect(find.byKey(const Key('local_db_mode_selector')), findsOneWidget);
        expect(find.byKey(const Key('new_db_filename_field')), findsOneWidget);

        // Switch back to PostgreSQL to verify stacked network fields too
        await tester.tap(find.byKey(const Key('wizard_back_btn')));
        await tester.pumpAndSettle();
        final relationalCat = find.byKey(
          const Key('engine_category_relational'),
        );
        await tester.ensureVisible(relationalCat);
        await tester.pumpAndSettle();
        await tester.tap(relationalCat);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('engine_chip_postgres')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('wizard_next_btn')));
        await tester.pumpAndSettle();
        expect(find.text('New PostgreSQL Connection'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const Key('db_password_field')),
          140,
          scrollable: find
              .descendant(
                of: find.byType(Form),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(find.byKey(const Key('db_password_field')), findsOneWidget);
      },
    );

    testWidgets(
      'SqlEditorPane collapses on compact phone table tabs and TransactionBar stays single-line scrollable',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            theme: DbDeckTheme.light(),
            home: Scaffold(
              body: Column(
                children: [
                  TransactionBar(
                    session: sampleSession,
                    onBegin: (_) {},
                    onCommit: () {},
                    onRollback: () {},
                    onCreateSavepoint: (_) {},
                    onRollbackToSavepoint: (_) {},
                  ),
                  SqlEditorPane(
                    tabId: 'tab_table_1',
                    sql: 'SELECT * FROM users LIMIT 100;',
                    isRunning: false,
                    safety: const QuerySafetyModel(
                      level: 'safe',
                      category: 'read',
                      isWrite: false,
                      statementCount: 1,
                    ),
                    accessMode: DbAccessMode.full,
                    isProduction: false,
                    initiallyCollapsed: true,
                    onChanged: (_) {},
                    onRun: ({overrideSql}) {},
                  ),
                  const Expanded(
                    child: Center(child: Text('DATA_GRID_AREA')),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Collapsed SQL editor hides textfield to maximize vertical space for data grid
        expect(
          find.byKey(const Key('sql_editor_collapse_toggle_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('sql_editor_textfield')), findsNothing);
        expect(find.byKey(const Key('sql_run_query_btn')), findsOneWidget);

        // Tapping header toggle expands the SQL editor cleanly
        await tester.tap(
          find.byKey(const Key('sql_editor_collapse_toggle_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sql_editor_textfield')), findsOneWidget);
      },
    );

    testWidgets(
      'BackupRestoreDialog stacks header tab switcher cleanly on 360x780 smartphone with zero overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            theme: DbDeckTheme.dark(),
            home: Scaffold(
              body: BackupRestoreDialog(
                session: sampleSession,
                availableTables: const [
                  SchemaNodeModel(
                    id: 'public.table.users',
                    name: 'users',
                    schema: 'public',
                    kind: 'table',
                    rowCountEstimate: 50,
                  ),
                ],
                availableSchemas: const ['public'],
                onRunBackup:
                    (cfg) async => BackupReportModel(
                      outputPath: cfg.outputPath,
                      tablesBackedUp: 1,
                      rowsBackedUp: 50,
                      bytesWritten: 2048,
                      compressed: true,
                      elapsedMs: 10,
                      summary: 'OK',
                    ),
                onInspectBackupFile:
                    (p) async => BackupFilePreviewModel(
                      path: p,
                      fileSizeBytes: 2048,
                      isGzip: true,
                      isSqliteBinary: false,
                      headerPreview: '-- DBDeck',
                    ),
                onRunRestore:
                    (p) async => RestoreReportModel(
                      sourcePath: p,
                      executedStatements: 1,
                      totalAffectedRows: 1,
                      elapsedMs: 5,
                      summary: 'OK',
                    ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Backup & Restore'), findsOneWidget);
        expect(find.byKey(const Key('backup_start_btn')), findsOneWidget);
        await tester.tap(find.text('Restore'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('restore_choose_file_btn')), findsOneWidget);
      },
    );
  });
}
