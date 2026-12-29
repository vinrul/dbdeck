part of 'workspace_shell.dart';

extension _WorkspaceShellDialogs on _WorkspaceShellState {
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

  Future<void> _openEditActiveConnectionDialog() async {
    final activeProfile = widget.controller.activeProfile;
    if (activeProfile == null) return;
    final result = await showDialog<ConnectionDialogResult>(
      context: context,
      builder:
          (_) => ConnectionDialog(
            initialProfile: activeProfile,
            isEditingActiveSession: true,
            hasActiveTransactionOrEdits:
                widget.controller.hasUnsavedSessionWork,
            onTestConnection: widget.controller.testConnection,
          ),
    );
    if (result == null) return;
    await widget.controller.applyEditedActiveProfile(
      result.profile,
      reconnect: result.connectImmediately,
    );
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
}
