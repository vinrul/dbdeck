import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import 'quick_chart_view.dart';
import 'table_ddl_dialogs.dart';

part 'result_grid_table_view.dart';
part 'result_grid_structure_view.dart';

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
  void _update(VoidCallback fn) => setState(fn);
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
            const TextStyle(
              fontFamily: DbDeckTheme.uiFontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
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
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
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
