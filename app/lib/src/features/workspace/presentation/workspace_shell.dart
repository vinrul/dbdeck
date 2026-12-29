import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/layout/adaptive_layout.dart';
import '../../../core/theme/dbdeck_theme.dart';
import '../../../core/widgets/db_engine_icon.dart';
import '../../../core/widgets/dbdeck_logo.dart';
import '../models/workspace_models.dart';
import '../state/workspace_controller.dart';
import 'widgets/backup_restore_dialog.dart';
import 'widgets/cell_inspector_drawer.dart';
import 'widgets/connection_dialog.dart';
import 'widgets/connection_sidebar.dart';
import 'widgets/create_database_object_dialog.dart';
import 'widgets/data_transfer_dialogs.dart';
import 'widgets/database_object_inspector_dialog.dart';
import 'widgets/db_objects_dialogs.dart';
import 'widgets/er_diagram_dialog.dart';
import 'widgets/mongo_workspace_pane.dart';
import 'widgets/nosql_dialogs.dart';
import 'widgets/read_analytics_dialogs.dart';
import 'widgets/read_write_dialogs.dart';
import 'widgets/redis_workspace_pane.dart';
import 'widgets/result_grid_pane.dart';
import 'widgets/settings_dialog.dart';
import 'widgets/sql_editor_pane.dart';
import 'widgets/table_ddl_dialogs.dart';
import 'widgets/transaction_bar.dart';

part 'workspace_shell_dialogs.dart';
part 'workspace_shell_overview.dart';

class WorkspaceShell extends StatefulWidget {
  const WorkspaceShell({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _noSqlCliVisible = false;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final paused = _pausedAt;
      _pausedAt = null;
      // Only probe connection health if app was actually backgrounded > 3s
      if (paused != null &&
          DateTime.now().difference(paused) >= const Duration(seconds: 3)) {
        widget.controller.checkSessionHealthOnResume();
      }
    } else if (state == AppLifecycleState.detached) {
      unawaited(widget.controller.disconnectGracefullyForExit());
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await widget.controller.disconnectGracefullyForExit();
    return AppExitResponse.exit;
  }


  TableForeignKeyModel? _foreignKeyForInspector(
    WorkspaceController ctrl,
    InspectorCellSelection sel,
  ) {
    final fks = ctrl.activeTab?.tableDetails?.foreignKeys;
    if (fks == null || fks.isEmpty) return null;
    for (final fk in fks) {
      if (fk.columns.contains(sel.columnName)) return fk;
    }
    return null;
  }

  Widget _buildInspectorDrawer(
    WorkspaceController ctrl,
    InspectorCellSelection sel,
  ) {
    return CellInspectorDrawer(
      selection: sel,
      onClose: ctrl.closeInspector,
      onApplyEdit: _applyInspectorEdit,
      enumValues: ctrl.enumValuesForColumnType(sel.columnType),
      foreignKey: _foreignKeyForInspector(ctrl, sel),
      onJumpToForeignKey: (fk, val) {
        final refCol = fk.refColumns.isNotEmpty ? fk.refColumns.first : 'id';
        ctrl.openTableFiltered(
          schema: fk.refSchema,
          table: fk.refTable,
          filterColumn: refCol,
          filterValue: val,
        );
      },
      onLookupForeignKey: _openForeignKeyLookupDialog,
      onOpenColumnStats:
          ctrl.activeTab?.isTableTab == true
              ? () => _openColumnStatsDialog(sel.columnName)
              : null,
    );
  }

  void _applyInspectorEdit(String? newValue) {
    final sel = widget.controller.inspectorCell;
    if (sel == null) return;
    if (sel.isNewRow && sel.newRowTempId != null) {
      widget.controller.stageNewRowCellEdit(
        tempId: sel.newRowTempId!,
        columnName: sel.columnName,
        newValue: newValue,
      );
    } else {
      widget.controller.stageCellEdit(
        rowIndex: sel.rowIndex,
        columnName: sel.columnName,
        newValue: newValue,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final c = context.deckColors;
    final viewport = AdaptiveLayout.of(context);
    final isExpanded = viewport == ViewportClass.expanded;

    return AnimatedBuilder(
      animation: ctrl,
      builder: (context, _) {
        final sidebar = ConnectionSidebar(
          activeSession: ctrl.activeSession,
          schemaTree: ctrl.schemaTree,
          savedProfiles: ctrl.savedProfiles,
          loadingSchema: ctrl.loadingSchema,
          filterQuery: ctrl.schemaFilter,
          onFilterChanged: ctrl.setSchemaFilter,
          onRefreshSchema: ctrl.refreshSchema,
          onPing: ctrl.pingActiveSession,
          onChangeAccessMode:
              (mode, {autoDowngradeMinutes}) => ctrl.changeActiveAccessMode(
                mode,
                autoDowngradeMinutes: autoDowngradeMinutes,
              ),
          onDisconnect: ctrl.disconnect,
          onEditActiveSession:
              ctrl.activeProfile != null
                  ? _openEditActiveConnectionDialog
                  : null,
          onSelectTable: (node) {
            ctrl.openTable(node);
            if (!isExpanded && _scaffoldKey.currentState?.isDrawerOpen == true) {
              Navigator.of(context).pop();
            }
          },
          onSelectObject: (node) {
            if (!isExpanded && _scaffoldKey.currentState?.isDrawerOpen == true) {
              Navigator.of(context).pop();
            }
            _openDatabaseObjectInspector(node);
          },
          onCreateTable: _openCreateTableDialog,
          onCreateObject: (kind, {schema}) {
            if (!isExpanded && _scaffoldKey.currentState?.isDrawerOpen == true) {
              Navigator.of(context).pop();
            }
            _openCreateDatabaseObjectDialog(kind, initialSchema: schema);
          },
          onCreateView: () => _openCreateViewDialog(),
          onCreateNamespace: _openCreateNamespaceDialog,
          onDropNamespace: _confirmDropNamespace,
          onOpenErDiagram: _openErDiagramDialog,
          onOpenDdlHistory: _openDdlHistoryDialog,
          onOpenPostgresObjects: _openPostgresObjectsDialog,
          onRunSqlScript: _openRunSqlScriptDialog,
          onOpenMaintenance: () => _openMaintenanceDialog(),
          onOpenBackupRestore: () => _openBackupRestoreDialog(),
          onOpenServerMonitor: _openServerMonitorDialog,
          autoDowngradeRemainingSeconds: ctrl.autoDowngradeRemainingSeconds,
          ddlHistoryCount: ctrl.ddlHistory.length,
          onNewConnection: () => _openConnectionDialog(),
          onOpenDemo: ctrl.connectDemoSqlite,
          onConnectSaved: (p) => ctrl.connectProfile(p),
          onEditSaved: (p) => _openConnectionDialog(initial: p),
          onDeleteSaved: (p) => ctrl.deleteProfile(p.id),
        );

        final screenSize = MediaQuery.sizeOf(context);
        final availSheetHeight =
            screenSize.height - MediaQuery.viewInsetsOf(context).bottom;
        final adaptiveDrawerWidth = (screenSize.width * 0.84).clamp(
          260.0,
          304.0,
        );
        final adaptiveSheetHeight = (availSheetHeight * 0.48).clamp(
          200.0,
          360.0,
        );

        return Scaffold(
          key: _scaffoldKey,
          drawer:
              isExpanded
                  ? null
                  : Drawer(
                    width: adaptiveDrawerWidth,
                    backgroundColor: c.surface,
                    child: SafeArea(child: sidebar),
                  ),
          body: SafeArea(
            child: Column(
              children: [
                _buildTopBar(context, c, ctrl, viewport),
                if (ctrl.globalError != null)
                  _buildNotificationStrip(
                    c: c,
                    message: ctrl.globalError!,
                    isError: true,
                    onDismiss: ctrl.clearStatus,
                    actionLabel:
                        ctrl.connectionDropped && ctrl.canReconnect
                            ? (ctrl.isReconnecting
                                ? 'Reconnecting...'
                                : 'Reconnect')
                            : null,
                    onAction:
                        ctrl.connectionDropped &&
                                ctrl.canReconnect &&
                                !ctrl.isReconnecting
                            ? () => ctrl.reconnectActiveSession()
                            : null,
                  )
                else if (ctrl.connectionDropped && ctrl.canReconnect)
                  _buildNotificationStrip(
                    c: c,
                    message:
                        'Connection to ${ctrl.activeSession?.connectionName ?? 'database'} was interrupted.',
                    isError: true,
                    onDismiss: ctrl.clearStatus,
                    actionLabel:
                        ctrl.isReconnecting ? 'Reconnecting...' : 'Reconnect',
                    onAction:
                        ctrl.isReconnecting
                            ? null
                            : () => ctrl.reconnectActiveSession(),
                  )
                else if (ctrl.statusMessage != null)
                  _buildNotificationStrip(
                    c: c,
                    message: ctrl.statusMessage!,
                    isError: false,
                    onDismiss: ctrl.clearStatus,
                  ),
                Expanded(
                  child: Row(
                    children: [
                      if (isExpanded && ctrl.sidebarVisible)
                        SizedBox(width: 276, child: sidebar),
                      Expanded(
                        child:
                            ctrl.activeSession == null
                                ? _buildWelcomeCanvas(context, c, ctrl)
                                : _buildActiveWorkspace(context, c, ctrl),
                      ),
                      if (isExpanded &&
                          ctrl.inspectorOpen &&
                          ctrl.inspectorCell != null)
                        SizedBox(
                          width: 336,
                          child: _buildInspectorDrawer(
                            ctrl,
                            ctrl.inspectorCell!,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          bottomSheet:
              (!isExpanded && ctrl.inspectorOpen && ctrl.inspectorCell != null)
                  ? SizedBox(
                    height: adaptiveSheetHeight,
                    child: _buildInspectorDrawer(ctrl, ctrl.inspectorCell!),
                  )
                  : null,
        );
      },
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    DbDeckColors c,
    WorkspaceController ctrl,
    ViewportClass viewport,
  ) {
    final isExpanded = viewport == ViewportClass.expanded;
    final session = ctrl.activeSession;

    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Toggle sidebar',
            onPressed: () {
              if (isExpanded) {
                ctrl.toggleSidebar();
              } else {
                _scaffoldKey.currentState?.openDrawer();
              }
            },
            icon: const Icon(Icons.menu_rounded, size: 20),
          ),
          if (session != null) ...[
            Expanded(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                itemCount: ctrl.tabs.length + 1,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (context, idx) {
                  if (idx == ctrl.tabs.length) {
                    return IconButton(
                      tooltip:
                          session.engine == DbEngineKind.redis
                              ? 'New Redis Console'
                              : (session.engine == DbEngineKind.mongoDb
                                  ? 'New MongoDB Query'
                                  : 'New SQL tab'),
                      onPressed: () => ctrl.addNewTab(),
                      icon: Icon(Icons.add_rounded, size: 19, color: c.textSecondary),
                      style: IconButton.styleFrom(
                        backgroundColor: c.surfaceSubtle,
                        minimumSize: const Size(34, 34),
                      ),
                    );
                  }
                  final tab = ctrl.tabs[idx];
                  final selected = idx == ctrl.activeTabIndex;
                  return InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => ctrl.selectTab(idx),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      decoration: BoxDecoration(
                        color: selected ? c.accentSoft : c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              selected
                                  ? c.accent.withValues(alpha: 0.4)
                                  : c.border,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            tab.selectedTable != null
                                ? (session.engine == DbEngineKind.redis
                                    ? Icons.vpn_key_outlined
                                    : (session.engine == DbEngineKind.mongoDb
                                        ? Icons.folder_copy_outlined
                                        : Icons.table_chart_outlined))
                                : Icons.code_rounded,
                            size: 14,
                            color: selected ? c.accent : c.textMuted,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            tab.title,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.w500,
                              color: selected ? c.accent : c.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            key: Key('close_tab_$idx'),
                            onTap: () => ctrl.closeTab(idx),
                            child: Icon(
                              Icons.close_rounded,
                              size: 14,
                              color: c.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ] else ...[
            const SizedBox(width: 6),
            Text(
              'DBDeck Workspace',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
            const Spacer(),
          ],
          if (viewport == ViewportClass.compact)
            Container(
              margin: const EdgeInsets.only(right: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Compact',
                style: TextStyle(fontSize: 11, color: c.textMuted),
              ),
            ),
          IconButton(
            tooltip:
                ctrl.themeMode == ThemeMode.dark
                    ? 'Switch to Light Mode'
                    : 'Switch to Dark Mode',
            onPressed: ctrl.toggleTheme,
            icon: Icon(
              ctrl.themeMode == ThemeMode.dark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              size: 19,
            ),
          ),
          IconButton(
            key: const Key('workspace_settings_btn'),
            tooltip: 'Settings',
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (_) => SettingsDialog(controller: ctrl),
              );
            },
            icon: const Icon(Icons.settings_outlined, size: 19),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationStrip({
    required DbDeckColors c,
    required String message,
    required bool isError,
    required VoidCallback onDismiss,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isError ? c.dangerSoft : c.accentSoft,
        border: Border(
          bottom: BorderSide(
            color: (isError ? c.danger : c.accent).withValues(alpha: 0.25),
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: 17,
            color: isError ? c.danger : c.accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                color: isError ? c.danger : c.textPrimary,
              ),
            ),
          ),
          if (actionLabel != null) ...[
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              key: const Key('notification_reconnect_btn'),
              onPressed: onAction,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(actionLabel),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                backgroundColor: c.danger,
                foregroundColor: Colors.white,
              ),
            ),
          ],
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 16),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildActiveWorkspace(
    BuildContext context,
    DbDeckColors c,
    WorkspaceController ctrl,
  ) {
    final session = ctrl.activeSession!;
    final tab = ctrl.activeTab;

    final isRedisKeyspaceTab =
        tab != null &&
        tab.isTableTab &&
        session.engine == DbEngineKind.redis;
    final isMongoCollectionTab =
        tab != null &&
        tab.isTableTab &&
        session.engine == DbEngineKind.mongoDb;
    final showTopEditor =
        tab != null &&
        ((!isRedisKeyspaceTab && !isMongoCollectionTab) || _noSqlCliVisible);

    return Column(
      children: [
        TransactionBar(
          session: session,
          onBegin: ctrl.beginTransaction,
          onCommit: ctrl.commitTransaction,
          onRollback: ctrl.rollbackTransaction,
          onCreateSavepoint: ctrl.createSavepoint,
          onRollbackToSavepoint: ctrl.rollbackToSavepoint,
        ),
        if (tab != null) ...[
          if (showTopEditor)
            SqlEditorPane(
              tabId: tab.id,
              sql: tab.sql,
              isRunning: tab.isRunning,
              safety: ctrl.analyzeActiveSql(),
              accessMode: session.accessMode,
              isProduction: session.environment == DbEnvironmentTag.production,
              initiallyCollapsed:
                  AdaptiveLayout.of(context) == ViewportClass.compact &&
                  tab.isTableTab,
              editorFontSize: ctrl.editorFontSize,
              onChanged: ctrl.updateActiveSql,
              onRun:
                  ({overrideSql}) =>
                      ctrl.runActiveQuery(overrideSql: overrideSql),
              onCancel: ctrl.cancelActiveQuery,
              supportsCancel: session.supportsCancel,
              onDryRun:
                  ({overrideSql}) =>
                      ctrl.dryRunActiveQuery(overrideSql: overrideSql),
              onExplain:
                  ({overrideSql}) =>
                      _openExplainDialog(overrideSql: overrideSql),
              savedQueries: ctrl.savedQueries,
              queryHistory: ctrl.queryHistory,
              engine: session.engine,
              schemaTree: ctrl.schemaTree,
              tableColumnsCache: ctrl.tableColumnsCache,
              activeTableName: tab.selectedTable,
              onPrefetchTableColumns: ctrl.prefetchColumnsForAutocomplete,
              onClearQueryHistory: ctrl.clearQueryHistory,
              onSaveQuery:
                  (title, sql) =>
                      ctrl.saveQuerySnippet(title: title, sql: sql),
              onDeleteSavedQuery: ctrl.deleteQuerySnippet,
            ),
          Expanded(
            child:
                isRedisKeyspaceTab
                    ? RedisWorkspacePane(
                      session: session,
                      tab: tab,
                      cliVisible: _noSqlCliVisible,
                      onToggleCli:
                          () => setState(
                            () => _noSqlCliVisible = !_noSqlCliVisible,
                          ),
                      onRefresh: ctrl.refreshActiveTable,
                      onSetAutoRefresh: ctrl.setActiveAutoRefresh,
                      onAddKey: _openCreateTableDialog,
                      onSwitchDatabase: ctrl.switchRedisDatabase,
                      onExecuteCommands:
                          (cmds, msg) => ctrl.executeNoSqlCommandsAndRefresh(
                            cmds,
                            successMessage: msg,
                          ),
                      onRunCliPreset: (cmd) {
                        ctrl.addNewTab(title: 'Redis CLI', initialSql: cmd);
                        ctrl.runActiveQuery(overrideSql: cmd);
                      },
                    )
                    : isMongoCollectionTab
                    ? MongoWorkspacePane(
                      session: session,
                      tab: tab,
                      cliVisible: _noSqlCliVisible,
                      tableViewChild: _buildResultGridPane(
                        context,
                        ctrl,
                        session,
                        tab,
                      ),
                      onToggleCli:
                          () => setState(
                            () => _noSqlCliVisible = !_noSqlCliVisible,
                          ),
                      onRefresh: ctrl.refreshActiveTable,
                      onSetAutoRefresh: ctrl.setActiveAutoRefresh,
                      onRunCollectionQuery: (cmd) async {
                        ctrl.updateActiveSql(cmd);
                        await ctrl.runActiveQuery(overrideSql: cmd);
                      },
                      onExecuteCommands:
                          (cmds, msg) => ctrl.executeNoSqlCommandsAndRefresh(
                            cmds,
                            successMessage: msg,
                          ),
                      onRunRawCommand: ctrl.runRawNoSqlQuery,
                      onDropCollection:
                          () => ctrl.dropMongoCollection(
                            dbName: tab.selectedSchema,
                            collection: tab.selectedTable!,
                          ),
                    )
                    : _buildResultGridPane(context, ctrl, session, tab),
          ),
        ] else
          Expanded(child: _buildConnectedOverview(context, c, ctrl, session)),
      ],
    );
  }

  Widget _buildResultGridPane(
    BuildContext context,
    WorkspaceController ctrl,
    ActiveSessionModel session,
    QueryTabModel tab,
  ) {
    return ResultGridPane(
              session: session,
              tab: tab,
              defaultPageSize: ctrl.defaultPageSize,
              availableTables: ctrl.availableTables,
              onLoadTableColumns: ctrl.loadColumnsForTable,
              onChangeView: ctrl.setActiveResultView,
              onSelectCell: ctrl.inspectCell,
              onSelectRow: ctrl.selectExistingRow,
              onSelectNewRow: ctrl.selectNewRow,
              onRefresh: ctrl.refreshActiveTable,
              onSetAutoRefresh: ctrl.setActiveAutoRefresh,
              onAddRows: (count) => ctrl.stageAddRows(count: count),
              onSetAddRowPlacement: ctrl.setAddRowPlacement,
              onDeleteSelectedRow: ctrl.toggleDeleteSelectedRow,
              onCommitChanges: ctrl.commitActiveTableChanges,
              onRollbackChanges: ctrl.rollbackActiveTableChanges,
              onInlineEditCell:
                  (rowIdx, colName, val) => ctrl.stageCellEdit(
                    rowIndex: rowIdx,
                    columnName: colName,
                    newValue: val,
                  ),
              onInlineEditNewRowCell:
                  (tempId, colName, val) => ctrl.stageNewRowCellEdit(
                    tempId: tempId,
                    columnName: colName,
                    newValue: val,
                  ),
              onToggleSort: ctrl.toggleColumnSort,
              onApplyFilter: ctrl.applyColumnFilter,
              onClearFilter: ctrl.clearColumnFilter,
              onClearAllFilters: ctrl.clearAllFilters,
              onGoToPage: ctrl.goToPage,
              onChangePageSize: ctrl.setPageSize,
              onAddColumn:
                  (col) => ctrl.addColumn(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    column: col,
                  ),
              onAlterColumn:
                  (alter) => ctrl.alterColumn(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    alter: alter,
                  ),
              onDropColumn:
                  (colName) => ctrl.dropColumn(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    columnName: colName,
                  ),
              onCreateIndex:
                  (input) => ctrl.createIndex(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    input: input,
                  ),
              onDropIndex:
                  (name) => ctrl.dropIndex(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    indexName: name,
                  ),
              onAddForeignKey:
                  (input) => ctrl.addForeignKey(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    input: input,
                  ),
              onDropForeignKey:
                  (name) => ctrl.dropForeignKey(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    fkName: name,
                  ),
              onAddConstraint:
                  (input) => ctrl.addConstraint(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    input: input,
                  ),
              onDropConstraint:
                  (name) => ctrl.dropConstraint(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    constraintName: name,
                  ),
              onCreateTrigger:
                  (ddlSql) => ctrl.createTrigger(
                    table: tab.selectedTable!,
                    ddlSql: ddlSql,
                  ),
              onDropTrigger:
                  (name) => ctrl.dropTrigger(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                    triggerName: name,
                  ),
              onTruncateTable:
                  () => ctrl.truncateTable(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                  ),
              onDropTable:
                  () => ctrl.dropTable(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable!,
                  ),
              onRenameTable:
                  () => _openRenameTableDialog(
                    tab.selectedSchema,
                    tab.selectedTable!,
                  ),
              onDuplicateTable:
                  () => _openDuplicateTableDialog(
                    tab.selectedSchema,
                    tab.selectedTable!,
                  ),
              onEditPrimaryKey: _openEditPrimaryKeyDialog,
              onEditTableComment: _openTableCommentDialog,
              onExportTable:
                  () => _openExportTableDialog(
                    tab.selectedSchema,
                    tab.selectedTable!,
                  ),
              onImportRows: _openImportRowsDialog,
              onBackupTable:
                  () => _openBackupRestoreDialog(
                    initialSchema: tab.selectedSchema,
                    preselectedTables: [tab.selectedTable!],
                  ),
              onOpenMaintenance:
                  () => _openMaintenanceDialog(
                    schema: tab.selectedSchema,
                    table: tab.selectedTable,
                  ),
              onEditView:
                  () => _openCreateViewDialog(
                    schema: tab.selectedSchema,
                    existingName: tab.selectedTable,
                    isMaterialized: tab.isMaterializedViewTab,
                  ),
              onRefreshMaterializedView:
                  () => ctrl.refreshMaterializedView(
                    schema: tab.selectedSchema,
                    name: tab.selectedTable!,
                  ),
              onDropView:
                  () => ctrl.dropView(
                    schema: tab.selectedSchema,
                    name: tab.selectedTable!,
                    isMaterialized: tab.isMaterializedViewTab,
                  ),
              onCreatePartition:
                  () => _openCreatePartitionDialog(
                    tab.selectedSchema,
                    tab.selectedTable!,
                  ),
              onDetachPartition:
                  (partName) => ctrl.detachPartition(
                    schema: tab.selectedSchema,
                    parentTable: tab.selectedTable!,
                    partitionName: partName,
                  ),
              onDropPartition:
                  (partName) => ctrl.dropPartition(
                    schema: tab.selectedSchema,
                    parentTable: tab.selectedTable!,
                    partitionName: partName,
                  ),
              onUndoStaged: ctrl.undoStagedEdit,
              onRedoStaged: ctrl.redoStagedEdit,
              onReviewChanges: _openReviewChangesDialog,
              onDuplicateSelectedRow: ctrl.duplicateSelectedRow,
              onPasteRowsFromText: ctrl.pasteRowsFromClipboardText,
              onFindReplace: _openFindReplaceDialog,
              onToggleRowChecked: ctrl.toggleRowChecked,
              onToggleSelectAllRows: ctrl.toggleSelectAllRows,
              onClearCheckedRows: ctrl.clearCheckedRows,
              onBulkDeleteCheckedRows: ctrl.bulkDeleteCheckedRows,
              onBulkEditCheckedColumn: _openBulkEditDialog,
              onCopyCheckedRows: (fmt) {
                final text = ctrl.formatCheckedRowsForCopy(fmt);
                if (text.isNotEmpty) {
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Copied ${tab.checkedRowIndices.length} row(s) as ${fmt.toUpperCase()}',
                      ),
                      duration: const Duration(seconds: 2),
                    ),
                  );
                }
              },
              onJumpToForeignKey: (fk, val) {
                final refCol =
                    fk.refColumns.isNotEmpty ? fk.refColumns.first : 'id';
                ctrl.openTableFiltered(
                  schema: fk.refSchema,
                  table: fk.refTable,
                  filterColumn: refCol,
                  filterValue: val,
                );
              },
              onExportQueryResult: _openExportQueryResultDialog,
              onOpenColumnStats: _openColumnStatsDialog,
              onOpenColumnVisibility: _openColumnVisibilityDialog,
              onQuickSearchChanged: ctrl.setActiveQuickSearch,
            );
  }

}

