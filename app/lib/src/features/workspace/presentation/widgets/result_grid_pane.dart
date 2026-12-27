import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import 'quick_chart_view.dart';
import 'table_ddl_dialogs.dart';

class ResultGridPane extends StatefulWidget {
  const ResultGridPane({
    super.key,
    required this.session,
    required this.tab,
    required this.defaultPageSize,
    this.availableTables = const [],
    this.onLoadTableColumns,
    required this.onChangeView,
    required this.onSelectCell,
    required this.onSelectRow,
    required this.onSelectNewRow,
    required this.onRefresh,
    required this.onSetAutoRefresh,
    required this.onAddRows,
    required this.onSetAddRowPlacement,
    required this.onDeleteSelectedRow,
    required this.onCommitChanges,
    required this.onRollbackChanges,
    required this.onInlineEditCell,
    required this.onInlineEditNewRowCell,
    required this.onToggleSort,
    required this.onApplyFilter,
    required this.onClearFilter,
    required this.onClearAllFilters,
    required this.onGoToPage,
    required this.onChangePageSize,
    required this.onAddColumn,
    required this.onAlterColumn,
    required this.onDropColumn,
    required this.onCreateIndex,
    required this.onDropIndex,
    required this.onAddForeignKey,
    required this.onDropForeignKey,
    required this.onAddConstraint,
    required this.onDropConstraint,
    required this.onCreateTrigger,
    required this.onDropTrigger,
    required this.onTruncateTable,
    required this.onDropTable,
    this.onRenameTable,
    this.onDuplicateTable,
    this.onEditPrimaryKey,
    this.onEditTableComment,
    this.onExportTable,
    this.onImportRows,
    this.onBackupTable,
    this.onOpenMaintenance,
    this.onEditView,
    this.onRefreshMaterializedView,
    this.onDropView,
    this.onCreatePartition,
    this.onDetachPartition,
    this.onDropPartition,
    this.onUndoStaged,
    this.onRedoStaged,
    this.onReviewChanges,
    this.onDuplicateSelectedRow,
    this.onPasteRowsFromText,
    this.onFindReplace,
    this.onToggleRowChecked,
    this.onToggleSelectAllRows,
    this.onClearCheckedRows,
    this.onBulkDeleteCheckedRows,
    this.onBulkEditCheckedColumn,
    this.onCopyCheckedRows,
    this.onJumpToForeignKey,
    this.onExportQueryResult,
    this.onOpenColumnStats,
    this.onOpenColumnVisibility,
    this.onQuickSearchChanged,
  });

  final ActiveSessionModel session;
  final QueryTabModel tab;
  final int defaultPageSize;
  final List<SchemaNodeModel> availableTables;
  final Future<List<TableColumnModel>> Function({
    String? schema,
    required String table,
  })?
  onLoadTableColumns;
  final ValueChanged<WorkspaceResultView> onChangeView;
  final ValueChanged<InspectorCellSelection> onSelectCell;
  final ValueChanged<int> onSelectRow;
  final ValueChanged<String> onSelectNewRow;
  final VoidCallback onRefresh;
  final ValueChanged<int?> onSetAutoRefresh;
  final ValueChanged<int> onAddRows;
  final ValueChanged<AddRowPlacement> onSetAddRowPlacement;
  final VoidCallback onDeleteSelectedRow;
  final VoidCallback onCommitChanges;
  final VoidCallback onRollbackChanges;
  final void Function(int rowIdx, String columnName, String? newValue)
  onInlineEditCell;
  final void Function(String tempId, String columnName, String? newValue)
  onInlineEditNewRowCell;
  final ValueChanged<String> onToggleSort;
  final ValueChanged<TableFilterModel> onApplyFilter;
  final ValueChanged<String> onClearFilter;
  final VoidCallback onClearAllFilters;
  final ValueChanged<int> onGoToPage;
  final void Function(
    int size, {
    bool setGlobalDefault,
    bool setTableDefault,
  })
  onChangePageSize;
  final ValueChanged<ColumnDefModel> onAddColumn;
  final ValueChanged<AlterColumnModel> onAlterColumn;
  final ValueChanged<String> onDropColumn;
  final ValueChanged<CreateIndexModel> onCreateIndex;
  final ValueChanged<String> onDropIndex;
  final ValueChanged<AddForeignKeyModel> onAddForeignKey;
  final ValueChanged<String> onDropForeignKey;
  final ValueChanged<AddConstraintModel> onAddConstraint;
  final ValueChanged<String> onDropConstraint;
  final ValueChanged<String> onCreateTrigger;
  final ValueChanged<String> onDropTrigger;
  final VoidCallback onTruncateTable;
  final VoidCallback onDropTable;
  final VoidCallback? onRenameTable;
  final VoidCallback? onDuplicateTable;
  final ValueChanged<TableDetailsModel>? onEditPrimaryKey;
  final ValueChanged<TableDetailsModel>? onEditTableComment;
  final VoidCallback? onExportTable;
  final ValueChanged<TableDetailsModel>? onImportRows;
  final VoidCallback? onBackupTable;
  final VoidCallback? onOpenMaintenance;
  final VoidCallback? onEditView;
  final VoidCallback? onRefreshMaterializedView;
  final VoidCallback? onDropView;
  final VoidCallback? onCreatePartition;
  final ValueChanged<String>? onDetachPartition;
  final ValueChanged<String>? onDropPartition;
  final VoidCallback? onUndoStaged;
  final VoidCallback? onRedoStaged;
  final VoidCallback? onReviewChanges;
  final VoidCallback? onDuplicateSelectedRow;
  final ValueChanged<String>? onPasteRowsFromText;
  final VoidCallback? onFindReplace;
  final ValueChanged<int>? onToggleRowChecked;
  final VoidCallback? onToggleSelectAllRows;
  final VoidCallback? onClearCheckedRows;
  final VoidCallback? onBulkDeleteCheckedRows;
  final VoidCallback? onBulkEditCheckedColumn;
  final ValueChanged<String>? onCopyCheckedRows;
  final void Function(TableForeignKeyModel fk, String value)? onJumpToForeignKey;
  final VoidCallback? onExportQueryResult;
  final ValueChanged<String>? onOpenColumnStats;
  final VoidCallback? onOpenColumnVisibility;
  final ValueChanged<String>? onQuickSearchChanged;

  @override
  State<ResultGridPane> createState() => _ResultGridPaneState();
}

class _ResultGridPaneState extends State<ResultGridPane> {
  final ScrollController _horizontalController = ScrollController();
  final ScrollController _verticalController = ScrollController();
  late TextEditingController _pageInputCtrl;
  late TextEditingController _quickSearchCtrl;
  late int _lastSyncedPage;

  // Active inline editor coordinates
  String? _editingCellKey; // "row:<idx>:<col>" or "new:<tempId>:<col>"
  final TextEditingController _inlineCtrl = TextEditingController();
  final FocusNode _inlineFocus = FocusNode();
  String? _lastTappedCellKey;
  DateTime? _lastTappedAt;
  String _structureSubTab = 'columns';

  bool get _canWriteData =>
      widget.tab.supportsRowEditing &&
      widget.session.accessMode != DbAccessMode.read;
  bool get _isFullMode =>
      widget.tab.isTableTab && widget.session.accessMode == DbAccessMode.full;
  bool get _isFullSqlMode => _isFullMode && widget.session.engine.isSql;

  @override
  void initState() {
    super.initState();
    _lastSyncedPage = widget.tab.currentPage;
    _pageInputCtrl = TextEditingController(text: '${widget.tab.currentPage}');
    _quickSearchCtrl = TextEditingController(text: widget.tab.quickSearch);
  }

  @override
  void didUpdateWidget(covariant ResultGridPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab.id != widget.tab.id ||
        _quickSearchCtrl.text != widget.tab.quickSearch) {
      _quickSearchCtrl.text = widget.tab.quickSearch;
    }
    if (oldWidget.tab.id != widget.tab.id ||
        _lastSyncedPage != widget.tab.currentPage) {
      _lastSyncedPage = widget.tab.currentPage;
      _pageInputCtrl.text = '${widget.tab.currentPage}';
      _editingCellKey = null;
    }
  }

  @override
  void dispose() {
    _horizontalController.dispose();
    _verticalController.dispose();
    _pageInputCtrl.dispose();
    _quickSearchCtrl.dispose();
    _inlineCtrl.dispose();
    _inlineFocus.dispose();
    super.dispose();
  }

  void _startInlineEdit(String key, String? currentValue) {
    if (!_canWriteData) return;
    setState(() {
      _editingCellKey = key;
      _inlineCtrl.text = currentValue ?? '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _inlineFocus.requestFocus();
        _inlineCtrl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _inlineCtrl.text.length,
        );
      }
    });
  }

  void _commitInlineEdit({
    required bool isNewRow,
    int? rowIdx,
    String? tempId,
    required String columnName,
  }) {
    if (_editingCellKey == null) return;
    final val = _inlineCtrl.text;
    setState(() => _editingCellKey = null);
    if (isNewRow && tempId != null) {
      widget.onInlineEditNewRowCell(tempId, columnName, val);
    } else if (rowIdx != null) {
      widget.onInlineEditCell(rowIdx, columnName, val);
    }
  }

  void _cancelInlineEdit() {
    setState(() => _editingCellKey = null);
  }

  Future<void> _promptInsertMultipleRows() async {
    final ctrl = TextEditingController(text: '5');
    final count = await showDialog<int>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('Insert Multiple Rows'),
            content: TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Number of rows (1 - 50)',
              ),
              onSubmitted: (_) {
                Navigator.of(ctx).pop(int.tryParse(ctrl.text.trim()) ?? 1);
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(ctx).pop(int.tryParse(ctrl.text.trim()) ?? 1);
                },
                child: const Text('Add Rows'),
              ),
            ],
          ),
    );
    ctrl.dispose();
    if (count != null && count > 0) {
      widget.onAddRows(count.clamp(1, 50));
    }
  }

  Future<void> _openFilterDialog(ColumnModel col) async {
    final existing =
        widget.tab.filters.where((f) => f.column == col.name).firstOrNull;
    final result = await showDialog<Object>(
      context: context,
      builder:
          (_) => ColumnFilterDialog(
            columnName: col.name,
            columnType: col.dataType,
            existingFilter: existing,
          ),
    );
    if (result == null) return;
    if (isClearFilterResult(result)) {
      widget.onClearFilter(col.name);
    } else if (result is TableFilterModel) {
      widget.onApplyFilter(result);
    }
  }

  Future<void> _openPageSizeDialog() async {
    final sel = await showDialog<PageSizeSelection>(
      context: context,
      builder:
          (_) => PageSizeDialog(
            currentSize: widget.tab.pageSize,
            defaultSize: widget.defaultPageSize,
            tableName: widget.tab.selectedTable,
          ),
    );
    if (sel != null) {
      widget.onChangePageSize(
        sel.size,
        setGlobalDefault: sel.setGlobalDefault,
        setTableDefault: sel.setTableDefault,
      );
    }
  }

  Future<void> _openAddColumnDialog() async {
    final res = await showDialog<Object>(
      context: context,
      builder:
          (_) => ColumnEditorDialog(
            engine: widget.session.engine,
            tableName: widget.tab.selectedTable ?? '',
          ),
    );
    if (res is ColumnDefModel) {
      widget.onAddColumn(res);
    }
  }

  Future<void> _openEditColumnDialog(TableColumnModel col) async {
    final res = await showDialog<Object>(
      context: context,
      builder:
          (_) => ColumnEditorDialog(
            engine: widget.session.engine,
            tableName: widget.tab.selectedTable ?? '',
            existingColumn: col,
          ),
    );
    if (res is AlterColumnModel) {
      widget.onAlterColumn(res);
    }
  }

  Future<void> _confirmDropColumn(String colName) async {
    final c = context.deckColors;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text('Delete Field "$colName"?'),
            content: Text(
              'This executes ALTER TABLE DROP COLUMN "$colName" on "${widget.tab.selectedTable}". Data in this column will be permanently removed.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete Field'),
              ),
            ],
          ),
    );
    if (ok == true) {
      widget.onDropColumn(colName);
    }
  }

  Future<void> _confirmTruncate() async {
    final c = context.deckColors;
    final table = widget.tab.selectedTable ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text('Truncate Table "$table"?'),
            content: Text(
              'All rows in "$table" will be permanently deleted while keeping the table structure.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Truncate Table'),
              ),
            ],
          ),
    );
    if (ok == true) {
      widget.onTruncateTable();
    }
  }

  Future<void> _confirmDropTable() async {
    final c = context.deckColors;
    final table = widget.tab.selectedTable ?? '';
    final confirmCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder: (ctx, setModalState) {
              final matches = confirmCtrl.text.trim() == table;
              return AlertDialog(
                title: Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: c.danger),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Delete Table "$table"?')),
                  ],
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'This permanently drops table "$table" and all its data. Type the table name below to confirm:',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: confirmCtrl,
                      autofocus: true,
                      onChanged: (_) => setModalState(() {}),
                      decoration: InputDecoration(hintText: table),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: c.danger),
                    onPressed:
                        matches ? () => Navigator.of(ctx).pop(true) : null,
                    child: const Text('Delete Table'),
                  ),
                ],
              );
            },
          ),
    );
    confirmCtrl.dispose();
    if (ok == true) {
      widget.onDropTable();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final tab = widget.tab;

    return CallbackShortcuts(
      bindings: {
        if (_canWriteData && widget.onUndoStaged != null) ...{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
              widget.onUndoStaged!,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
              widget.onUndoStaged!,
        },
        if (_canWriteData && widget.onRedoStaged != null) ...{
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): widget.onRedoStaged!,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: true,
            shift: true,
          ): widget.onRedoStaged!,
        },
      },
      child: Container(
        color: c.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTableToolbar(context, c, tab),
            if (tab.filters.isNotEmpty) _buildActiveFiltersStrip(c, tab),
            if (tab.checkedRowIndices.isNotEmpty &&
                tab.resultView == WorkspaceResultView.data)
              _buildBulkSelectionBar(c, tab),
            Expanded(child: _buildBody(context, c, tab)),
            _buildPaginationFooter(context, c, tab),
          ],
        ),
      ),
    );
  }

  Widget _buildTableToolbar(
    BuildContext context,
    DbDeckColors c,
    QueryTabModel tab,
  ) {
    final hasStructure = tab.tableDetails != null;
    final canCommitOrRollback =
        tab.hasPendingChanges || widget.session.transaction.active;
    final hasSelectedRow =
        tab.selectedRowIndex != null || tab.selectedNewRowId != null;

    final primaryControls = <Widget>[
      SegmentedButton<WorkspaceResultView>(
        segments: [
          const ButtonSegment(
            value: WorkspaceResultView.data,
            icon: Icon(Icons.grid_on_rounded, size: 15),
            label: Text('Data'),
          ),
          ButtonSegment(
            value: WorkspaceResultView.structure,
            enabled: hasStructure,
            icon: const Icon(Icons.schema_outlined, size: 15),
            label: const Text('Structure'),
          ),
          ButtonSegment(
            value: WorkspaceResultView.chart,
            enabled: tab.result?.isTabular == true,
            icon: const Icon(Icons.bar_chart_rounded, size: 15),
            label: const Text('Chart'),
          ),
        ],
        selected: {
          if (tab.resultView == WorkspaceResultView.structure && !hasStructure)
            WorkspaceResultView.data
          else if (tab.resultView == WorkspaceResultView.chart &&
              tab.result?.isTabular != true)
            WorkspaceResultView.data
          else
            tab.resultView,
        },
        onSelectionChanged: (set) => widget.onChangeView(set.first),
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: WidgetStateProperty.all(
            const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ),
      ),
      // Per-table Refresh
      OutlinedButton.icon(
        key: const Key('table_refresh_btn'),
        onPressed: tab.isRunning ? null : widget.onRefresh,
        icon: const Icon(Icons.refresh_rounded, size: 16),
        label: const Text('Refresh'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(40, 34),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
      ),
      // Auto-refresh interval menu (5s, 10s, 30s, 60s, 300s)
      if (tab.isTableTab)
        PopupMenuButton<int>(
          key: const Key('table_auto_refresh_btn'),
          tooltip: 'Auto-refresh interval',
          onSelected: (sec) {
            if (sec <= 0) {
              widget.onSetAutoRefresh(null);
            } else {
              widget.onSetAutoRefresh(sec);
            }
          },
          itemBuilder:
              (_) => [
                PopupMenuItem(
                  value: tab.autoRefreshSeconds != null ? 0 : 10,
                  child: Text(
                    tab.autoRefreshSeconds != null
                        ? 'Stop auto-refresh'
                        : 'Start auto-refresh (10s)',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const PopupMenuDivider(),
                for (final sec in const [5, 10, 30, 60, 300])
                  PopupMenuItem(
                    value: sec,
                    child: Row(
                      children: [
                        Expanded(child: Text('Refresh every ${sec}s')),
                        if (tab.autoRefreshSeconds == sec)
                          Icon(Icons.check_rounded, size: 16, color: c.accent),
                      ],
                    ),
                  ),
              ],
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color:
                  tab.autoRefreshSeconds != null
                      ? c.successSoft
                      : c.surfaceSubtle,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color:
                    tab.autoRefreshSeconds != null
                        ? c.success.withValues(alpha: 0.4)
                        : c.borderStrong,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.timer_outlined,
                  size: 16,
                  color:
                      tab.autoRefreshSeconds != null
                          ? c.success
                          : c.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  tab.autoRefreshSeconds != null
                      ? 'Auto ${tab.autoRefreshSeconds}s'
                      : 'Auto',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color:
                        tab.autoRefreshSeconds != null
                            ? c.success
                            : c.textPrimary,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.arrow_drop_down_rounded,
                  size: 17,
                  color: c.textMuted,
                ),
              ],
            ),
          ),
        ),
      // Export (table OR custom SQL query result) / Import buttons
      if (tab.isTableTab && widget.onExportTable != null)
        OutlinedButton.icon(
          key: const Key('table_export_btn'),
          onPressed: tab.isRunning ? null : widget.onExportTable,
          icon: const Icon(Icons.download_rounded, size: 15),
          label: const Text('Export'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(40, 34),
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
        )
      else if (!tab.isTableTab &&
          tab.result?.isTabular == true &&
          widget.onExportQueryResult != null)
        OutlinedButton.icon(
          key: const Key('query_export_btn'),
          onPressed: tab.isRunning ? null : widget.onExportQueryResult,
          icon: const Icon(Icons.download_rounded, size: 15),
          label: const Text('Export Result'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(40, 34),
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
        ),
      if (!tab.isTableTab && tab.result?.isTabular == true)
        if (tab.queryEditTarget != null)
          Tooltip(
            message:
                widget.session.accessMode == DbAccessMode.read
                    ? 'Target "${tab.queryEditTarget!.displayLabel}" is editable — switch session to Read-Write or Full mode to edit cells'
                    : 'Double-tap a cell or use Inspector to edit "${tab.queryEditTarget!.displayLabel}"',
            child: Container(
              key: const Key('query_editable_target_badge'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color:
                    widget.session.accessMode == DbAccessMode.read
                        ? c.warningSoft
                        : c.successSoft,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: (widget.session.accessMode == DbAccessMode.read
                          ? c.warning
                          : c.success)
                      .withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.session.accessMode == DbAccessMode.read
                        ? Icons.lock_outline_rounded
                        : Icons.edit_outlined,
                    size: 13.5,
                    color:
                        widget.session.accessMode == DbAccessMode.read
                            ? c.warning
                            : c.success,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Editable: ${tab.queryEditTarget!.displayLabel}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color:
                          widget.session.accessMode == DbAccessMode.read
                              ? c.warning
                              : c.success,
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (tab.queryEditReadOnlyReason != null)
          Tooltip(
            message: tab.queryEditReadOnlyReason!,
            child: Container(
              key: const Key('query_readonly_badge'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.visibility_outlined, size: 13.5, color: c.textMuted),
                  const SizedBox(width: 5),
                  Text(
                    'Read-only',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
      if (tab.isTableTab &&
          _canWriteData &&
          widget.session.engine.isSql &&
          !tab.isViewTab &&
          tab.tableDetails != null &&
          widget.onImportRows != null)
        OutlinedButton.icon(
          key: const Key('table_import_btn'),
          onPressed:
              tab.isRunning
                  ? null
                  : () => widget.onImportRows!(tab.tableDetails!),
          icon: const Icon(Icons.upload_file_rounded, size: 15),
          label: const Text('Import'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(40, 34),
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
        ),
      if (tab.result?.isTabular == true &&
          tab.resultView == WorkspaceResultView.data) ...[
        if (widget.onOpenColumnVisibility != null)
          OutlinedButton.icon(
            key: const Key('grid_columns_btn'),
            onPressed: widget.onOpenColumnVisibility,
            icon: const Icon(Icons.view_column_outlined, size: 15),
            label: Text(
              (tab.pinnedColumns.isEmpty && tab.hiddenColumns.isEmpty)
                  ? 'Columns'
                  : 'Cols (${tab.pinnedColumns.length}P/${tab.hiddenColumns.length}H)',
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(38, 34),
              padding: const EdgeInsets.symmetric(horizontal: 9),
            ),
          ),
        if (widget.onQuickSearchChanged != null)
          SizedBox(
            width: 152,
            height: 34,
            child: TextField(
              key: const Key('grid_quick_search_field'),
              controller: _quickSearchCtrl,
              onChanged: widget.onQuickSearchChanged,
              style: const TextStyle(fontSize: 12),
              decoration: InputDecoration(
                hintText: 'Quick search...',
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 15),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 28,
                  minHeight: 28,
                ),
                suffixIcon:
                    tab.quickSearch.isNotEmpty
                        ? InkWell(
                          onTap: () {
                            _quickSearchCtrl.clear();
                            widget.onQuickSearchChanged!('');
                          },
                          child: const Icon(Icons.close_rounded, size: 14),
                        )
                        : null,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 7,
                ),
              ),
            ),
          ),
        if (widget.onFindReplace != null && !_canWriteData)
          IconButton(
            key: const Key('table_find_replace_btn'),
            tooltip: 'Find in Grid',
            visualDensity: VisualDensity.compact,
            onPressed: widget.onFindReplace,
            icon: const Icon(Icons.find_replace_rounded, size: 18),
          ),
      ],
    ];

    final secondaryControls = <Widget>[
      if (_isFullMode && tab.isViewTab) ...[
        if (widget.onEditView != null)
          OutlinedButton.icon(
            key: const Key('view_edit_btn'),
            onPressed: widget.onEditView,
            icon: const Icon(Icons.edit_outlined, size: 15),
            label: const Text('Edit View'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(40, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
          ),
        if (tab.isMaterializedViewTab &&
            widget.onRefreshMaterializedView != null)
          FilledButton.tonalIcon(
            key: const Key('matview_refresh_btn'),
            onPressed: widget.onRefreshMaterializedView,
            icon: const Icon(Icons.sync_rounded, size: 15),
            label: const Text('Refresh MatView'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(40, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
          ),
        if (widget.onDropView != null)
          OutlinedButton.icon(
            key: const Key('view_drop_btn'),
            onPressed: widget.onDropView,
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 15,
              color: c.danger,
            ),
            label: Text('Drop View', style: TextStyle(color: c.danger)),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(40, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              side: BorderSide(color: c.danger.withValues(alpha: 0.45)),
            ),
          ),
      ],
      // Add Row split control, Delete Row, Undo/Redo, Review & Commit/Rollback (Read-Write / Full)
      if (_canWriteData &&
          !tab.isViewTab &&
          tab.resultView == WorkspaceResultView.data) ...[
        if (tab.isTableTab)
          Container(
            height: 34,
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: c.borderStrong),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  key: const Key('table_add_row_btn'),
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(8),
                  ),
                  onTap: () => widget.onAddRows(1),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 16, color: c.success),
                        const SizedBox(width: 4),
                        Text(
                          'Add Row',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(width: 1, height: 22, color: c.border),
                PopupMenuButton<String>(
                  tooltip: 'More add row options',
                  padding: EdgeInsets.zero,
                  onSelected: (val) async {
                    if (val == 'multi') _promptInsertMultipleRows();
                    if (val == 'duplicate') {
                      widget.onDuplicateSelectedRow?.call();
                    }
                    if (val == 'paste') {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null && data!.text!.trim().isNotEmpty) {
                        widget.onPasteRowsFromText?.call(data.text!);
                      }
                    }
                    if (val == 'above') {
                      widget.onSetAddRowPlacement(AddRowPlacement.aboveSelected);
                    }
                    if (val == 'below') {
                      widget.onSetAddRowPlacement(AddRowPlacement.belowSelected);
                    }
                    if (val == 'end') {
                      widget.onSetAddRowPlacement(AddRowPlacement.atEnd);
                    }
                  },
                  itemBuilder:
                      (_) => [
                        const PopupMenuItem(
                          value: 'multi',
                          child: Text('Insert Multiple Rows...'),
                        ),
                        PopupMenuItem(
                          value: 'duplicate',
                          enabled: tab.selectedRowIndex != null,
                          child: const Text('Duplicate Selected Row'),
                        ),
                        const PopupMenuItem(
                          value: 'paste',
                          child: Text('Paste as new rows'),
                        ),
                        const PopupMenuDivider(),
                        CheckedPopupMenuItem(
                          value: 'above',
                          checked:
                              tab.addRowPlacement ==
                              AddRowPlacement.aboveSelected,
                          child: const Text('Above selected row'),
                        ),
                        CheckedPopupMenuItem(
                          value: 'below',
                          checked:
                              tab.addRowPlacement ==
                              AddRowPlacement.belowSelected,
                          child: const Text('Below selected row'),
                        ),
                        CheckedPopupMenuItem(
                          value: 'end',
                          checked: tab.addRowPlacement == AddRowPlacement.atEnd,
                          child: const Text('At the end of data'),
                        ),
                      ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (tab.supportsDeleteRow)
          OutlinedButton.icon(
            key: const Key('table_delete_row_btn'),
            onPressed: hasSelectedRow ? widget.onDeleteSelectedRow : null,
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 16,
              color: hasSelectedRow ? c.danger : c.textMuted,
            ),
            label: Text(
              'Delete Row',
              style: TextStyle(color: hasSelectedRow ? c.danger : c.textMuted),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(40, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              side: BorderSide(
                color:
                    hasSelectedRow
                        ? c.danger.withValues(alpha: 0.45)
                        : c.border,
              ),
            ),
          ),
        if (widget.onUndoStaged != null)
          IconButton(
            key: const Key('table_undo_btn'),
            tooltip: 'Undo staged edit (Ctrl/⌘+Z)',
            visualDensity: VisualDensity.compact,
            onPressed: tab.canUndo ? widget.onUndoStaged : null,
            icon: const Icon(Icons.undo_rounded, size: 17),
          ),
        if (widget.onRedoStaged != null)
          IconButton(
            key: const Key('table_redo_btn'),
            tooltip: 'Redo staged edit (Ctrl/⌘+Shift+Z)',
            visualDensity: VisualDensity.compact,
            onPressed: tab.canRedo ? widget.onRedoStaged : null,
            icon: const Icon(Icons.redo_rounded, size: 17),
          ),
        if (tab.hasPendingChanges && widget.onReviewChanges != null)
          OutlinedButton.icon(
            key: const Key('table_review_changes_btn'),
            onPressed: widget.onReviewChanges,
            icon: Icon(Icons.fact_check_outlined, size: 15, color: c.accent),
            label: Text('Review', style: TextStyle(color: c.accent)),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(40, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              side: BorderSide(color: c.accent.withValues(alpha: 0.45)),
            ),
          ),
        if (widget.onFindReplace != null)
          IconButton(
            key: const Key('table_find_replace_btn'),
            tooltip: 'Find & Replace in Grid',
            visualDensity: VisualDensity.compact,
            onPressed: widget.onFindReplace,
            icon: const Icon(Icons.find_replace_rounded, size: 18),
          ),
        FilledButton.icon(
          key: const Key('table_commit_btn'),
          onPressed:
              (canCommitOrRollback && !tab.isRunning)
                  ? widget.onCommitChanges
                  : null,
          icon: const Icon(Icons.save_outlined, size: 16),
          label: Text(
            tab.hasPendingChanges
                ? 'Commit (${tab.pendingChangeCount})'
                : 'Commit',
          ),
          style: FilledButton.styleFrom(
            backgroundColor: c.success,
            foregroundColor: Colors.white,
            minimumSize: const Size(44, 34),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
        ),
        OutlinedButton.icon(
          key: const Key('table_rollback_btn'),
          onPressed:
              (canCommitOrRollback && !tab.isRunning)
                  ? widget.onRollbackChanges
                  : null,
          icon: const Icon(Icons.replay_rounded, size: 16),
          label: const Text('Rollback'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(44, 34),
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
        ),
      ],
    ];

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              spacing: 8,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: primaryControls,
            ),
          ),
          if (secondaryControls.isNotEmpty)
            Container(
              decoration: BoxDecoration(
                color: c.surfaceSubtle.withValues(alpha: 0.65),
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                child: Row(
                  spacing: 8,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: secondaryControls,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBulkSelectionBar(DbDeckColors c, QueryTabModel tab) {
    final count = tab.checkedRowIndices.length;
    return Container(
      key: const Key('bulk_selection_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: c.accentSoft.withValues(alpha: 0.75),
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.checklist_rounded, size: 16, color: c.accent),
          Text(
            '$count row(s) selected',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: c.accent,
            ),
          ),
          if (_canWriteData &&
              !tab.isViewTab &&
              widget.onBulkEditCheckedColumn != null)
            FilledButton.tonalIcon(
              key: const Key('bulk_edit_btn'),
              onPressed: widget.onBulkEditCheckedColumn,
              icon: const Icon(Icons.edit_note_rounded, size: 16),
              label: const Text('Bulk Edit'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
          if (_canWriteData &&
              !tab.isViewTab &&
              tab.supportsDeleteRow &&
              widget.onBulkDeleteCheckedRows != null)
            OutlinedButton.icon(
              key: const Key('bulk_delete_btn'),
              onPressed: widget.onBulkDeleteCheckedRows,
              icon: Icon(
                Icons.delete_sweep_outlined,
                size: 16,
                color: c.danger,
              ),
              label: Text('Bulk Delete', style: TextStyle(color: c.danger)),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                side: BorderSide(color: c.danger.withValues(alpha: 0.45)),
              ),
            ),
          if (widget.onCopyCheckedRows != null)
            PopupMenuButton<String>(
              key: const Key('bulk_copy_menu_btn'),
              tooltip: 'Copy selected rows',
              onSelected: widget.onCopyCheckedRows,
              itemBuilder:
                  (_) => const [
                    PopupMenuItem(value: 'csv', child: Text('Copy as CSV')),
                    PopupMenuItem(value: 'json', child: Text('Copy as JSON')),
                    PopupMenuItem(
                      value: 'sql_insert',
                      child: Text('Copy as SQL INSERT'),
                    ),
                  ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.borderStrong),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.copy_all_rounded, size: 15, color: c.textPrimary),
                    const SizedBox(width: 5),
                    Text(
                      'Copy Selected',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.textPrimary,
                      ),
                    ),
                    Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 16,
                      color: c.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          TextButton(
            onPressed: widget.onClearCheckedRows,
            child: const Text('Clear', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveFiltersStrip(DbDeckColors c, QueryTabModel tab) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: c.accentSoft.withValues(alpha: 0.55),
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.filter_alt_rounded, size: 15, color: c.accent),
          for (final f in tab.filters)
            InputChip(
              label: Text(
                f.operator.needsValue
                    ? '${f.column} ${f.operator.label} "${f.value ?? ""}"'
                    : '${f.column} ${f.operator.label}',
                style: const TextStyle(fontSize: 11.5),
              ),
              visualDensity: VisualDensity.compact,
              onDeleted: () => widget.onClearFilter(f.column),
            ),
          TextButton(
            onPressed: widget.onClearAllFilters,
            child: const Text('Clear all', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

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

  Widget _buildStructureView(
    BuildContext context,
    DbDeckColors c,
    TableDetailsModel details,
  ) {
    final subTabs = <(String id, String label, int? count)>[
      ('columns', widget.session.engine == DbEngineKind.redis ? 'Fields' : 'Columns', details.columns.length),
      if (widget.session.engine != DbEngineKind.redis)
        ('indexes', 'Indexes', details.indexes.length),
      if (widget.session.supportsForeignKeys)
        ('foreign_keys', 'Foreign Keys', details.foreignKeys.length),
      if (widget.session.engine.isSql)
        ('constraints', 'Constraints', details.constraints.length),
      if (widget.session.supportsTriggers)
        ('triggers', 'Triggers', details.triggers.length),
      if (widget.session.supportsPartitions)
        ('partitions', 'Partitions', details.partitions.length),
      ('ddl', widget.session.engine.isSql ? 'DDL' : 'Info', null),
    ];

    final activeSubTab =
        subTabs.any((t) => t.$1 == _structureSubTab)
            ? _structureSubTab
            : 'columns';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Sub-tab pill bar (Columns | Indexes | Foreign Keys | Constraints | Triggers | Partitions | DDL)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: c.canvas,
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: c.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final tabSpec in subTabs)
                        InkWell(
                          key: Key('structure_tab_${tabSpec.$1}'),
                          borderRadius: BorderRadius.circular(8),
                          onTap:
                              () => setState(
                                () => _structureSubTab = tabSpec.$1,
                              ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  activeSubTab == tabSpec.$1
                                      ? c.surface
                                      : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  activeSubTab == tabSpec.$1
                                      ? Border.all(color: c.borderStrong)
                                      : null,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  tabSpec.$2,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight:
                                        activeSubTab == tabSpec.$1
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                    color:
                                        activeSubTab == tabSpec.$1
                                            ? c.textPrimary
                                            : c.textSecondary,
                                  ),
                                ),
                                if (tabSpec.$3 != null && tabSpec.$3! > 0) ...[
                                  const SizedBox(width: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.accentSoft,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      '${tabSpec.$3}',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: c.accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_isFullSqlMode && !widget.tab.isViewTab)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PopupMenuButton<String>(
                      key: const Key('structure_table_actions_btn'),
                      tooltip: 'Table tools (Rename, Duplicate, Comment, Maintenance)',
                      onSelected: (val) {
                        if (val == 'rename') widget.onRenameTable?.call();
                        if (val == 'duplicate') widget.onDuplicateTable?.call();
                        if (val == 'comment') {
                          widget.onEditTableComment?.call(details);
                        }
                        if (val == 'backup') {
                          widget.onBackupTable?.call();
                        }
                        if (val == 'maintenance') {
                          widget.onOpenMaintenance?.call();
                        }
                      },
                      itemBuilder:
                          (_) => [
                            const PopupMenuItem(
                              value: 'rename',
                              child: Row(
                                children: [
                                  Icon(Icons.drive_file_rename_outline, size: 17),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Rename Table',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'duplicate',
                              child: Row(
                                children: [
                                  Icon(Icons.control_point_duplicate_rounded, size: 17),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Duplicate Table',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (widget.session.engine != DbEngineKind.sqlite)
                              const PopupMenuItem(
                                value: 'comment',
                                child: Row(
                                  children: [
                                    Icon(Icons.comment_outlined, size: 17),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Table Comment',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const PopupMenuDivider(),
                            if (widget.onBackupTable != null)
                              const PopupMenuItem(
                                value: 'backup',
                                child: Row(
                                  children: [
                                    Icon(Icons.backup_outlined, size: 17),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Backup Table',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const PopupMenuItem(
                              value: 'maintenance',
                              child: Row(
                                children: [
                                  Icon(Icons.build_circle_outlined, size: 17),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Maintenance',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                      child: Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: c.borderStrong),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.tune_rounded,
                              size: 15,
                              color: c.textSecondary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Table Tools',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary,
                              ),
                            ),
                            Icon(
                              Icons.arrow_drop_down_rounded,
                              size: 17,
                              color: c.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('structure_truncate_table_btn'),
                      onPressed: _confirmTruncate,
                      icon: Icon(
                        Icons.cleaning_services_outlined,
                        size: 15,
                        color: c.warning,
                      ),
                      label: Text(
                        'Truncate',
                        style: TextStyle(color: c.warning),
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(40, 34),
                        side: BorderSide(
                          color: c.warning.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('structure_drop_table_btn'),
                      onPressed: _confirmDropTable,
                      icon: Icon(
                        Icons.delete_forever_outlined,
                        size: 16,
                        color: c.danger,
                      ),
                      label: Text(
                        'Delete Table',
                        style: TextStyle(color: c.danger),
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(40, 34),
                        side: BorderSide(
                          color: c.danger.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        Expanded(
          child: switch (activeSubTab) {
            'columns' => _buildColumnsSubTab(context, c, details),
            'indexes' => _buildIndexesSubTab(context, c, details),
            'foreign_keys' => _buildForeignKeysSubTab(context, c, details),
            'constraints' => _buildConstraintsSubTab(context, c, details),
            'triggers' => _buildTriggersSubTab(context, c, details),
            'partitions' => _buildPartitionsSubTab(context, c, details),
            _ => _buildDdlSubTab(context, c, details),
          },
        ),
      ],
    );
  }

  Widget _buildColumnsSubTab(
    BuildContext context,
    DbDeckColors c,
    TableDetailsModel details,
  ) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (details.tableComment != null &&
            details.tableComment!.isNotEmpty) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: c.accentSoft.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: c.accent.withValues(alpha: 0.25)),
            ),
            child: Row(
              children: [
                Icon(Icons.comment_outlined, size: 15, color: c.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    details.tableComment!,
                    style: TextStyle(fontSize: 12.5, color: c.textPrimary),
                  ),
                ),
                if (_isFullSqlMode && widget.onEditTableComment != null)
                  IconButton(
                    tooltip: 'Edit table comment',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.onEditTableComment!(details),
                    icon: Icon(Icons.edit_outlined, size: 15, color: c.accent),
                  ),
              ],
            ),
          ),
        ],
        Row(
          children: [
            Text(
              'COLUMNS (${details.columns.length})',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const Spacer(),
            if (_isFullSqlMode)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (widget.session.engine != DbEngineKind.sqlite &&
                      widget.onEditPrimaryKey != null)
                    OutlinedButton.icon(
                      key: const Key('structure_edit_pk_btn'),
                      onPressed: () => widget.onEditPrimaryKey!(details),
                      icon: Icon(
                        Icons.key_rounded,
                        size: 15,
                        color: c.warning,
                      ),
                      label: const Text('Edit PK'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(40, 34),
                      ),
                    ),
                  FilledButton.icon(
                    key: const Key('structure_add_field_btn'),
                    onPressed: _openAddColumnDialog,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add Field'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(44, 34),
                    ),
                  ),
                ],
              )
            else if (widget.session.engine.isSql)
              Text(
                'Switch to Full mode to edit table structure',
                style: TextStyle(fontSize: 11.5, color: c.textMuted),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: [
              for (var i = 0; i < details.columns.length; i++) ...[
                if (i > 0) Divider(height: 1, color: c.border),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      if (details.columns[i].isPrimaryKey)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Icon(
                            Icons.key_rounded,
                            size: 15,
                            color: c.warning,
                          ),
                        ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    details.columns[i].name,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                      color: c.textPrimary,
                                    ),
                                  ),
                                ),
                            if ((details.columns[i].extra ?? '')
                                    .toLowerCase()
                                    .contains('auto_increment') ||
                                (details.columns[i].defaultValue ?? '')
                                    .toLowerCase()
                                    .contains('nextval(')) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.accentSoft,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'AUTO INC',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.accent,
                                  ),
                                ),
                              ),
                            ],
                            if ((details.columns[i].defaultValue ?? '')
                                    .toLowerCase()
                                    .contains('gen_random_uuid') ||
                                (details.columns[i].defaultValue ?? '')
                                    .toLowerCase()
                                    .contains('uuid()') ||
                                (details.columns[i].defaultValue ?? '')
                                    .toLowerCase()
                                    .contains('randomblob(')) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.successSoft,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'UUID',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.success,
                                  ),
                                ),
                              ),
                            ],
                              ],
                            ),
                            if (details.columns[i].comment != null &&
                                details.columns[i].comment!.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  details.columns[i].comment!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontStyle: FontStyle.italic,
                                    color: c.textMuted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          details.columns[i].dataType,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            color: _typeColor(c, details.columns[i].dataType),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 84,
                        child: Text(
                          details.columns[i].nullable ? 'NULLABLE' : 'NOT NULL',
                          style: TextStyle(fontSize: 11, color: c.textMuted),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          details.columns[i].defaultValue ?? '—',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                      if (_isFullSqlMode) ...[
                        IconButton(
                          key: Key('edit_col_${details.columns[i].name}'),
                          tooltip: 'Edit field & data type',
                          visualDensity: VisualDensity.compact,
                          onPressed:
                              () => _openEditColumnDialog(details.columns[i]),
                          icon: Icon(
                            Icons.edit_outlined,
                            size: 17,
                            color: c.textSecondary,
                          ),
                        ),
                        IconButton(
                          key: Key('drop_col_${details.columns[i].name}'),
                          tooltip: 'Delete field',
                          visualDensity: VisualDensity.compact,
                          onPressed:
                              () => _confirmDropColumn(details.columns[i].name),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                            color: c.danger,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildIndexesSubTab(
    BuildContext context,
    DbDeckColors c,
    TableDetailsModel details,
  ) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(
              'INDEXES (${details.indexes.length})',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const Spacer(),
            if (_isFullMode)
              FilledButton.icon(
                key: const Key('structure_create_index_btn'),
                onPressed: () => _openCreateIndexDialog(details),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Create Index'),
                style: FilledButton.styleFrom(minimumSize: const Size(44, 34)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (details.indexes.isEmpty)
          _emptyStructureCard(c, 'No indexes defined on this table.')
        else
          for (final idx in details.indexes)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          idx.name,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          idx.columns.join(', '),
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (idx.isPrimary)
                    _structureBadge('PRIMARY', c.warning, c.warningSoft)
                  else if (idx.isUnique)
                    _structureBadge('UNIQUE', c.accent, c.accentSoft),
                  if (_isFullMode && !idx.isPrimary) ...[
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Drop index',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => widget.onDropIndex(idx.name),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: c.danger,
                      ),
                    ),
                  ],
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildForeignKeysSubTab(
    BuildContext context,
    DbDeckColors c,
    TableDetailsModel details,
  ) {
    final canAlterFk =
        _isFullMode && widget.session.engine != DbEngineKind.sqlite;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(
              'FOREIGN KEYS (${details.foreignKeys.length})',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const Spacer(),
            if (canAlterFk)
              FilledButton.icon(
                key: const Key('structure_add_fk_btn'),
                onPressed: () => _openAddForeignKeyDialog(details),
                icon: const Icon(Icons.add_link_rounded, size: 16),
                label: const Text('Add Foreign Key'),
                style: FilledButton.styleFrom(minimumSize: const Size(44, 34)),
              )
            else if (_isFullMode && widget.session.engine == DbEngineKind.sqlite)
              Text(
                'SQLite defines FKs at CREATE TABLE time',
                style: TextStyle(fontSize: 11.5, color: c.textMuted),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (details.foreignKeys.isEmpty)
          _emptyStructureCard(c, 'No foreign keys defined on this table.')
        else
          for (final fk in details.foreignKeys)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fk.name,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '(${fk.columns.join(", ")})  →  ${fk.refTable}(${fk.refColumns.join(", ")})',
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            color: c.accent,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'ON DELETE ${fk.onDelete} · ON UPDATE ${fk.onUpdate}',
                          style: TextStyle(fontSize: 11.5, color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                  if (canAlterFk)
                    IconButton(
                      tooltip: 'Drop foreign key',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => widget.onDropForeignKey(fk.name),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: c.danger,
                      ),
                    ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildConstraintsSubTab(
    BuildContext context,
    DbDeckColors c,
    TableDetailsModel details,
  ) {
    final canAlterConstraint =
        _isFullMode && widget.session.engine != DbEngineKind.sqlite;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(
              'CONSTRAINTS (${details.constraints.length})',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const Spacer(),
            if (canAlterConstraint)
              FilledButton.icon(
                key: const Key('structure_add_constraint_btn'),
                onPressed: () => _openAddConstraintDialog(details),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Add Constraint'),
                style: FilledButton.styleFrom(minimumSize: const Size(44, 34)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (details.constraints.isEmpty)
          _emptyStructureCard(c, 'No constraints found on this table.')
        else
          for (final con in details.constraints)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              con.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                                color: c.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _structureBadge(con.kind, c.accent, c.accentSoft),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          con.definition,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (canAlterConstraint && con.kind != 'PRIMARY KEY')
                    IconButton(
                      tooltip: 'Drop constraint',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => widget.onDropConstraint(con.name),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: c.danger,
                      ),
                    ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildTriggersSubTab(
    BuildContext context,
    DbDeckColors c,
    TableDetailsModel details,
  ) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(
              'TRIGGERS (${details.triggers.length})',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const Spacer(),
            if (_isFullMode)
              FilledButton.icon(
                key: const Key('structure_create_trigger_btn'),
                onPressed: () => _openCreateTriggerDialog(details),
                icon: const Icon(Icons.bolt_rounded, size: 16),
                label: const Text('Create Trigger'),
                style: FilledButton.styleFrom(minimumSize: const Size(44, 34)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (details.triggers.isEmpty)
          _emptyStructureCard(c, 'No triggers attached to this table.')
        else
          for (final trig in details.triggers)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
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
                      Text(
                        trig.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _structureBadge(
                        '${trig.timing} ${trig.event}',
                        c.warning,
                        c.warningSoft,
                      ),
                      const Spacer(),
                      if (_isFullMode)
                        IconButton(
                          tooltip: 'Drop trigger',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => widget.onDropTrigger(trig.name),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                            color: c.danger,
                          ),
                        ),
                    ],
                  ),
                  if (trig.definition.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.editorBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: c.border),
                      ),
                      child: SelectableText(
                        trig.definition,
                        style: TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 12,
                          height: 1.45,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildPartitionsSubTab(
    BuildContext context,
    DbDeckColors c,
    TableDetailsModel details,
  ) {
    final canManagePartitions =
        _isFullMode && widget.session.engine != DbEngineKind.sqlite;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(
              'PARTITIONS (${details.partitions.length})',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const Spacer(),
            if (canManagePartitions && widget.onCreatePartition != null)
              FilledButton.icon(
                key: const Key('structure_add_partition_btn'),
                onPressed: widget.onCreatePartition,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Add Partition'),
                style: FilledButton.styleFrom(minimumSize: const Size(44, 34)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (details.partitions.isEmpty)
          _emptyStructureCard(c, 'This table is not partitioned.')
        else
          for (final p in details.partitions)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              p.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                                color: c.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _structureBadge(p.method, c.accent, c.accentSoft),
                          ],
                        ),
                        if (p.expression.isNotEmpty || p.bound.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            '${p.expression} ${p.bound}'.trim(),
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 12,
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (p.rowCountEstimate != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        '~${p.rowCountEstimate} rows',
                        style: TextStyle(fontSize: 11.5, color: c.textMuted),
                      ),
                    ),
                  if (canManagePartitions &&
                      widget.session.engine == DbEngineKind.postgres &&
                      widget.onDetachPartition != null)
                    TextButton(
                      onPressed: () => widget.onDetachPartition!(p.name),
                      child: const Text('Detach'),
                    ),
                  if (canManagePartitions && widget.onDropPartition != null)
                    IconButton(
                      tooltip: 'Drop partition',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => widget.onDropPartition!(p.name),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: c.danger,
                      ),
                    ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildDdlSubTab(
    BuildContext context,
    DbDeckColors c,
    TableDetailsModel details,
  ) {
    final ddl = details.ddl;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(
              'DDL DEFINITION',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const Spacer(),
            if (ddl != null && ddl.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: ddl));
                },
                icon: const Icon(Icons.copy_rounded, size: 15),
                label: const Text('Copy DDL'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(40, 32),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (ddl == null || ddl.isEmpty)
          _emptyStructureCard(c, 'DDL preview is not provided for this object.')
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.editorBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.border),
            ),
            child: SelectableText(
              ddl,
              style: TextStyle(
                fontFamily: DbDeckTheme.monoFontFamily,
                fontSize: 12.5,
                height: 1.5,
                color: c.textPrimary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _emptyStructureCard(DbDeckColors c, String text) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
      child: Text(text, style: TextStyle(fontSize: 13, color: c.textMuted)),
    );
  }

  Widget _structureBadge(String label, Color color, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _buildPaginationFooter(
    BuildContext context,
    DbDeckColors c,
    QueryTabModel tab,
  ) {
    final result = tab.result;
    final totalPages = tab.totalPages;
    final sqlPreview = tab.executedSql ?? '';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: c.canvas,
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 6,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              if (result != null && result.isTabular) ...[
                Text(
                  tab.totalRows != null
                      ? '${result.rows.length} rows (${tab.totalRows} total)'
                      : '${result.rows.length} rows',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.textSecondary,
                  ),
                ),
                Text(
                  '${result.columns.length} cols · ${result.elapsedMs}ms',
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 11.5,
                    color: c.textMuted,
                  ),
                ),
              ] else if (result != null) ...[
                Text(
                  '${result.affectedRows} row(s) affected · ${result.elapsedMs}ms',
                  style: TextStyle(fontSize: 12, color: c.textSecondary),
                ),
              ] else ...[
                Text(
                  'Ready',
                  style: TextStyle(fontSize: 12, color: c.textMuted),
                ),
              ],
              if (sqlPreview.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        sqlPreview.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 11,
                          color: c.textMuted,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy executed SQL',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 26,
                        minHeight: 26,
                      ),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: sqlPreview));
                      },
                      icon: Icon(
                        Icons.copy_rounded,
                        size: 13,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (tab.isTableTab)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$totalPages pages',
                  style: TextStyle(fontSize: 11.5, color: c.textMuted),
                ),
                const SizedBox(width: 6),
                InkWell(
                  key: const Key('page_size_btn'),
                  borderRadius: BorderRadius.circular(7),
                  onTap: _openPageSizeDialog,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: c.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${tab.pageSize} rows',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 15,
                          color: c.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _PageNavButton(
                  key: const Key('page_first_btn'),
                  icon: Icons.keyboard_double_arrow_left_rounded,
                  tooltip: 'First page',
                  onPressed:
                      tab.currentPage > 1 ? () => widget.onGoToPage(1) : null,
                ),
                _PageNavButton(
                  key: const Key('page_prev_btn'),
                  icon: Icons.chevron_left_rounded,
                  tooltip: 'Previous page',
                  onPressed:
                      tab.currentPage > 1
                          ? () => widget.onGoToPage(tab.currentPage - 1)
                          : null,
                ),
                SizedBox(
                  width: 48,
                  height: 28,
                  child: TextField(
                    key: const Key('page_number_input'),
                    controller: _pageInputCtrl,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 5,
                      ),
                    ),
                    onSubmitted: (val) {
                      final p = int.tryParse(val.trim());
                      if (p != null) {
                        final clamped = p.clamp(1, totalPages);
                        _pageInputCtrl.text = '$clamped';
                        widget.onGoToPage(clamped);
                      } else {
                        _pageInputCtrl.text = '${tab.currentPage}';
                      }
                    },
                  ),
                ),
                _PageNavButton(
                  key: const Key('page_next_btn'),
                  icon: Icons.chevron_right_rounded,
                  tooltip: 'Next page',
                  onPressed:
                      tab.currentPage < totalPages
                          ? () => widget.onGoToPage(tab.currentPage + 1)
                          : null,
                ),
                _PageNavButton(
                  key: const Key('page_last_btn'),
                  icon: Icons.keyboard_double_arrow_right_rounded,
                  tooltip: 'Last page',
                  onPressed:
                      tab.currentPage < totalPages
                          ? () => widget.onGoToPage(totalPages)
                          : null,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _PageNavButton extends StatelessWidget {
  const _PageNavButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
    );
  }
}
