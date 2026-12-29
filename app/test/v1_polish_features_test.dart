import 'dart:async';

import 'package:dbdeck/src/core/services/connection_store.dart';
import 'package:dbdeck/src/core/services/dbdeck_backend.dart';
import 'package:dbdeck/src/core/services/secret_vault.dart';
import 'package:dbdeck/src/core/theme/dbdeck_theme.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/connection_dialog.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/settings_dialog.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/sql_editor_pane.dart';
import 'package:dbdeck/src/features/workspace/services/code_input_formatters.dart';
import 'package:dbdeck/src/features/workspace/services/connection_uri_parser.dart';
import 'package:dbdeck/src/features/workspace/services/sql_formatter.dart';
import 'package:dbdeck/src/features/workspace/state/workspace_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryVault implements SecretVault {
  final Map<String, ConnectionSecrets> _map = {};

  @override
  Future<void> deleteSecrets(String connectionId) async {
    _map.remove(connectionId);
  }

  @override
  Future<ConnectionSecrets?> readSecrets(String connectionId) async {
    return _map[connectionId];
  }

  @override
  Future<void> writeSecrets(
    String connectionId,
    ConnectionSecrets secrets,
  ) async {
    _map[connectionId] = secrets;
  }
}

class _ResilientFakeBackend implements DbDeckBackend {
  int connectCount = 0;
  int disconnectCount = 0;
  int cancelCount = 0;
  bool failPing = false;
  bool hangDisconnect = false;
  bool failNextExecuteWithDrop = false;
  Completer<QueryResultModel>? pendingExecute;

  @override
  Future<void> initialize() async {}

  @override
  Future<ActiveSessionModel> connectDemoSqlite() async {
    connectCount++;
    return ActiveSessionModel(
      sessionId: 'sess_$connectCount',
      connectionId: 'demo',
      connectionName: 'Demo SQLite',
      engine: DbEngineKind.sqlite,
      environment: DbEnvironmentTag.local,
      accessMode: DbAccessMode.full,
      viaSshTunnel: false,
      supportsTransactions: true,
      supportsSavepoints: true,
      supportsCancel: true,
    );
  }

  @override
  Future<ActiveSessionModel> connectDatabase(ConnectionProfile profile) async {
    connectCount++;
    return ActiveSessionModel(
      sessionId: 'sess_$connectCount',
      connectionId: profile.id,
      connectionName: profile.name,
      engine: profile.engine,
      environment: profile.environment,
      accessMode: profile.accessMode,
      viaSshTunnel: profile.sshTunnel != null,
      supportsTransactions: true,
      supportsSavepoints: true,
      supportsCancel: true,
    );
  }

  @override
  Future<int> testConnection(ConnectionProfile profile) async => 5;

  @override
  Future<void> disconnectSession(String sessionId) async {
    disconnectCount++;
    if (hangDisconnect) {
      await Completer<void>().future;
    }
  }

  @override
  Future<int> pingSession(String sessionId) async {
    if (failPing) {
      throw Exception('SSH tunnel is no longer alive (mobile background drop)');
    }
    return 3;
  }

  @override
  Future<void> cancelQuery(String sessionId) async {
    cancelCount++;
    if (pendingExecute != null && !pendingExecute!.isCompleted) {
      pendingExecute!.completeError(Exception('Query interrupted'));
    }
  }

  @override
  Future<QueryResultModel> executeQuery({
    required String sessionId,
    required String sql,
    int maxRows = 500,
  }) async {
    if (failNextExecuteWithDrop) {
      failNextExecuteWithDrop = false;
      throw Exception('Connection reset by peer (broken pipe)');
    }
    if (pendingExecute != null) {
      return pendingExecute!.future;
    }
    return const QueryResultModel(
      isTabular: true,
      columns: [ColumnModel(name: 'id', dataType: 'INTEGER', nullable: false)],
      rows: [
        [CellModel(kind: 'int', displayText: '1', isNull: false)],
      ],
      truncated: false,
      affectedRows: 0,
      message: 'OK',
      elapsedMs: 4,
    );
  }

  @override
  Future<List<SchemaNodeModel>> listSchemaTree(String sessionId) async => const [];

  @override
  QuerySafetyModel analyzeQuerySafety({
    required String sql,
    required DbEngineKind engine,
  }) => const QuerySafetyModel(
    level: 'safe',
    isWrite: false,
    isDdlOrAdmin: false,
    statementCount: 1,
  );

  @override
  Future<TxStatusModel> getTransactionStatus(String sessionId) async =>
      const TxStatusModel();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('ConnectionUriParser', () {
    test('parses PostgreSQL URL with encoded credentials and sslmode', () {
      final parsed = ConnectionUriParser.parse(
        'postgresql://admin:p%40ss%3A123@db.prod.example.com:5433/orders_db?sslmode=verify-full',
      );
      expect(parsed.engine, DbEngineKind.postgres);
      expect(parsed.host, 'db.prod.example.com');
      expect(parsed.port, 5433);
      expect(parsed.database, 'orders_db');
      expect(parsed.username, 'admin');
      expect(parsed.password, 'p@ss:123');
      expect(parsed.sslMode, DbSslMode.verifyFull);
    });

    test('parses MySQL and MariaDB URLs with default ports', () {
      final my = ConnectionUriParser.parse('mysql://root:secret@127.0.0.1/shop');
      expect(my.engine, DbEngineKind.mysql);
      expect(my.port, 3306);
      expect(my.database, 'shop');

      final maria = ConnectionUriParser.parse(
        'mariadb://app:pw@db.internal:3307/analytics?ssl-mode=require',
      );
      expect(maria.engine, DbEngineKind.mariaDb);
      expect(maria.port, 3307);
      expect(maria.sslMode, DbSslMode.require);
    });

    test('parses MongoDB SRV and Redis TLS URLs', () {
      final mongo = ConnectionUriParser.parse(
        'mongodb+srv://atlasUser:atlasPass@cluster0.abcde.mongodb.net/crm',
      );
      expect(mongo.engine, DbEngineKind.mongoDb);
      expect(mongo.host, 'mongodb+srv://cluster0.abcde.mongodb.net');
      expect(mongo.username, 'atlasUser');
      expect(mongo.password, 'atlasPass');
      expect(mongo.database, 'crm');
      expect(mongo.sslMode, DbSslMode.require);

      final redis = ConnectionUriParser.parse(
        'rediss://:myToken@cache.upstash.io:6380/2',
      );
      expect(redis.engine, DbEngineKind.redis);
      expect(redis.host, 'cache.upstash.io');
      expect(redis.port, 6380);
      expect(redis.username, isNull);
      expect(redis.password, 'myToken');
      expect(redis.database, '2');
      expect(redis.sslMode, DbSslMode.require);
    });

    test('parses SQLite and DuckDB URIs and bare file paths', () {
      final sq = ConnectionUriParser.parse('sqlite:///C:/data/app.db');
      expect(sq.engine, DbEngineKind.sqlite);
      expect(sq.filePath, 'C:/data/app.db');
      expect(sq.isInMemory, isFalse);

      final duck = ConnectionUriParser.parse('duckdb://:memory:');
      expect(duck.engine, DbEngineKind.duckDb);
      expect(duck.isInMemory, isTrue);

      final bare = ConnectionUriParser.parse(r'F:\analytics\metrics.duckdb');
      expect(bare.engine, DbEngineKind.duckDb);
      expect(bare.filePath, r'F:\analytics\metrics.duckdb');
    });

    test('rejects invalid or unsupported schemes cleanly', () {
      expect(
        () => ConnectionUriParser.parse(''),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ConnectionUriParser.parse('http://example.com'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('SqlFormatter', () {
    test('formats compact SQL preserving strings, params, and comments', () {
      const raw =
          "select u.id, u.email, count(o.id) as total from users u left join orders o on o.user_id = u.id where u.status = 'select from' and o.total >= :min_total group by u.id order by total desc limit 25;";
      final formatted = SqlFormatter.format(raw);
      expect(formatted, contains('SELECT u.id,\n  u.email,\n  COUNT(o.id) AS total'));
      expect(formatted, contains('\nFROM users u'));
      expect(formatted, contains('\nLEFT JOIN orders o\n  ON o.user_id = u.id'));
      expect(formatted, contains("u.status = 'select from'"));
      expect(formatted, contains('o.total >= :min_total'));
      expect(formatted, contains('\nGROUP BY u.id'));
      expect(formatted, contains('\nORDER BY total DESC'));
      expect(formatted, contains('\nLIMIT 25;'));
    });

    test('formats MongoDB JSON query and Redis command verb', () {
      final mongo = SqlFormatter.format(
        'db.users.find({"active":true,"role":"admin"})',
        engine: DbEngineKind.mongoDb,
      );
      expect(mongo, contains('"active": true'));
      expect(mongo, contains('\n'));

      final redis = SqlFormatter.format(
        'hgetall user:42',
        engine: DbEngineKind.redis,
      );
      expect(redis, 'HGETALL user:42');
    });
  });

  group('Persistent query history, cancellation & auto-reconnect', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('persists query history across disconnect and fresh controller restart', () async {
      final store = ConnectionStore(secretVault: _InMemoryVault());
      final backend = _ResilientFakeBackend();
      final ctrl = WorkspaceController(backend: backend, connectionStore: store);
      await ctrl.bootstrap();
      await ctrl.connectDemoSqlite();
      ctrl.addNewTab(initialSql: 'SELECT 1;');
      await ctrl.runActiveQuery();

      expect(ctrl.queryHistory, hasLength(1));
      expect(ctrl.queryHistory.first.sql, 'SELECT 1;');
      expect(ctrl.queryHistory.first.engineName, 'SQLite');

      // Disconnect must NOT clear persistent history
      await ctrl.disconnect();
      expect(ctrl.queryHistory, hasLength(1));

      // Fresh controller loads persisted history from store
      final ctrl2 = WorkspaceController(backend: backend, connectionStore: store);
      await ctrl2.bootstrap();
      expect(ctrl2.queryHistory, hasLength(1));
      expect(ctrl2.queryHistory.first.sql, 'SELECT 1;');

      ctrl.dispose();
      ctrl2.dispose();
    });

    test('cancelActiveQuery invokes backend cancelQuery on in-flight query', () async {
      final store = ConnectionStore(secretVault: _InMemoryVault());
      final backend = _ResilientFakeBackend();
      final ctrl = WorkspaceController(backend: backend, connectionStore: store);
      await ctrl.bootstrap();
      await ctrl.connectDemoSqlite();
      ctrl.addNewTab(initialSql: 'SELECT pg_sleep(30);');

      backend.pendingExecute = Completer<QueryResultModel>();
      final runFuture = ctrl.runActiveQuery();
      expect(ctrl.activeTab!.isRunning, isTrue);

      await ctrl.cancelActiveQuery();
      await runFuture;

      expect(backend.cancelCount, 1);
      expect(ctrl.activeTab!.isRunning, isFalse);
      expect(ctrl.activeTab!.error, contains('Query interrupted'));
      ctrl.dispose();
    });

    test('checkSessionHealthOnResume reconnects dropped session preserving open tabs', () async {
      final store = ConnectionStore(secretVault: _InMemoryVault());
      final backend = _ResilientFakeBackend();
      final ctrl = WorkspaceController(backend: backend, connectionStore: store);
      await ctrl.bootstrap();
      await ctrl.connectProfile(
        const ConnectionProfile(
          id: 'prod_1',
          name: 'Prod PG',
          engine: DbEngineKind.postgres,
          host: '10.0.0.5',
          port: 5432,
        ),
      );
      ctrl.addNewTab(title: 'Revenue Report', initialSql: 'SELECT * FROM revenue;');
      final originalSessionId = ctrl.activeSession!.sessionId;

      // Simulate mobile wake after SSH/TCP drop
      backend.failPing = true;
      await ctrl.checkSessionHealthOnResume();

      expect(ctrl.activeSession!.sessionId, isNot(originalSessionId));
      expect(ctrl.connectionDropped, isFalse);
      expect(ctrl.tabs.any((t) => t.title == 'Revenue Report'), isTrue);
      expect(ctrl.activeTab!.sql, 'SELECT * FROM revenue;');

      // Simulate transport drop during query execution
      backend.failNextExecuteWithDrop = true;
      await ctrl.runActiveQuery();
      expect(ctrl.connectionDropped, isTrue);
      expect(ctrl.canReconnect, isTrue);

      ctrl.dispose();
    });

    testWidgets('SqlEditorPane shows Stop button when running and formats SQL on button tap', (tester) async {
      var cancelled = false;
      var latestSql = 'select id, name from users where active = 1';

      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.light(),
          home: Scaffold(
            body: SqlEditorPane(
              tabId: 'tab_1',
              sql: latestSql,
              isRunning: true,
              supportsCancel: true,
              onCancel: () => cancelled = true,
              safety: const QuerySafetyModel(
                level: 'safe',
                isWrite: false,
                isDdlOrAdmin: false,
                statementCount: 1,
              ),
              accessMode: DbAccessMode.full,
              isProduction: false,
              onChanged: (v) => latestSql = v,
              onRun: ({overrideSql}) {},
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('sql_stop_query_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sql_stop_query_btn')));
      expect(cancelled, isTrue);

      await tester.tap(find.byKey(const Key('sql_format_btn')));
      await tester.pump();
      expect(latestSql, contains('SELECT id,\n  name\nFROM users\nWHERE active = 1'));
    });

    testWidgets('ConnectionDialog Paste URL auto-fills fields and advances to Step 1', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.light(),
          home: Scaffold(
            body: ConnectionDialog(
              onTestConnection: (_) async => 10,
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('connection_paste_url_btn')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('paste_connection_url_field')),
        'postgres://alice:s3cr3t@pg.staging.local:5435/billing?sslmode=require',
      );
      await tester.tap(find.byKey(const Key('paste_connection_url_apply_btn')));
      await tester.pumpAndSettle();

      expect(find.text('New PostgreSQL Connection'), findsOneWidget);
      expect(find.text('pg.staging.local'), findsOneWidget);
      expect(find.text('5435'), findsOneWidget);
      expect(find.text('billing'), findsOneWidget);
      expect(find.text('alice'), findsOneWidget);
    });

    testWidgets('SettingsDialog updates and persists theme, font size, row limit, page size & auto-downgrade', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final store = ConnectionStore(secretVault: _InMemoryVault());
      final backend = _ResilientFakeBackend();
      final ctrl = WorkspaceController(backend: backend, connectionStore: store);
      await ctrl.bootstrap();

      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.light(),
          home: Scaffold(body: SettingsDialog(controller: ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Settings'), findsOneWidget);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(ctrl.themeMode, ThemeMode.dark);

      await tester.tap(find.text('Large (15)'));
      await tester.pumpAndSettle();
      expect(ctrl.editorFontSize, 15.0);

      await tester.scrollUntilVisible(
        find.text('https://github.com/vinrul/dbdeck'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('https://dbdeck.vinrul.my.id'), findsOneWidget);
      expect(find.text('https://dbdeck.vinrul.my.id/privacy/'), findsOneWidget);
      expect(find.text('https://github.com/vinrul/dbdeck'), findsOneWidget);

      await ctrl.setDefaultQueryRowLimit(1000);
      await ctrl.setGlobalDefaultPageSize(250);
      await ctrl.setDefaultAutoDowngradeMinutes(30);

      // Verify persistence across fresh controller instance
      final ctrl2 = WorkspaceController(backend: backend, connectionStore: store);
      await ctrl2.bootstrap();
      expect(ctrl2.themeMode, ThemeMode.dark);
      expect(ctrl2.editorFontSize, 15.0);
      expect(ctrl2.defaultQueryRowLimit, 1000);
      expect(ctrl2.defaultPageSize, 250);
      expect(ctrl2.defaultAutoDowngradeMinutes, 30);

      ctrl.dispose();
      ctrl2.dispose();
    });

    testWidgets('ConnectionDialog masks stored SSH Private Key by default when editing', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const secretPem =
          '-----BEGIN OPENSSH PRIVATE KEY-----\nSUPER_SECRET_ED25519_PAYLOAD\n-----END OPENSSH PRIVATE KEY-----';

      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.light(),
          home: Scaffold(
            body: ConnectionDialog(
              initialProfile: const ConnectionProfile(
                id: 'ssh_edit_1',
                name: 'Prod Bastion',
                engine: DbEngineKind.postgres,
                host: '10.0.0.10',
                port: 5432,
                sshTunnel: SshTunnelProfile(
                  host: 'bastion.example.com',
                  port: 22,
                  username: 'ops',
                  usePrivateKey: true,
                  privateKeyPem: secretPem,
                  privateKeyFileName: 'id_ed25519',
                ),
              ),
              onTestConnection: (_) async => 10,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('ssh_key_masked_card')),
        250,
        scrollable: find.byType(Scrollable).first,
      );

      // Stored PEM is NOT exposed on screen when editing
      expect(find.byKey(const Key('ssh_key_masked_card')), findsOneWidget);
      expect(find.textContaining('SUPER_SECRET_ED25519_PAYLOAD'), findsNothing);
      expect(find.textContaining('OpenSSH Private Key'), findsOneWidget);

      // Clicking Reveal exposes PEM; clicking Hide re-masks it
      await tester.ensureVisible(
        find.byKey(const Key('ssh_key_visibility_toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ssh_key_visibility_toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('SUPER_SECRET_ED25519_PAYLOAD'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('ssh_key_visibility_toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ssh_key_visibility_toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('SUPER_SECRET_ED25519_PAYLOAD'), findsNothing);
    });

    test('applyEditedActiveProfile supports Save Only metadata update and Save & Reconnect', () async {
      final store = ConnectionStore(secretVault: _InMemoryVault());
      final backend = _ResilientFakeBackend();
      final ctrl = WorkspaceController(backend: backend, connectionStore: store);
      await ctrl.bootstrap();

      const original = ConnectionProfile(
        id: 'edit_live_1',
        name: 'Dev Postgres',
        engine: DbEngineKind.postgres,
        environment: DbEnvironmentTag.development,
        host: '127.0.0.1',
        port: 5432,
        database: 'app_dev',
      );
      await ctrl.connectProfile(original);
      final firstSessionId = ctrl.activeSession!.sessionId;

      // 1. Save Only changing name/environment updates live session without reconnecting
      final renamed = original.copyWith(
        name: 'Staging Postgres',
        environment: DbEnvironmentTag.staging,
      );
      await ctrl.applyEditedActiveProfile(renamed, reconnect: false);
      expect(ctrl.activeSession!.sessionId, firstSessionId);
      expect(ctrl.activeSession!.connectionName, 'Staging Postgres');
      expect(ctrl.activeSession!.environment, DbEnvironmentTag.staging);
      expect(ctrl.statusMessage, 'Saved "Staging Postgres"');

      // 2. Save Only changing host notifies user to reconnect
      final hostChanged = renamed.copyWith(host: '10.0.0.99');
      await ctrl.applyEditedActiveProfile(hostChanged, reconnect: false);
      expect(ctrl.activeSession!.sessionId, firstSessionId);
      expect(ctrl.statusMessage, contains('Reconnect to apply'));

      // 3. Save & Reconnect restarts session cleanly
      await ctrl.applyEditedActiveProfile(hostChanged, reconnect: true);
      expect(ctrl.activeSession!.sessionId, isNot(firstSessionId));
      expect(ctrl.activeProfile!.host, '10.0.0.99');

      ctrl.dispose();
    });

    testWidgets('ConnectionDialog disables Save & Reconnect when transaction or staged edits are active', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.light(),
          home: Scaffold(
            body: ConnectionDialog(
              initialProfile: const ConnectionProfile(
                id: 'live_tx_1',
                name: 'Prod DB',
                engine: DbEngineKind.postgres,
                host: '10.0.0.5',
                port: 5432,
              ),
              isEditingActiveSession: true,
              hasActiveTransactionOrEdits: true,
              onTestConnection: (_) async => 10,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('active_session_edit_banner')), findsOneWidget);
      expect(find.textContaining('Active transaction or unsaved staged edits'), findsOneWidget);
      expect(find.text('Save Only'), findsOneWidget);
      expect(find.text('Save & Reconnect'), findsOneWidget);

      final reconnectBtn = tester.widget<FilledButton>(
        find.byKey(const Key('connection_save_connect_btn')),
      );
      expect(reconnectBtn.onPressed, isNull);

      final saveOnlyBtn = tester.widget<OutlinedButton>(
        find.byKey(const Key('connection_save_only_btn')),
      );
      expect(saveOnlyBtn.onPressed, isNotNull);
    });

    test('disconnectGracefullyForExit closes active session cleanly and respects timeout', () async {
      final store = ConnectionStore(secretVault: _InMemoryVault());
      final backend = _ResilientFakeBackend();
      final ctrl = WorkspaceController(backend: backend, connectionStore: store);
      await ctrl.bootstrap();

      await ctrl.connectDemoSqlite();
      expect(ctrl.activeSession, isNotNull);
      final beforeCount = backend.disconnectCount;

      await ctrl.disconnectGracefullyForExit();
      expect(ctrl.activeSession, isNull);
      expect(backend.disconnectCount, beforeCount + 1);

      // Calling again when already disconnected is a safe no-op
      await ctrl.disconnectGracefullyForExit();
      expect(backend.disconnectCount, beforeCount + 1);

      // Even if remote disconnect hangs, exit never blocks past timeout
      await ctrl.connectDemoSqlite();
      backend.hangDisconnect = true;
      await ctrl.disconnectGracefullyForExit(
        timeout: const Duration(milliseconds: 40),
      );
      expect(ctrl.activeSession, isNull);

      ctrl.dispose();
    });
  });

  group('iOS Smart Punctuation Normalization', () {
    test('normalizes curly single/double quotes and smart dashes with accurate caret offset', () {
      const formatter = CodeSmartPunctuationFormatter();

      const oldVal = TextEditingValue(
        text: 'SELECT * FROM personel WHERE nrp=',
        selection: TextSelection.collapsed(offset: 33),
      );
      const curlyInput = TextEditingValue(
        text: 'SELECT * FROM personel WHERE nrp=\u201885070008\u2019',
        selection: TextSelection.collapsed(offset: 43),
      );
      final normalized = formatter.formatEditUpdate(oldVal, curlyInput);
      expect(normalized.text, "SELECT * FROM personel WHERE nrp='85070008'");
      expect(normalized.selection, const TextSelection.collapsed(offset: 43));

      // Smart em-dash (from typing `--` on iOS) expands 1 -> 2 chars and shifts caret by +1
      const dashInput = TextEditingValue(
        text: 'SELECT 1 \u2014 comment',
        selection: TextSelection.collapsed(offset: 18),
      );
      final dashNormalized = formatter.formatEditUpdate(
        TextEditingValue.empty,
        dashInput,
      );
      expect(dashNormalized.text, 'SELECT 1 -- comment');
      expect(dashNormalized.selection, const TextSelection.collapsed(offset: 19));

      // JSON mode preserves em-dash in data while normalizing curly double quotes
      const jsonFormatter = CodeSmartPunctuationFormatter(
        normalizeSmartDashes: false,
      );
      const curlyJson = TextEditingValue(
        text: '{\u201cstatus\u201d: \u201cactive \u2014 ok\u201d}',
        selection: TextSelection.collapsed(offset: 25),
      );
      final jsonNormalized = jsonFormatter.formatEditUpdate(
        TextEditingValue.empty,
        curlyJson,
      );
      expect(jsonNormalized.text, '{"status": "active \u2014 ok"}');
      expect(jsonNormalized.selection, const TextSelection.collapsed(offset: 25));

      // Pure ASCII fast-path returns the exact same instance
      const plain = TextEditingValue(
        text: "SELECT 'ok'",
        selection: TextSelection.collapsed(offset: 11),
      );
      expect(identical(formatter.formatEditUpdate(oldVal, plain), plain), isTrue);
    });

    testWidgets('SqlEditorPane disables iOS smart punctuation and normalizes curly quotes', (
      tester,
    ) async {
      var latestSql = '';
      await tester.pumpWidget(
        MaterialApp(
          theme: DbDeckTheme.light(),
          home: Scaffold(
            body: SqlEditorPane(
              tabId: 't1',
              sql: '',
              isRunning: false,
              safety: const QuerySafetyModel(
                level: 'safe',
                isWrite: false,
                isDdlOrAdmin: false,
                statementCount: 1,
              ),
              accessMode: DbAccessMode.read,
              isProduction: false,
              onChanged: (v) => latestSql = v,
              onRun: ({overrideSql}) {},
            ),
          ),
        ),
      );

      final tf = tester.widget<TextField>(
        find.byKey(const Key('sql_editor_textfield')),
      );
      expect(tf.smartQuotesType, SmartQuotesType.disabled);
      expect(tf.smartDashesType, SmartDashesType.disabled);
      expect(tf.autocorrect, isFalse);
      expect(tf.enableSuggestions, isFalse);

      await tester.enterText(
        find.byKey(const Key('sql_editor_textfield')),
        'SELECT * FROM personel WHERE nrp=\u201885070008\u2019',
      );
      await tester.pump();

      expect(latestSql, "SELECT * FROM personel WHERE nrp='85070008'");
    });
  });
}
