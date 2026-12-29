import 'package:flutter/material.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import 'ddl_sql_preview.dart';

/// Builds a readable SQL / NoSQL preview for all staged INSERT / UPDATE / DELETE changes.
String buildStagedChangesSqlPreview({
  required DbEngineKind engine,
  required QueryTabModel tab,
}) {
  final result = tab.result;
  if (!tab.hasPendingChanges || !tab.supportsRowEditing) {
    return '-- No pending staged changes.';
  }

  final customTarget = tab.isTableTab ? null : tab.queryEditTarget;
  if (customTarget != null &&
      customTarget.kind != QueryEditTargetKind.sqlTable) {
    final lines = <String>[];
    if (customTarget.kind == QueryEditTargetKind.mongoCollection) {
      if (customTarget.schema != null && customTarget.schema!.isNotEmpty) {
        lines.add('use ${customTarget.schema}');
      }
      final idIdx = result?.columns.indexWhere((c) => c.name == '_id') ?? -1;
      for (final entry in tab.editedCells.entries) {
        if (tab.deletedRows.contains(entry.key) || entry.value.isEmpty) {
          continue;
        }
        final idVal =
            (result != null && idIdx >= 0 && entry.key < result.rows.length)
                ? result.rows[entry.key][idIdx].displayText
                : '?';
        final setParts = entry.value.entries
            .map((e) => '"${e.key}": ${e.value == null ? "null" : '"${e.value}"'}')
            .join(', ');
        lines.add(
          'db.${customTarget.targetName}.updateOne({"_id": "$idVal"}, {"\$set": {$setParts}});',
        );
      }
      for (final rowIdx in tab.deletedRows) {
        final idVal =
            (result != null && idIdx >= 0 && rowIdx < result.rows.length)
                ? result.rows[rowIdx][idIdx].displayText
                : '?';
        lines.add('db.${customTarget.targetName}.deleteOne({"_id": "$idVal"});');
      }
    } else {
      for (final entry in tab.editedCells.entries) {
        if (tab.deletedRows.contains(entry.key) || entry.value.isEmpty) {
          continue;
        }
        final newVal = entry.value['value'] ?? entry.value.values.first ?? '';
        lines.add('SET/HSET ${customTarget.displayLabel} -> "$newVal"');
      }
      for (final rowIdx in tab.deletedRows) {
        lines.add('DEL/HDEL ${customTarget.displayLabel} (row #${rowIdx + 1})');
      }
    }
    return lines.isEmpty ? '-- No executable changes.' : lines.join('\n');
  }

  final target = quoteSqlTable(
    tab.effectiveEditSchema,
    tab.effectiveEditTable ?? 'table',
    engine,
  );
  final pkCols =
      tab.tableDetails?.columns
          .where((c) => c.isPrimaryKey)
          .map((c) => c.name)
          .toList() ??
      const <String>[];
  final lines = <String>[];

  String whereForRow(int rowIdx) {
    if (result == null || rowIdx < 0 || rowIdx >= result.rows.length) {
      return '1 = 0';
    }
    final colsToMatch =
        pkCols.isNotEmpty
            ? pkCols
            : result.columns.map((c) => c.name).toList();
    final parts = <String>[];
    for (final colName in colsToMatch) {
      final cIdx = result.columns.indexWhere((c) => c.name == colName);
      if (cIdx < 0) continue;
      final cell = result.rows[rowIdx][cIdx];
      final qCol = quoteSqlIdent(colName, engine);
      parts.add(
        cell.isNull ? '$qCol IS NULL' : '$qCol = ${quoteSqlString(cell.displayText)}',
      );
    }
    return parts.isEmpty ? '1 = 0' : parts.join(' AND ');
  }

  for (final newRow in tab.addedRows) {
    final entries =
        newRow.values.entries.where((e) => e.value != null).toList();
    if (entries.isEmpty) {
      lines.add('INSERT INTO $target DEFAULT VALUES;');
    } else {
      final cols = entries.map((e) => quoteSqlIdent(e.key, engine)).join(', ');
      final vals = entries.map((e) => quoteSqlString(e.value!)).join(', ');
      lines.add('INSERT INTO $target ($cols) VALUES ($vals);');
    }
  }

  final sortedEditRows = tab.editedCells.keys.toList()..sort();
  for (final rIdx in sortedEditRows) {
    if (tab.deletedRows.contains(rIdx)) continue;
    final edits = tab.editedCells[rIdx]!;
    if (edits.isEmpty) continue;
    final setClause = edits.entries
        .map(
          (e) =>
              '${quoteSqlIdent(e.key, engine)} = ${e.value == null ? "NULL" : quoteSqlString(e.value!)}',
        )
        .join(', ');
    lines.add('UPDATE $target SET $setClause WHERE ${whereForRow(rIdx)};');
  }

  final sortedDeletes = tab.deletedRows.toList()..sort();
  for (final rIdx in sortedDeletes) {
    lines.add('DELETE FROM $target WHERE ${whereForRow(rIdx)};');
  }

  return lines.isEmpty ? '-- No executable SQL changes.' : lines.join('\n');
}

/// Modal reviewing every staged edit/insert/delete before Commit with per-item revert & SQL preview.
class ReviewStagedChangesDialog extends StatefulWidget {
  const ReviewStagedChangesDialog({
    super.key,
    required this.engine,
    required this.tab,
    required this.onRevertCell,
    required this.onRevertDeletedRow,
    required this.onRemoveAddedRow,
    required this.onCommitAll,
    required this.onRollbackAll,
  });

  final DbEngineKind engine;
  final QueryTabModel tab;
  final void Function(int rowIdx, String colName) onRevertCell;
  final ValueChanged<int> onRevertDeletedRow;
  final ValueChanged<String> onRemoveAddedRow;
  final VoidCallback onCommitAll;
  final VoidCallback onRollbackAll;

  @override
  State<ReviewStagedChangesDialog> createState() =>
      _ReviewStagedChangesDialogState();
}

class _ReviewStagedChangesDialogState extends State<ReviewStagedChangesDialog> {
  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final tab = widget.tab;
    final result = tab.result;
    final editedEntries = tab.editedCells.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final deletedIndices = tab.deletedRows.toList()..sort();

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 680),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
              decoration: BoxDecoration(
                color: c.canvas,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.fact_check_outlined, color: c.accent, size: 21),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Review Staged Changes (${tab.pendingChangeCount})',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Table "${tab.selectedTable}" · Revert individual items or commit atomically',
                          style: TextStyle(fontSize: 11.5, color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
            ),
            Expanded(
              child:
                  !tab.hasPendingChanges
                      ? Center(
                        child: Text(
                          'All staged changes were reverted.',
                          style: TextStyle(color: c.textMuted),
                        ),
                      )
                      : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          if (editedEntries.isNotEmpty) ...[
                            _sectionLabel(
                              'EDITED CELLS (${editedEntries.length} rows)',
                              c.accent,
                            ),
                            const SizedBox(height: 6),
                            for (final rowEntry in editedEntries)
                              for (final cellEntry in rowEntry.value.entries)
                                _buildEditDiffCard(
                                  c,
                                  result,
                                  rowEntry.key,
                                  cellEntry.key,
                                  cellEntry.value,
                                ),
                            const SizedBox(height: 12),
                          ],
                          if (tab.addedRows.isNotEmpty) ...[
                            _sectionLabel(
                              'ADDED ROWS (${tab.addedRows.length})',
                              c.success,
                            ),
                            const SizedBox(height: 6),
                            for (final newRow in tab.addedRows)
                              Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: c.successSoft,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: c.success.withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.add_circle_outline_rounded,
                                      size: 16,
                                      color: c.success,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        newRow.values.entries
                                            .where((e) => e.value != null)
                                            .map((e) => '${e.key}=${e.value}')
                                            .join(', ')
                                            .ifEmpty('(DEFAULT VALUES)'),
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily:
                                              DbDeckTheme.monoFontFamily,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Remove staged new row',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        widget.onRemoveAddedRow(newRow.tempId);
                                        setState(() {});
                                      },
                                      icon: Icon(
                                        Icons.undo_rounded,
                                        size: 16,
                                        color: c.danger,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 12),
                          ],
                          if (deletedIndices.isNotEmpty) ...[
                            _sectionLabel(
                              'DELETED ROWS (${deletedIndices.length})',
                              c.danger,
                            ),
                            const SizedBox(height: 6),
                            for (final rIdx in deletedIndices)
                              Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: c.dangerSoft,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: c.danger.withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.delete_outline_rounded,
                                      size: 16,
                                      color: c.danger,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Row #${rIdx + 1}: ${_rowPreview(result, rIdx)}',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily:
                                              DbDeckTheme.monoFontFamily,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Undo delete',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        widget.onRevertDeletedRow(rIdx);
                                        setState(() {});
                                      },
                                      icon: Icon(
                                        Icons.undo_rounded,
                                        size: 16,
                                        color: c.danger,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 12),
                          ],
                          SqlPreviewCard(
                            sql: buildStagedChangesSqlPreview(
                              engine: widget.engine,
                              tab: tab,
                            ),
                          ),
                        ],
                      ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    onPressed:
                        tab.hasPendingChanges
                            ? () {
                              Navigator.of(context).pop();
                              widget.onRollbackAll();
                            }
                            : null,
                    icon: const Icon(Icons.replay_rounded, size: 15),
                    label: const Text('Rollback All'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('review_commit_all_btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: c.success,
                      foregroundColor: Colors.white,
                    ),
                    onPressed:
                        tab.hasPendingChanges
                            ? () {
                              Navigator.of(context).pop();
                              widget.onCommitAll();
                            }
                            : null,
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label: Text('Commit (${tab.pendingChangeCount})'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditDiffCard(
    DbDeckColors c,
    QueryResultModel? result,
    int rowIdx,
    String colName,
    String? newVal,
  ) {
    String oldVal = '';
    if (result != null && rowIdx < result.rows.length) {
      final cIdx = result.columns.indexWhere((col) => col.name == colName);
      if (cIdx >= 0) {
        final cell = result.rows[rowIdx][cIdx];
        oldVal = cell.isNull ? 'NULL' : cell.displayText;
      }
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.accentSoft.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Row #${rowIdx + 1} · $colName',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.accent,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$oldVal  →  ${newVal ?? "NULL"}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 12,
                    color: c.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: Key('review_revert_cell_${rowIdx}_$colName'),
            tooltip: 'Revert this cell',
            visualDensity: VisualDensity.compact,
            onPressed: () {
              widget.onRevertCell(rowIdx, colName);
              setState(() {});
            },
            icon: Icon(Icons.undo_rounded, size: 16, color: c.accent),
          ),
        ],
      ),
    );
  }

  String _rowPreview(QueryResultModel? result, int rowIdx) {
    if (result == null || rowIdx < 0 || rowIdx >= result.rows.length) return '';
    return result.rows[rowIdx]
        .take(3)
        .map((c) => c.isNull ? 'NULL' : c.displayText)
        .join(' · ');
  }

  Widget _sectionLabel(String text, Color color) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
        color: color,
      ),
    );
  }
}

class BulkEditColumnResult {
  const BulkEditColumnResult({required this.column, required this.value});
  final String column;
  final String? value;
}

/// Bulk Edit a single column across multiple checked rows (staged).
class BulkEditColumnDialog extends StatefulWidget {
  const BulkEditColumnDialog({
    super.key,
    required this.columns,
    required this.selectedCount,
  });

  final List<String> columns;
  final int selectedCount;

  @override
  State<BulkEditColumnDialog> createState() => _BulkEditColumnDialogState();
}

class _BulkEditColumnDialogState extends State<BulkEditColumnDialog> {
  late String _column;
  final _valCtrl = TextEditingController();
  bool _setNull = false;

  @override
  void initState() {
    super.initState();
    _column = widget.columns.first;
  }

  @override
  void dispose() {
    _valCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Bulk Edit (${widget.selectedCount} rows)'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              key: const Key('bulk_edit_col_dropdown'),
              value: _column,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Target Column'),
              items:
                  widget.columns
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _column = v);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('bulk_edit_val_field'),
              controller: _valCtrl,
              enabled: !_setNull,
              decoration: InputDecoration(
                labelText: _setNull ? 'Value (SQL NULL)' : 'New Value',
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Set NULL'),
              value: _setNull,
              onChanged: (v) => setState(() => _setNull = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('bulk_edit_apply_btn'),
          onPressed:
              () => Navigator.of(context).pop(
                BulkEditColumnResult(
                  column: _column,
                  value: _setNull ? null : _valCtrl.text,
                ),
              ),
          child: const Text('Stage Bulk Edit'),
        ),
      ],
    );
  }
}

/// Find & Replace across cells on the current table page (staged edits).
class FindReplaceDialog extends StatefulWidget {
  const FindReplaceDialog({
    super.key,
    required this.tab,
    required this.canWrite,
    required this.onReplaceAll,
  });

  final QueryTabModel tab;
  final bool canWrite;
  final int Function({
    required String find,
    required String replace,
    String? columnFilter,
    required bool caseSensitive,
  })
  onReplaceAll;

  @override
  State<FindReplaceDialog> createState() => _FindReplaceDialogState();
}

class _FindReplaceDialogState extends State<FindReplaceDialog> {
  final _findCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();
  String? _columnFilter;
  bool _caseSensitive = false;
  String? _feedback;

  @override
  void dispose() {
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  ({int matches, int rows}) _countMatches() {
    final q = _findCtrl.text;
    final res = widget.tab.result;
    if (q.isEmpty || res == null) return (matches: 0, rows: 0);
    final pat = RegExp(RegExp.escape(q), caseSensitive: _caseSensitive);
    var matches = 0;
    var rows = 0;
    for (var r = 0; r < res.rows.length; r++) {
      var rowHit = false;
      for (var c = 0; c < res.columns.length; c++) {
        final colName = res.columns[c].name;
        if (_columnFilter != null && _columnFilter != colName) continue;
        final staged = widget.tab.editedCells[r];
        final text =
            (staged != null && staged.containsKey(colName))
                ? (staged[colName] ?? '')
                : (res.rows[r][c].isNull ? '' : res.rows[r][c].displayText);
        final hits = pat.allMatches(text).length;
        if (hits > 0) {
          matches += hits;
          rowHit = true;
        }
      }
      if (rowHit) rows++;
    }
    return (matches: matches, rows: rows);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final cols = widget.tab.result?.columns.map((c) => c.name).toList() ?? [];
    final stats = _countMatches();

    return AlertDialog(
      backgroundColor: c.surface,
      title: Row(
        children: [
          Icon(Icons.find_replace_rounded, color: c.accent, size: 20),
          const SizedBox(width: 8),
          const Text('Find & Replace in Grid'),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('find_replace_find_field'),
              controller: _findCtrl,
              autofocus: true,
              onChanged: (_) => setState(() => _feedback = null),
              decoration: InputDecoration(
                labelText: 'Find',
                suffixText:
                    _findCtrl.text.isNotEmpty
                        ? '${stats.matches} in ${stats.rows} rows'
                        : null,
              ),
            ),
            if (widget.canWrite) ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('find_replace_with_field'),
                controller: _replaceCtrl,
                decoration: const InputDecoration(
                  labelText: 'Replace with (staged as blue edit)',
                ),
              ),
            ],
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              value: _columnFilter,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Scope',
                isDense: true,
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('All columns on current page'),
                ),
                for (final col in cols)
                  DropdownMenuItem<String?>(value: col, child: Text(col)),
              ],
              onChanged: (v) => setState(() => _columnFilter = v),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Case sensitive'),
              value: _caseSensitive,
              onChanged: (v) => setState(() => _caseSensitive = v ?? false),
            ),
            if (_feedback != null)
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: c.successSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _feedback!,
                  style: TextStyle(fontSize: 12, color: c.success),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        if (widget.canWrite)
          FilledButton(
            key: const Key('find_replace_submit_btn'),
            onPressed:
                stats.matches == 0
                    ? null
                    : () {
                      final n = widget.onReplaceAll(
                        find: _findCtrl.text,
                        replace: _replaceCtrl.text,
                        columnFilter: _columnFilter,
                        caseSensitive: _caseSensitive,
                      );
                      setState(
                        () => _feedback = 'Staged replacement in $n cell(s).',
                      );
                    },
            child: Text('Replace All (${stats.matches})'),
          ),
      ],
    );
  }
}

/// Interactive Foreign Key Lookup Picker: browse/search the referenced table and pick a parent row.
class ForeignKeyLookupDialog extends StatefulWidget {
  const ForeignKeyLookupDialog({
    super.key,
    required this.fk,
    required this.onQueryLookup,
  });

  final TableForeignKeyModel fk;
  final Future<TablePageModel> Function({
    String? schema,
    required String table,
    String? searchColumn,
    String? searchValue,
  })
  onQueryLookup;

  @override
  State<ForeignKeyLookupDialog> createState() => _ForeignKeyLookupDialogState();
}

class _ForeignKeyLookupDialogState extends State<ForeignKeyLookupDialog> {
  final _searchCtrl = TextEditingController();
  String? _searchCol;
  TablePageModel? _page;
  bool _loading = true;
  String? _error;

  String get _refCol =>
      widget.fk.refColumns.isNotEmpty ? widget.fk.refColumns.first : 'id';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.onQueryLookup(
        schema: widget.fk.refSchema,
        table: widget.fk.refTable,
        searchColumn: _searchCol,
        searchValue: _searchCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _page = page;
        _searchCol ??=
            page.result.columns
                .where((c) => c.name != _refCol)
                .map((c) => c.name)
                .firstOrNull ??
            page.result.columns.firstOrNull?.name;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final cols = _page?.result.columns ?? const <ColumnModel>[];
    final rows = _page?.result.rows ?? const <List<CellModel>>[];
    final refColIdx = cols.indexWhere((col) => col.name == _refCol);

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 540),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.link_rounded, color: c.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Pick from "${widget.fk.refTable}" ($_refCol)',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (cols.isNotEmpty) ...[
                    SizedBox(
                      width: 140,
                      child: DropdownButtonFormField<String>(
                        value: _searchCol,
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Column',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                        ),
                        items:
                            cols
                                .map(
                                  (col) => DropdownMenuItem(
                                    value: col.name,
                                    child: Text(
                                      col.name,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                        onChanged: (v) => setState(() => _searchCol = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Search referenced rows...',
                        isDense: true,
                        prefixIcon: Icon(Icons.search_rounded, size: 17),
                      ),
                      onSubmitted: (_) => _load(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonal(
                    onPressed: _load,
                    child: const Text('Search'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child:
                    _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                        ? Center(
                          child: Text(
                            _error!,
                            style: TextStyle(color: c.danger),
                          ),
                        )
                        : rows.isEmpty
                        ? Center(
                          child: Text(
                            'No rows found in "${widget.fk.refTable}".',
                            style: TextStyle(color: c.textMuted),
                          ),
                        )
                        : ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (ctx, rIdx) {
                            final row = rows[rIdx];
                            final keyVal =
                                (refColIdx >= 0 && refColIdx < row.length)
                                    ? row[refColIdx].displayText
                                    : (row.isNotEmpty
                                        ? row.first.displayText
                                        : '');
                            final details = <String>[];
                            for (var i = 0; i < cols.length && i < row.length; i++) {
                              if (i == refColIdx) continue;
                              if (details.length >= 3) break;
                              details.add(
                                '${cols[i].name}: ${row[i].isNull ? "NULL" : row[i].displayText}',
                              );
                            }
                            return InkWell(
                              key: Key('fk_lookup_row_$rIdx'),
                              borderRadius: BorderRadius.circular(9),
                              onTap: () => Navigator.of(context).pop(keyVal),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: c.border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$_refCol = $keyVal',
                                      style: TextStyle(
                                        fontFamily: DbDeckTheme.monoFontFamily,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: c.accent,
                                      ),
                                    ),
                                    if (details.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        details.join('  ·  '),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: c.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Extracts unique named `:param` placeholders while ignoring string literals, comments, and `::cast`.
List<String> extractNamedSqlParameters(String sql) {
  final found = <String>[];
  final seen = <String>{};
  var inSingle = false;
  var inDouble = false;
  var inLineComment = false;
  var inBlockComment = false;

  for (var i = 0; i < sql.length; i++) {
    final ch = sql[i];
    final next = i + 1 < sql.length ? sql[i + 1] : '';
    final prev = i > 0 ? sql[i - 1] : '';

    if (inLineComment) {
      if (ch == '\n') inLineComment = false;
      continue;
    }
    if (inBlockComment) {
      if (ch == '*' && next == '/') {
        inBlockComment = false;
        i++;
      }
      continue;
    }
    if (inSingle) {
      if (ch == "'") {
        if (next == "'") {
          i++;
        } else {
          inSingle = false;
        }
      }
      continue;
    }
    if (inDouble) {
      if (ch == '"') inDouble = false;
      continue;
    }
    if (ch == '-' && next == '-') {
      inLineComment = true;
      i++;
      continue;
    }
    if (ch == '/' && next == '*') {
      inBlockComment = true;
      i++;
      continue;
    }
    if (ch == "'") {
      inSingle = true;
      continue;
    }
    if (ch == '"') {
      inDouble = true;
      continue;
    }
    if (ch == ':' && prev != ':' && next != ':') {
      final start = i + 1;
      if (start < sql.length && RegExp(r'[a-zA-Z_]').hasMatch(sql[start])) {
        var end = start + 1;
        while (end < sql.length && RegExp(r'[a-zA-Z0-9_]').hasMatch(sql[end])) {
          end++;
        }
        final name = sql.substring(start, end);
        if (seen.add(name)) found.add(name);
        i = end - 1;
      }
    }
  }
  return found;
}

/// Safely substitutes named `:param` tokens with quoted literals (or raw numeric/SQL values).
String substituteNamedSqlParameters(
  String sql,
  Map<String, ({String value, bool isRaw})> params,
) {
  final out = StringBuffer();
  var inSingle = false;
  var inDouble = false;
  var inLineComment = false;
  var inBlockComment = false;

  for (var i = 0; i < sql.length; i++) {
    final ch = sql[i];
    final next = i + 1 < sql.length ? sql[i + 1] : '';
    final prev = i > 0 ? sql[i - 1] : '';

    if (inLineComment) {
      out.write(ch);
      if (ch == '\n') inLineComment = false;
      continue;
    }
    if (inBlockComment) {
      out.write(ch);
      if (ch == '*' && next == '/') {
        out.write(next);
        inBlockComment = false;
        i++;
      }
      continue;
    }
    if (inSingle) {
      out.write(ch);
      if (ch == "'") {
        if (next == "'") {
          out.write(next);
          i++;
        } else {
          inSingle = false;
        }
      }
      continue;
    }
    if (inDouble) {
      out.write(ch);
      if (ch == '"') inDouble = false;
      continue;
    }
    if (ch == '-' && next == '-') {
      inLineComment = true;
      out.write('--');
      i++;
      continue;
    }
    if (ch == '/' && next == '*') {
      inBlockComment = true;
      out.write('/*');
      i++;
      continue;
    }
    if (ch == "'") {
      inSingle = true;
      out.write(ch);
      continue;
    }
    if (ch == '"') {
      inDouble = true;
      out.write(ch);
      continue;
    }
    if (ch == ':' && prev != ':' && next != ':') {
      final start = i + 1;
      if (start < sql.length && RegExp(r'[a-zA-Z_]').hasMatch(sql[start])) {
        var end = start + 1;
        while (end < sql.length && RegExp(r'[a-zA-Z0-9_]').hasMatch(sql[end])) {
          end++;
        }
        final name = sql.substring(start, end);
        final binding = params[name];
        if (binding != null) {
          out.write(
            binding.isRaw ? binding.value : quoteSqlString(binding.value),
          );
        } else {
          out.write(':$name');
        }
        i = end - 1;
        continue;
      }
    }
    out.write(ch);
  }
  return out.toString();
}

/// Interactive parameter form shown when running a SQL query containing `:param` placeholders.
class QueryParametersDialog extends StatefulWidget {
  const QueryParametersDialog({
    super.key,
    required this.sql,
    required this.parameters,
  });

  final String sql;
  final List<String> parameters;

  @override
  State<QueryParametersDialog> createState() => _QueryParametersDialogState();
}

class _QueryParametersDialogState extends State<QueryParametersDialog> {
  final Map<String, TextEditingController> _ctrls = {};
  final Map<String, bool> _rawFlags = {};

  @override
  void initState() {
    super.initState();
    for (final p in widget.parameters) {
      _ctrls[p] = TextEditingController();
      _rawFlags[p] = false;
    }
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, ({String value, bool isRaw})> _currentBindings() => {
    for (final p in widget.parameters)
      p: (value: _ctrls[p]!.text, isRaw: _rawFlags[p] ?? false),
  };

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final resolvedSql = substituteNamedSqlParameters(
      widget.sql,
      _currentBindings(),
    );

    return AlertDialog(
      backgroundColor: c.surface,
      title: Row(
        children: [
          Icon(Icons.tune_rounded, color: c.accent, size: 20),
          const SizedBox(width: 8),
          const Text('Query Parameters'),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in widget.parameters) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: Key('sql_param_$p'),
                        controller: _ctrls[p],
                        autocorrect: false,
                        enableSuggestions: false,
                        smartQuotesType: SmartQuotesType.disabled,
                        smartDashesType: SmartDashesType.disabled,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: ':$p',
                          hintText: 'Enter value for :$p',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Raw/Num'),
                      selected: _rawFlags[p] ?? false,
                      visualDensity: VisualDensity.compact,
                      onSelected: (v) => setState(() => _rawFlags[p] = v),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              SqlPreviewCard(sql: resolvedSql),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const Key('sql_params_run_btn'),
          onPressed: () => Navigator.of(context).pop(resolvedSql),
          icon: const Icon(Icons.play_arrow_rounded, size: 17),
          label: const Text('Apply & Run'),
        ),
      ],
    );
  }
}

/// Library of Saved Queries / Snippets with search, load, and delete.
class SavedQueriesDialog extends StatefulWidget {
  const SavedQueriesDialog({
    super.key,
    required this.queries,
    required this.onSelectQuery,
    required this.onDeleteQuery,
  });

  final List<SavedQueryModel> queries;
  final ValueChanged<SavedQueryModel> onSelectQuery;
  final ValueChanged<String> onDeleteQuery;

  @override
  State<SavedQueriesDialog> createState() => _SavedQueriesDialogState();
}

class _SavedQueriesDialogState extends State<SavedQueriesDialog> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final q = _filter.trim().toLowerCase();
    final filtered =
        widget.queries.where((item) {
          if (q.isEmpty) return true;
          return item.title.toLowerCase().contains(q) ||
              item.sql.toLowerCase().contains(q);
        }).toList();

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.bookmarks_outlined, color: c.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Saved Queries & Snippets (${widget.queries.length})',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (v) => setState(() => _filter = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, size: 17),
                  hintText: 'Search saved snippets...',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child:
                    filtered.isEmpty
                        ? Center(
                          child: Text(
                            'No saved queries yet.\nUse the Save icon in the SQL Editor to store reusable queries & :param snippets.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.textMuted),
                          ),
                        )
                        : ListView.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (ctx, idx) {
                            final item = filtered[idx];
                            final params = extractNamedSqlParameters(item.sql);
                            return InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () {
                                Navigator.of(context).pop();
                                widget.onSelectQuery(item);
                              },
                              child: Container(
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(
                                  color: c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: c.border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.title,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                        if (params.isNotEmpty)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: c.accentSoft,
                                              borderRadius:
                                                  BorderRadius.circular(5),
                                            ),
                                            child: Text(
                                              '${params.length} param(s)',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: c.accent,
                                              ),
                                            ),
                                          ),
                                        IconButton(
                                          tooltip: 'Delete snippet',
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () {
                                            widget.onDeleteQuery(item.id);
                                            setState(() {});
                                          },
                                          icon: Icon(
                                            Icons.delete_outline_rounded,
                                            size: 16,
                                            color: c.danger,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      item.sql,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: DbDeckTheme.monoFontFamily,
                                        fontSize: 11.5,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

extension _StringIfEmpty on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
