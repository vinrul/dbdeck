import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/services/connection_store.dart';
import '../../../core/services/dbdeck_backend.dart';
import '../models/workspace_models.dart';
import '../presentation/widgets/ddl_sql_preview.dart';
import '../presentation/widgets/redis_workspace_pane.dart';
import '../services/query_edit_target.dart';

/// Central state controller for the DBDeck tablet workspace.
class WorkspaceController extends ChangeNotifier {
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
  List<SchemaNodeModel> _schemaTree = [];
  bool _loadingSchema = false;
  String _schemaFilter = '';

  int _defaultPageSize = 100;
  Map<String, int> _tablePageSizes = {};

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

  Future<void> bootstrap() async {
    _isBootstrapping = true;
    notifyListeners();
    try {
      await backend.initialize();
      _savedProfiles = await _store.loadProfiles();
      _savedQueries = await _store.loadSavedQueries();
      _defaultPageSize = await _store.loadDefaultPageSize();
      _tablePageSizes = await _store.loadTablePageSizes();
      final savedTheme = await _store.loadThemeMode();
      _themeMode = savedTheme == 'dark' ? ThemeMode.dark : ThemeMode.light;
    } catch (e) {
      _globalError = 'Initialization error: $e';
    } finally {
      _isBootstrapping = false;
      notifyListeners();
    }
  }

  Future<void> toggleTheme() async {
    _themeMode =
        _themeMode == ThemeMode.light ? ThemeMode.dark : ThemeMode.light;
    notifyListeners();
    await _store.saveThemeMode(
      _themeMode == ThemeMode.dark ? 'dark' : 'light',
    );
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
    _schemaTree = [];
    _cachedPgEnums = [];
    _tabs.clear();
    _ddlHistory.clear();
    _queryHistory.clear();
    _tableColumnsCache.clear();
    _prefetchingTables.clear();
    _activeTabIndex = 0;
    _inspectorCell = null;
    _inspectorOpen = false;
    _statusMessage = 'Session disconnected';
    notifyListeners();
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

  // --- Pagination, Sorting, Filtering & Auto-Refresh ---

  Future<void> goToPage(int page) async {
    final tab = activeTab;
    if (tab == null || !tab.isTableTab) return;
    final clamped = page.clamp(1, tab.totalPages);
    if (clamped == tab.currentPage) return;
    tab.currentPage = clamped;
    tab.selectedRowIndex = null;
    await _loadTableTab(tab);
  }

  Future<void> setPageSize(
    int newSize, {
    bool setGlobalDefault = false,
    bool setTableDefault = false,
  }) async {
    final tab = activeTab;
    if (tab == null || newSize < 1) return;
    final safeSize = newSize.clamp(1, 10000);
    tab.pageSize = safeSize;
    tab.currentPage = 1;
    tab.selectedRowIndex = null;

    if (setGlobalDefault) {
      _defaultPageSize = safeSize;
      await _store.saveDefaultPageSize(safeSize);
    }
    if (setTableDefault && tab.isTableTab) {
      _tablePageSizes[tab.tableKey] = safeSize;
      await _store.saveTablePageSize(tab.tableKey, safeSize);
    }

    if (tab.isTableTab) {
      await _loadTableTab(tab);
    } else {
      notifyListeners();
    }
  }

  Future<void> toggleColumnSort(String columnName) async {
    final tab = activeTab;
    if (tab == null || !tab.isTableTab) return;

    final current = tab.sort;
    if (current == null || current.column != columnName) {
      tab.sort = TableSortModel(column: columnName, ascending: true);
    } else if (current.ascending) {
      tab.sort = TableSortModel(column: columnName, ascending: false);
    } else {
      tab.sort = null;
    }
    tab.currentPage = 1;
    await _loadTableTab(tab);
  }

  Future<void> applyColumnFilter(TableFilterModel filter) async {
    final tab = activeTab;
    if (tab == null || !tab.isTableTab) return;
    tab.filters.removeWhere((f) => f.column == filter.column);
    tab.filters.add(filter);
    tab.currentPage = 1;
    await _loadTableTab(tab);
  }

  Future<void> clearColumnFilter(String columnName) async {
    final tab = activeTab;
    if (tab == null || !tab.isTableTab) return;
    tab.filters.removeWhere((f) => f.column == columnName);
    tab.currentPage = 1;
    await _loadTableTab(tab);
  }

  Future<void> clearAllFilters() async {
    final tab = activeTab;
    if (tab == null || !tab.isTableTab) return;
    tab.filters.clear();
    tab.currentPage = 1;
    await _loadTableTab(tab);
  }

  void setActiveAutoRefresh(int? seconds) {
    final tab = activeTab;
    if (tab == null) return;
    _cancelAutoRefreshForTab(tab.id);
    tab.autoRefreshSeconds = seconds;

    if (seconds != null && seconds > 0) {
      _autoRefreshTimers[tab.id] = Timer.periodic(
        Duration(seconds: seconds),
        (_) {
          if (_activeSession == null) {
            _cancelAutoRefreshForTab(tab.id);
            return;
          }
          // Skip auto-refresh tick while user has uncommitted staged changes.
          if (tab.isRunning || tab.hasPendingChanges) return;
          _loadTableTab(tab, silent: true);
        },
      );
      _statusMessage = 'Auto-refresh enabled (every ${seconds}s)';
    } else {
      _statusMessage = 'Auto-refresh stopped';
    }
    notifyListeners();
  }

  // --- Staged Row Editing (Blue = Edited, Green = Added, Red = Deleted) ---

  void selectExistingRow(int rowIndex) {
    final tab = activeTab;
    if (tab == null) return;
    tab.selectedRowIndex = rowIndex;
    tab.selectedNewRowId = null;
    notifyListeners();
  }

  void selectNewRow(String tempId) {
    final tab = activeTab;
    if (tab == null) return;
    tab.selectedNewRowId = tempId;
    tab.selectedRowIndex = null;
    notifyListeners();
  }

  void setAddRowPlacement(AddRowPlacement placement) {
    final tab = activeTab;
    if (tab == null) return;
    tab.addRowPlacement = placement;
    notifyListeners();
  }

  void stageAddRows({int count = 1, List<Map<String, String?>>? presetRows}) {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.isTableTab) return;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Adding rows requires Read-Write or Full access mode.';
      notifyListeners();
      return;
    }

    final columns = tab.result?.columns ?? [];
    final colDetails = tab.tableDetails?.columns ?? [];
    final colNames =
        columns.isNotEmpty
            ? columns.map((c) => c.name).toList()
            : colDetails.map((c) => c.name).toList();

    final rowsToAdd = <StagedNewRow>[];
    if (presetRows != null && presetRows.isNotEmpty) {
      for (final preset in presetRows) {
        final values = <String, String?>{};
        for (final name in colNames) {
          values[name] = preset[name];
        }
        rowsToAdd.add(
          StagedNewRow(tempId: 'new_${_newRowCounter++}', values: values),
        );
      }
    } else {
      for (var i = 0; i < count.clamp(1, 50); i++) {
        final values = <String, String?>{};
        for (final name in colNames) {
          values[name] = null;
        }
        rowsToAdd.add(
          StagedNewRow(tempId: 'new_${_newRowCounter++}', values: values),
        );
      }
    }

    tab.pushUndoSnapshot();
    tab.addedRows.addAll(rowsToAdd);
    if (rowsToAdd.isNotEmpty) {
      tab.selectedNewRowId = rowsToAdd.last.tempId;
      tab.selectedRowIndex = null;
    }
    notifyListeners();
  }

  void stageCellEdit({
    required int rowIndex,
    required String columnName,
    required String? newValue,
  }) {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.supportsRowEditing) return;
    if (!tab.canEditColumn(columnName)) return;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Editing data requires Read-Write or Full access mode.';
      notifyListeners();
      return;
    }

    final result = tab.result;
    if (result == null || rowIndex < 0 || rowIndex >= result.rows.length) return;
    final colIdx = result.columns.indexWhere((c) => c.name == columnName);
    if (colIdx < 0) return;

    final origCell = result.rows[rowIndex][colIdx];
    final origVal = origCell.isNull ? null : origCell.displayText;

    tab.pushUndoSnapshot();
    final rowEdits = tab.editedCells.putIfAbsent(rowIndex, () => {});
    if (newValue == origVal) {
      rowEdits.remove(columnName);
      if (rowEdits.isEmpty) {
        tab.editedCells.remove(rowIndex);
      }
    } else {
      rowEdits[columnName] = newValue;
    }
    notifyListeners();
  }

  void stageNewRowCellEdit({
    required String tempId,
    required String columnName,
    required String? newValue,
  }) {
    final tab = activeTab;
    if (tab == null) return;
    final idx = tab.addedRows.indexWhere((r) => r.tempId == tempId);
    if (idx < 0) return;
    tab.pushUndoSnapshot();
    tab.addedRows[idx].values[columnName] = newValue;
    notifyListeners();
  }

  void toggleDeleteSelectedRow() {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.supportsDeleteRow) return;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Deleting rows requires Read-Write or Full access mode.';
      notifyListeners();
      return;
    }

    if (tab.selectedNewRowId != null) {
      tab.pushUndoSnapshot();
      tab.addedRows.removeWhere((r) => r.tempId == tab.selectedNewRowId);
      tab.selectedNewRowId = null;
      notifyListeners();
      return;
    }

    final rowIdx = tab.selectedRowIndex;
    if (rowIdx == null) return;
    tab.pushUndoSnapshot();
    if (tab.deletedRows.contains(rowIdx)) {
      tab.deletedRows.remove(rowIdx);
    } else {
      tab.deletedRows.add(rowIdx);
    }
    notifyListeners();
  }

  // --- Undo / Redo, Per-Item Revert, Duplicate, Paste, Bulk Actions & Find/Replace ---

  void undoStagedEdit() {
    final tab = activeTab;
    if (tab == null) return;
    if (tab.undoStaged()) {
      _statusMessage = 'Undid last staged change';
      notifyListeners();
    }
  }

  void redoStagedEdit() {
    final tab = activeTab;
    if (tab == null) return;
    if (tab.redoStaged()) {
      _statusMessage = 'Redid staged change';
      notifyListeners();
    }
  }

  void revertCellEdit(int rowIndex, String columnName) {
    final tab = activeTab;
    if (tab == null) return;
    final rowEdits = tab.editedCells[rowIndex];
    if (rowEdits == null || !rowEdits.containsKey(columnName)) return;
    tab.pushUndoSnapshot();
    rowEdits.remove(columnName);
    if (rowEdits.isEmpty) tab.editedCells.remove(rowIndex);
    notifyListeners();
  }

  void revertRowEdits(int rowIndex) {
    final tab = activeTab;
    if (tab == null || !tab.editedCells.containsKey(rowIndex)) return;
    tab.pushUndoSnapshot();
    tab.editedCells.remove(rowIndex);
    notifyListeners();
  }

  void revertDeletedRow(int rowIndex) {
    final tab = activeTab;
    if (tab == null || !tab.deletedRows.contains(rowIndex)) return;
    tab.pushUndoSnapshot();
    tab.deletedRows.remove(rowIndex);
    notifyListeners();
  }

  void removeAddedRow(String tempId) {
    final tab = activeTab;
    if (tab == null) return;
    tab.pushUndoSnapshot();
    tab.addedRows.removeWhere((r) => r.tempId == tempId);
    if (tab.selectedNewRowId == tempId) tab.selectedNewRowId = null;
    notifyListeners();
  }

  void duplicateSelectedRow() {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.isTableTab) return;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Duplicating rows requires Read-Write or Full access mode.';
      notifyListeners();
      return;
    }
    final result = tab.result;
    final rowIdx = tab.selectedRowIndex;
    if (result == null || rowIdx == null || rowIdx >= result.rows.length) {
      return;
    }

    final colDetails = {
      for (final c in tab.tableDetails?.columns ?? const <TableColumnModel>[])
        c.name: c,
    };
    final row = result.rows[rowIdx];
    final stagedEdits = tab.editedCells[rowIdx];
    final values = <String, String?>{};

    for (var i = 0; i < result.columns.length; i++) {
      final colName = result.columns[i].name;
      final meta = colDetails[colName];
      final lowerExtra = (meta?.extra ?? '').toLowerCase();
      final lowerDef = (meta?.defaultValue ?? '').toLowerCase();
      final lowerType = (meta?.dataType ?? result.columns[i].dataType).toLowerCase();
      final isAutoInc =
          lowerExtra.contains('auto_increment') || lowerDef.contains('nextval(');
      final isAutoUuid =
          lowerDef.contains('gen_random_uuid') ||
          lowerDef.contains('uuid()') ||
          lowerDef.contains('randomblob(') ||
          (meta?.isPrimaryKey == true && lowerType.contains('uuid'));

      if (isAutoInc) {
        values[colName] = null; // Let DB assign next auto-increment ID
      } else if (isAutoUuid) {
        values[colName] = generateUuidV4();
      } else if (stagedEdits != null && stagedEdits.containsKey(colName)) {
        values[colName] = stagedEdits[colName];
      } else {
        final cell = row[i];
        values[colName] = cell.isNull ? null : cell.displayText;
      }
    }

    stageAddRows(presetRows: [values]);
    _statusMessage = 'Duplicated row #${rowIdx + 1} as new staged row';
    notifyListeners();
  }

  int pasteRowsFromClipboardText(String rawText) {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.isTableTab) return 0;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Pasting rows requires Read-Write or Full access mode.';
      notifyListeners();
      return 0;
    }
    final cleaned = rawText.trim();
    if (cleaned.isEmpty) return 0;

    final cols =
        (tab.result?.columns.isNotEmpty == true)
            ? tab.result!.columns.map((c) => c.name).toList()
            : (tab.tableDetails?.columns.map((c) => c.name).toList() ?? []);
    if (cols.isEmpty) return 0;

    final lines =
        cleaned
            .split(RegExp(r'\r?\n'))
            .where((l) => l.trim().isNotEmpty)
            .toList();
    if (lines.isEmpty) return 0;

    final delimiter = lines.first.contains('\t') ? '\t' : ',';
    List<String> splitLine(String line) {
      if (delimiter == '\t') return line.split('\t');
      // Simple CSV line splitter respecting quotes
      final out = <String>[];
      final buf = StringBuffer();
      var inQuotes = false;
      for (var i = 0; i < line.length; i++) {
        final ch = line[i];
        if (inQuotes) {
          if (ch == '"') {
            if (i + 1 < line.length && line[i + 1] == '"') {
              buf.write('"');
              i++;
            } else {
              inQuotes = false;
            }
          } else {
            buf.write(ch);
          }
        } else {
          if (ch == '"') {
            inQuotes = true;
          } else if (ch == ',') {
            out.add(buf.toString());
            buf.clear();
          } else {
            buf.write(ch);
          }
        }
      }
      out.add(buf.toString());
      return out;
    }

    final parsed = lines.map(splitLine).toList();
    final lowerColSet = {for (final c in cols) c.toLowerCase(): c};
    final firstRow = parsed.first.map((s) => s.trim()).toList();
    final matchedHeaders =
        firstRow.where((h) => lowerColSet.containsKey(h.toLowerCase())).length;
    final hasHeaderRow = matchedHeaders > 0 && parsed.length > 1;

    final dataRows = hasHeaderRow ? parsed.sublist(1) : parsed;
    final presetRows = <Map<String, String?>>[];
    for (final cells in dataRows) {
      final map = <String, String?>{};
      if (hasHeaderRow) {
        for (var i = 0; i < firstRow.length && i < cells.length; i++) {
          final targetCol = lowerColSet[firstRow[i].toLowerCase()];
          if (targetCol != null) {
            final v = cells[i];
            map[targetCol] =
                (v.isEmpty || v.toUpperCase() == 'NULL') ? null : v;
          }
        }
      } else {
        for (var i = 0; i < cols.length && i < cells.length; i++) {
          final v = cells[i];
          map[cols[i]] = (v.isEmpty || v.toUpperCase() == 'NULL') ? null : v;
        }
      }
      if (map.isNotEmpty) presetRows.add(map);
    }

    if (presetRows.isEmpty) return 0;
    stageAddRows(presetRows: presetRows);
    _statusMessage = 'Pasted ${presetRows.length} row(s) as staged new rows';
    notifyListeners();
    return presetRows.length;
  }

  void toggleRowChecked(int rowIndex) {
    final tab = activeTab;
    if (tab == null) return;
    if (tab.checkedRowIndices.contains(rowIndex)) {
      tab.checkedRowIndices.remove(rowIndex);
    } else {
      tab.checkedRowIndices.add(rowIndex);
    }
    notifyListeners();
  }

  void toggleSelectAllRows() {
    final tab = activeTab;
    final rows = tab?.result?.rows;
    if (tab == null || rows == null || rows.isEmpty) return;
    if (tab.checkedRowIndices.length >= rows.length) {
      tab.checkedRowIndices.clear();
    } else {
      tab.checkedRowIndices
        ..clear()
        ..addAll(List.generate(rows.length, (i) => i));
    }
    notifyListeners();
  }

  void clearCheckedRows() {
    final tab = activeTab;
    if (tab == null) return;
    tab.checkedRowIndices.clear();
    notifyListeners();
  }

  void bulkDeleteCheckedRows() {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || tab.checkedRowIndices.isEmpty) return;
    if (session.accessMode == DbAccessMode.read) return;
    tab.pushUndoSnapshot();
    final count = tab.checkedRowIndices.length;
    tab.deletedRows.addAll(tab.checkedRowIndices);
    tab.checkedRowIndices.clear();
    _statusMessage = 'Marked $count row(s) for deletion (staged)';
    notifyListeners();
  }

  void bulkEditCheckedColumn(String columnName, String? newValue) {
    final session = _activeSession;
    final tab = activeTab;
    final result = tab?.result;
    if (session == null ||
        tab == null ||
        result == null ||
        !tab.supportsRowEditing ||
        !tab.canEditColumn(columnName) ||
        tab.checkedRowIndices.isEmpty) {
      return;
    }
    if (session.accessMode == DbAccessMode.read) return;
    final colIdx = result.columns.indexWhere((c) => c.name == columnName);
    if (colIdx < 0) return;

    tab.pushUndoSnapshot();
    var updated = 0;
    for (final rowIdx in tab.checkedRowIndices) {
      if (rowIdx < 0 || rowIdx >= result.rows.length) continue;
      final origCell = result.rows[rowIdx][colIdx];
      final origVal = origCell.isNull ? null : origCell.displayText;
      final rowEdits = tab.editedCells.putIfAbsent(rowIdx, () => {});
      if (newValue == origVal) {
        rowEdits.remove(columnName);
        if (rowEdits.isEmpty) tab.editedCells.remove(rowIdx);
      } else {
        rowEdits[columnName] = newValue;
        updated++;
      }
    }
    _statusMessage =
        'Staged bulk edit on "$columnName" for $updated row(s)';
    notifyListeners();
  }

  String formatCheckedRowsForCopy(String format) {
    final session = _activeSession;
    final tab = activeTab;
    final result = tab?.result;
    if (session == null ||
        tab == null ||
        result == null ||
        tab.checkedRowIndices.isEmpty) {
      return '';
    }
    final indices = tab.checkedRowIndices.toList()..sort();
    final cols = result.columns;

    String? effectiveVal(int rowIdx, int colIdx) {
      final edits = tab.editedCells[rowIdx];
      if (edits != null && edits.containsKey(cols[colIdx].name)) {
        return edits[cols[colIdx].name];
      }
      final cell = result.rows[rowIdx][colIdx];
      return cell.isNull ? null : cell.displayText;
    }

    if (format == 'json') {
      final arr = <Map<String, dynamic>>[];
      for (final rIdx in indices) {
        if (rIdx >= result.rows.length) continue;
        final obj = <String, dynamic>{};
        for (var c = 0; c < cols.length; c++) {
          obj[cols[c].name] = effectiveVal(rIdx, c);
        }
        arr.add(obj);
      }
      return const JsonEncoder.withIndent('  ').convert(arr);
    }

    if (format == 'sql_insert') {
      final target = quoteSqlTable(
        tab.effectiveEditSchema,
        tab.effectiveEditTable ?? 'table',
        session.engine,
      );
      final colNames = cols
          .map((c) => quoteSqlIdent(c.name, session.engine))
          .join(', ');
      final buf = StringBuffer();
      for (final rIdx in indices) {
        if (rIdx >= result.rows.length) continue;
        final vals = List.generate(cols.length, (c) {
          final v = effectiveVal(rIdx, c);
          return v == null ? 'NULL' : quoteSqlString(v);
        }).join(', ');
        buf.writeln('INSERT INTO $target ($colNames) VALUES ($vals);');
      }
      return buf.toString();
    }

    // Default: CSV
    String esc(String s) =>
        (s.contains(',') || s.contains('"') || s.contains('\n'))
            ? '"${s.replaceAll('"', '""')}"'
            : s;
    final buf = StringBuffer();
    buf.writeln(cols.map((c) => esc(c.name)).join(','));
    for (final rIdx in indices) {
      if (rIdx >= result.rows.length) continue;
      buf.writeln(
        List.generate(cols.length, (c) => esc(effectiveVal(rIdx, c) ?? ''))
            .join(','),
      );
    }
    return buf.toString();
  }

  int findAndReplaceStaged({
    required String find,
    required String replace,
    String? columnFilter,
    bool caseSensitive = false,
  }) {
    final session = _activeSession;
    final tab = activeTab;
    final result = tab?.result;
    if (session == null ||
        tab == null ||
        result == null ||
        !tab.supportsRowEditing ||
        find.isEmpty ||
        session.accessMode == DbAccessMode.read) {
      return 0;
    }

    var replacedCells = 0;
    var pushed = false;
    final pattern = RegExp(RegExp.escape(find), caseSensitive: caseSensitive);

    for (var rIdx = 0; rIdx < result.rows.length; rIdx++) {
      for (var cIdx = 0; cIdx < result.columns.length; cIdx++) {
        final colName = result.columns[cIdx].name;
        if (columnFilter != null && columnFilter != colName) continue;
        if (!tab.canEditColumn(colName)) continue;
        final existingEdits = tab.editedCells[rIdx];
        final currentVal =
            (existingEdits != null && existingEdits.containsKey(colName))
                ? existingEdits[colName]
                : (result.rows[rIdx][cIdx].isNull
                    ? null
                    : result.rows[rIdx][cIdx].displayText);
        if (currentVal == null || !pattern.hasMatch(currentVal)) continue;

        if (!pushed) {
          tab.pushUndoSnapshot();
          pushed = true;
        }
        final nextVal = currentVal.replaceAll(pattern, replace);
        final origCell = result.rows[rIdx][cIdx];
        final origVal = origCell.isNull ? null : origCell.displayText;
        final rowEdits = tab.editedCells.putIfAbsent(rIdx, () => {});
        if (nextVal == origVal) {
          rowEdits.remove(colName);
          if (rowEdits.isEmpty) tab.editedCells.remove(rIdx);
        } else {
          rowEdits[colName] = nextVal;
        }
        replacedCells++;
      }
    }

    if (replacedCells > 0) {
      _statusMessage = 'Staged Find & Replace across $replacedCells cell(s)';
      notifyListeners();
    }
    return replacedCells;
  }

  /// Opens a referenced table filtered directly to `filterColumn = filterValue` (FK Jump).
  Future<void> openTableFiltered({
    String? schema,
    required String table,
    required String filterColumn,
    required String filterValue,
  }) async {
    final session = _activeSession;
    if (session == null) return;
    final tab = QueryTabModel(
      id: 'tab_${_tabCounter++}',
      title: '$table ($filterColumn)',
      sql: '',
      selectedSchema: schema,
      selectedTable: table,
      pageSize: _defaultPageSize,
      filters: [
        TableFilterModel(
          column: filterColumn,
          operator: TableFilterOperator.eq,
          value: filterValue,
        ),
      ],
    );
    _tabs.add(tab);
    _activeTabIndex = _tabs.length - 1;
    await _loadTableTab(tab, includeDetails: true);
  }

  Future<TablePageModel> queryForeignKeyLookup({
    String? schema,
    required String table,
    String? searchColumn,
    String? searchValue,
  }) async {
    final session = _activeSession;
    if (session == null) throw StateError('No active session');
    final filters = <TableFilterModel>[];
    if (searchColumn != null &&
        searchColumn.isNotEmpty &&
        searchValue != null &&
        searchValue.trim().isNotEmpty) {
      filters.add(
        TableFilterModel(
          column: searchColumn,
          operator: TableFilterOperator.contains,
          value: searchValue.trim(),
        ),
      );
    }
    return backend.queryTablePage(
      sessionId: session.sessionId,
      schema: schema,
      table: table,
      limit: 50,
      offset: 0,
      filters: filters,
    );
  }

  void setActiveQuickSearch(String text) {
    final tab = activeTab;
    if (tab == null) return;
    tab.quickSearch = text;
    notifyListeners();
  }

  void togglePinColumn(String columnName) {
    final tab = activeTab;
    if (tab == null) return;
    if (tab.pinnedColumns.contains(columnName)) {
      tab.pinnedColumns.remove(columnName);
    } else {
      tab.hiddenColumns.remove(columnName);
      tab.pinnedColumns.add(columnName);
    }
    notifyListeners();
  }

  void toggleHideColumn(String columnName) {
    final tab = activeTab;
    if (tab == null) return;
    if (tab.hiddenColumns.contains(columnName)) {
      tab.hiddenColumns.remove(columnName);
    } else {
      tab.pinnedColumns.remove(columnName);
      tab.hiddenColumns.add(columnName);
    }
    notifyListeners();
  }

  void resetColumnVisibility() {
    final tab = activeTab;
    if (tab == null) return;
    tab.pinnedColumns.clear();
    tab.hiddenColumns.clear();
    notifyListeners();
  }

  void clearQueryHistory() {
    _queryHistory.clear();
    notifyListeners();
  }

  /// Executes a raw NoSQL command and returns its result without mutating
  /// the active tab's displayed grid (e.g. `collStats`, `use db`, `SELECT`).
  Future<QueryResultModel> runRawNoSqlQuery(String query) async {
    final session = _activeSession;
    if (session == null) throw StateError('No active session');
    touchSessionActivity();
    return backend.executeQuery(
      sessionId: session.sessionId,
      sql: query,
      maxRows: 100,
    );
  }

  /// Executes one or more DDL / object-management statements (CREATE/DROP
  /// function, procedure, type, sequence, extension, event, macro, view, etc.),
  /// records the DDL audit trail, and refreshes the sidebar schema tree.
  Future<void> executeDdlStatements(
    List<String> statements,
    String summary,
  ) async {
    final session = _activeSession;
    if (session == null) throw StateError('No active session');
    if (session.accessMode != DbAccessMode.full) {
      throw StateError('Object DDL actions require Full access mode.');
    }
    for (final stmt in statements) {
      final trimmed = stmt.trim();
      if (trimmed.isEmpty) continue;
      await backend.executeQuery(
        sessionId: session.sessionId,
        sql: trimmed,
        maxRows: 100,
      );
    }
    _recordDdl(summary, statements.join('\n'));
    _statusMessage = summary;
    await refreshSchema();
    notifyListeners();
  }

  /// Switches the active Redis logical database (`SELECT <dbIndex>`), reloads
  /// the schema tree, and refreshes the active keyspace tab.
  Future<void> switchRedisDatabase(int dbIndex) async {
    final session = _activeSession;
    if (session == null || session.engine != DbEngineKind.redis) return;
    _globalError = null;
    try {
      await backend.executeQuery(
        sessionId: session.sessionId,
        sql: 'SELECT $dbIndex',
        maxRows: 10,
      );
      touchSessionActivity();
      await refreshSchema();
      final tab = activeTab;
      if (tab != null && tab.isTableTab) {
        tab.selectedSchema = 'db$dbIndex';
        tab.currentPage = 1;
        await _loadTableTab(tab, includeDetails: true);
      }
      _statusMessage = 'Switched Redis database to db$dbIndex';
      notifyListeners();
    } catch (e) {
      _globalError = 'Switch Redis DB failed: $e';
      notifyListeners();
    }
  }

  /// Drops a MongoDB collection cleanly using native `db.<coll>.drop()`, closes
  /// tabs pointing to it, and refreshes the schema tree.
  Future<bool> dropMongoCollection({
    String? dbName,
    required String collection,
  }) async {
    final session = _activeSession;
    if (session == null || session.engine != DbEngineKind.mongoDb) return false;
    _globalError = null;
    try {
      if (dbName != null && dbName.isNotEmpty) {
        await backend.executeQuery(
          sessionId: session.sessionId,
          sql: 'use $dbName',
          maxRows: 10,
        );
      }
      await backend.executeQuery(
        sessionId: session.sessionId,
        sql: 'db.$collection.drop()',
        maxRows: 10,
      );
      touchSessionActivity();
      _tabs.removeWhere(
        (t) => t.selectedTable == collection && t.selectedSchema == dbName,
      );
      if (_activeTabIndex >= _tabs.length) {
        _activeTabIndex = _tabs.isEmpty ? 0 : _tabs.length - 1;
      }
      await refreshSchema();
      _statusMessage = 'Dropped collection "$collection"';
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = 'Drop collection failed: $e';
      notifyListeners();
      return false;
    }
  }

  /// Runs one or more native NoSQL commands (e.g. Redis `SET`/`HSET`/`EXPIRE`
  /// or MongoDB `db.createCollection(...)`), then refreshes the schema tree
  /// and active table/keyspace tab.
  Future<bool> executeNoSqlCommandsAndRefresh(
    List<String> commands, {
    required String successMessage,
  }) async {
    final session = _activeSession;
    if (session == null || commands.isEmpty) return false;
    _globalError = null;
    try {
      for (final cmd in commands) {
        await backend.executeQuery(
          sessionId: session.sessionId,
          sql: cmd,
          maxRows: 50,
        );
      }
      touchSessionActivity();
      await refreshSchema();
      if (activeTab?.isTableTab == true) {
        await refreshActiveTable(silent: true);
      }
      _statusMessage = successMessage;
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<ExplainPlanReportModel> explainActiveQuery({String? overrideSql}) async {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null) throw StateError('No active session');
    final query = (overrideSql ?? tab?.sql ?? '').trim();
    if (query.isEmpty) throw ArgumentError('Query is empty');
    touchSessionActivity();
    return backend.explainQuery(sessionId: session.sessionId, sql: query);
  }

  Future<ColumnStatsReportModel> loadColumnStats({
    String? schema,
    required String table,
    required String column,
  }) async {
    final session = _activeSession;
    if (session == null) throw StateError('No active session');
    touchSessionActivity();
    return backend.getColumnStats(
      sessionId: session.sessionId,
      schema: schema,
      table: table,
      column: column,
    );
  }

  Future<ServerMonitorReportModel> loadServerMonitor() async {
    final session = _activeSession;
    if (session == null) throw StateError('No active session');
    touchSessionActivity();
    return backend.getServerMonitor(session.sessionId);
  }

  Future<DryRunReportModel?> dryRunActiveQuery({String? overrideSql}) async {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null) return null;
    final query = (overrideSql ?? tab.sql).trim();
    if (query.isEmpty) return null;

    tab.isRunning = true;
    tab.error = null;
    notifyListeners();
    try {
      touchSessionActivity();
      final rep = await backend.dryRunQuery(
        sessionId: session.sessionId,
        sql: query,
      );
      _statusMessage = rep.message;
      return rep;
    } catch (e) {
      tab.error = 'Dry-run failed: $e';
      return null;
    } finally {
      tab.isRunning = false;
      notifyListeners();
    }
  }

  Future<bool> commitActiveTableChanges() async {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null) return false;

    if (!tab.hasPendingChanges) {
      if (session.transaction.active) {
        await commitTransaction();
        return true;
      }
      return false;
    }

    if (!tab.supportsRowEditing) return false;
    final result = tab.result;
    if (result == null) return false;

    final customTarget = tab.isTableTab ? null : tab.queryEditTarget;

    tab.isRunning = true;
    tab.error = null;
    _globalError = null;
    notifyListeners();

    try {
      // Custom MongoDB or Redis query result commits via native commands
      if (customTarget != null &&
          customTarget.kind != QueryEditTargetKind.sqlTable) {
        final ok = await _commitCustomNoSqlQueryChanges(
          session: session,
          tab: tab,
          result: result,
          target: customTarget,
        );
        return ok;
      }

      final targetSchema =
          tab.isTableTab ? tab.selectedSchema : customTarget!.schema;
      final targetTable =
          tab.isTableTab ? tab.selectedTable! : customTarget!.targetName;

      final pkNames =
          tab.tableDetails?.columns
              .where((c) => c.isPrimaryKey)
              .map((c) => c.name)
              .toList() ??
          const <String>[];

      List<ColumnValueEntry> buildRowMatch(int rowIdx) {
        final origRow = result.rows[rowIdx];
        final entries = <ColumnValueEntry>[];
        if (pkNames.isNotEmpty) {
          for (final pk in pkNames) {
            final ci = result.columns.indexWhere((c) => c.name == pk);
            if (ci >= 0 && ci < origRow.length) {
              final cell = origRow[ci];
              entries.add(
                ColumnValueEntry(
                  column: pk,
                  value: cell.isNull ? null : cell.displayText,
                ),
              );
            }
          }
        }
        if (entries.isEmpty) {
          for (var i = 0; i < result.columns.length && i < origRow.length; i++) {
            final colName = result.columns[i].name;
            if (customTarget != null && !customTarget.canEditColumn(colName)) {
              continue;
            }
            final cell = origRow[i];
            entries.add(
              ColumnValueEntry(
                column: colName,
                value: cell.isNull ? null : cell.displayText,
              ),
            );
          }
        }
        return entries;
      }

      // 1. Inserts (only non-null fields so auto-increment PKs & defaults work cleanly)
      final inserts = <List<ColumnValueEntry>>[];
      for (final added in tab.addedRows) {
        final cols = <ColumnValueEntry>[];
        added.values.forEach((col, val) {
          if (val != null) {
            cols.add(ColumnValueEntry(column: col, value: val));
          }
        });
        if (cols.isNotEmpty) {
          inserts.add(cols);
        }
      }

      // 2. Updates (skip rows also marked for delete)
      final updates =
          <({List<ColumnValueEntry> match, List<ColumnValueEntry> set})>[];
      for (final entry in tab.editedCells.entries) {
        if (tab.deletedRows.contains(entry.key)) continue;
        if (entry.value.isEmpty) continue;
        updates.add((
          match: buildRowMatch(entry.key),
          set:
              entry.value.entries
                  .map((e) => ColumnValueEntry(column: e.key, value: e.value))
                  .toList(),
        ));
      }

      // 3. Deletes
      final deletes = <List<ColumnValueEntry>>[];
      for (final rowIdx in tab.deletedRows) {
        deletes.add(buildRowMatch(rowIdx));
      }

      final report = await backend.applyStagedChanges(
        sessionId: session.sessionId,
        schema: targetSchema,
        table: targetTable,
        inserts: inserts,
        updates: updates,
        deletes: deletes,
      );

      tab.clearStagedChanges();
      tab.selectedRowIndex = null;
      _statusMessage =
          'Committed (+${report.inserted} inserted, ${report.updated} updated, ${report.deleted} deleted) in ${report.elapsedMs}ms';

      if (tab.isTableTab) {
        await _loadTableTab(tab, includeDetails: true);
      } else {
        await runActiveQuery(overrideSql: tab.executedSql ?? tab.sql);
      }
      await refreshSchema();
      return true;
    } catch (e) {
      _globalError = 'Commit failed: $e';
      tab.isRunning = false;
      notifyListeners();
      return false;
    }
  }

  dynamic _parseMongoValueForColumn(String? raw, String dataType) {
    if (raw == null) return null;
    final dt = dataType.toUpperCase();
    if (dt == 'BOOL') {
      final low = raw.trim().toLowerCase();
      if (low == 'true') return true;
      if (low == 'false') return false;
    }
    if (dt == 'INT32' || dt == 'INT64' || dt == 'INTEGER') {
      final parsed = int.tryParse(raw.trim());
      if (parsed != null) return parsed;
    }
    if (dt == 'DOUBLE' || dt == 'FLOAT') {
      final parsed = double.tryParse(raw.trim());
      if (parsed != null) return parsed;
    }
    final trimmed = raw.trim();
    if (dt == 'OBJECT' ||
        dt == 'ARRAY' ||
        (trimmed.startsWith('{') && trimmed.endsWith('}')) ||
        (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
      try {
        return jsonDecode(trimmed);
      } catch (_) {}
    }
    return raw;
  }

  Future<bool> _commitCustomNoSqlQueryChanges({
    required ActiveSessionModel session,
    required QueryTabModel tab,
    required QueryResultModel result,
    required QueryEditTarget target,
  }) async {
    final sw = Stopwatch()..start();
    final cmds = <String>[];
    var updatedCount = 0;
    var deletedCount = 0;

    if (target.kind == QueryEditTargetKind.mongoCollection) {
      if (target.schema != null && target.schema!.isNotEmpty) {
        cmds.add('use ${target.schema}');
      }
      final idColIdx = result.columns.indexWhere((c) => c.name == '_id');
      if (idColIdx < 0) {
        throw StateError("Cannot commit MongoDB edit without '_id' column.");
      }

      dynamic idValueForRow(int rowIdx) {
        final cell = result.rows[rowIdx][idColIdx];
        return _parseMongoValueForColumn(
          cell.isNull ? null : cell.displayText,
          result.columns[idColIdx].dataType,
        );
      }

      final sortedEdits = tab.editedCells.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      for (final entry in sortedEdits) {
        if (tab.deletedRows.contains(entry.key) || entry.value.isEmpty) {
          continue;
        }
        final setDoc = <String, dynamic>{};
        for (final kv in entry.value.entries) {
          final cIdx = result.columns.indexWhere((c) => c.name == kv.key);
          final dt = cIdx >= 0 ? result.columns[cIdx].dataType : 'STRING';
          setDoc[kv.key] = _parseMongoValueForColumn(kv.value, dt);
        }
        final filterJson = jsonEncode({'_id': idValueForRow(entry.key)});
        final updateJson = jsonEncode({r'$set': setDoc});
        cmds.add('db.${target.targetName}.updateOne($filterJson, $updateJson)');
        updatedCount++;
      }

      final sortedDeletes = tab.deletedRows.toList()..sort();
      for (final rowIdx in sortedDeletes) {
        final filterJson = jsonEncode({'_id': idValueForRow(rowIdx)});
        cmds.add('db.${target.targetName}.deleteOne($filterJson)');
        deletedCount++;
      }
    } else {
      // Redis custom command results
      final keyColIdx = result.columns.indexWhere(
        (c) => c.name.toLowerCase() == 'key',
      );
      final fieldColIdx = result.columns.indexWhere(
        (c) => c.name.toLowerCase() == 'field',
      );
      final indexColIdx = result.columns.indexWhere(
        (c) => c.name.toLowerCase() == 'index',
      );

      final sortedEdits = tab.editedCells.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      for (final entry in sortedEdits) {
        if (tab.deletedRows.contains(entry.key) || entry.value.isEmpty) {
          continue;
        }
        final newVal = entry.value['value'] ?? entry.value.values.first ?? '';
        switch (target.kind) {
          case QueryEditTargetKind.redisStringKey:
            cmds.add(
              'SET ${quoteRedisArg(target.targetName)} ${quoteRedisArg(newVal)}',
            );
            updatedCount++;
          case QueryEditTargetKind.redisHashKey:
            if (fieldColIdx >= 0 && entry.key < result.rows.length) {
              final fieldName = result.rows[entry.key][fieldColIdx].displayText;
              cmds.add(
                'HSET ${quoteRedisArg(target.targetName)} ${quoteRedisArg(fieldName)} ${quoteRedisArg(newVal)}',
              );
              updatedCount++;
            }
          case QueryEditTargetKind.redisHashField:
            final fieldName = target.redisHashField ?? '';
            cmds.add(
              'HSET ${quoteRedisArg(target.targetName)} ${quoteRedisArg(fieldName)} ${quoteRedisArg(newVal)}',
            );
            updatedCount++;
          case QueryEditTargetKind.redisListKey:
            final listIdx =
                (indexColIdx >= 0 && entry.key < result.rows.length
                    ? int.tryParse(
                          result.rows[entry.key][indexColIdx].displayText,
                        ) ??
                        entry.key
                    : entry.key) +
                target.redisListStartOffset;
            cmds.add(
              'LSET ${quoteRedisArg(target.targetName)} $listIdx ${quoteRedisArg(newVal)}',
            );
            updatedCount++;
          case QueryEditTargetKind.redisMultiKeys:
            final keyIdx =
                indexColIdx >= 0 && entry.key < result.rows.length
                    ? int.tryParse(
                          result.rows[entry.key][indexColIdx].displayText,
                        ) ??
                        entry.key
                    : entry.key;
            if (keyIdx >= 0 && keyIdx < target.redisKeys.length) {
              cmds.add(
                'SET ${quoteRedisArg(target.redisKeys[keyIdx])} ${quoteRedisArg(newVal)}',
              );
              updatedCount++;
            }
          case QueryEditTargetKind.redisKeyTable:
            if (keyColIdx >= 0 && entry.key < result.rows.length) {
              final keyName = result.rows[entry.key][keyColIdx].displayText;
              cmds.add(
                'SET ${quoteRedisArg(keyName)} ${quoteRedisArg(newVal)}',
              );
              updatedCount++;
            }
          default:
            break;
        }
      }

      final sortedDeletes = tab.deletedRows.toList()..sort();
      for (final rowIdx in sortedDeletes) {
        switch (target.kind) {
          case QueryEditTargetKind.redisStringKey:
            cmds.add('DEL ${quoteRedisArg(target.targetName)}');
            deletedCount++;
          case QueryEditTargetKind.redisHashKey:
            if (fieldColIdx >= 0 && rowIdx < result.rows.length) {
              final fieldName = result.rows[rowIdx][fieldColIdx].displayText;
              cmds.add(
                'HDEL ${quoteRedisArg(target.targetName)} ${quoteRedisArg(fieldName)}',
              );
              deletedCount++;
            }
          case QueryEditTargetKind.redisKeyTable:
            if (keyColIdx >= 0 && rowIdx < result.rows.length) {
              final keyName = result.rows[rowIdx][keyColIdx].displayText;
              cmds.add('DEL ${quoteRedisArg(keyName)}');
              deletedCount++;
            }
          default:
            break;
        }
      }
    }

    for (final cmd in cmds) {
      await backend.executeQuery(
        sessionId: session.sessionId,
        sql: cmd,
        maxRows: 50,
      );
    }

    sw.stop();
    tab.clearStagedChanges();
    tab.selectedRowIndex = null;
    _statusMessage =
        'Committed ($updatedCount updated, $deletedCount deleted) in ${sw.elapsedMilliseconds}ms';

    await runActiveQuery(overrideSql: tab.executedSql ?? tab.sql);
    await refreshSchema();
    return true;
  }

  Future<void> rollbackActiveTableChanges() async {
    final session = _activeSession;
    final tab = activeTab;
    if (tab != null && tab.hasPendingChanges) {
      tab.clearStagedChanges();
      tab.selectedRowIndex = null;
      _statusMessage = 'Rolled back staged table changes';
    }
    if (session != null && session.transaction.active) {
      await rollbackTransaction();
    } else {
      notifyListeners();
    }
  }

  // --- Full-Mode DDL (Create / Drop / Truncate Table, Add / Alter / Drop Field) ---

  Future<bool> createTable({
    String? schema,
    required String table,
    required List<ColumnDefModel> columns,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.createTable(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        columns: columns,
      );
      _recordDdl('Create Table', sql, target: table);
      _statusMessage = 'Created table "$table"';
      await refreshSchema();
      await openTable(
        SchemaNodeModel(
          id: '${schema ?? "main"}.table.$table',
          name: table,
          schema: schema ?? (session.engine == DbEngineKind.sqlite ? 'main' : null),
          kind: 'table',
        ),
      );
      return true;
    } catch (e) {
      _globalError = 'Create table failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropTable({String? schema, required String table}) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropTable(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
      );
      _recordDdl('Drop Table', sql, target: table);
      // Close any tabs pointing to the dropped table
      _tabs.removeWhere(
        (t) => t.selectedTable == table && t.selectedSchema == schema,
      );
      if (_tabs.isEmpty) {
        addNewTab(title: 'Console 1', initialSql: 'SELECT 1;');
      } else if (_activeTabIndex >= _tabs.length) {
        _activeTabIndex = _tabs.length - 1;
      }
      _statusMessage = 'Dropped table "$table"';
      await refreshSchema();
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = 'Drop table failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> truncateTable({String? schema, required String table}) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.truncateTable(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
      );
      _recordDdl('Truncate Table', sql, target: table);
      _statusMessage = 'Truncated table "$table"';
      final tab = activeTab;
      if (tab != null && tab.selectedTable == table) {
        tab.clearStagedChanges();
        tab.currentPage = 1;
        await _loadTableTab(tab, includeDetails: true);
      }
      await refreshSchema();
      return true;
    } catch (e) {
      _globalError = 'Truncate table failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> addColumn({
    String? schema,
    required String table,
    required ColumnDefModel column,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.addColumn(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        column: column,
      );
      _recordDdl('Add Field', sql, target: '$table.${column.name}');
      _statusMessage = 'Added column "${column.name}" (${column.dataType})';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Add column failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> alterColumn({
    String? schema,
    required String table,
    required AlterColumnModel alter,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.alterColumn(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        alter: alter,
      );
      _recordDdl('Alter Field', sql, target: '$table.${alter.newName}');
      _statusMessage = 'Updated column "${alter.newName}" (${alter.dataType})';
      if (activeTab != null && activeTab!.selectedTable == table) {
        activeTab!.clearStagedChanges();
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Edit column failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropColumn({
    String? schema,
    required String table,
    required String columnName,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropColumn(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        columnName: columnName,
      );
      _recordDdl('Drop Field', sql, target: '$table.$columnName');
      _statusMessage = 'Deleted column "$columnName"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        activeTab!.clearStagedChanges();
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Delete column failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> createIndex({
    String? schema,
    required String table,
    required CreateIndexModel input,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.createIndex(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        input: input,
      );
      _recordDdl('Create Index', sql, target: input.name);
      _statusMessage = 'Created index "${input.name}"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Create index failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropIndex({
    String? schema,
    required String table,
    required String indexName,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropIndex(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        indexName: indexName,
      );
      _recordDdl('Drop Index', sql, target: indexName);
      _statusMessage = 'Dropped index "$indexName"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Drop index failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> addForeignKey({
    String? schema,
    required String table,
    required AddForeignKeyModel input,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.addForeignKey(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        input: input,
      );
      _recordDdl('Add Foreign Key', sql, target: input.name);
      _statusMessage = 'Added foreign key "${input.name}"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Add foreign key failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropForeignKey({
    String? schema,
    required String table,
    required String fkName,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropForeignKey(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        fkName: fkName,
      );
      _recordDdl('Drop Foreign Key', sql, target: fkName);
      _statusMessage = 'Dropped foreign key "$fkName"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Drop foreign key failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> addConstraint({
    String? schema,
    required String table,
    required AddConstraintModel input,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.addConstraint(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        input: input,
      );
      _recordDdl('Add Constraint', sql, target: input.name);
      _statusMessage = 'Added ${input.kind} constraint "${input.name}"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Add constraint failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropConstraint({
    String? schema,
    required String table,
    required String constraintName,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropConstraint(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        constraintName: constraintName,
      );
      _recordDdl('Drop Constraint', sql, target: constraintName);
      _statusMessage = 'Dropped constraint "$constraintName"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Drop constraint failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> createTrigger({
    required String table,
    required String ddlSql,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.createTrigger(
        sessionId: session.sessionId,
        ddlSql: ddlSql,
      );
      _recordDdl('Create Trigger', sql, target: table);
      _statusMessage = 'Created trigger on "$table"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Create trigger failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropTrigger({
    String? schema,
    required String table,
    required String triggerName,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropTrigger(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        triggerName: triggerName,
      );
      _recordDdl('Drop Trigger', sql, target: triggerName);
      _statusMessage = 'Dropped trigger "$triggerName"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Drop trigger failed: $e';
      notifyListeners();
      return false;
    }
  }

  // --- Advanced Full-Mode Tools (Rename, Duplicate, PK, Comments, Export/Import, Views, Objects, Partitions, ER, Maintenance) ---

  Future<bool> renameTable({
    String? schema,
    required String table,
    required String newName,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.renameTable(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        newName: newName,
      );
      _recordDdl('Rename Table', sql, target: '$table → $newName');
      for (final t in _tabs) {
        if (t.selectedTable == table && t.selectedSchema == schema) {
          t.selectedTable = newName;
          t.title = newName;
        }
      }
      _statusMessage = 'Renamed table "$table" to "$newName"';
      await refreshSchema();
      if (activeTab != null && activeTab!.selectedTable == newName) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Rename table failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> duplicateTable({
    String? schema,
    required String table,
    required String newName,
    required bool copyData,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.duplicateTable(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        newName: newName,
        copyData: copyData,
      );
      _recordDdl(
        copyData ? 'Duplicate Table (+ Data)' : 'Duplicate Table (Structure)',
        sql,
        target: newName,
      );
      _statusMessage = 'Duplicated "$table" → "$newName"';
      await refreshSchema();
      await openTable(
        SchemaNodeModel(
          id: '${schema ?? "main"}.table.$newName',
          name: newName,
          schema: schema,
          kind: 'table',
        ),
      );
      return true;
    } catch (e) {
      _globalError = 'Duplicate table failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> setPrimaryKey({
    String? schema,
    required String table,
    required List<String> columns,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.setPrimaryKey(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        columns: columns,
      );
      _recordDdl('Set Primary Key', sql, target: table);
      _statusMessage = 'Updated Primary Key on "$table" (${columns.join(", ")})';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Edit Primary Key failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> setTableComment({
    String? schema,
    required String table,
    String? comment,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.setTableComment(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        comment: comment,
      );
      _recordDdl('Table Comment', sql, target: table);
      _statusMessage = 'Updated comment on "$table"';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      return true;
    } catch (e) {
      _globalError = 'Update table comment failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<String> exportTableData({
    String? schema,
    required String table,
    required String format,
    int limit = 10000,
  }) async {
    final session = _activeSession;
    if (session == null) throw StateError('No active session');
    touchSessionActivity();
    return backend.exportTableData(
      sessionId: session.sessionId,
      schema: schema,
      table: table,
      format: format,
      limit: limit,
    );
  }

  Future<CommitChangesReportModel?> importRows({
    String? schema,
    required String table,
    required List<List<ColumnValueEntry>> rows,
  }) async {
    final session = _activeSession;
    if (session == null) return null;
    _globalError = null;
    try {
      touchSessionActivity();
      final rep = await backend.importRows(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        rows: rows,
      );
      _statusMessage =
          'Imported ${rep.inserted} row(s) into "$table" in ${rep.elapsedMs}ms';
      if (activeTab != null && activeTab!.selectedTable == table) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      await refreshSchema();
      return rep;
    } catch (e) {
      _globalError = 'Import failed: $e';
      notifyListeners();
      return null;
    }
  }

  Future<SqlScriptReportModel?> executeSqlScript(String script) async {
    final session = _activeSession;
    if (session == null) return null;
    _globalError = null;
    try {
      touchSessionActivity();
      final rep = await backend.executeSqlScript(
        sessionId: session.sessionId,
        script: script,
      );
      _recordDdl('Run SQL Script (${rep.executedStatements} stmts)', script);
      _statusMessage = rep.summary;
      await refreshSchema();
      if (activeTab != null && activeTab!.isTableTab) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      notifyListeners();
      return rep;
    } catch (e) {
      _globalError = 'SQL Script failed: $e';
      notifyListeners();
      return null;
    }
  }

  Future<String> getViewDefinition({
    String? schema,
    required String name,
    required bool isMaterialized,
  }) async {
    final session = _activeSession;
    if (session == null) return '';
    return backend.getViewDefinition(
      sessionId: session.sessionId,
      schema: schema,
      name: name,
      isMaterialized: isMaterialized,
    );
  }

  Future<bool> createOrReplaceView({
    String? schema,
    required String name,
    required String querySql,
    required bool isMaterialized,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.createOrReplaceView(
        sessionId: session.sessionId,
        schema: schema,
        name: name,
        querySql: querySql,
        isMaterialized: isMaterialized,
      );
      _recordDdl(
        isMaterialized ? 'Create Materialized View' : 'Create/Replace View',
        sql,
        target: name,
      );
      _statusMessage =
          '${isMaterialized ? "Materialized view" : "View"} "$name" saved';
      await refreshSchema();
      await openTable(
        SchemaNodeModel(
          id: '${schema ?? "main"}.${isMaterialized ? "materialized_view" : "view"}.$name',
          name: name,
          schema: schema,
          kind: isMaterialized ? 'materialized_view' : 'view',
        ),
      );
      return true;
    } catch (e) {
      _globalError = 'Save view failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropView({
    String? schema,
    required String name,
    required bool isMaterialized,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropView(
        sessionId: session.sessionId,
        schema: schema,
        name: name,
        isMaterialized: isMaterialized,
      );
      _recordDdl(
        isMaterialized ? 'Drop Materialized View' : 'Drop View',
        sql,
        target: name,
      );
      _tabs.removeWhere(
        (t) => t.selectedTable == name && t.selectedSchema == schema,
      );
      if (_tabs.isEmpty) {
        addNewTab(title: 'Console 1', initialSql: 'SELECT 1;');
      } else if (_activeTabIndex >= _tabs.length) {
        _activeTabIndex = _tabs.length - 1;
      }
      _statusMessage = 'Dropped view "$name"';
      await refreshSchema();
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = 'Drop view failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> refreshMaterializedView({
    String? schema,
    required String name,
    bool concurrently = false,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.refreshMaterializedView(
        sessionId: session.sessionId,
        schema: schema,
        name: name,
        concurrently: concurrently,
      );
      _recordDdl('Refresh Materialized View', sql, target: name);
      _statusMessage = 'Refreshed materialized view "$name"';
      if (activeTab != null && activeTab!.selectedTable == name) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = 'Refresh materialized view failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<DatabaseObjectsModel> listDatabaseObjects() async {
    final session = _activeSession;
    if (session == null) return const DatabaseObjectsModel();
    return backend.listDatabaseObjects(session.sessionId);
  }

  Future<bool> createEnumType({
    String? schema,
    required String name,
    required List<String> values,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.createEnumType(
        sessionId: session.sessionId,
        schema: schema,
        name: name,
        values: values,
      );
      _recordDdl('Create Enum', sql, target: name);
      _statusMessage = 'Created ENUM type "$name"';
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = 'Create enum failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> addEnumValue({
    String? schema,
    required String name,
    required String value,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.addEnumValue(
        sessionId: session.sessionId,
        schema: schema,
        name: name,
        value: value,
      );
      _recordDdl('Add Enum Value', sql, target: '$name += $value');
      _statusMessage = 'Added "$value" to enum "$name"';
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = 'Add enum value failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropEnumType({String? schema, required String name}) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropEnumType(
        sessionId: session.sessionId,
        schema: schema,
        name: name,
      );
      _recordDdl('Drop Enum', sql, target: name);
      _statusMessage = 'Dropped enum "$name"';
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = 'Drop enum failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> setSequenceValue({
    String? schema,
    required String name,
    required int value,
    required bool isCalled,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.setSequenceValue(
        sessionId: session.sessionId,
        schema: schema,
        name: name,
        value: value,
        isCalled: isCalled,
      );
      _recordDdl('Reset Sequence', sql, target: '$name = $value');
      _statusMessage = 'Sequence "$name" set to $value';
      notifyListeners();
      return true;
    } catch (e) {
      _globalError = 'Set sequence failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> createNamespace(String name) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.createNamespace(
        sessionId: session.sessionId,
        name: name,
      );
      _recordDdl(
        session.engine == DbEngineKind.postgres
            ? 'Create Schema'
            : 'Create Database',
        sql,
        target: name,
      );
      _statusMessage = 'Created "${name.trim()}"';
      await refreshSchema();
      return true;
    } catch (e) {
      _globalError = 'Create schema/database failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropNamespace(String name, {bool cascade = false}) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropNamespace(
        sessionId: session.sessionId,
        name: name,
        cascade: cascade,
      );
      _recordDdl(
        session.engine == DbEngineKind.postgres
            ? 'Drop Schema'
            : 'Drop Database',
        sql,
        target: name,
      );
      _statusMessage = 'Dropped "$name"';
      await refreshSchema();
      return true;
    } catch (e) {
      _globalError = 'Drop schema/database failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> createPartition({
    String? schema,
    required String parentTable,
    required String partitionName,
    required String boundClause,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.createPartition(
        sessionId: session.sessionId,
        schema: schema,
        parentTable: parentTable,
        partitionName: partitionName,
        boundClause: boundClause,
      );
      _recordDdl('Create Partition', sql, target: partitionName);
      _statusMessage = 'Created partition "$partitionName"';
      if (activeTab != null && activeTab!.selectedTable == parentTable) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      await refreshSchema();
      return true;
    } catch (e) {
      _globalError = 'Create partition failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> detachPartition({
    String? schema,
    required String parentTable,
    required String partitionName,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.detachPartition(
        sessionId: session.sessionId,
        schema: schema,
        parentTable: parentTable,
        partitionName: partitionName,
      );
      _recordDdl('Detach Partition', sql, target: partitionName);
      _statusMessage = 'Detached partition "$partitionName"';
      if (activeTab != null && activeTab!.selectedTable == parentTable) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      await refreshSchema();
      return true;
    } catch (e) {
      _globalError = 'Detach partition failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> dropPartition({
    String? schema,
    required String parentTable,
    required String partitionName,
  }) async {
    final session = _activeSession;
    if (session == null) return false;
    _globalError = null;
    try {
      final sql = await backend.dropPartition(
        sessionId: session.sessionId,
        schema: schema,
        parentTable: parentTable,
        partitionName: partitionName,
      );
      _recordDdl('Drop Partition', sql, target: partitionName);
      _statusMessage = 'Dropped partition "$partitionName"';
      if (activeTab != null && activeTab!.selectedTable == parentTable) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      await refreshSchema();
      return true;
    } catch (e) {
      _globalError = 'Drop partition failed: $e';
      notifyListeners();
      return false;
    }
  }

  Future<ErDiagramModel> loadErDiagram({String? schemaFilter}) async {
    final session = _activeSession;
    if (session == null) return const ErDiagramModel();
    touchSessionActivity();
    return backend.getSchemaErDiagram(
      sessionId: session.sessionId,
      schemaFilter: schemaFilter,
    );
  }

  Future<MaintenanceReportModel?> runMaintenance({
    String? schema,
    String? table,
    required String operation,
  }) async {
    final session = _activeSession;
    if (session == null) return null;
    _globalError = null;
    try {
      touchSessionActivity();
      final rep = await backend.runMaintenance(
        sessionId: session.sessionId,
        schema: schema,
        table: table,
        operation: operation,
      );
      _recordDdl('Maintenance ($operation)', rep.executedSql, target: table);
      _statusMessage =
          '${rep.executedSql} — ${rep.output} (${rep.elapsedMs}ms)';
      notifyListeners();
      return rep;
    } catch (e) {
      _globalError = 'Maintenance failed: $e';
      notifyListeners();
      return null;
    }
  }

  Future<BackupReportModel> backupDatabase(BackupConfigModel config) async {
    final session = _activeSession;
    if (session == null) throw StateError('No active session');
    _globalError = null;
    try {
      touchSessionActivity();
      final rep = await backend.backupDatabase(
        sessionId: session.sessionId,
        config: config,
      );
      _statusMessage = rep.summary;
      notifyListeners();
      return rep;
    } catch (e) {
      _globalError = 'Backup failed: $e';
      notifyListeners();
      rethrow;
    }
  }

  Future<BackupFilePreviewModel> inspectBackupFile(String sourcePath) {
    return backend.inspectBackupFile(sourcePath);
  }

  Future<RestoreReportModel> restoreBackup(String sourcePath) async {
    final session = _activeSession;
    if (session == null) throw StateError('No active session');
    _globalError = null;
    try {
      touchSessionActivity();
      final rep = await backend.restoreBackup(
        sessionId: session.sessionId,
        sourcePath: sourcePath,
      );
      _recordDdl(
        'Restore Backup (${rep.executedStatements} stmts)',
        '-- Restored from $sourcePath',
      );
      _statusMessage = rep.summary;
      await refreshSchema();
      if (activeTab != null && activeTab!.isTableTab) {
        await _loadTableTab(activeTab!, includeDetails: true);
      }
      notifyListeners();
      return rep;
    } catch (e) {
      _globalError = 'Restore failed: $e';
      notifyListeners();
      rethrow;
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
        maxRows: 500,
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
      _queryHistory.insert(
        0,
        QueryHistoryEntry(
          id: 'qh_${_queryHistoryCounter++}',
          timestamp: DateTime.now(),
          sql: query,
          elapsedMs: res.elapsedMs,
          rowCount: res.isTabular ? res.rows.length : res.affectedRows,
        ),
      );
      if (_queryHistory.length > 100) _queryHistory.removeLast();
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
      _queryHistory.insert(
        0,
        QueryHistoryEntry(
          id: 'qh_${_queryHistoryCounter++}',
          timestamp: DateTime.now(),
          sql: query,
          elapsedMs: 0,
          error: e.toString(),
        ),
      );
      if (_queryHistory.length > 100) _queryHistory.removeLast();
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
