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
import 'widgets/sql_editor_pane.dart';
import 'widgets/table_ddl_dialogs.dart';
import 'widgets/transaction_bar.dart';

class WorkspaceShell extends StatefulWidget {
  const WorkspaceShell({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _noSqlCliVisible = false;

  Future<void> _openConnectionDialog({ConnectionProfile? initial}) async {
    final result = await showDialog<ConnectionDialogResult>(
      context: context,
      builder:
          (_) => ConnectionDialog(
            initialProfile: initial,
            onTestConnection: widget.controller.testConnection,
          ),
    );
    if (result == null) return;
    if (result.connectImmediately) {
      await widget.controller.connectProfile(result.profile);
    } else {
      await widget.controller.saveProfile(result.profile, notifyUser: true);
    }
  }

  Future<void> _openCreateTableDialog() async {
    final session = widget.controller.activeSession;
    if (session == null) return;

    if (session.engine == DbEngineKind.redis) {
      final cmds = await showDialog<List<String>>(
        context: context,
        builder:
            (_) => AddRedisKeyDialog(
              initialPrefix: widget.controller.activeTab?.selectedTable,
            ),
      );
      if (cmds != null && cmds.isNotEmpty) {
        await widget.controller.executeNoSqlCommandsAndRefresh(
          cmds,
          successMessage: 'Redis key saved',
        );
      }
      return;
    }

    if (session.engine == DbEngineKind.mongoDb) {
      final collName = await showDialog<String>(
        context: context,
        builder: (_) => const CreateMongoCollectionDialog(),
      );
      if (collName != null && collName.trim().isNotEmpty) {
        await widget.controller.executeNoSqlCommandsAndRefresh(
          ['db.createCollection("${collName.trim()}")'],
          successMessage: 'Collection "${collName.trim()}" created',
        );
      }
      return;
    }

    final defaultSchema =
        session.engine == DbEngineKind.postgres ? 'public' : null;
    final res = await showDialog<CreateTableDialogResult>(
      context: context,
      builder:
          (_) => CreateTableDialog(
            engine: session.engine,
            defaultSchema: defaultSchema,
          ),
    );
    if (res != null) {
      await widget.controller.createTable(
        schema: res.schema,
        table: res.table,
        columns: res.columns,
      );
    }
  }

  Future<void> _openCreateViewDialog({
    String? schema,
    String? existingName,
    bool isMaterialized = false,
  }) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final defaultSchema =
        schema ?? (session.engine == DbEngineKind.postgres ? 'public' : null);
    String? initialQuery;
    if (existingName != null) {
      initialQuery = await widget.controller.getViewDefinition(
        schema: defaultSchema,
        name: existingName,
        isMaterialized: isMaterialized,
      );
    }
    if (!mounted) return;
    final res = await showDialog<ViewEditorResult>(
      context: context,
      builder:
          (_) => ViewEditorDialog(
            engine: session.engine,
            schema: defaultSchema,
            existingName: existingName,
            initialQuery: initialQuery,
            initialMaterialized: isMaterialized,
          ),
    );
    if (res != null) {
      await widget.controller.createOrReplaceView(
        schema: defaultSchema,
        name: res.name,
        querySql: res.querySql,
        isMaterialized: res.isMaterialized,
      );
    }
  }

  Future<void> _openCreateNamespaceDialog() async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => CreateNamespaceDialog(engine: session.engine),
    );
    if (name != null && name.isNotEmpty) {
      await widget.controller.createNamespace(name);
    }
  }

  Future<void> _confirmDropNamespace(String name) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final c = context.deckColors;
    var cascade = false;
    final label = session.engine == DbEngineKind.postgres ? 'Schema' : 'Database';
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, setModal) => AlertDialog(
                  title: Text('Drop $label "$name"?'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'This permanently drops $label "$name". Make sure you have a backup.',
                      ),
                      if (session.engine == DbEngineKind.postgres) ...[
                        const SizedBox(height: 10),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('CASCADE (drop all objects inside)'),
                          value: cascade,
                          onChanged: (v) => setModal(() => cascade = v),
                        ),
                      ],
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: c.danger),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: Text('Drop $label'),
                    ),
                  ],
                ),
          ),
    );
    if (ok == true) {
      await widget.controller.dropNamespace(name, cascade: cascade);
    }
  }

  Future<void> _openRenameTableDialog(String? schema, String table) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final newName = await showDialog<String>(
      context: context,
      builder:
          (_) => RenameTableDialog(
            engine: session.engine,
            schema: schema,
            currentName: table,
          ),
    );
    if (newName != null && newName.isNotEmpty) {
      await widget.controller.renameTable(
        schema: schema,
        table: table,
        newName: newName,
      );
    }
  }

  Future<void> _openDuplicateTableDialog(String? schema, String table) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final res = await showDialog<DuplicateTableResult>(
      context: context,
      builder:
          (_) => DuplicateTableDialog(
            engine: session.engine,
            schema: schema,
            sourceTable: table,
          ),
    );
    if (res != null) {
      await widget.controller.duplicateTable(
        schema: schema,
        table: table,
        newName: res.newName,
        copyData: res.copyData,
      );
    }
  }

  Future<void> _openEditPrimaryKeyDialog(TableDetailsModel details) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final existingPk =
        details.constraints
            .where((con) => con.kind.toUpperCase() == 'PRIMARY KEY')
            .map((con) => con.name)
            .firstOrNull;
    final cols = await showDialog<List<String>>(
      context: context,
      builder:
          (_) => EditPrimaryKeyDialog(
            engine: session.engine,
            schema: details.schema,
            tableName: details.name,
            columns: details.columns,
            existingPkConstraintName: existingPk,
          ),
    );
    if (cols != null && cols.isNotEmpty) {
      await widget.controller.setPrimaryKey(
        schema: details.schema,
        table: details.name,
        columns: cols,
      );
    }
  }

  Future<void> _openTableCommentDialog(TableDetailsModel details) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final comment = await showDialog<String>(
      context: context,
      builder:
          (_) => TableCommentDialog(
            engine: session.engine,
            schema: details.schema,
            tableName: details.name,
            initialComment: details.tableComment,
          ),
    );
    if (comment != null) {
      await widget.controller.setTableComment(
        schema: details.schema,
        table: details.name,
        comment: comment.isEmpty ? null : comment,
      );
    }
  }

  Future<void> _openExportTableDialog(String? schema, String table) async {
    await showDialog<void>(
      context: context,
      builder:
          (_) => ExportTableDialog(
            tableName: table,
            schema: schema,
            onGenerateExport:
                ({required format, required limit}) =>
                    widget.controller.exportTableData(
                      schema: schema,
                      table: table,
                      format: format,
                      limit: limit,
                    ),
          ),
    );
  }

  Future<void> _openImportRowsDialog(TableDetailsModel details) async {
    final rows = await showDialog<List<List<ColumnValueEntry>>>(
      context: context,
      builder:
          (_) => ImportRowsDialog(
            tableName: details.name,
            targetColumns: details.columns.map((c) => c.name).toList(),
          ),
    );
    if (rows != null && rows.isNotEmpty) {
      await widget.controller.importRows(
        schema: details.schema,
        table: details.name,
        rows: rows,
      );
    }
  }

  Future<void> _openRunSqlScriptDialog() async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final script = await showDialog<String>(
      context: context,
      builder: (_) => RunSqlScriptDialog(engine: session.engine),
    );
    if (script != null && script.isNotEmpty) {
      await widget.controller.executeSqlScript(script);
    }
  }

  Future<void> _openCreatePartitionDialog(
    String? schema,
    String parentTable,
  ) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    final res = await showDialog<CreatePartitionResult>(
      context: context,
      builder:
          (_) => CreatePartitionDialog(
            engine: session.engine,
            schema: schema,
            parentTable: parentTable,
          ),
    );
    if (res != null) {
      await widget.controller.createPartition(
        schema: schema,
        parentTable: parentTable,
        partitionName: res.partitionName,
        boundClause: res.boundClause,
      );
    }
  }

  Future<void> _openPostgresObjectsDialog() async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => PostgresObjectsDialog(
            isFullMode: session.accessMode == DbAccessMode.full,
            defaultSchema:
                widget.controller.availableSchemas.firstOrNull ?? 'public',
            onLoadObjects: widget.controller.listDatabaseObjects,
            onCreateEnum: widget.controller.createEnumType,
            onAddEnumValue: widget.controller.addEnumValue,
            onDropEnum: widget.controller.dropEnumType,
            onSetSequenceValue: widget.controller.setSequenceValue,
          ),
    );
  }

  Future<void> _openMaintenanceDialog({String? schema, String? table}) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => MaintenanceDialog(
            engine: session.engine,
            schema: schema,
            tableName: table,
            onRunOperation:
                (op) => widget.controller.runMaintenance(
                  schema: schema,
                  table: table,
                  operation: op,
                ),
          ),
    );
  }

  Future<void> _openDdlHistoryDialog() async {
    await showDialog<void>(
      context: context,
      builder:
          (_) => DdlHistoryDialog(
            entries: widget.controller.ddlHistory,
            migrationScript: widget.controller.exportDdlMigrationScript(),
            onClear: widget.controller.clearDdlHistory,
          ),
    );
  }

  Future<void> _openErDiagramDialog() async {
    await showDialog<void>(
      context: context,
      builder:
          (_) => ErDiagramDialog(
            schemas: widget.controller.availableSchemas,
            onLoadDiagram: widget.controller.loadErDiagram,
            onOpenTable: (schema, tableName) {
              widget.controller.openTable(
                SchemaNodeModel(
                  id: '${schema ?? "main"}.table.$tableName',
                  name: tableName,
                  schema: schema,
                  kind: 'table',
                ),
              );
            },
          ),
    );
  }

  Future<void> _openBackupRestoreDialog({
    String? initialSchema,
    List<String>? preselectedTables,
    String initialTab = 'backup',
  }) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => BackupRestoreDialog(
            session: session,
            availableTables: widget.controller.availableTables,
            availableSchemas: widget.controller.availableSchemas,
            initialSchema: initialSchema,
            preselectedTables: preselectedTables,
            initialTab: initialTab,
            onRunBackup: widget.controller.backupDatabase,
            onInspectBackupFile: widget.controller.inspectBackupFile,
            onRunRestore: widget.controller.restoreBackup,
          ),
    );
  }

  Future<void> _openReviewChangesDialog() async {
    final session = widget.controller.activeSession;
    final tab = widget.controller.activeTab;
    if (session == null || tab == null) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => ReviewStagedChangesDialog(
            engine: session.engine,
            tab: tab,
            onRevertCell: widget.controller.revertCellEdit,
            onRevertDeletedRow: widget.controller.revertDeletedRow,
            onRemoveAddedRow: widget.controller.removeAddedRow,
            onCommitAll: widget.controller.commitActiveTableChanges,
            onRollbackAll: widget.controller.rollbackActiveTableChanges,
          ),
    );
  }

  Future<void> _openBulkEditDialog() async {
    final tab = widget.controller.activeTab;
    final cols =
        tab?.result?.columns
            .map((c) => c.name)
            .where((col) => tab.canEditColumn(col))
            .toList() ??
        const [];
    if (tab == null || cols.isEmpty || tab.checkedRowIndices.isEmpty) return;
    final res = await showDialog<BulkEditColumnResult>(
      context: context,
      builder:
          (_) => BulkEditColumnDialog(
            columns: cols,
            selectedCount: tab.checkedRowIndices.length,
          ),
    );
    if (res != null) {
      widget.controller.bulkEditCheckedColumn(res.column, res.value);
    }
  }

  Future<void> _openFindReplaceDialog() async {
    final session = widget.controller.activeSession;
    final tab = widget.controller.activeTab;
    if (session == null || tab == null) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => FindReplaceDialog(
            tab: tab,
            canWrite:
                tab.supportsRowEditing &&
                session.accessMode != DbAccessMode.read,
            onReplaceAll: widget.controller.findAndReplaceStaged,
          ),
    );
  }

  Future<String?> _openForeignKeyLookupDialog(TableForeignKeyModel fk) {
    return showDialog<String>(
      context: context,
      builder:
          (_) => ForeignKeyLookupDialog(
            fk: fk,
            onQueryLookup: widget.controller.queryForeignKeyLookup,
          ),
    );
  }

  Future<void> _openExplainDialog({String? overrideSql}) async {
    await showDialog<void>(
      context: context,
      builder:
          (_) => ExplainPlanDialog(
            onLoadPlan:
                () => widget.controller.explainActiveQuery(
                  overrideSql: overrideSql,
                ),
          ),
    );
  }

  Future<void> _openColumnStatsDialog(String columnName) async {
    final tab = widget.controller.activeTab;
    if (tab == null || !tab.isTableTab) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => ColumnStatsDialog(
            tableName: tab.selectedTable!,
            columnName: columnName,
            onLoadStats:
                () => widget.controller.loadColumnStats(
                  schema: tab.selectedSchema,
                  table: tab.selectedTable!,
                  column: columnName,
                ),
          ),
    );
  }

  Future<void> _openExportQueryResultDialog() async {
    final tab = widget.controller.activeTab;
    if (tab == null || tab.result == null || !tab.result!.isTabular) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => ExportQueryResultDialog(
            title: tab.title,
            result: tab.result!,
          ),
    );
  }

  Future<void> _openColumnVisibilityDialog() async {
    final tab = widget.controller.activeTab;
    final cols = tab?.result?.columns;
    if (tab == null || cols == null || cols.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => ColumnVisibilityDialog(
            columns: cols,
            pinnedColumns: tab.pinnedColumns,
            hiddenColumns: tab.hiddenColumns,
            onTogglePin: widget.controller.togglePinColumn,
            onToggleHide: widget.controller.toggleHideColumn,
            onReset: widget.controller.resetColumnVisibility,
          ),
    );
  }

  Future<void> _openServerMonitorDialog() async {
    await showDialog<void>(
      context: context,
      builder:
          (_) => ServerMonitorDialog(
            onLoadMonitor: widget.controller.loadServerMonitor,
          ),
    );
  }

  Future<void> _openDatabaseObjectInspector(SchemaNodeModel node) async {
    final session = widget.controller.activeSession;
    if (session == null) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => DatabaseObjectInspectorDialog(
            engine: session.engine,
            node: node,
            onRunInspectQuery: widget.controller.runRawNoSqlQuery,
            onOpenInEditor: (sql) {
              widget.controller.addNewTab(
                title: node.name,
                initialSql: sql,
              );
            },
            onOpenPostgresObjects:
                session.engine == DbEngineKind.postgres
                    ? _openPostgresObjectsDialog
                    : null,
            canDrop: session.accessMode == DbAccessMode.full,
            onDropObject: widget.controller.executeDdlStatements,
          ),
    );
  }

  Future<void> _openCreateDatabaseObjectDialog(
    CreateDatabaseObjectKind kind, {
    String? initialSchema,
  }) async {
    final session = widget.controller.activeSession;
    if (session == null) return;

    Future<List<({String name, String detail})>> loadAvailableExtensions() async {
      final query =
          session.engine == DbEngineKind.postgres
              ? "SELECT name, COALESCE(default_version || ' — ' || comment, '') AS detail FROM pg_catalog.pg_available_extensions WHERE installed_version IS NULL ORDER BY name LIMIT 40"
              : "SELECT extension_name AS name, COALESCE(description, '') AS detail FROM duckdb_extensions() WHERE NOT loaded ORDER BY extension_name LIMIT 40";
      final res = await widget.controller.runRawNoSqlQuery(query);
      if (!res.isTabular) return const [];
      return [
        for (final row in res.rows)
          if (row.isNotEmpty && !row[0].isNull)
            (
              name: row[0].displayText,
              detail: row.length > 1 && !row[1].isNull ? row[1].displayText : '',
            ),
      ];
    }

    await showDialog<bool>(
      context: context,
      builder:
          (_) => CreateDatabaseObjectDialog(
            engine: session.engine,
            kind: kind,
            availableSchemas: widget.controller.availableSchemas,
            availableTables:
                widget.controller.availableTables.map((t) => t.name).toList(),
            initialSchema: initialSchema,
            onLoadAvailableExtensions:
                kind == CreateDatabaseObjectKind.extension
                    ? loadAvailableExtensions
                    : null,
            onExecuteStatements: widget.controller.executeDdlStatements,
            onOpenInEditor: (sql) {
              widget.controller.addNewTab(
                title: 'New ${kind.shortLabel}',
                initialSql: sql,
              );
            },
          ),
    );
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
                ctrl.themeMode == ThemeMode.light
                    ? 'Switch to Dark Mode'
                    : 'Switch to Light Mode',
            onPressed: ctrl.toggleTheme,
            icon: Icon(
              ctrl.themeMode == ThemeMode.light
                  ? Icons.dark_mode_outlined
                  : Icons.light_mode_outlined,
              size: 19,
            ),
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
              onChanged: ctrl.updateActiveSql,
              onRun:
                  ({overrideSql}) =>
                      ctrl.runActiveQuery(overrideSql: overrideSql),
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

  Widget _buildConnectedOverview(
    BuildContext context,
    DbDeckColors c,
    WorkspaceController ctrl,
    ActiveSessionModel session,
  ) {
    final tables = ctrl.availableTables;
    var viewCount = 0;
    void countViews(List<SchemaNodeModel> nodes) {
      for (final n in nodes) {
        if (n.kind == 'view' || n.kind == 'materialized_view') viewCount++;
        if (n.children.isNotEmpty) countViews(n.children);
      }
    }

    countViews(ctrl.schemaTree);

    final modeColor = switch (session.accessMode) {
      DbAccessMode.read => c.success,
      DbAccessMode.readWrite => c.warning,
      DbAccessMode.full => c.danger,
    };
    final modeBg = switch (session.accessMode) {
      DbAccessMode.read => c.successSoft,
      DbAccessMode.readWrite => c.warningSoft,
      DbAccessMode.full => c.dangerSoft,
    };

    return Center(
      key: const Key('connected_overview_panel'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        DbEngineIcon(
                          engine: session.engine,
                          size: 44,
                          showBadge: true,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                session.connectionName,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: c.textPrimary,
                                  letterSpacing: -0.3,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 5),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  _overviewChip(
                                    session.engine.label,
                                    c.accent,
                                    c.accentSoft,
                                  ),
                                  _overviewChip(
                                    session.environment.label,
                                    c.textSecondary,
                                    c.surfaceSubtle,
                                  ),
                                  _overviewChip(
                                    session.accessMode.label,
                                    modeColor,
                                    modeBg,
                                  ),
                                  if (session.viaSshTunnel)
                                    _overviewChip(
                                      'SSH Tunnel',
                                      c.success,
                                      c.successSoft,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        _overviewStat(
                          c,
                          session.engine == DbEngineKind.redis
                              ? Icons.vpn_key_outlined
                              : Icons.table_chart_outlined,
                          '${tables.length}',
                          session.engine == DbEngineKind.redis
                              ? 'Keyspaces'
                              : (session.engine == DbEngineKind.mongoDb
                                  ? 'Collections'
                                  : 'Tables'),
                        ),
                        if (session.engine.isSql)
                          _overviewStat(
                            c,
                            Icons.visibility_outlined,
                            '$viewCount',
                            'Views',
                          ),
                        if (session.engine != DbEngineKind.redis)
                          _overviewStat(
                            c,
                            Icons.folder_outlined,
                            '${ctrl.availableSchemas.length}',
                            session.engine == DbEngineKind.mongoDb
                                ? 'Databases'
                                : 'Schemas',
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: const Key('overview_new_query_btn'),
                          onPressed: () => ctrl.addNewTab(initialSql: ''),
                          icon: const Icon(Icons.code_rounded, size: 17),
                          label: Text(
                            session.engine == DbEngineKind.redis
                                ? 'New Redis Console'
                                : (session.engine == DbEngineKind.mongoDb
                                    ? 'New MongoDB Query'
                                    : 'New SQL Query'),
                          ),
                        ),
                        if (session.engine == DbEngineKind.redis &&
                            session.accessMode != DbAccessMode.read)
                          OutlinedButton.icon(
                            key: const Key('overview_add_redis_key_btn'),
                            onPressed: _openCreateTableDialog,
                            icon: const Icon(Icons.vpn_key_outlined, size: 16),
                            label: const Text('Add Key'),
                          ),
                        if (session.engine == DbEngineKind.mongoDb &&
                            session.accessMode == DbAccessMode.full)
                          OutlinedButton.icon(
                            key: const Key('overview_create_collection_btn'),
                            onPressed: _openCreateTableDialog,
                            icon: const Icon(
                              Icons.create_new_folder_outlined,
                              size: 16,
                            ),
                            label: const Text('Create Collection'),
                          ),
                        OutlinedButton.icon(
                          key: const Key('overview_monitor_btn'),
                          onPressed: _openServerMonitorDialog,
                          icon: const Icon(
                            Icons.monitor_heart_outlined,
                            size: 16,
                          ),
                          label: const Text('Server Monitor'),
                        ),
                        if (session.engine.isSql) ...[
                          OutlinedButton.icon(
                            key: const Key('overview_er_map_btn'),
                            onPressed: _openErDiagramDialog,
                            icon: const Icon(Icons.hub_outlined, size: 16),
                            label: const Text('ER Diagram'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('overview_backup_btn'),
                            onPressed: _openBackupRestoreDialog,
                            icon: const Icon(Icons.backup_outlined, size: 16),
                            label: const Text('Backup'),
                          ),
                          if (session.accessMode == DbAccessMode.full)
                            OutlinedButton.icon(
                              key: const Key('overview_create_table_btn'),
                              onPressed: _openCreateTableDialog,
                              icon: const Icon(
                                Icons.add_box_outlined,
                                size: 16,
                              ),
                              label: const Text('Create Table'),
                            ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (tables.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  session.engine == DbEngineKind.redis
                      ? 'QUICK OPEN KEYSPACES'
                      : (session.engine == DbEngineKind.mongoDb
                          ? 'QUICK OPEN COLLECTIONS'
                          : 'QUICK OPEN TABLES'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tbl in tables.take(12))
                      InkWell(
                        key: Key('overview_table_${tbl.name}'),
                        borderRadius: BorderRadius.circular(9),
                        onTap: () => ctrl.openTable(tbl),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: c.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.table_chart_outlined,
                                size: 15,
                                color: c.accent,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                tbl.name,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.textPrimary,
                                ),
                              ),
                              if (tbl.rowCountEstimate != null) ...[
                                const SizedBox(width: 6),
                                Text(
                                  '${tbl.rowCountEstimate}',
                                  style: TextStyle(
                                    fontFamily: DbDeckTheme.monoFontFamily,
                                    fontSize: 11,
                                    color: c.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Text(
                'Select any table from the left sidebar or start a New SQL Query. No table data is queried automatically on connect so Production & SSH sessions stay fast and safe.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: c.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overviewChip(String label, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  Widget _overviewStat(
    DbDeckColors c,
    IconData icon,
    String value,
    String label,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: c.textSecondary),
          const SizedBox(width: 6),
          Text(
            value,
            style: TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 12, color: c.textMuted)),
        ],
      ),
    );
  }

  Widget _buildWelcomeCanvas(
    BuildContext context,
    DbDeckColors c,
    WorkspaceController ctrl,
  ) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const DbDeckLogo(size: 48, borderRadius: 13),
                  const SizedBox(width: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Tablet-First · Native GPU UI · Rust Core',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Welcome to DBDeck',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Connect to PostgreSQL, MySQL, MariaDB, or SQLite with pure-Rust SSH tunneling, pinned transactions, and a consistent workspace across Android tablets, iPad, and desktop.',
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.55,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed:
                        ctrl.isConnecting ? null : () => _openConnectionDialog(),
                    icon: const Icon(Icons.add_link_rounded, size: 18),
                    label: const Text('New Database Connection'),
                  ),
                  OutlinedButton.icon(
                    onPressed:
                        ctrl.isConnecting ? null : ctrl.connectDemoSqlite,
                    icon:
                        ctrl.isConnecting
                            ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                            : const Icon(Icons.science_outlined, size: 18),
                    label: const Text('Launch Demo SQLite Workspace'),
                  ),
                ],
              ),
              if (ctrl.savedProfiles.isNotEmpty) ...[
                const SizedBox(height: 28),
                Text(
                  'SAVED CONNECTIONS (1-TAP RECONNECT)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final profile in ctrl.savedProfiles)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap:
                            ctrl.isConnecting
                                ? null
                                : () => ctrl.connectProfile(profile),
                        child: Container(
                          width: 215,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: c.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  DbEngineIcon(
                                    engine: profile.engine,
                                    size: 24,
                                    showBadge: true,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      profile.name,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: c.textPrimary,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Edit connection',
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 28,
                                      minHeight: 28,
                                    ),
                                    icon: Icon(
                                      Icons.edit_outlined,
                                      size: 16,
                                      color: c.textSecondary,
                                    ),
                                    onPressed:
                                        () => _openConnectionDialog(
                                          initial: profile,
                                        ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${profile.engine.label} · ${profile.host ?? profile.filePath ?? ":memory:"}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: c.textSecondary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: switch (profile.accessMode) {
                                        DbAccessMode.read => c.successSoft,
                                        DbAccessMode.readWrite => c.warningSoft,
                                        DbAccessMode.full => c.dangerSoft,
                                      },
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      profile.accessMode.badge,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: switch (profile.accessMode) {
                                          DbAccessMode.read => c.success,
                                          DbAccessMode.readWrite => c.warning,
                                          DbAccessMode.full => c.danger,
                                        },
                                      ),
                                    ),
                                  ),
                                  if (profile.hasStoredCredentials)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.successSoft,
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.lock_outline_rounded,
                                            size: 11,
                                            color: c.success,
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            'Vault Saved',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: c.success,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (profile.sshTunnel != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.accentSoft,
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        'SSH',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.accent,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 28),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _FeatureCard(
                    icon: Icons.extension_outlined,
                    title: 'Modular Drivers',
                    subtitle: 'Postgres, MySQL, MariaDB, SQLite — ready for MongoDB & Redis.',
                  ),
                  _FeatureCard(
                    icon: Icons.shield_outlined,
                    title: 'Pure-Rust SSH Tunnel',
                    subtitle: 'Password or PEM private key with keepalive & host fingerprint.',
                  ),
                  _FeatureCard(
                    icon: Icons.lock_clock_outlined,
                    title: 'Pinned Transactions',
                    subtitle: 'Dedicated session per tab with Savepoints, Commit & Rollback.',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return Container(
      width: 210,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.accent),
          const SizedBox(height: 10),
          Text(
            title,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: c.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
