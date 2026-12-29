import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/code_input_formatters.dart';
import 'ddl_sql_preview.dart';

/// Rename an existing table with live SQL Preview.
class RenameTableDialog extends StatefulWidget {
  const RenameTableDialog({
    super.key,
    required this.engine,
    this.schema,
    required this.currentName,
  });

  final DbEngineKind engine;
  final String? schema;
  final String currentName;

  @override
  State<RenameTableDialog> createState() => _RenameTableDialogState();
}

class _RenameTableDialogState extends State<RenameTableDialog> {
  late final TextEditingController _nameCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.currentName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final newName = _nameCtrl.text.trim();
    final valid = newName.isNotEmpty && newName != widget.currentName;

    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Rename Table "${widget.currentName}"'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('rename_table_field'),
              controller: _nameCtrl,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'New Table Name'),
            ),
            const SizedBox(height: 12),
            SqlPreviewCard(
              sql: previewRenameTableSql(
                engine: widget.engine,
                schema: widget.schema,
                table: widget.currentName,
                newName: newName,
              ),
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
          key: const Key('rename_table_submit_btn'),
          onPressed: valid ? () => Navigator.of(context).pop(newName) : null,
          child: const Text('Rename Table'),
        ),
      ],
    );
  }
}

class DuplicateTableResult {
  const DuplicateTableResult({required this.newName, required this.copyData});
  final String newName;
  final bool copyData;
}

/// Duplicate / Clone Table (Structure only or Structure + Data) with SQL Preview.
class DuplicateTableDialog extends StatefulWidget {
  const DuplicateTableDialog({
    super.key,
    required this.engine,
    this.schema,
    required this.sourceTable,
  });

  final DbEngineKind engine;
  final String? schema;
  final String sourceTable;

  @override
  State<DuplicateTableDialog> createState() => _DuplicateTableDialogState();
}

class _DuplicateTableDialogState extends State<DuplicateTableDialog> {
  late final TextEditingController _nameCtrl;
  bool _copyData = true;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: '${widget.sourceTable}_copy');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final newName = _nameCtrl.text.trim();
    final valid = newName.isNotEmpty && newName != widget.sourceTable;

    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Duplicate Table "${widget.sourceTable}"'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('duplicate_table_field'),
              controller: _nameCtrl,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'New Table Name',
                hintText: 'e.g. orders_backup',
              ),
            ),
            const SizedBox(height: 10),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Copy existing rows (Structure + Data)'),
              subtitle: const Text(
                'Turn off to clone table structure only',
              ),
              value: _copyData,
              onChanged: (v) => setState(() => _copyData = v),
            ),
            const SizedBox(height: 10),
            SqlPreviewCard(
              sql: previewDuplicateTableSql(
                engine: widget.engine,
                schema: widget.schema,
                table: widget.sourceTable,
                newName: newName,
                copyData: _copyData,
              ),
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
          key: const Key('duplicate_table_submit_btn'),
          onPressed:
              valid
                  ? () => Navigator.of(context).pop(
                    DuplicateTableResult(
                      newName: newName,
                      copyData: _copyData,
                    ),
                  )
                  : null,
          child: const Text('Duplicate Table'),
        ),
      ],
    );
  }
}

/// Edit Single or Composite Primary Key (PG / MySQL / MariaDB) with SQL Preview.
class EditPrimaryKeyDialog extends StatefulWidget {
  const EditPrimaryKeyDialog({
    super.key,
    required this.engine,
    this.schema,
    required this.tableName,
    required this.columns,
    this.existingPkConstraintName,
  });

  final DbEngineKind engine;
  final String? schema;
  final String tableName;
  final List<TableColumnModel> columns;
  final String? existingPkConstraintName;

  @override
  State<EditPrimaryKeyDialog> createState() => _EditPrimaryKeyDialogState();
}

class _EditPrimaryKeyDialogState extends State<EditPrimaryKeyDialog> {
  final List<String> _selected = [];

  @override
  void initState() {
    super.initState();
    for (final col in widget.columns) {
      if (col.isPrimaryKey) _selected.add(col.name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Edit Primary Key on "${widget.tableName}"'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Select one or more columns (Composite PK supported):',
              style: TextStyle(fontSize: 12.5, color: c.textSecondary),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final col in widget.columns)
                  FilterChip(
                    avatar:
                        _selected.contains(col.name)
                            ? Icon(Icons.key_rounded, size: 14, color: c.warning)
                            : null,
                    label: Text('${col.name} (${col.dataType})'),
                    selected: _selected.contains(col.name),
                    onSelected: (v) {
                      setState(() {
                        if (v) {
                          _selected.add(col.name);
                        } else {
                          _selected.remove(col.name);
                        }
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SqlPreviewCard(
              sql: previewSetPrimaryKeySql(
                engine: widget.engine,
                schema: widget.schema,
                table: widget.tableName,
                existingPkName: widget.existingPkConstraintName,
                columns: _selected,
              ),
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
          key: const Key('edit_pk_submit_btn'),
          onPressed:
              _selected.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(List<String>.of(_selected)),
          child: const Text('Save Primary Key'),
        ),
      ],
    );
  }
}

/// Edit Table Comment (PostgreSQL / MySQL / MariaDB) with live SQL Preview.
class TableCommentDialog extends StatefulWidget {
  const TableCommentDialog({
    super.key,
    required this.engine,
    this.schema,
    required this.tableName,
    this.initialComment,
  });

  final DbEngineKind engine;
  final String? schema;
  final String tableName;
  final String? initialComment;

  @override
  State<TableCommentDialog> createState() => _TableCommentDialogState();
}

class _TableCommentDialogState extends State<TableCommentDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialComment ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Table Comment for "${widget.tableName}"'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('table_comment_field'),
              controller: _ctrl,
              maxLines: 3,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Table Comment / Description',
                hintText: 'Leave blank to remove comment',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            SqlPreviewCard(
              sql: previewSetTableCommentSql(
                engine: widget.engine,
                schema: widget.schema,
                table: widget.tableName,
                comment: _ctrl.text,
              ),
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
          key: const Key('table_comment_submit_btn'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: const Text('Save Comment'),
        ),
      ],
    );
  }
}

class ViewEditorResult {
  const ViewEditorResult({
    required this.name,
    required this.querySql,
    required this.isMaterialized,
  });

  final String name;
  final String querySql;
  final bool isMaterialized;
}

/// Create or Edit View / Materialized View with live SQL Preview.
class ViewEditorDialog extends StatefulWidget {
  const ViewEditorDialog({
    super.key,
    required this.engine,
    this.schema,
    this.existingName,
    this.initialQuery,
    this.initialMaterialized = false,
  });

  final DbEngineKind engine;
  final String? schema;
  final String? existingName;
  final String? initialQuery;
  final bool initialMaterialized;

  @override
  State<ViewEditorDialog> createState() => _ViewEditorDialogState();
}

class _ViewEditorDialogState extends State<ViewEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _queryCtrl;
  late bool _isMaterialized;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existingName ?? 'v_summary');
    _queryCtrl = TextEditingController(
      text: widget.initialQuery ?? 'SELECT * FROM ',
    );
    _isMaterialized = widget.initialMaterialized;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final canMaterialize = widget.engine == DbEngineKind.postgres;
    final valid =
        _nameCtrl.text.trim().isNotEmpty && _queryCtrl.text.trim().isNotEmpty;

    return AlertDialog(
      backgroundColor: c.surface,
      title: Text(
        widget.existingName != null
            ? 'Edit View "${widget.existingName}"'
            : 'Create View',
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('view_name_field'),
                controller: _nameCtrl,
                readOnly: widget.existingName != null,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'View Name'),
              ),
              if (canMaterialize) ...[
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Materialized View (PostgreSQL)'),
                  subtitle: const Text(
                    'Persists query result on disk; supports REFRESH MATERIALIZED VIEW',
                  ),
                  value: _isMaterialized,
                  onChanged:
                      widget.existingName != null
                          ? null
                          : (v) => setState(() => _isMaterialized = v),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                key: const Key('view_query_field'),
                controller: _queryCtrl,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                inputFormatters: const [CodeSmartPunctuationFormatter()],
                maxLines: 7,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12.5,
                  height: 1.45,
                ),
                decoration: const InputDecoration(
                  labelText: 'SELECT Query Definition',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 12),
              SqlPreviewCard(
                sql: previewCreateViewSql(
                  engine: widget.engine,
                  schema: widget.schema,
                  name: _nameCtrl.text,
                  querySql: _queryCtrl.text,
                  isMaterialized: _isMaterialized,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('view_submit_btn'),
          onPressed:
              valid
                  ? () => Navigator.of(context).pop(
                    ViewEditorResult(
                      name: _nameCtrl.text.trim(),
                      querySql: _queryCtrl.text.trim(),
                      isMaterialized: _isMaterialized,
                    ),
                  )
                  : null,
          child: Text(widget.existingName != null ? 'Update View' : 'Create View'),
        ),
      ],
    );
  }
}

/// Create Schema (PostgreSQL) or Database (MySQL/MariaDB) with SQL Preview.
class CreateNamespaceDialog extends StatefulWidget {
  const CreateNamespaceDialog({super.key, required this.engine});

  final DbEngineKind engine;

  @override
  State<CreateNamespaceDialog> createState() => _CreateNamespaceDialogState();
}

class _CreateNamespaceDialogState extends State<CreateNamespaceDialog> {
  final _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final label = widget.engine == DbEngineKind.postgres ? 'Schema' : 'Database';
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Create $label'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('create_namespace_field'),
              controller: _nameCtrl,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: '$label Name',
                hintText:
                    widget.engine == DbEngineKind.postgres
                        ? 'e.g. analytics'
                        : 'e.g. app_staging',
              ),
            ),
            const SizedBox(height: 12),
            SqlPreviewCard(
              sql: previewCreateNamespaceSql(
                engine: widget.engine,
                name: _nameCtrl.text,
              ),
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
          key: const Key('create_namespace_submit_btn'),
          onPressed:
              _nameCtrl.text.trim().isEmpty
                  ? null
                  : () => Navigator.of(context).pop(_nameCtrl.text.trim()),
          child: Text('Create $label'),
        ),
      ],
    );
  }
}

class CreatePartitionResult {
  const CreatePartitionResult({
    required this.partitionName,
    required this.boundClause,
  });

  final String partitionName;
  final String boundClause;
}

/// Add Partition dialog for PostgreSQL & MySQL/MariaDB with SQL Preview.
class CreatePartitionDialog extends StatefulWidget {
  const CreatePartitionDialog({
    super.key,
    required this.engine,
    this.schema,
    required this.parentTable,
  });

  final DbEngineKind engine;
  final String? schema;
  final String parentTable;

  @override
  State<CreatePartitionDialog> createState() => _CreatePartitionDialogState();
}

class _CreatePartitionDialogState extends State<CreatePartitionDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _boundCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: '${widget.parentTable}_p1');
    _boundCtrl = TextEditingController(
      text:
          widget.engine == DbEngineKind.postgres
              ? "FOR VALUES FROM ('2026-01-01') TO ('2027-01-01')"
              : "VALUES LESS THAN (2027)",
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _boundCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final presets =
        widget.engine == DbEngineKind.postgres
            ? const [
              "FOR VALUES FROM ('2026-01-01') TO ('2027-01-01')",
              "FOR VALUES IN ('active', 'pending')",
              'FOR VALUES WITH (MODULUS 4, REMAINDER 0)',
              'DEFAULT',
            ]
            : const [
              'VALUES LESS THAN (2027)',
              'VALUES LESS THAN MAXVALUE',
              'VALUES IN (1, 2, 3)',
            ];

    final valid =
        _nameCtrl.text.trim().isNotEmpty && _boundCtrl.text.trim().isNotEmpty;

    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Add Partition to "${widget.parentTable}"'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('partition_name_field'),
                controller: _nameCtrl,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Partition Name'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('partition_bound_field'),
                controller: _boundCtrl,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                inputFormatters: const [CodeSmartPunctuationFormatter()],
                onChanged: (_) => setState(() {}),
                style: const TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12,
                ),
                decoration: const InputDecoration(
                  labelText: 'Partition Bound Clause',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in presets)
                    ActionChip(
                      label: Text(
                        p,
                        style: const TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 10.5,
                        ),
                      ),
                      onPressed: () => setState(() => _boundCtrl.text = p),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SqlPreviewCard(
                sql: previewCreatePartitionSql(
                  engine: widget.engine,
                  schema: widget.schema,
                  parentTable: widget.parentTable,
                  partitionName: _nameCtrl.text,
                  boundClause: _boundCtrl.text,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('partition_submit_btn'),
          onPressed:
              valid
                  ? () => Navigator.of(context).pop(
                    CreatePartitionResult(
                      partitionName: _nameCtrl.text.trim(),
                      boundClause: _boundCtrl.text.trim(),
                    ),
                  )
                  : null,
          child: const Text('Add Partition'),
        ),
      ],
    );
  }
}

/// PostgreSQL Enums & Sequences interactive manager.
class PostgresObjectsDialog extends StatefulWidget {
  const PostgresObjectsDialog({
    super.key,
    required this.isFullMode,
    required this.defaultSchema,
    required this.onLoadObjects,
    required this.onCreateEnum,
    required this.onAddEnumValue,
    required this.onDropEnum,
    required this.onSetSequenceValue,
  });

  final bool isFullMode;
  final String defaultSchema;
  final Future<DatabaseObjectsModel> Function() onLoadObjects;
  final Future<bool> Function({
    String? schema,
    required String name,
    required List<String> values,
  })
  onCreateEnum;
  final Future<bool> Function({
    String? schema,
    required String name,
    required String value,
  })
  onAddEnumValue;
  final Future<bool> Function({String? schema, required String name}) onDropEnum;
  final Future<bool> Function({
    String? schema,
    required String name,
    required int value,
    required bool isCalled,
  })
  onSetSequenceValue;

  @override
  State<PostgresObjectsDialog> createState() => _PostgresObjectsDialogState();
}

class _PostgresObjectsDialogState extends State<PostgresObjectsDialog> {
  DatabaseObjectsModel _objects = const DatabaseObjectsModel();
  bool _loading = true;
  String _tab = 'enums';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final res = await widget.onLoadObjects();
    if (!mounted) return;
    setState(() {
      _objects = res;
      _loading = false;
    });
  }

  Future<void> _promptCreateEnum() async {
    final nameCtrl = TextEditingController();
    final valsCtrl = TextEditingController(text: 'active, pending, archived');
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('Create PostgreSQL ENUM Type'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Enum Type Name',
                      hintText: 'e.g. order_status',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: valsCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Values (comma-separated)',
                      hintText: 'pending, paid, shipped',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Create Enum'),
              ),
            ],
          ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      final vals =
          valsCtrl.text
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
      if (vals.isNotEmpty) {
        final created = await widget.onCreateEnum(
          schema: widget.defaultSchema,
          name: nameCtrl.text.trim(),
          values: vals,
        );
        if (created) await _reload();
      }
    }
    nameCtrl.dispose();
    valsCtrl.dispose();
  }

  Future<void> _promptAddEnumValue(EnumTypeModel e) async {
    final valCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text('Add Value to "${e.name}"'),
            content: TextField(
              controller: valCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'New Enum Value',
                hintText: 'e.g. refunded',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Add Value'),
              ),
            ],
          ),
    );
    if (ok == true && valCtrl.text.trim().isNotEmpty) {
      final added = await widget.onAddEnumValue(
        schema: e.schema,
        name: e.name,
        value: valCtrl.text.trim(),
      );
      if (added) await _reload();
    }
    valCtrl.dispose();
  }

  Future<void> _promptResetSequence(SequenceModel seq) async {
    final valCtrl = TextEditingController(
      text: '${(seq.lastValue ?? 0) + seq.incrementBy}',
    );
    var isCalled = false;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, setModal) => AlertDialog(
                  title: Text('Reset Sequence "${seq.name}"'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: valCtrl,
                        keyboardType: TextInputType.number,
                        autofocus: true,
                        decoration: const InputDecoration(
                          labelText: 'New Value',
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('is_called'),
                        subtitle: const Text(
                          'OFF = nextval returns this exact value; ON = nextval returns value + increment',
                        ),
                        value: isCalled,
                        onChanged: (v) => setModal(() => isCalled = v),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Apply setval()'),
                    ),
                  ],
                ),
          ),
    );
    if (ok == true) {
      final parsed = int.tryParse(valCtrl.text.trim());
      if (parsed != null) {
        final updated = await widget.onSetSequenceValue(
          schema: seq.schema,
          name: seq.name,
          value: parsed,
          isCalled: isCalled,
        );
        if (updated) await _reload();
      }
    }
    valCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.category_outlined, color: c.accent, size: 20),
                  const SizedBox(width: 8),
                  const Text(
                    'PostgreSQL Enums & Sequences',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: _reload,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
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
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(
                        value: 'enums',
                        label: Text('Enums (${_objects.enums.length})'),
                      ),
                      ButtonSegment(
                        value: 'sequences',
                        label: Text('Sequences (${_objects.sequences.length})'),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (s) => setState(() => _tab = s.first),
                  ),
                  const Spacer(),
                  if (_tab == 'enums' && widget.isFullMode)
                    FilledButton.icon(
                      key: const Key('pg_create_enum_btn'),
                      onPressed: _promptCreateEnum,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('New Enum'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child:
                    _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _tab == 'enums'
                        ? _buildEnumsList(c)
                        : _buildSequencesList(c),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEnumsList(DbDeckColors c) {
    if (_objects.enums.isEmpty) {
      return Center(
        child: Text(
          'No custom ENUM types found.',
          style: TextStyle(color: c.textMuted),
        ),
      );
    }
    return ListView.separated(
      itemCount: _objects.enums.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final e = _objects.enums[idx];
        return Container(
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
                    '${e.schema != null ? "${e.schema}." : ""}${e.name}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                  const Spacer(),
                  if (widget.isFullMode) ...[
                    TextButton.icon(
                      onPressed: () => _promptAddEnumValue(e),
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: const Text('Add Value'),
                    ),
                    IconButton(
                      tooltip: 'Drop Enum',
                      onPressed: () async {
                        final ok = await widget.onDropEnum(
                          schema: e.schema,
                          name: e.name,
                        );
                        if (ok) await _reload();
                      },
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: c.danger,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final v in e.values)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        v,
                        style: TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 11.5,
                          color: c.accent,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSequencesList(DbDeckColors c) {
    if (_objects.sequences.isEmpty) {
      return Center(
        child: Text(
          'No sequences found.',
          style: TextStyle(color: c.textMuted),
        ),
      );
    }
    return ListView.separated(
      itemCount: _objects.sequences.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final s = _objects.sequences[idx];
        return Container(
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
                      '${s.schema != null ? "${s.schema}." : ""}${s.name}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Last value: ${s.lastValue ?? "(not called)"} · Increment: +${s.incrementBy}',
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 11.5,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.isFullMode)
                OutlinedButton(
                  onPressed: () => _promptResetSequence(s),
                  child: const Text('Reset setval'),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Engine-aware Table/Database Maintenance Dialog (VACUUM, ANALYZE, OPTIMIZE, CHECK, REINDEX, PRAGMA integrity_check).
class MaintenanceDialog extends StatefulWidget {
  const MaintenanceDialog({
    super.key,
    required this.engine,
    this.schema,
    this.tableName,
    required this.onRunOperation,
  });

  final DbEngineKind engine;
  final String? schema;
  final String? tableName;
  final Future<MaintenanceReportModel?> Function(String operation)
  onRunOperation;

  @override
  State<MaintenanceDialog> createState() => _MaintenanceDialogState();
}

class _MaintenanceDialogState extends State<MaintenanceDialog> {
  String? _runningOp;
  final List<MaintenanceReportModel> _logs = [];

  List<(String op, String label, String desc)> get _ops {
    switch (widget.engine) {
      case DbEngineKind.postgres:
        return [
          ('vacuum', 'VACUUM', 'Reclaims dead tuple space without locking reads'),
          (
            'vacuum_analyze',
            'VACUUM ANALYZE',
            'Reclaims space and refreshes planner statistics',
          ),
          ('analyze', 'ANALYZE', 'Updates query planner statistics'),
          if (widget.tableName != null)
            ('reindex', 'REINDEX TABLE', 'Rebuilds all indexes on this table'),
        ];
      case DbEngineKind.mysql || DbEngineKind.mariaDb:
        return [
          ('optimize', 'OPTIMIZE TABLE', 'Defragments and reclaims unused space'),
          ('analyze', 'ANALYZE TABLE', 'Updates index key distribution stats'),
          ('check', 'CHECK TABLE', 'Verifies table & index integrity'),
        ];
      case DbEngineKind.sqlite:
        return [
          ('vacuum', 'VACUUM', 'Rebuilds & compacts the SQLite database file'),
          ('analyze', 'ANALYZE', 'Refreshes sqlite_stat1 query optimizer stats'),
          (
            'integrity_check',
            'PRAGMA integrity_check',
            'Scans B-trees and constraints for corruption',
          ),
        ];
      case DbEngineKind.duckDb:
        return [
          ('vacuum', 'VACUUM', 'Reclaims unused storage space'),
          ('analyze', 'ANALYZE', 'Updates DuckDB optimizer statistics'),
          ('checkpoint', 'CHECKPOINT', 'Flushes WAL changes to the database file'),
        ];
      case DbEngineKind.mongoDb || DbEngineKind.redis:
        return const [];
    }
  }

  Future<void> _run(String op) async {
    setState(() => _runningOp = op);
    final report = await widget.onRunOperation(op);
    if (!mounted) return;
    setState(() {
      _runningOp = null;
      if (report != null) _logs.insert(0, report);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Row(
        children: [
          Icon(Icons.build_circle_outlined, color: c.accent, size: 21),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.tableName != null
                  ? 'Maintenance — "${widget.tableName}"'
                  : 'Database Maintenance (${widget.engine.label})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in _ops)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(11),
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
                              item.$2,
                              style: const TextStyle(
                                fontFamily: DbDeckTheme.monoFontFamily,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.$3,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.tonal(
                        key: Key('maint_op_${item.$1}'),
                        onPressed:
                            _runningOp != null ? null : () => _run(item.$1),
                        child:
                            _runningOp == item.$1
                                ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                                : const Text('Run'),
                      ),
                    ],
                  ),
                ),
              if (_logs.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'EXECUTION OUTPUT',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                for (final log in _logs)
                  Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.editorBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: c.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                log.executedSql,
                                style: TextStyle(
                                  fontFamily: DbDeckTheme.monoFontFamily,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.accent,
                                ),
                              ),
                            ),
                            Text(
                              '${log.elapsedMs}ms',
                              style: TextStyle(
                                fontSize: 11,
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          log.output,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 11.5,
                            color: c.success,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Chronological DDL Audit History & Migration `.sql` Exporter.
class DdlHistoryDialog extends StatefulWidget {
  const DdlHistoryDialog({
    super.key,
    required this.entries,
    required this.migrationScript,
    required this.onClear,
  });

  final List<DdlHistoryEntry> entries;
  final String migrationScript;
  final VoidCallback onClear;

  @override
  State<DdlHistoryDialog> createState() => _DdlHistoryDialogState();
}

class _DdlHistoryDialogState extends State<DdlHistoryDialog> {
  String _filter = '';
  String? _banner;

  Future<void> _saveMigrationFile() async {
    try {
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export Migration SQL',
        fileName: 'dbdeck_migration_$ts.sql',
        bytes: Uint8List.fromList(utf8.encode(widget.migrationScript)),
      );
      if (savedUri != null) {
        final path =
            savedUri.scheme == 'file'
                ? savedUri.toFilePath()
                : savedUri.toString();
        if (mounted) setState(() => _banner = 'Saved migration to $path');
      }
    } catch (e) {
      if (mounted) setState(() => _banner = 'Save failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final query = _filter.trim().toLowerCase();
    final filtered =
        widget.entries.where((e) {
          if (query.isEmpty) return true;
          return e.action.toLowerCase().contains(query) ||
              (e.target?.toLowerCase().contains(query) ?? false) ||
              e.sql.toLowerCase().contains(query);
        }).toList();

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 580),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.history_edu_rounded, color: c.accent, size: 21),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'DDL Audit History (${widget.entries.length})',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (widget.entries.isNotEmpty) ...[
                    OutlinedButton.icon(
                      key: const Key('ddl_history_copy_all_btn'),
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: widget.migrationScript),
                        );
                        setState(
                          () => _banner = 'Copied full migration script to clipboard',
                        );
                      },
                      icon: const Icon(Icons.copy_all_rounded, size: 16),
                      label: const Text('Copy Migration'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: const Key('ddl_history_export_btn'),
                      onPressed: _saveMigrationFile,
                      icon: const Icon(Icons.save_alt_rounded, size: 16),
                      label: const Text('Export .sql'),
                    ),
                  ],
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_banner != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: c.successSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _banner!,
                      style: TextStyle(fontSize: 12, color: c.success),
                    ),
                  ),
                ),
              TextField(
                onChanged: (v) => setState(() => _filter = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, size: 18),
                  hintText: 'Filter DDL history by action, table, or SQL...',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child:
                    filtered.isEmpty
                        ? Center(
                          child: Text(
                            widget.entries.isEmpty
                                ? 'No DDL changes recorded in this session yet.\nCreate/Alter/Drop actions in Full mode are logged here automatically.'
                                : 'No matching DDL entries.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.textMuted),
                          ),
                        )
                        : ListView.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, idx) {
                            final item = filtered[idx];
                            final hh = item.timestamp.hour
                                .toString()
                                .padLeft(2, '0');
                            final mm = item.timestamp.minute
                                .toString()
                                .padLeft(2, '0');
                            final ss = item.timestamp.second
                                .toString()
                                .padLeft(2, '0');
                            return Container(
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
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: c.accentSoft,
                                          borderRadius: BorderRadius.circular(5),
                                        ),
                                        child: Text(
                                          item.action,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: c.accent,
                                          ),
                                        ),
                                      ),
                                      if (item.target != null) ...[
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            item.target!,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ] else
                                        const Spacer(),
                                      Text(
                                        '$hh:$mm:$ss',
                                        style: TextStyle(
                                          fontFamily:
                                              DbDeckTheme.monoFontFamily,
                                          fontSize: 11,
                                          color: c.textMuted,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Copy SQL',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () {
                                          Clipboard.setData(
                                            ClipboardData(text: item.sql),
                                          );
                                          setState(
                                            () => _banner = 'Copied SQL statement',
                                          );
                                        },
                                        icon: const Icon(
                                          Icons.copy_rounded,
                                          size: 15,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: c.editorBg,
                                      borderRadius: BorderRadius.circular(7),
                                      border: Border.all(color: c.border),
                                    ),
                                    child: SelectableText(
                                      item.sql,
                                      style: TextStyle(
                                        fontFamily: DbDeckTheme.monoFontFamily,
                                        fontSize: 11.5,
                                        height: 1.4,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
              ),
              if (widget.entries.isNotEmpty) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      widget.onClear();
                      Navigator.of(context).pop();
                    },
                    icon: Icon(
                      Icons.delete_sweep_outlined,
                      size: 16,
                      color: c.danger,
                    ),
                    label: Text(
                      'Clear History',
                      style: TextStyle(color: c.danger),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
