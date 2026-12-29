part of 'workspace_controller.dart';

extension WorkspaceControllerDdl on WorkspaceController {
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
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = 'Drop table failed: $e';
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
      return rep;
    } catch (e) {
      _globalError = 'SQL Script failed: $e';
      _notify();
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
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = 'Drop view failed: $e';
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = 'Refresh materialized view failed: $e';
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = 'Create enum failed: $e';
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = 'Add enum value failed: $e';
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = 'Drop enum failed: $e';
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = 'Set sequence failed: $e';
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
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
      _notify();
      return rep;
    } catch (e) {
      _globalError = 'Maintenance failed: $e';
      _notify();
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
      _notify();
      return rep;
    } catch (e) {
      _globalError = 'Backup failed: $e';
      _notify();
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
      _notify();
      return rep;
    } catch (e) {
      _globalError = 'Restore failed: $e';
      _notify();
      rethrow;
    }
  }
}
