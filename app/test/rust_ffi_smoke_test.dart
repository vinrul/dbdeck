import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dbdeck/src/core/services/rust_frb_backend.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';

void main() {
  test(
    'Real Rust FFI end-to-end: demo SQLite, query, safety analyzer, and transaction rollback',
    () async {
      final hasNativeLib =
          File('dbdeck_ffi.dll').existsSync() ||
          File('../target/debug/dbdeck_ffi.dll').existsSync() ||
          File('../target/release/dbdeck_ffi.dll').existsSync();
      if (!Platform.isWindows || !hasNativeLib) {
        return;
      }

      final backend = RustFrbBackend();
      await backend.initialize();

      // Verify sync SQL safety analyzer over FFI
      final danger = backend.analyzeQuerySafety(
        sql: 'DELETE FROM orders;',
        engine: DbEngineKind.sqlite,
      );
      expect(danger.isDestructive, isTrue);

      // Connect to real Rust SQLite demo workspace
      final session = await backend.connectDemoSqlite();
      expect(session.engine, DbEngineKind.sqlite);
      expect(session.supportsTransactions, isTrue);
      expect(session.supportsCancel, isTrue);
      await backend.cancelQuery(session.sessionId);

      final tree = await backend.listSchemaTree(session.sessionId);
      expect(tree, isNotEmpty);
      expect(tree.first.children.length, greaterThanOrEqualTo(4));

      // Verify real Rust FFI table introspection (FKs, constraints, triggers, capabilities)
      expect(session.supportsForeignKeys, isTrue);
      expect(session.supportsTriggers, isTrue);
      expect(session.supportsPartitions, isFalse);
      final ordersDetails = await backend.describeTable(
        sessionId: session.sessionId,
        schema: 'main',
        table: 'orders',
      );
      expect(ordersDetails.foreignKeys, isNotEmpty);
      expect(ordersDetails.constraints, isNotEmpty);
      expect(
        ordersDetails.triggers.any((t) => t.name == 'trg_orders_non_negative'),
        isTrue,
      );

      // Begin transaction -> insert -> rollback -> verify unchanged
      final txStart = await backend.beginTransaction(
        sessionId: session.sessionId,
      );
      expect(txStart.active, isTrue);

      await backend.executeQuery(
        sessionId: session.sessionId,
        sql:
            "INSERT INTO workspaces (slug, name, plan) VALUES ('ffi-temp', 'FFI Temp', 'pro')",
      );

      final txEnd = await backend.rollbackTransaction(session.sessionId);
      expect(txEnd.active, isFalse);

      final verify = await backend.executeQuery(
        sessionId: session.sessionId,
        sql: "SELECT COUNT(*) FROM workspaces WHERE slug = 'ffi-temp'",
      );
      expect(verify.isTabular, isTrue);
      expect(verify.rows.first.first.displayText, '0');

      await backend.disconnectSession(session.sessionId);

      // Verify AccessMode.readWrite allows DML but blocks DDL over real Rust FFI
      final rwSession = await backend.connectDatabase(
        const ConnectionProfile(
          id: 'ffi_rw_sqlite',
          name: 'RW Memory SQLite',
          engine: DbEngineKind.sqlite,
          filePath: ':memory:',
          accessMode: DbAccessMode.readWrite,
        ),
      );
      expect(rwSession.accessMode, DbAccessMode.readWrite);
      await expectLater(
        backend.executeQuery(
          sessionId: rwSession.sessionId,
          sql: 'CREATE TABLE forbidden (id INTEGER)',
        ),
        throwsA(anything),
      );

      // Live switch from ReadWrite -> Full over real Rust FFI -> DDL now succeeds!
      final elevated = await backend.setSessionAccessMode(
        sessionId: rwSession.sessionId,
        mode: DbAccessMode.full,
      );
      expect(elevated, DbAccessMode.full);
      await backend.executeQuery(
        sessionId: rwSession.sessionId,
        sql: 'CREATE TABLE allowed_after_switch (id INTEGER)',
      );

      // Live switch back to Read -> INSERT now blocked!
      final downgraded = await backend.setSessionAccessMode(
        sessionId: rwSession.sessionId,
        mode: DbAccessMode.read,
      );
      expect(downgraded, DbAccessMode.read);
      await expectLater(
        backend.executeQuery(
          sessionId: rwSession.sessionId,
          sql: 'INSERT INTO allowed_after_switch VALUES (1)',
        ),
        throwsA(anything),
      );

      // Full-mode DDL + staged commit + queryTablePage over real Rust FFI
      await backend.setSessionAccessMode(
        sessionId: rwSession.sessionId,
        mode: DbAccessMode.full,
      );
      await backend.createTable(
        sessionId: rwSession.sessionId,
        table: 'items',
        columns: const [
          ColumnDefModel(
            name: 'id',
            dataType: 'INTEGER',
            nullable: false,
            isPrimaryKey: true,
            autoIncrement: true,
          ),
          ColumnDefModel(
            name: 'uid',
            dataType: 'TEXT',
            nullable: false,
            autoUuid: true,
          ),
          ColumnDefModel(name: 'title', dataType: 'TEXT', nullable: false),
        ],
      );
      await backend.addColumn(
        sessionId: rwSession.sessionId,
        table: 'items',
        column: const ColumnDefModel(name: 'price', dataType: 'INTEGER'),
      );
      // Omit `id` and `uid` so SQLite auto-generates Auto Increment + UUID v4!
      await backend.applyStagedChanges(
        sessionId: rwSession.sessionId,
        table: 'items',
        inserts: const [
          [
            ColumnValueEntry(column: 'title', value: 'Keyboard'),
            ColumnValueEntry(column: 'price', value: '150'),
          ],
          [
            ColumnValueEntry(column: 'title', value: 'Tablet'),
            ColumnValueEntry(column: 'price', value: '900'),
          ],
        ],
        updates: const [],
        deletes: const [],
      );
      final page = await backend.queryTablePage(
        sessionId: rwSession.sessionId,
        table: 'items',
        limit: 1,
        offset: 0,
        sort: const TableSortModel(column: 'price', ascending: false),
      );
      expect(page.totalRows, 2);
      expect(page.result.rows.first[0].displayText, '2');
      expect(page.result.rows.first[1].displayText.length, 36);
      expect(page.result.rows.first[2].displayText, 'Tablet');

      await backend.truncateTable(
        sessionId: rwSession.sessionId,
        table: 'items',
      );
      await backend.dropTable(
        sessionId: rwSession.sessionId,
        table: 'items',
      );

      await backend.disconnectSession(rwSession.sessionId);

      // Verify creating new SQLite & DuckDB files on disk + createIfMissing=false guard + DuckDB binary snapshot
      final tmpDir = await Directory.systemTemp.createTemp('dbdeck_ffi_file_');
      try {
        final missingPath =
            '${tmpDir.path}${Platform.pathSeparator}does_not_exist.db';
        await expectLater(
          backend.connectDatabase(
            ConnectionProfile(
              id: 'ffi_missing_sqlite',
              name: 'Missing SQLite',
              engine: DbEngineKind.sqlite,
              filePath: missingPath,
              createIfMissing: false,
            ),
          ),
          throwsA(anything),
        );
        expect(File(missingPath).existsSync(), isFalse);

        final newSqlitePath =
            '${tmpDir.path}${Platform.pathSeparator}sub${Platform.pathSeparator}created.db';
        final createdSqlite = await backend.connectDatabase(
          ConnectionProfile(
            id: 'ffi_new_sqlite',
            name: 'New File SQLite',
            engine: DbEngineKind.sqlite,
            filePath: newSqlitePath,
            createIfMissing: true,
            accessMode: DbAccessMode.full,
          ),
        );
        expect(File(newSqlitePath).existsSync(), isTrue);
        await backend.executeQuery(
          sessionId: createdSqlite.sessionId,
          sql: 'CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)',
        );
        await backend.executeQuery(
          sessionId: createdSqlite.sessionId,
          sql: "INSERT INTO t VALUES (1, 'saved_on_disk')",
        );
        await backend.disconnectSession(createdSqlite.sessionId);

        final reopenedSqlite = await backend.connectDatabase(
          ConnectionProfile(
            id: 'ffi_reopen_sqlite',
            name: 'Reopen SQLite',
            engine: DbEngineKind.sqlite,
            filePath: newSqlitePath,
            createIfMissing: false,
            accessMode: DbAccessMode.read,
          ),
        );
        final persisted = await backend.executeQuery(
          sessionId: reopenedSqlite.sessionId,
          sql: 'SELECT v FROM t WHERE id = 1',
        );
        expect(persisted.rows.first.first.displayText, 'saved_on_disk');
        await backend.disconnectSession(reopenedSqlite.sessionId);

        // DuckDB: create new file + snapshot binary export
        final newDuckPath =
            '${tmpDir.path}${Platform.pathSeparator}duck${Platform.pathSeparator}analytics.duckdb';
        final createdDuck = await backend.connectDatabase(
          ConnectionProfile(
            id: 'ffi_new_duck',
            name: 'New File DuckDB',
            engine: DbEngineKind.duckDb,
            filePath: newDuckPath,
            createIfMissing: true,
            accessMode: DbAccessMode.full,
          ),
        );
        await backend.executeQuery(
          sessionId: createdDuck.sessionId,
          sql: 'CREATE TABLE kpis (k VARCHAR, v DOUBLE)',
        );
        await backend.executeQuery(
          sessionId: createdDuck.sessionId,
          sql: "INSERT INTO kpis VALUES ('revenue', 42.5)",
        );

        final duckSnapshotPath =
            '${tmpDir.path}${Platform.pathSeparator}exported.duckdb';
        final snapReport = await backend.backupDatabase(
          sessionId: createdDuck.sessionId,
          config: BackupConfigModel(
            mode: DbBackupMode.duckDbBinary,
            compressGzip: false,
            outputPath: duckSnapshotPath,
          ),
        );
        expect(snapReport.bytesWritten, greaterThan(0));
        final duckPreview = await backend.inspectBackupFile(duckSnapshotPath);
        expect(duckPreview.isDuckDbBinary, isTrue);
        expect(duckPreview.detectedEngine, 'DuckDB');
        await backend.disconnectSession(createdDuck.sessionId);
      } finally {
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      }
    },
  );
}
