import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/services/connection_store.dart';
import '../../../core/services/dbdeck_backend.dart';
import '../models/workspace_models.dart';
import '../presentation/widgets/ddl_sql_preview.dart';
import '../presentation/widgets/redis_workspace_pane.dart';
import '../services/query_edit_target.dart';

part 'workspace_controller_staging.dart';
part 'workspace_controller_ddl.dart';

/// Central state controller for the DBDeck tablet workspace.
class WorkspaceController extends ChangeNotifier {
  void _notify() => notifyListeners();
  WorkspaceController({
    required this.backend,
    ConnectionStore? connectionStore,
  }) : _store = connectionStore ?? ConnectionStore();

  final DbDeckBackend backend;
  final ConnectionStore _store;

  ThemeMode _themeMode = ThemeMode.light; // Light-first Clean Minimalist
  bool _isBootstrapping = false;
  bool _isConnecting = false;
  bool _sidebarVisible = true;
  String? _globalError;
  String? _statusMessage;

  List<ConnectionProfile> _savedProfiles = [];
  List<SavedQueryModel> _savedQueries = [];
  List<EnumTypeModel> _cachedPgEnums = [];
  ActiveSessionModel? _activeSession;
  ConnectionProfile? _activeProfile;
  bool _isDemoSession = false;
  bool _connectionDropped = false;
  bool _isReconnecting = false;
  List<SchemaNodeModel> _schemaTree = [];
  bool _loadingSchema = false;
  String _schemaFilter = '';

  int _defaultPageSize = 100;
  Map<String, int> _tablePageSizes = {};
  double _editorFontSize = 13.5;
  int _defaultQueryRowLimit = 500;
  int? _defaultAutoDowngradeMinutes = 15;

  final List<QueryTabModel> _tabs = [];
  int _activeTabIndex = 0;
  int _tabCounter = 1;
  int _newRowCounter = 1;
  final Map<String, Timer> _autoRefreshTimers = {};

  // DDL audit history / migration log for the current session
  final List<DdlHistoryEntry> _ddlHistory = [];
  int _ddlHistoryCounter = 1;

  // Read/Query execution history for the current session
  final List<QueryHistoryEntry> _queryHistory = [];
  int _queryHistoryCounter = 1;

  // Background column cache keyed by lowercase table name (for instant SQL autocomplete)
  final Map<String, List<TableColumnModel>> _tableColumnsCache = {};
  final Set<String> _prefetchingTables = {};

  // Production auto-downgrade idle timer (reverts Full/RW -> Read)
  Timer? _autoDowngradeTimer;
  int? _autoDowngradeMinutes;
  int? _autoDowngradeRemainingSeconds;

  InspectorCellSelection? _inspectorCell;
  bool _inspectorOpen = false;

  ThemeMode get themeMode => _themeMode;
  bool get isBootstrapping => _isBootstrapping;
  bool get isConnecting => _isConnecting;
  bool get sidebarVisible => _sidebarVisible;
  String? get globalError => _globalError;
  String? get statusMessage => _statusMessage;

  List<ConnectionProfile> get savedProfiles => List.unmodifiable(_savedProfiles);
  List<SavedQueryModel> get savedQueries => List.unmodifiable(_savedQueries);
  ActiveSessionModel? get activeSession => _activeSession;
  ConnectionProfile? get activeProfile => _activeProfile;
  bool get hasUnsavedSessionWork =>
      (_activeSession?.transaction.active ?? false) ||
      _tabs.any((t) => t.hasPendingChanges);
  bool get connectionDropped => _connectionDropped;
  bool get isReconnecting => _isReconnecting;
  bool get canReconnect =>
      _activeSession != null && (_activeProfile != null || _isDemoSession);
  List<SchemaNodeModel> get schemaTree => List.unmodifiable(_schemaTree);
  List<SchemaNodeModel> get availableTables {
    final tables = <SchemaNodeModel>[];
    void collect(List<SchemaNodeModel> nodes) {
      for (final node in nodes) {
        if (node.kind == 'table') {
          tables.add(node);
        }
        if (node.children.isNotEmpty) {
          collect(node.children);
        }
      }
    }

    collect(_schemaTree);
    return List.unmodifiable(tables);
  }
  bool get loadingSchema => _loadingSchema;
  String get schemaFilter => _schemaFilter;
  int get defaultPageSize => _defaultPageSize;
  int get savedTablePageSizeCount => _tablePageSizes.length;
  double get editorFontSize => _editorFontSize;
  int get defaultQueryRowLimit => _defaultQueryRowLimit;
  int? get defaultAutoDowngradeMinutes => _defaultAutoDowngradeMinutes;

  List<QueryTabModel> get tabs => List.unmodifiable(_tabs);
  int get activeTabIndex => _activeTabIndex;
  QueryTabModel? get activeTab =>
      (_tabs.isNotEmpty && _activeTabIndex >= 0 && _activeTabIndex < _tabs.length)
          ? _tabs[_activeTabIndex]
          : null;

  InspectorCellSelection? get inspectorCell => _inspectorCell;
  bool get inspectorOpen => _inspectorOpen;

  List<DdlHistoryEntry> get ddlHistory => List.unmodifiable(_ddlHistory);
  List<QueryHistoryEntry> get queryHistory => List.unmodifiable(_queryHistory);
  Map<String, List<TableColumnModel>> get tableColumnsCache =>
      Map.unmodifiable(_tableColumnsCache);
  int? get autoDowngradeMinutes => _autoDowngradeMinutes;
  int? get autoDowngradeRemainingSeconds => _autoDowngradeRemainingSeconds;

  List<String> get availableSchemas {
    final set = <String>{};
    for (final node in _schemaTree) {
      if (node.kind != 'schema' && node.kind != 'database') continue;
      final s = node.schema ?? node.name;
      if (s.trim().isNotEmpty) set.add(s);
    }
    return set.toList();
  }

  @override
  void dispose() {
    _cancelAllAutoRefreshTimers();
    _stopAutoDowngradeTimer();
    super.dispose();
  }

  /// Gracefully closes any active database session and SSH tunnel before the
  /// application exits (desktop close or mobile detached lifecycle), bounded by
  /// [timeout] so app shutdown can never hang on an unreachable remote host.
  Future<void> disconnectGracefullyForExit({
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    _cancelAllAutoRefreshTimers();
    _stopAutoDowngradeTimer();
    final session = _activeSession;
    if (session == null) return;
    _activeSession = null;
    try {
      await backend.disconnectSession(session.sessionId).timeout(timeout);
    } catch (_) {
      // Best-effort shutdown: never block app exit if remote host is unreachable.
    }
  }

  Future<void> bootstrap() async {
    _isBootstrapping = true;
    notifyListeners();
    try {
      await backend.initialize();
      _savedProfiles = await _store.loadProfiles();
      _savedQueries = await _store.loadSavedQueries();
      final persistedHistory = await _store.loadQueryHistory();
      _queryHistory
        ..clear()
        ..addAll(persistedHistory);
      _queryHistoryCounter = _queryHistory.length + 1;
      _defaultPageSize = await _store.loadDefaultPageSize();
      _tablePageSizes = await _store.loadTablePageSizes();
      _editorFontSize = await _store.loadEditorFontSize();
      _defaultQueryRowLimit = await _store.loadDefaultQueryRowLimit();
      _defaultAutoDowngradeMinutes =
          await _store.loadDefaultAutoDowngradeMinutes();
      final savedTheme = await _store.loadThemeMode();
      _themeMode = switch (savedTheme) {
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => ThemeMode.light,
      };
    } catch (e) {
      _globalError = 'Initialization error: $e';
    } finally {
      _isBootstrapping = false;
      notifyListeners();
    }
  }

  Future<void> toggleTheme() async {
    final next =
        _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    await setThemeMode(next);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    await _store.saveThemeMode(switch (mode) {
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
      ThemeMode.light => 'light',
    });
  }

  Future<void> setEditorFontSize(double size) async {
    final clamped = size.clamp(11.0, 20.0);
    _editorFontSize = clamped;
    notifyListeners();
    await _store.saveEditorFontSize(clamped);
  }

  Future<void> setDefaultQueryRowLimit(int limit) async {
    final clamped = limit.clamp(50, 10000);
    _defaultQueryRowLimit = clamped;
    notifyListeners();
    await _store.saveDefaultQueryRowLimit(clamped);
  }

  Future<void> setGlobalDefaultPageSize(int pageSize) async {
    final clamped = pageSize.clamp(10, 1000);
    _defaultPageSize = clamped;
    notifyListeners();
    await _store.saveDefaultPageSize(clamped);
  }

  Future<void> resetSavedTablePageSizes() async {
    _tablePageSizes = {};
    _statusMessage = 'Reset per-table page size overrides';
    notifyListeners();
    await _store.clearTablePageSizes();
  }

  Future<void> setDefaultAutoDowngradeMinutes(int? minutes) async {
    _defaultAutoDowngradeMinutes =
        (minutes == null || minutes <= 0) ? null : minutes;
    notifyListeners();
    await _store.saveDefaultAutoDowngradeMinutes(_defaultAutoDowngradeMinutes);
  }

  void toggleSidebar() {
    _sidebarVisible = !_sidebarVisible;
    notifyListeners();
  }

  void setSchemaFilter(String query) {
    _schemaFilter = query;
    notifyListeners();
  }

  void clearStatus() {
    _globalError = null;
    _statusMessage = null;
    notifyListeners();
  }

  Future<void> saveProfile(
    ConnectionProfile profile, {
    bool notifyUser = false,
  }) async {
    final idx = _savedProfiles.indexWhere((p) => p.id == profile.id);
    if (idx >= 0) {
      _savedProfiles = [
        ..._savedProfiles.sublist(0, idx),
        profile,
        ..._savedProfiles.sublist(idx + 1),
      ];
    } else {
      _savedProfiles = [..._savedProfiles, profile];
    }
    try {
      await _store.saveProfileWithSecrets(profile, _savedProfiles);
      if (notifyUser) {
        _statusMessage =
            profile.hasStoredCredentials
                ? 'Saved "${profile.name}" (credentials secured in OS Keychain/Keystore)'
                : 'Saved "${profile.name}"';
      }
    } catch (e) {
      _globalError = 'Failed to save credentials to OS secure storage: $e';
    }
    notifyListeners();
  }

  Future<void> deleteProfile(String id) async {
    _savedProfiles = _savedProfiles.where((p) => p.id != id).toList();
    notifyListeners();
    try {
      await _store.deleteProfileWithSecrets(id, _savedProfiles);
    } catch (e) {
      _globalError = 'Failed to remove credentials from OS secure storage: $e';
      notifyListeners();
    }
  }

  Future<int> testConnection(ConnectionProfile profile) {
    return backend.testConnection(profile);
  }

  Future<bool> connectDemoSqlite() async {
    _isConnecting = true;
    _globalError = null;
    notifyListeners();
    try {
      await _disconnectCurrentQuietly();
      final session = await backend.connectDemoSqlite();
      _activeProfile = null;
      _isDemoSession = true;
      _connectionDropped = false;
      await _activateSession(session, openFirstTable: true);
      _statusMessage = 'Connected to Demo SQLite workspace';
      return true;
    } catch (e) {
      _globalError = e.toString();
      return false;
    } finally {
      _isConnecting = false;
      notifyListeners();
    }
  }

  static bool connectionRequiresReconnect(
    ConnectionProfile before,
    ConnectionProfile after,
  ) {
    if (before.engine != after.engine ||
        before.host != after.host ||
        before.port != after.port ||
        before.database != after.database ||
        before.username != after.username ||
        before.password != after.password ||
        before.filePath != after.filePath ||
        before.sslMode != after.sslMode) {
      return true;
    }
    final bSsh = before.sshTunnel;
    final aSsh = after.sshTunnel;
    if ((bSsh == null) != (aSsh == null)) return true;
    if (bSsh != null && aSsh != null) {
      return bSsh.host != aSsh.host ||
          bSsh.port != aSsh.port ||
          bSsh.username != aSsh.username ||
          bSsh.usePrivateKey != aSsh.usePrivateKey ||
          bSsh.password != aSsh.password ||
          bSsh.privateKeyPem != aSsh.privateKeyPem ||
          bSsh.passphrase != aSsh.passphrase ||
          bSsh.expectedHostFingerprint != aSsh.expectedHostFingerprint ||
          bSsh.keepaliveSecs != aSsh.keepaliveSecs;
    }
    return false;
  }

  /// Applies edits made to the currently connected profile.
  /// - `reconnect: true` cleanly disconnects the live session and reconnects with the updated config.
  /// - `reconnect: false` persists changes and refreshes live display metadata (name/environment)
  ///   without disrupting the current socket/transaction.
  Future<bool> applyEditedActiveProfile(
    ConnectionProfile updated, {
    required bool reconnect,
  }) async {
    final previous = _activeProfile;
    if (reconnect) {
      return connectProfile(updated, saveToLibrary: true);
    }

    await saveProfile(updated);
    _activeProfile = updated;
    if (_activeSession != null) {
      _activeSession = _activeSession!.copyWith(
        connectionName: updated.name,
        environment: updated.environment,
      );
    }

    final needsReconnect =
        previous != null && connectionRequiresReconnect(previous, updated);
    _statusMessage =
        needsReconnect
            ? 'Saved "${updated.name}". Reconnect to apply network or credential changes.'
            : 'Saved "${updated.name}"';
    notifyListeners();
    return true;
  }

  Future<bool> connectProfile(
    ConnectionProfile profile, {
    bool saveToLibrary = true,
  }) async {
    _isConnecting = true;
    _globalError = null;
    notifyListeners();
    try {
      await _disconnectCurrentQuietly();
      final session = await backend.connectDatabase(profile);
      _activeProfile = profile;
      _isDemoSession = false;
      _connectionDropped = false;
      if (saveToLibrary) {
        await saveProfile(profile);
      }
      await _activateSession(session, openFirstTable: false);
      _statusMessage =
          session.viaSshTunnel
              ? 'Connected to ${session.connectionName} via SSH Tunnel'
              : 'Connected to ${session.connectionName}';
      return true;
    } catch (e) {
      _globalError = e.toString();
      return false;
    } finally {
      _isConnecting = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    _cancelAllAutoRefreshTimers();
    _stopAutoDowngradeTimer();
    await _disconnectCurrentQuietly();
    _activeSession = null;
    _activeProfile = null;
    _isDemoSession = false;
    _connectionDropped = false;
    _schemaTree = [];
    _cachedPgEnums = [];
    _tabs.clear();
    _ddlHistory.clear();
    _tableColumnsCache.clear();
    _prefetchingTables.clear();
    _activeTabIndex = 0;
    _inspectorCell = null;
    _inspectorOpen = false;
    _statusMessage = 'Session disconnected';
    notifyListeners();
  }

  /// Checks whether the active database session (and SSH tunnel, if any) is still
  /// responsive when returning from mobile/tablet background or sleep. If dropped,
  /// automatically reconnects in place while keeping open tabs intact.
  Future<void> checkSessionHealthOnResume() async {
    final session = _activeSession;
    if (session == null || _isConnecting || _isReconnecting) return;
    try {
      await backend.pingSession(session.sessionId);
      if (_connectionDropped) {
        _connectionDropped = false;
        notifyListeners();
      }
    } catch (_) {
      _connectionDropped = true;
      notifyListeners();
      if (canReconnect) {
        await reconnectActiveSession(silentIfFailed: false);
      }
    }
  }

  /// Reconnects the active profile (or Demo SQLite) in place without closing open
  /// query/table tabs, restoring the live session after a network or SSH tunnel drop.
  Future<bool> reconnectActiveSession({bool silentIfFailed = false}) async {
    if (!canReconnect || _isReconnecting) return false;
    final previousSession = _activeSession;
    _isReconnecting = true;
    _globalError = null;
    _statusMessage = 'Reconnecting to ${previousSession?.connectionName ?? 'database'}...';
    notifyListeners();

    try {
      await _disconnectCurrentQuietly();
      final ActiveSessionModel nextSession;
      if (_isDemoSession) {
        nextSession = await backend.connectDemoSqlite();
      } else {
        final profile = _activeProfile!;
        final effectiveProfile =
            previousSession != null
                ? profile.copyWith(accessMode: previousSession.accessMode)
                : profile;
        nextSession = await backend.connectDatabase(effectiveProfile);
      }
      _activeSession = nextSession;
      _connectionDropped = false;
      _statusMessage =
          nextSession.viaSshTunnel
              ? 'Reconnected to ${nextSession.connectionName} via SSH Tunnel'
              : 'Reconnected to ${nextSession.connectionName}';
      await refreshSchema();
      notifyListeners();
      return true;
    } catch (e) {
      _connectionDropped = true;
      if (!silentIfFailed) {
        _globalError = 'Reconnect failed: $e';
      }
      _statusMessage = null;
      notifyListeners();
      return false;
    } finally {
      _isReconnecting = false;
      notifyListeners();
    }
  }

  static bool looksLikeTransportDrop(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('broken pipe') ||
        msg.contains('connection reset') ||
        msg.contains('connection refused') ||
        msg.contains('connection closed') ||
        msg.contains('session is closed') ||
        msg.contains('ssh tunnel is no longer alive') ||
        msg.contains('unexpected eof') ||
        msg.contains('connection timed out') ||
        msg.contains('channel closed') ||
        msg.contains('transport error');
  }

  Future<void> refreshSchema() async {
    final session = _activeSession;
    if (session == null) return;
    _loadingSchema = true;
    notifyListeners();
    try {
      _schemaTree = await backend.listSchemaTree(session.sessionId);
      if (session.engine == DbEngineKind.postgres) {
        try {
          final objs = await backend.listDatabaseObjects(session.sessionId);
          _cachedPgEnums = objs.enums;
        } catch (_) {}
      }
    } catch (e) {
      _globalError = 'Schema refresh failed: $e';
    } finally {
      _loadingSchema = false;
      notifyListeners();
    }
  }

  void _cacheTableColumns(String table, List<TableColumnModel> columns) {
    final key = table.trim().toLowerCase();
    if (key.isEmpty || columns.isEmpty) return;
    _tableColumnsCache[key] = List.unmodifiable(columns);
  }

  /// Lazily fetches column metadata for a table referenced in the SQL Editor
  /// (e.g. after `FROM personel`) so column autocomplete populates automatically.
  Future<void> prefetchColumnsForAutocomplete(String tableName) async {
    final session = _activeSession;
    final key = tableName.trim().toLowerCase();
    if (session == null ||
        key.isEmpty ||
        _tableColumnsCache.containsKey(key) ||
        _prefetchingTables.contains(key)) {
      return;
    }

    SchemaNodeModel? matched;
    void findNode(List<SchemaNodeModel> nodes) {
      for (final n in nodes) {
        if ((n.kind == 'table' ||
                n.kind == 'view' ||
                n.kind == 'materialized_view') &&
            n.name.toLowerCase() == key) {
          matched = n;
          return;
        }
        if (n.children.isNotEmpty) findNode(n.children);
        if (matched != null) return;
      }
    }

    findNode(_schemaTree);
    if (matched == null) return;

    _prefetchingTables.add(key);
    try {
      final details = await backend.describeTable(
        sessionId: session.sessionId,
        schema: matched!.schema,
        table: matched!.name,
      );
      _cacheTableColumns(matched!.name, details.columns);
      notifyListeners();
    } catch (_) {
      // Non-fatal background autocomplete hint
    } finally {
      _prefetchingTables.remove(key);
    }
  }

  Future<List<TableColumnModel>> loadColumnsForTable({
    String? schema,
    required String table,
  }) async {
    final session = _activeSession;
    if (session == null) return const [];
    final details = await backend.describeTable(
      sessionId: session.sessionId,
      schema: schema,
      table: table,
    );
    _cacheTableColumns(table, details.columns);
    return details.columns;
  }

  Future<void> pingActiveSession() async {
    final session = _activeSession;
    if (session == null) return;
    try {
      final ms = await backend.pingSession(session.sessionId);
      _statusMessage = 'Ping OK (${ms}ms)';
    } catch (e) {
      _globalError = 'Connection check failed: $e';
    }
    notifyListeners();
  }

  Future<bool> changeActiveAccessMode(
    DbAccessMode mode, {
    int? autoDowngradeMinutes,
  }) async {
    final session = _activeSession;
    if (session == null || session.accessMode == mode) return false;
    _globalError = null;
    try {
      final updated = await backend.setSessionAccessMode(
        sessionId: session.sessionId,
        mode: mode,
      );
      _activeSession = session.copyWith(accessMode: updated);
      if (updated == DbAccessMode.read) {
        _stopAutoDowngradeTimer();
        // Clear any pending staged edits if user explicitly downgraded to Read.
        for (final t in _tabs) {
          t.clearStagedChanges();
        }
      } else if (autoDowngradeMinutes != null && autoDowngradeMinutes > 0) {
        _startAutoDowngradeTimer(autoDowngradeMinutes);
      } else if (session.environment != DbEnvironmentTag.production) {
        _stopAutoDowngradeTimer();
      }
      _statusMessage =
          (updated != DbAccessMode.read && _autoDowngradeMinutes != null)
              ? 'Session switched to ${updated.label} (auto-reverts to Read after ${_autoDowngradeMinutes}m idle)'
              : 'Session access mode switched to ${updated.label} (active session only)';
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = e.toString();
      notifyListeners();
      return false;
    }
  }

  void _startAutoDowngradeTimer(int minutes) {
    _stopAutoDowngradeTimer();
    _autoDowngradeMinutes = minutes;
    _autoDowngradeRemainingSeconds = minutes * 60;
    _autoDowngradeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final rem = _autoDowngradeRemainingSeconds;
      if (rem == null) return;
      if (rem <= 1) {
        _stopAutoDowngradeTimer();
        _triggerAutoDowngradeToRead();
      } else {
        _autoDowngradeRemainingSeconds = rem - 1;
        notifyListeners();
      }
    });
  }

  void _stopAutoDowngradeTimer() {
    _autoDowngradeTimer?.cancel();
    _autoDowngradeTimer = null;
    _autoDowngradeMinutes = null;
    _autoDowngradeRemainingSeconds = null;
  }

  void touchSessionActivity() {
    if (_autoDowngradeMinutes != null && _autoDowngradeTimer != null) {
      _autoDowngradeRemainingSeconds = _autoDowngradeMinutes! * 60;
    }
  }

  Future<void> _triggerAutoDowngradeToRead() async {
    final session = _activeSession;
    if (session == null || session.accessMode == DbAccessMode.read) return;
    try {
      final updated = await backend.setSessionAccessMode(
        sessionId: session.sessionId,
        mode: DbAccessMode.read,
      );
      _activeSession = session.copyWith(accessMode: updated);
      for (final t in _tabs) {
        t.clearStagedChanges();
      }
      _statusMessage =
          'Production safety: auto-downgraded back to Read mode after idle timeout';
    } catch (e) {
      _globalError = 'Auto-downgrade failed: $e';
    }
    notifyListeners();
  }

  void _recordDdl(String action, String sql, {String? target}) {
    final session = _activeSession;
    if (session == null || sql.trim().isEmpty) return;
    touchSessionActivity();
    _ddlHistory.insert(
      0,
      DdlHistoryEntry(
        id: 'ddl_${_ddlHistoryCounter++}',
        timestamp: DateTime.now(),
        engine: session.engine,
        action: action,
        target: target,
        sql: sql.trim().endsWith(';') ? sql.trim() : '${sql.trim()};',
      ),
    );
  }

  void clearDdlHistory() {
    _ddlHistory.clear();
    notifyListeners();
  }

  String exportDdlMigrationScript() {
    if (_ddlHistory.isEmpty) return '-- No DDL statements recorded yet.\n';
    final session = _activeSession;
    final buf =
        StringBuffer()
          ..writeln('-- DBDeck Migration Script')
          ..writeln(
            '-- Connection: ${session?.connectionName ?? "Unknown"} (${session?.engine.label ?? ""})',
          )
          ..writeln('-- Generated: ${DateTime.now().toIso8601String()}')
          ..writeln();
    for (final entry in _ddlHistory.reversed) {
      buf.writeln(
        '-- [${entry.timestamp.toIso8601String()}] ${entry.action}${entry.target != null ? " (${entry.target})" : ""}',
      );
      buf.writeln(entry.sql);
      buf.writeln();
    }
    return buf.toString();
  }

  void addNewTab({String? title, String? initialSql}) {
    final id = 'tab_${_tabCounter++}';
    final tab = QueryTabModel(
      id: id,
      title: title ?? 'Query ${_tabs.length + 1}',
      sql: initialSql ?? '',
      pageSize: _defaultPageSize,
    );
    _tabs.add(tab);
    _activeTabIndex = _tabs.length - 1;
    notifyListeners();
  }

  Future<void> saveQuerySnippet({
    String? id,
    required String title,
    required String sql,
  }) async {
    final trimmedTitle = title.trim();
    final trimmedSql = sql.trim();
    if (trimmedTitle.isEmpty || trimmedSql.isEmpty) return;
    final item = SavedQueryModel(
      id: id ?? 'sq_${DateTime.now().millisecondsSinceEpoch}',
      title: trimmedTitle,
      sql: trimmedSql,
      engineHint: _activeSession?.engine.name,
      updatedAtIso: DateTime.now().toIso8601String(),
    );
    final idx = _savedQueries.indexWhere((q) => q.id == item.id);
    if (idx >= 0) {
      _savedQueries = [
        ..._savedQueries.sublist(0, idx),
        item,
        ..._savedQueries.sublist(idx + 1),
      ];
    } else {
      _savedQueries = [item, ..._savedQueries];
    }
    await _store.saveSavedQueries(_savedQueries);
    _statusMessage = 'Saved query snippet "$trimmedTitle"';
    notifyListeners();
  }

  Future<void> deleteQuerySnippet(String id) async {
    _savedQueries = _savedQueries.where((q) => q.id != id).toList();
    await _store.saveSavedQueries(_savedQueries);
    notifyListeners();
  }

  /// Resolves valid ENUM options for a given column data type (MySQL `enum('a','b')`
  /// or cached PostgreSQL custom ENUM types).
  List<String> enumValuesForColumnType(String dataType) {
    final trimmed = dataType.trim();
    final lower = trimmed.toLowerCase();
    // MySQL / MariaDB inline enum('a','b','c')
    if (lower.startsWith('enum(') && trimmed.endsWith(')')) {
      final inner = trimmed.substring(5, trimmed.length - 1);
      final matches = RegExp(r"'((?:[^']|'')*)'").allMatches(inner);
      return matches.map((m) => m.group(1)!.replaceAll("''", "'")).toList();
    }
    // PostgreSQL custom ENUM type lookup
    for (final e in _cachedPgEnums) {
      if (e.name.toLowerCase() == lower ||
          '${e.schema?.toLowerCase()}.${e.name.toLowerCase()}' == lower) {
        return e.values;
      }
    }
    return const [];
  }

  void selectTab(int index) {
    if (index >= 0 && index < _tabs.length) {
      _activeTabIndex = index;
      notifyListeners();
    }
  }

  void closeTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    final removed = _tabs.removeAt(index);
    _cancelAutoRefreshForTab(removed.id);
    if (_tabs.isEmpty) {
      _activeTabIndex = 0;
      _inspectorCell = null;
      _inspectorOpen = false;
    } else if (_activeTabIndex >= _tabs.length) {
      _activeTabIndex = _tabs.length - 1;
    }
    notifyListeners();
  }

  void updateActiveSql(String sql) {
    final tab = activeTab;
    if (tab == null) return;
    tab.sql = sql;
    notifyListeners();
  }

  void setActiveResultView(WorkspaceResultView view) {
    final tab = activeTab;
    if (tab == null) return;
    tab.resultView = view;
    notifyListeners();
  }

  QuerySafetyModel analyzeActiveSql() {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || tab.sql.trim().isEmpty) {
      return const QuerySafetyModel(
        level: 'safe',
        isWrite: false,
        statementCount: 0,
      );
    }
    return backend.analyzeQuerySafety(sql: tab.sql, engine: session.engine);
  }

  Future<void> openTable(SchemaNodeModel node) async {
    final session = _activeSession;
    if (session == null) return;

    final existingIdx = _tabs.indexWhere(
      (t) => t.selectedTable == node.name && t.selectedSchema == node.schema,
    );

    QueryTabModel tab;
    if (existingIdx >= 0) {
      _activeTabIndex = existingIdx;
      tab = _tabs[existingIdx];
    } else {
      final tableKey = '${node.schema ?? ''}.${node.name}';
      final initialLimit = _tablePageSizes[tableKey] ?? _defaultPageSize;
      tab = QueryTabModel(
        id: 'tab_${_tabCounter++}',
        title: node.name,
        sql: '',
        selectedSchema: node.schema,
        selectedTable: node.name,
        selectedObjectKind: node.kind,
        pageSize: initialLimit,
      );
      _tabs.add(tab);
      _activeTabIndex = _tabs.length - 1;
    }

    await _loadTableTab(tab, includeDetails: true);
  }

  Future<void> refreshActiveTable({bool silent = false}) async {
    final tab = activeTab;
    if (tab == null) return;
    if (tab.isTableTab) {
      await _loadTableTab(tab, includeDetails: !silent, silent: silent);
    } else if (tab.sql.trim().isEmpty) {
      // Custom SQL tab with empty editor: Refresh resets the grid cleanly
      tab.result = null;
      tab.executedSql = null;
      tab.queryEditTarget = null;
      tab.queryEditReadOnlyReason = null;
      tab.tableDetails = null;
      tab.error = null;
      tab.totalRows = null;
      tab.selectedRowIndex = null;
      tab.checkedRowIndices.clear();
      tab.resultView = WorkspaceResultView.data;
      _inspectorCell = null;
      _inspectorOpen = false;
      _statusMessage = 'Query result cleared';
      notifyListeners();
    } else {
      await runActiveQuery();
    }
  }

  Future<void> _loadTableTab(
    QueryTabModel tab, {
    bool includeDetails = false,
    bool silent = false,
  }) async {
    final session = _activeSession;
    if (session == null || !tab.isTableTab) return;

    if (!silent) {
      tab.isRunning = true;
      tab.error = null;
      notifyListeners();
    }

    try {
      final offset = (tab.currentPage - 1) * tab.pageSize;
      final page = await backend.queryTablePage(
        sessionId: session.sessionId,
        schema: tab.selectedSchema,
        table: tab.selectedTable!,
        limit: tab.pageSize,
        offset: offset,
        sort: tab.sort,
        filters: tab.filters,
      );
      tab.result = page.result;
      tab.totalRows = page.totalRows;
      tab.executedSql = page.executedSql;
      if (tab.sql.trim().isEmpty || tab.sql == tab.executedSql || !silent) {
        tab.sql =
            session.engine.isSql ? '${page.executedSql};' : page.executedSql;
      }
      if (includeDetails || tab.tableDetails == null) {
        tab.tableDetails = await backend.describeTable(
          sessionId: session.sessionId,
          schema: tab.selectedSchema,
          table: tab.selectedTable!,
        );
        _cacheTableColumns(tab.selectedTable!, tab.tableDetails!.columns);
      }
      await _syncTransactionStatus();
    } catch (e) {
      tab.error = e.toString();
    } finally {
      tab.isRunning = false;
      notifyListeners();
    }
  }



  // --- Raw SQL Query Execution & Session Transactions ---

  Future<void> runActiveQuery({String? overrideSql}) async {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null) return;

    final query = (overrideSql ?? tab.sql).trim();
    if (query.isEmpty) return;

    tab.isRunning = true;
    tab.error = null;
    if (!tab.isTableTab) {
      tab.clearStagedChanges();
      tab.selectedRowIndex = null;
      tab.queryEditTarget = null;
      tab.queryEditReadOnlyReason = null;
    }
    notifyListeners();

    try {
      final res = await backend.executeQuery(
        sessionId: session.sessionId,
        sql: query,
        maxRows: _defaultQueryRowLimit,
      );
      tab.result = res;
      tab.executedSql = query;
      tab.resultView = WorkspaceResultView.data;
      if (!tab.isTableTab) {
        await _resolveEditableTargetForCustomQuery(
          session: session,
          tab: tab,
          query: query,
          result: res,
        );
      }
      touchSessionActivity();
      _connectionDropped = false;
      _recordQueryHistory(
        session: session,
        sql: query,
        elapsedMs: res.elapsedMs,
        rowCount: res.isTabular ? res.rows.length : res.affectedRows,
      );
      await _syncTransactionStatus();

      final safety = backend.analyzeQuerySafety(
        sql: query,
        engine: session.engine,
      );
      if (safety.isDdlOrAdmin) {
        _recordDdl('SQL Console DDL', query);
      }
      if (safety.isWrite) {
        await refreshSchema();
      }
    } catch (e) {
      tab.error = e.toString();
      if (looksLikeTransportDrop(e)) {
        _connectionDropped = true;
        _globalError = 'Connection interrupted: $e';
      }
      _recordQueryHistory(
        session: session,
        sql: query,
        elapsedMs: 0,
        error: e.toString(),
      );
    } finally {
      tab.isRunning = false;
      notifyListeners();
    }
  }

  Future<void> _resolveEditableTargetForCustomQuery({
    required ActiveSessionModel session,
    required QueryTabModel tab,
    required String query,
    required QueryResultModel result,
  }) async {
    final resolution = resolveCustomQueryEditTarget(
      engine: session.engine,
      query: query,
      result: result,
      schemaTree: _schemaTree,
      activeSchema: tab.selectedSchema,
    );

    if (!resolution.isEditable || resolution.target == null) {
      tab.queryEditTarget = null;
      tab.queryEditReadOnlyReason = resolution.readOnlyReason;
      tab.tableDetails = null;
      return;
    }

    var target = resolution.target!;
    tab.queryEditReadOnlyReason = null;

    if (target.kind == QueryEditTargetKind.sqlTable) {
      try {
        final details = await backend.describeTable(
          sessionId: session.sessionId,
          schema: target.schema,
          table: target.targetName,
        );
        tab.tableDetails = details;
        _cacheTableColumns(details.name, details.columns);
        final realCols =
            details.columns.map((c) => c.name.toLowerCase()).toSet();
        final pkCols =
            details.columns
                .where((c) => c.isPrimaryKey)
                .map((c) => c.name)
                .toList();
        target = target.copyWith(
          editableColumns: realCols.isNotEmpty ? realCols : null,
          primaryKeyColumns: pkCols,
        );
      } catch (_) {
        tab.tableDetails = null;
      }
    } else {
      tab.tableDetails = null;
    }

    tab.queryEditTarget = target;
  }

  Future<void> beginTransaction(DbIsolationLevel isolation) async {
    final session = _activeSession;
    if (session == null) return;
    try {
      final tx = await backend.beginTransaction(
        sessionId: session.sessionId,
        isolation: isolation,
      );
      _activeSession = session.copyWith(transaction: tx);
      _statusMessage = 'Transaction started (${isolation.label})';
    } catch (e) {
      _globalError = e.toString();
    }
    notifyListeners();
  }

  Future<void> commitTransaction() async {
    final session = _activeSession;
    if (session == null) return;
    try {
      final tx = await backend.commitTransaction(session.sessionId);
      _activeSession = session.copyWith(transaction: tx);
      _statusMessage = 'Transaction committed';
      await refreshSchema();
    } catch (e) {
      _globalError = e.toString();
    }
    notifyListeners();
  }

  Future<void> rollbackTransaction() async {
    final session = _activeSession;
    if (session == null) return;
    try {
      final tx = await backend.rollbackTransaction(session.sessionId);
      _activeSession = session.copyWith(transaction: tx);
      _statusMessage = 'Transaction rolled back';
      await refreshSchema();
    } catch (e) {
      _globalError = e.toString();
    }
    notifyListeners();
  }

  Future<void> createSavepoint(String name) async {
    final session = _activeSession;
    if (session == null) return;
    try {
      final tx = await backend.createSavepoint(
        sessionId: session.sessionId,
        name: name,
      );
      _activeSession = session.copyWith(transaction: tx);
      _statusMessage = 'Savepoint "$name" created';
    } catch (e) {
      _globalError = e.toString();
    }
    notifyListeners();
  }

  Future<void> rollbackToSavepoint(String name) async {
    final session = _activeSession;
    if (session == null) return;
    try {
      final tx = await backend.rollbackToSavepoint(
        sessionId: session.sessionId,
        name: name,
      );
      _activeSession = session.copyWith(transaction: tx);
      _statusMessage = 'Rolled back to savepoint "$name"';
    } catch (e) {
      _globalError = e.toString();
    }
    notifyListeners();
  }

  void inspectCell(InspectorCellSelection selection) {
    _inspectorCell = selection;
    _inspectorOpen = true;
    notifyListeners();
  }

  void closeInspector() {
    _inspectorOpen = false;
    notifyListeners();
  }

  Future<void> _activateSession(
    ActiveSessionModel session, {
    bool openFirstTable = false,
  }) async {
    _cancelAllAutoRefreshTimers();
    _activeSession = session;
    _tabs.clear();
    _activeTabIndex = 0;
    _inspectorCell = null;
    _inspectorOpen = false;

    await refreshSchema();

    if (!openFirstTable) {
      // Leave tabs empty so the lightweight Connected Workspace Overview is shown
      // without firing unnecessary SELECT * / COUNT(*) queries on connect.
      return;
    }

    SchemaNodeModel? firstTable;
    for (final root in _schemaTree) {
      for (final child in root.children) {
        if (child.kind == 'table' || child.kind == 'view') {
          firstTable = child;
          break;
        }
      }
      if (firstTable != null) break;
    }

    if (firstTable != null) {
      await openTable(firstTable);
    } else {
      addNewTab(title: 'Console 1', initialSql: 'SELECT 1 AS ok;');
    }
  }

  Future<void> _syncTransactionStatus() async {
    final session = _activeSession;
    if (session == null) return;
    try {
      final tx = await backend.getTransactionStatus(session.sessionId);
      _activeSession = session.copyWith(transaction: tx);
    } catch (_) {}
  }

  Future<void> _disconnectCurrentQuietly() async {
    final current = _activeSession;
    if (current == null) return;
    try {
      await backend.disconnectSession(current.sessionId);
    } catch (_) {}
  }

  void _cancelAutoRefreshForTab(String tabId) {
    _autoRefreshTimers.remove(tabId)?.cancel();
  }

  void _cancelAllAutoRefreshTimers() {
    for (final timer in _autoRefreshTimers.values) {
      timer.cancel();
    }
    _autoRefreshTimers.clear();
  }
}
