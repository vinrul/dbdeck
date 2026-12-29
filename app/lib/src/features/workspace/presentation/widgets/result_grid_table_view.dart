part of 'result_grid_pane.dart';

extension _ResultGridTableView on _ResultGridPaneState {
  Widget _buildBody(BuildContext context, DbDeckColors c, QueryTabModel tab) {
    if (tab.isRunning && tab.result == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (tab.error != null) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          margin: const EdgeInsets.all(20),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.dangerSoft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.danger.withValues(alpha: 0.35)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, color: c.danger),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Query Error',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: c.danger,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      tab.error!,
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 12.5,
                        color: c.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (tab.resultView == WorkspaceResultView.structure &&
        tab.tableDetails != null) {
      return _buildStructureView(context, c, tab.tableDetails!);
    }

    if (tab.resultView == WorkspaceResultView.chart &&
        tab.result?.isTabular == true) {
      return QuickChartView(result: tab.result!);
    }

    final result = tab.result;
    if (result == null) {
      return Center(
        child: Text(
          'Run a query or select a table from the sidebar.',
          style: TextStyle(fontSize: 13.5, color: c.textMuted),
        ),
      );
    }

    if (!result.isTabular) {
      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: c.successSoft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.success.withValues(alpha: 0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_outline_rounded, color: c.success),
              const SizedBox(width: 10),
              Text(
                result.message.isNotEmpty
                    ? result.message
                    : 'Statement executed (${result.affectedRows} row(s) affected)',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return _buildTabularGrid(context, c, tab, result);
  }

  Color _typeColor(DbDeckColors c, String rawType) {
    final t = rawType.toLowerCase();
    if (t.contains('uuid')) return c.warning;
    if (t.contains('char') || t.contains('text') || t.contains('clob')) {
      return c.success;
    }
    if (t.contains('int') ||
        t.contains('num') ||
        t.contains('dec') ||
        t.contains('real') ||
        t.contains('float') ||
        t.contains('double')) {
      return c.accent;
    }
    return c.textMuted;
  }

  Widget _buildTabularGrid(
    BuildContext context,
    DbDeckColors c,
    QueryTabModel tab,
    QueryResultModel result,
  ) {
    const double checkColWidth = 36;
    const double rowNumWidth = 50;
    const double colWidth = 196;
    final showChecks = widget.onToggleRowChecked != null;

    // Order visible columns: Pinned columns first, then remaining non-hidden columns.
    final visibleColIndices = <int>[];
    for (final pinned in tab.pinnedColumns) {
      if (tab.hiddenColumns.contains(pinned)) continue;
      final idx = result.columns.indexWhere((col) => col.name == pinned);
      if (idx >= 0 && !visibleColIndices.contains(idx)) {
        visibleColIndices.add(idx);
      }
    }
    for (var i = 0; i < result.columns.length; i++) {
      final name = result.columns[i].name;
      if (tab.hiddenColumns.contains(name) || visibleColIndices.contains(i)) {
        continue;
      }
      visibleColIndices.add(i);
    }

    // Filter rows using Quick Cross-Column Search if active
    final searchQuery = tab.quickSearch.trim().toLowerCase();
    final visibleRowIndices = <int>[];
    for (var rIdx = 0; rIdx < result.rows.length; rIdx++) {
      if (searchQuery.isEmpty) {
        visibleRowIndices.add(rIdx);
        continue;
      }
      final row = result.rows[rIdx];
      final edits = tab.editedCells[rIdx];
      var matched = false;
      for (var cIdx = 0; cIdx < result.columns.length; cIdx++) {
        final colName = result.columns[cIdx].name;
        final text =
            (edits != null && edits.containsKey(colName))
                ? (edits[colName] ?? '')
                : (cIdx < row.length && !row[cIdx].isNull
                    ? row[cIdx].displayText
                    : '');
        if (text.toLowerCase().contains(searchQuery)) {
          matched = true;
          break;
        }
      }
      if (matched) visibleRowIndices.add(rIdx);
    }

    final totalWidth =
        (showChecks ? checkColWidth : 0) +
        rowNumWidth +
        (visibleColIndices.length * colWidth);

    final pkColumns =
        tab.tableDetails?.columns
            .where((col) => col.isPrimaryKey)
            .map((col) => col.name)
            .toSet() ??
        const <String>{};
    final indexedColumns =
        tab.tableDetails?.indexes.expand((i) => i.columns).toSet() ??
        const <String>{};

    final totalDisplayRows = visibleRowIndices.length + tab.addedRows.length;
    final allChecked =
        result.rows.isNotEmpty &&
        tab.checkedRowIndices.length >= result.rows.length;

    return Scrollbar(
      controller: _horizontalController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _horizontalController,
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: totalWidth < 640 ? 640 : totalWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Sticky column headers with Pin, PK/Index icons, color-coded type, Stats, Sort ↑↓, Filter ⌄
              Container(
                height: 46,
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  border: Border(bottom: BorderSide(color: c.borderStrong)),
                ),
                child: Row(
                  children: [
                    if (showChecks)
                      Container(
                        width: checkColWidth,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border(right: BorderSide(color: c.border)),
                        ),
                        child: Checkbox(
                          key: const Key('grid_select_all_checkbox'),
                          value: allChecked,
                          visualDensity: VisualDensity.compact,
                          onChanged:
                              result.rows.isEmpty
                                  ? null
                                  : (_) => widget.onToggleSelectAllRows?.call(),
                        ),
                      ),
                    Container(
                      width: rowNumWidth,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(right: BorderSide(color: c.border)),
                      ),
                      child: Text(
                        '#',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: c.textMuted,
                        ),
                      ),
                    ),
                    for (final colIdx in visibleColIndices)
                      _buildColumnHeader(
                        c: c,
                        tab: tab,
                        col: result.columns[colIdx],
                        width: colWidth,
                        isPk: pkColumns.contains(result.columns[colIdx].name),
                        isIndexed: indexedColumns.contains(
                          result.columns[colIdx].name,
                        ),
                        isPinned: tab.pinnedColumns.contains(
                          result.columns[colIdx].name,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child:
                    totalDisplayRows == 0
                        ? Center(
                          child: Text(
                            searchQuery.isNotEmpty
                                ? 'No rows match "$searchQuery" on this page'
                                : '0 rows returned',
                            style: TextStyle(fontSize: 13, color: c.textMuted),
                          ),
                        )
                        : Scrollbar(
                          controller: _verticalController,
                          thumbVisibility: true,
                          child: ListView.builder(
                            controller: _verticalController,
                            itemCount: totalDisplayRows,
                            itemExtent: 40,
                            itemBuilder: (context, idx) {
                              if (idx < visibleRowIndices.length) {
                                return _buildExistingRow(
                                  c: c,
                                  tab: tab,
                                  result: result,
                                  rowIdx: visibleRowIndices[idx],
                                  visibleColIndices: visibleColIndices,
                                  rowNumWidth: rowNumWidth,
                                  colWidth: colWidth,
                                );
                              }
                              final addedIdx = idx - visibleRowIndices.length;
                              return _buildAddedNewRow(
                                c: c,
                                tab: tab,
                                result: result,
                                newRow: tab.addedRows[addedIdx],
                                visibleColIndices: visibleColIndices,
                                rowNumWidth: rowNumWidth,
                                colWidth: colWidth,
                              );
                            },
                          ),
                        ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildColumnHeader({
    required DbDeckColors c,
    required QueryTabModel tab,
    required ColumnModel col,
    required double width,
    required bool isPk,
    required bool isIndexed,
    bool isPinned = false,
  }) {
    final isSorted = tab.sort?.column == col.name;
    final sortAsc = tab.sort?.ascending ?? true;
    final hasFilter = tab.filters.any((f) => f.column == col.name);

    return Container(
      width: width,
      padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
      decoration: BoxDecoration(
        color:
            hasFilter
                ? c.accentSoft.withValues(alpha: 0.55)
                : (isPinned ? c.accentSoft.withValues(alpha: 0.28) : null),
        border: Border(
          right: BorderSide(
            color: isPinned ? c.accent.withValues(alpha: 0.45) : c.border,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (isPinned)
                      Tooltip(
                        message: 'Pinned column',
                        waitDuration: const Duration(milliseconds: 250),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.push_pin_rounded,
                            size: 12,
                            color: c.accent,
                          ),
                        ),
                      ),
                    if (isPk)
                      Tooltip(
                        message: 'Primary key',
                        waitDuration: const Duration(milliseconds: 250),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.key_rounded,
                            size: 13,
                            color: c.warning,
                          ),
                        ),
                      )
                    else if (isIndexed)
                      Tooltip(
                        message: 'Indexed column',
                        waitDuration: const Duration(milliseconds: 250),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Text(
                            '#',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: c.success,
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        col.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  col.dataType,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: _typeColor(c, col.dataType),
                  ),
                ),
              ],
            ),
          ),
          if (tab.isTableTab) ...[
            if (widget.onOpenColumnStats != null)
              Tooltip(
                message: 'Column Quick Stats (${col.name})',
                waitDuration: const Duration(milliseconds: 250),
                child: InkWell(
                  key: Key('col_stats_${col.name}'),
                  borderRadius: BorderRadius.circular(5),
                  onTap: () => widget.onOpenColumnStats!(col.name),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      Icons.insights_rounded,
                      size: 14,
                      color: c.textMuted,
                    ),
                  ),
                ),
              ),
            Tooltip(
              message:
                  isSorted
                      ? (sortAsc
                          ? 'Sorted ascending — tap to sort descending'
                          : 'Sorted descending — tap to clear sort')
                      : 'Sort by ${col.name}',
              waitDuration: const Duration(milliseconds: 250),
              child: InkWell(
                key: Key('col_sort_${col.name}'),
                borderRadius: BorderRadius.circular(5),
                onTap: () => widget.onToggleSort(col.name),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(
                    isSorted
                        ? (sortAsc
                            ? Icons.arrow_upward_rounded
                            : Icons.arrow_downward_rounded)
                        : Icons.swap_vert_rounded,
                    size: 15,
                    color: isSorted ? c.accent : c.textMuted,
                  ),
                ),
              ),
            ),
            Tooltip(
              message:
                  hasFilter
                      ? 'Filter active on ${col.name} — tap to edit'
                      : 'Filter ${col.name}',
              waitDuration: const Duration(milliseconds: 250),
              child: InkWell(
                key: Key('col_filter_${col.name}'),
                borderRadius: BorderRadius.circular(5),
                onTap: () => _openFilterDialog(col),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(
                    hasFilter
                        ? Icons.filter_alt_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: hasFilter ? c.accent : c.textMuted,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildExistingRow({
    required DbDeckColors c,
    required QueryTabModel tab,
    required QueryResultModel result,
    required int rowIdx,
    required List<int> visibleColIndices,
    required double rowNumWidth,
    required double colWidth,
  }) {
    final row = result.rows[rowIdx];
    final rowEdits = tab.editedCells[rowIdx];
    final isDeleted = tab.deletedRows.contains(rowIdx);
    final isEdited = !isDeleted && rowEdits != null && rowEdits.isNotEmpty;
    final isSelected = tab.selectedRowIndex == rowIdx;

    // Color-coded row highlighting: Red (deleted), Blue (edited), neutral otherwise
    final Color rowBg;
    final Color? leftStripe;
    if (isDeleted) {
      rowBg = c.dangerSoft;
      leftStripe = c.danger;
    } else if (isEdited) {
      rowBg = c.accentSoft;
      leftStripe = c.accent;
    } else if (isSelected) {
      rowBg = c.surfaceSubtle;
      leftStripe = c.borderStrong;
    } else {
      rowBg = rowIdx.isEven ? c.surface : c.canvas;
      leftStripe = null;
    }

    // Effective row with staged edits overlaid for Inspector display
    final effectiveRow = <CellModel>[
      for (var ci = 0; ci < result.columns.length; ci++)
        _effectiveCell(
          result.columns[ci].name,
          ci < row.length
              ? row[ci]
              : const CellModel(kind: 'null', displayText: 'NULL', isNull: true),
          rowEdits,
        ),
    ];

    return Container(
      key: Key('grid_row_$rowIdx'),
      decoration: BoxDecoration(
        color: rowBg,
        border: Border(
          bottom: BorderSide(color: c.border),
          left:
              leftStripe != null
                  ? BorderSide(color: leftStripe, width: 3)
                  : BorderSide.none,
        ),
      ),
      child: Row(
        children: [
          if (widget.onToggleRowChecked != null)
            Container(
              width: 36 - (leftStripe != null ? 3 : 0),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: c.border)),
              ),
              child: Checkbox(
                key: Key('grid_row_check_$rowIdx'),
                value: tab.checkedRowIndices.contains(rowIdx),
                visualDensity: VisualDensity.compact,
                onChanged: (_) => widget.onToggleRowChecked!(rowIdx),
              ),
            ),
          InkWell(
            onTap: () => widget.onSelectRow(rowIdx),
            child: Container(
              width:
                  rowNumWidth -
                  (widget.onToggleRowChecked == null && leftStripe != null
                      ? 3
                      : 0),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: c.border)),
              ),
              child: Text(
                isDeleted
                    ? '−'
                    : (isEdited ? '●' : '${(tab.currentPage - 1) * tab.pageSize + rowIdx + 1}'),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight:
                      (isDeleted || isEdited) ? FontWeight.w800 : FontWeight.w400,
                  color:
                      isDeleted
                          ? c.danger
                          : (isEdited ? c.accent : c.textMuted),
                ),
              ),
            ),
          ),
          for (final colIdx in visibleColIndices)
            _buildCell(
              c: c,
              width: colWidth,
              cellKey: 'row:$rowIdx:${result.columns[colIdx].name}',
              col: result.columns[colIdx],
              cell: effectiveRow[colIdx],
              isCellModified:
                  rowEdits?.containsKey(result.columns[colIdx].name) ?? false,
              isRowDeleted: isDeleted,
              isNewRow: false,
              onSingleTap: () {
                final colName = result.columns[colIdx].name;
                widget.onSelectRow(rowIdx);
                widget.onSelectCell(
                  InspectorCellSelection(
                    columnName: colName,
                    columnType: result.columns[colIdx].dataType,
                    rowIndex: rowIdx,
                    cell: effectiveRow[colIdx],
                    fullRow: effectiveRow,
                    columns: result.columns,
                    canEdit:
                        _canWriteData &&
                        !isDeleted &&
                        tab.canEditColumn(colName),
                  ),
                );
              },
              onDoubleTap:
                  (isDeleted || !tab.canEditColumn(result.columns[colIdx].name))
                      ? null
                      : () => _startInlineEdit(
                        'row:$rowIdx:${result.columns[colIdx].name}',
                        effectiveRow[colIdx].isNull
                            ? ''
                            : effectiveRow[colIdx].displayText,
                      ),
              onCommitInline:
                  () => _commitInlineEdit(
                    isNewRow: false,
                    rowIdx: rowIdx,
                    columnName: result.columns[colIdx].name,
                  ),
            ),
        ],
      ),
    );
  }

  Widget _buildAddedNewRow({
    required DbDeckColors c,
    required QueryTabModel tab,
    required QueryResultModel result,
    required StagedNewRow newRow,
    required List<int> visibleColIndices,
    required double rowNumWidth,
    required double colWidth,
  }) {
    final effectiveRow = <CellModel>[
      for (final col in result.columns)
        () {
          final v = newRow.values[col.name];
          return v == null
              ? const CellModel(kind: 'null', displayText: 'NULL', isNull: true)
              : CellModel(kind: 'text', displayText: v, isNull: false);
        }(),
    ];

    return Container(
      key: Key('grid_new_row_${newRow.tempId}'),
      decoration: BoxDecoration(
        color: c.successSoft,
        border: Border(
          bottom: BorderSide(color: c.border),
          left: BorderSide(color: c.success, width: 3),
        ),
      ),
      child: Row(
        children: [
          if (widget.onToggleRowChecked != null)
            Container(
              width: 36 - 3,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: c.border)),
              ),
            ),
          InkWell(
            onTap: () => widget.onSelectNewRow(newRow.tempId),
            child: Container(
              width:
                  widget.onToggleRowChecked != null
                      ? rowNumWidth
                      : rowNumWidth - 3,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: c.border)),
              ),
              child: Text(
                '+',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: c.success,
                ),
              ),
            ),
          ),
          for (final colIdx in visibleColIndices)
            _buildCell(
              c: c,
              width: colWidth,
              cellKey: 'new:${newRow.tempId}:${result.columns[colIdx].name}',
              col: result.columns[colIdx],
              cell: effectiveRow[colIdx],
              isCellModified: newRow.values[result.columns[colIdx].name] != null,
              isRowDeleted: false,
              isNewRow: true,
              onSingleTap: () {
                widget.onSelectNewRow(newRow.tempId);
                widget.onSelectCell(
                  InspectorCellSelection(
                    columnName: result.columns[colIdx].name,
                    columnType: result.columns[colIdx].dataType,
                    rowIndex: -1,
                    cell: effectiveRow[colIdx],
                    fullRow: effectiveRow,
                    columns: result.columns,
                    isNewRow: true,
                    newRowTempId: newRow.tempId,
                    canEdit: _canWriteData,
                  ),
                );
              },
              onDoubleTap:
                  () => _startInlineEdit(
                    'new:${newRow.tempId}:${result.columns[colIdx].name}',
                    newRow.values[result.columns[colIdx].name] ?? '',
                  ),
              onCommitInline:
                  () => _commitInlineEdit(
                    isNewRow: true,
                    tempId: newRow.tempId,
                    columnName: result.columns[colIdx].name,
                  ),
            ),
        ],
      ),
    );
  }

  CellModel _effectiveCell(
    String colName,
    CellModel original,
    Map<String, String?>? edits,
  ) {
    if (edits == null || !edits.containsKey(colName)) return original;
    final editedVal = edits[colName];
    if (editedVal == null) {
      return const CellModel(kind: 'null', displayText: 'NULL', isNull: true);
    }
    return CellModel(
      kind: original.kind == 'null' ? 'text' : original.kind,
      displayText: editedVal,
      isNull: false,
    );
  }

  Widget _buildCell({
    required DbDeckColors c,
    required double width,
    required String cellKey,
    required ColumnModel col,
    required CellModel cell,
    required bool isCellModified,
    required bool isRowDeleted,
    required bool isNewRow,
    required VoidCallback onSingleTap,
    required VoidCallback? onDoubleTap,
    required VoidCallback onCommitInline,
  }) {
    final isInlineEditing = _editingCellKey == cellKey;
    final isNumeric = cell.kind == 'int' || cell.kind == 'float';

    if (isInlineEditing) {
      return Container(
        width: width,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.accent, width: 1.5),
        ),
        child: KeyboardListener(
          focusNode: FocusNode(skipTraversal: true),
          onKeyEvent: (event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              _cancelInlineEdit();
            }
          },
          child: TextField(
            key: const Key('inline_cell_editor'),
            controller: _inlineCtrl,
            focusNode: _inlineFocus,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            style: TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
              color: c.textPrimary,
            ),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
            ),
            onSubmitted: (_) => onCommitInline(),
            onTapOutside: (_) => onCommitInline(),
          ),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final now = DateTime.now();
        final isDoubleTap =
            _canWriteData &&
            onDoubleTap != null &&
            _lastTappedCellKey == cellKey &&
            _lastTappedAt != null &&
            now.difference(_lastTappedAt!).inMilliseconds <= 350;
        _lastTappedCellKey = cellKey;
        _lastTappedAt = now;
        if (isDoubleTap) {
          onDoubleTap();
        } else {
          onSingleTap();
        }
      },
      child: Container(
        width: width,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        alignment: isNumeric ? Alignment.centerRight : Alignment.centerLeft,
        decoration: BoxDecoration(
          color:
              (isCellModified && !isNewRow && !isRowDeleted)
                  ? c.accent.withValues(alpha: 0.14)
                  : null,
          border: Border(right: BorderSide(color: c.border)),
        ),
        child:
            cell.isNull
                ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: c.nullBadgeBg,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    isNewRow ? 'DEFAULT / NULL' : 'NULL',
                    style: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: c.nullBadgeText,
                    ),
                  ),
                )
                : Text(
                  cell.displayText.replaceAll('\n', ' '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily:
                        (isNumeric ||
                                cell.kind == 'json' ||
                                cell.kind == 'bytes')
                            ? DbDeckTheme.monoFontFamily
                            : null,
                    fontSize: 12.5,
                    fontWeight:
                        isCellModified ? FontWeight.w600 : FontWeight.w400,
                    decoration:
                        isRowDeleted ? TextDecoration.lineThrough : null,
                    color:
                        isRowDeleted
                            ? c.danger
                            : (isCellModified && !isNewRow
                                ? c.accent
                                : (cell.kind == 'json'
                                    ? c.accent
                                    : c.textPrimary)),
                  ),
                ),
      ),
    );
  }

  Future<void> _openCreateIndexDialog(TableDetailsModel details) async {
    final res = await showDialog<CreateIndexModel>(
      context: context,
      builder:
          (_) => CreateIndexDialog(
            tableName: details.name,
            availableColumns: details.columns.map((c) => c.name).toList(),
            engine: widget.session.engine,
            schema: details.schema,
          ),
    );
    if (res != null) widget.onCreateIndex(res);
  }

  Future<void> _openAddForeignKeyDialog(TableDetailsModel details) async {
    final res = await showDialog<AddForeignKeyModel>(
      context: context,
      builder:
          (_) => AddForeignKeyDialog(
            tableName: details.name,
            availableColumns: details.columns.map((c) => c.name).toList(),
            engine: widget.session.engine,
            schema: details.schema,
            availableTables: widget.availableTables,
            onLoadReferencedColumns: widget.onLoadTableColumns,
          ),
    );
    if (res != null) widget.onAddForeignKey(res);
  }

  Future<void> _openAddConstraintDialog(TableDetailsModel details) async {
    final res = await showDialog<AddConstraintModel>(
      context: context,
      builder:
          (_) => AddConstraintDialog(
            tableName: details.name,
            availableColumns: details.columns.map((c) => c.name).toList(),
            engine: widget.session.engine,
            schema: details.schema,
          ),
    );
    if (res != null) widget.onAddConstraint(res);
  }

  Future<void> _openCreateTriggerDialog(TableDetailsModel details) async {
    final sql = await showDialog<String>(
      context: context,
      builder:
          (_) => CreateTriggerDialog(
            engine: widget.session.engine,
            tableName: details.name,
            schema: details.schema,
          ),
    );
    if (sql != null) widget.onCreateTrigger(sql);
  }
}
