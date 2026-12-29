part of 'workspace_controller.dart';

extension WorkspaceControllerStaging on WorkspaceController {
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
      _notify();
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
    _notify();
  }

  // --- Staged Row Editing (Blue = Edited, Green = Added, Red = Deleted) ---

  void selectExistingRow(int rowIndex) {
    final tab = activeTab;
    if (tab == null) return;
    tab.selectedRowIndex = rowIndex;
    tab.selectedNewRowId = null;
    _notify();
  }

  void selectNewRow(String tempId) {
    final tab = activeTab;
    if (tab == null) return;
    tab.selectedNewRowId = tempId;
    tab.selectedRowIndex = null;
    _notify();
  }

  void setAddRowPlacement(AddRowPlacement placement) {
    final tab = activeTab;
    if (tab == null) return;
    tab.addRowPlacement = placement;
    _notify();
  }

  void stageAddRows({int count = 1, List<Map<String, String?>>? presetRows}) {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.isTableTab) return;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Adding rows requires Read-Write or Full access mode.';
      _notify();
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
    _notify();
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
      _notify();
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
    _notify();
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
    _notify();
  }

  void toggleDeleteSelectedRow() {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.supportsDeleteRow) return;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Deleting rows requires Read-Write or Full access mode.';
      _notify();
      return;
    }

    if (tab.selectedNewRowId != null) {
      tab.pushUndoSnapshot();
      tab.addedRows.removeWhere((r) => r.tempId == tab.selectedNewRowId);
      tab.selectedNewRowId = null;
      _notify();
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
    _notify();
  }

  // --- Undo / Redo, Per-Item Revert, Duplicate, Paste, Bulk Actions & Find/Replace ---

  void undoStagedEdit() {
    final tab = activeTab;
    if (tab == null) return;
    if (tab.undoStaged()) {
      _statusMessage = 'Undid last staged change';
      _notify();
    }
  }

  void redoStagedEdit() {
    final tab = activeTab;
    if (tab == null) return;
    if (tab.redoStaged()) {
      _statusMessage = 'Redid staged change';
      _notify();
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
    _notify();
  }

  void revertRowEdits(int rowIndex) {
    final tab = activeTab;
    if (tab == null || !tab.editedCells.containsKey(rowIndex)) return;
    tab.pushUndoSnapshot();
    tab.editedCells.remove(rowIndex);
    _notify();
  }

  void revertDeletedRow(int rowIndex) {
    final tab = activeTab;
    if (tab == null || !tab.deletedRows.contains(rowIndex)) return;
    tab.pushUndoSnapshot();
    tab.deletedRows.remove(rowIndex);
    _notify();
  }

  void removeAddedRow(String tempId) {
    final tab = activeTab;
    if (tab == null) return;
    tab.pushUndoSnapshot();
    tab.addedRows.removeWhere((r) => r.tempId == tempId);
    if (tab.selectedNewRowId == tempId) tab.selectedNewRowId = null;
    _notify();
  }

  void duplicateSelectedRow() {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.isTableTab) return;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Duplicating rows requires Read-Write or Full access mode.';
      _notify();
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
    _notify();
  }

  int pasteRowsFromClipboardText(String rawText) {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.isTableTab) return 0;
    if (session.accessMode == DbAccessMode.read) {
      _globalError = 'Pasting rows requires Read-Write or Full access mode.';
      _notify();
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
    _notify();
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
    _notify();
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
    _notify();
  }

  void clearCheckedRows() {
    final tab = activeTab;
    if (tab == null) return;
    tab.checkedRowIndices.clear();
    _notify();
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
    _notify();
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
    _notify();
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
      _notify();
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
    _notify();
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
    _notify();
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
    _notify();
  }

  void resetColumnVisibility() {
    final tab = activeTab;
    if (tab == null) return;
    tab.pinnedColumns.clear();
    tab.hiddenColumns.clear();
    _notify();
  }

  void clearQueryHistory() {
    _queryHistory.clear();
    unawaited(_store.saveQueryHistory(_queryHistory));
    _notify();
  }

  void _recordQueryHistory({
    required ActiveSessionModel session,
    required String sql,
    required int elapsedMs,
    int? rowCount,
    String? error,
  }) {
    _queryHistory.insert(
      0,
      QueryHistoryEntry(
        id: 'qh_${DateTime.now().microsecondsSinceEpoch}_${_queryHistoryCounter++}',
        timestamp: DateTime.now(),
        sql: sql,
        elapsedMs: elapsedMs,
        rowCount: rowCount,
        error: error,
        engineName: session.engine.label,
        connectionName: session.connectionName,
      ),
    );
    if (_queryHistory.length > 200) {
      _queryHistory.removeRange(200, _queryHistory.length);
    }
    unawaited(_store.saveQueryHistory(_queryHistory));
  }

  /// Requests server/driver-side cancellation of an in-flight query on the active session.
  Future<void> cancelActiveQuery() async {
    final session = _activeSession;
    final tab = activeTab;
    if (session == null || tab == null || !tab.isRunning) return;
    try {
      await backend.cancelQuery(session.sessionId);
      _statusMessage = 'Cancel signal sent to ${session.engine.label}...';
      _notify();
    } catch (e) {
      _globalError = 'Cancel query failed: $e';
      _notify();
    }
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
    _notify();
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
      _notify();
    } catch (e) {
      _globalError = 'Switch Redis DB failed: $e';
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = 'Drop collection failed: $e';
      _notify();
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
      _notify();
      return true;
    } catch (e) {
      _globalError = e.toString();
      _notify();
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
    _notify();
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
      _notify();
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
    _notify();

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
      _notify();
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
      _notify();
    }
  }
}
