import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dbdeck/src/core/services/local_db_storage.dart';
import 'package:dbdeck/src/core/theme/dbdeck_theme.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/backup_restore_dialog.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/connection_dialog.dart';

void main() {
  group('LocalDbStorage helpers', () {
    test('ensureFileName sanitizes input and appends engine extension', () {
      expect(
        LocalDbStorage.ensureFileName('sales report', DbEngineKind.sqlite),
        'sales_report.db',
      );
      expect(
        LocalDbStorage.ensureFileName('inventory.sqlite3', DbEngineKind.sqlite),
        'inventory.sqlite3',
      );
      expect(
        LocalDbStorage.ensureFileName('warehouse', DbEngineKind.duckDb),
        'warehouse.duckdb',
      );
      expect(
        LocalDbStorage.ensureFileName('metrics.ddb', DbEngineKind.duckDb),
        'metrics.ddb',
      );
      expect(
        LocalDbStorage.ensureFileName('bad<>:"/name', DbEngineKind.sqlite),
        'bad_name.db',
      );
    });

    test('switchEngineExtension converts between SQLite and DuckDB cleanly', () {
      expect(
        LocalDbStorage.switchEngineExtension(
          'sales.db',
          DbEngineKind.duckDb,
        ),
        'sales.duckdb',
      );
      expect(
        LocalDbStorage.switchEngineExtension(
          'analytics.duckdb',
          DbEngineKind.sqlite,
        ),
        'analytics.db',
      );
    });

    test('importIntoWorkspace copies file and avoids overwriting duplicates', () async {
      final tmpDir = await Directory.systemTemp.createTemp('dbdeck_import_test_');
      addTearDown(() async {
        if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
      });

      final src = File('${tmpDir.path}${Platform.pathSeparator}external_sample.db');
      await src.writeAsString('sample-sqlite-bytes');

      final imported1 = await LocalDbStorage.importIntoWorkspace(
        sourcePath: src.path,
        engine: DbEngineKind.sqlite,
        preferredFileName: 'import_test_unique_${DateTime.now().microsecondsSinceEpoch}.db',
      );
      addTearDown(() async {
        final f = File(imported1);
        if (f.existsSync()) await f.delete();
      });
      expect(File(imported1).existsSync(), isTrue);
      expect(await File(imported1).readAsString(), 'sample-sqlite-bytes');

      final sameName = imported1.split(RegExp(r'[\\/]')).last;
      final imported2 = await LocalDbStorage.importIntoWorkspace(
        sourcePath: src.path,
        engine: DbEngineKind.sqlite,
        preferredFileName: sameName,
      );
      addTearDown(() async {
        final f = File(imported2);
        if (f.existsSync()) await f.delete();
      });
      expect(imported2, isNot(equals(imported1)));
      expect(File(imported2).existsSync(), isTrue);
    });
  });

  group('ConnectionDialog file-based database modes', () {
    testWidgets(
      'SQLite & DuckDB support Create New File, Open File, and In-Memory modes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final tmpDir = Directory.systemTemp.createTempSync('dbdeck_dlg_test_');
        addTearDown(() {
          if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
        });
        final existingFile = File(
          '${tmpDir.path}${Platform.pathSeparator}already_here.db',
        );
        existingFile.writeAsStringSync('existing');

        ConnectionProfile? lastTested;
        ConnectionDialogResult? dialogResult;

        await tester.pumpWidget(
          MaterialApp(
            theme: DbDeckTheme.light(),
            home: Builder(
              builder:
                  (context) => Scaffold(
                    body: Center(
                      child: FilledButton(
                        onPressed: () async {
                          dialogResult = await showDialog<ConnectionDialogResult>(
                            context: context,
                            builder:
                                (_) => ConnectionDialog(
                                  defaultDatabasesDirPath: tmpDir.path,
                                  onTestConnection: (profile) async {
                                    lastTested = profile;
                                    return 3;
                                  },
                                  onPickNewDbPath: (suggested) async {
                                    return '${tmpDir.path}${Platform.pathSeparator}custom_$suggested';
                                  },
                                  onPickSqliteFile: () async => existingFile.path,
                                ),
                          );
                        },
                        child: const Text('Open Dialog'),
                      ),
                    ),
                  ),
            ),
          ),
        );

        await tester.tap(find.text('Open Dialog'));
        await tester.pumpAndSettle();

        // Pick DuckDB from wizard step 0 -> Next
        await tester.tap(find.byKey(const Key('engine_category_lightweight')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('engine_chip_duckDb')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('wizard_next_btn')));
        await tester.pumpAndSettle();

        // Defaults to Create New File mode with .duckdb extension
        expect(find.byKey(const Key('local_db_mode_selector')), findsOneWidget);
        expect(find.byKey(const Key('new_db_filename_field')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('new_db_filename_field')),
          'quarterly_sales',
        );
        await tester.pumpAndSettle();

        final pathField = tester.widget<TextFormField>(
          find.byKey(const Key('sqlite_path_field')),
        );
        expect(
          pathField.controller!.text,
          '${tmpDir.path}${Platform.pathSeparator}quarterly_sales.duckdb',
        );

        // Save As... overrides destination path cleanly
        await tester.tap(find.byKey(const Key('create_db_save_as_btn')));
        await tester.pumpAndSettle();
        expect(
          pathField.controller!.text,
          '${tmpDir.path}${Platform.pathSeparator}custom_quarterly_sales.duckdb',
        );

        // Test Connection passes createIfMissing = true
        await tester.tap(find.text('Test Connection'));
        await tester.pumpAndSettle();
        expect(lastTested, isNotNull);
        expect(lastTested!.engine, DbEngineKind.duckDb);
        expect(lastTested!.createIfMissing, isTrue);
        expect(
          lastTested!.filePath,
          '${tmpDir.path}${Platform.pathSeparator}custom_quarterly_sales.duckdb',
        );

        // Switch to Open File mode -> pick existing file -> createIfMissing = false
        await tester.tap(find.text('Open File'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open_db_choose_file_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Test Connection'));
        await tester.pumpAndSettle();
        expect(lastTested!.createIfMissing, isFalse);
        expect(lastTested!.filePath, existingFile.path);

        // Switch to Create New pointing at an existing file shows non-destructive notice
        await tester.tap(find.text('Create New'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('sqlite_path_field')),
          existingFile.path,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('create_db_exists_warning')),
          findsOneWidget,
        );

        // Switch to In-Memory mode -> Save & Connect returns ':memory:'
        await tester.tap(find.text('In-Memory'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('in_memory_info_card')), findsOneWidget);

        await tester.tap(find.byKey(const Key('connection_save_connect_btn')));
        await tester.pumpAndSettle();
        expect(dialogResult, isNotNull);
        expect(dialogResult!.profile.filePath, ':memory:');
        expect(dialogResult!.profile.createIfMissing, isTrue);
      },
    );
  });

  group('BackupRestoreDialog DuckDB binary snapshot & export copy', () {
    testWidgets(
      'DuckDB session exposes DuckDB Binary (.duckdb) mode and Export Copy action',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        BackupConfigModel? receivedConfig;

        const duckSession = ActiveSessionModel(
          sessionId: 'sess_duck',
          connectionId: 'conn_duck',
          connectionName: 'Analytics DuckDB',
          engine: DbEngineKind.duckDb,
          environment: DbEnvironmentTag.local,
          accessMode: DbAccessMode.full,
          viaSshTunnel: false,
          supportsTransactions: true,
          supportsSavepoints: false,
          supportsForeignKeys: true,
          supportsTriggers: false,
          supportsPartitions: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: DbDeckTheme.light(),
            home: Scaffold(
              body: BackupRestoreDialog(
                session: duckSession,
                availableTables: const [],
                availableSchemas: const ['main'],
                onRunBackup: (cfg) async {
                  receivedConfig = cfg;
                  return BackupReportModel(
                    outputPath: cfg.outputPath,
                    tablesBackedUp: 0,
                    rowsBackedUp: 0,
                    bytesWritten: 16384,
                    compressed: false,
                    elapsedMs: 12,
                    summary: 'Created DuckDB binary snapshot',
                  );
                },
                onInspectBackupFile: (path) async {
                  return BackupFilePreviewModel(
                    path: path,
                    fileSizeBytes: 16384,
                    isGzip: false,
                    isSqliteBinary: false,
                    isDuckDbBinary: true,
                    headerPreview: 'DuckDB Binary Database Snapshot (.duckdb)',
                    detectedEngine: 'DuckDB',
                  );
                },
                onRunRestore: (_) async {
                  throw StateError('Should not restore binary snapshot');
                },
                onPickRestorePath: () async => '/tmp/snap.duckdb',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // DuckDB Binary chip is visible and works even with 0 tables
        expect(
          find.byKey(const Key('backup_mode_duckDbBinary')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('backup_mode_duckDbBinary')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('backup_start_btn')));
        await tester.pumpAndSettle();

        expect(receivedConfig, isNotNull);
        expect(receivedConfig!.mode, DbBackupMode.duckDbBinary);
        expect(receivedConfig!.outputPath.endsWith('.duckdb'), isTrue);
        expect(find.byKey(const Key('backup_export_copy_btn')), findsOneWidget);

        // Switch to Restore tab -> inspecting .duckdb shows DUCKDB BINARY badge
        await tester.tap(find.text('Restore'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('restore_choose_file_btn')));
        await tester.pumpAndSettle();
        expect(find.text('DUCKDB BINARY'), findsOneWidget);
      },
    );
  });
}
