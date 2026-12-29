import 'package:flutter/material.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/code_input_formatters.dart';
import 'ddl_sql_preview.dart';

class DefaultPreset {
  const DefaultPreset(this.expr, this.description);

  final String expr;
  final String description;
}

List<DefaultPreset> presetDefaultsForEngine(DbEngineKind engine) =>
    switch (engine) {
      DbEngineKind.postgres => const [
        DefaultPreset('NOW()', 'Current timestamp (Postgres)'),
        DefaultPreset('CURRENT_TIMESTAMP', 'SQL standard timestamp'),
        DefaultPreset('CURRENT_DATE', 'Current date'),
        DefaultPreset('CURRENT_TIME', 'Current time'),
        DefaultPreset('gen_random_uuid()', 'Random UUID v4'),
        DefaultPreset('true', 'Boolean true'),
        DefaultPreset('false', 'Boolean false'),
        DefaultPreset('0', 'Integer zero'),
        DefaultPreset('1', 'Integer one'),
        DefaultPreset("''", 'Empty string'),
        DefaultPreset("'{}'::jsonb", 'Empty JSONB object'),
        DefaultPreset("'[]'::jsonb", 'Empty JSONB array'),
        DefaultPreset('NULL', 'SQL NULL'),
      ],
      DbEngineKind.mysql => const [
        DefaultPreset('CURRENT_TIMESTAMP', 'Current timestamp'),
        DefaultPreset(
          'CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP',
          'Auto-updated timestamp',
        ),
        DefaultPreset('(CURRENT_DATE)', 'Current date (MySQL 8+)'),
        DefaultPreset('(UUID())', 'Random UUID (MySQL 8+)'),
        DefaultPreset('1', 'Boolean true / 1'),
        DefaultPreset('0', 'Boolean false / 0'),
        DefaultPreset("''", 'Empty string'),
        DefaultPreset("('{}')", 'Empty JSON object'),
        DefaultPreset('NULL', 'SQL NULL'),
      ],
      DbEngineKind.mariaDb => const [
        DefaultPreset('CURRENT_TIMESTAMP', 'Current timestamp'),
        DefaultPreset(
          'CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP',
          'Auto-updated timestamp',
        ),
        DefaultPreset('CURRENT_DATE', 'Current date'),
        DefaultPreset('UUID()', 'Random UUID (MariaDB)'),
        DefaultPreset('1', 'Boolean true / 1'),
        DefaultPreset('0', 'Boolean false / 0'),
        DefaultPreset("''", 'Empty string'),
        DefaultPreset("'{}'", 'Empty JSON object'),
        DefaultPreset('NULL', 'SQL NULL'),
      ],
      DbEngineKind.sqlite => const [
        DefaultPreset('CURRENT_TIMESTAMP', 'UTC timestamp (YYYY-MM-DD HH:MM:SS)'),
        DefaultPreset('CURRENT_DATE', 'UTC date (YYYY-MM-DD)'),
        DefaultPreset('CURRENT_TIME', 'UTC time (HH:MM:SS)'),
        DefaultPreset("(datetime('now'))", 'Current UTC datetime'),
        DefaultPreset('0', 'Integer zero / false'),
        DefaultPreset('1', 'Integer one / true'),
        DefaultPreset("''", 'Empty string'),
        DefaultPreset("'{}'", 'Empty JSON object'),
        DefaultPreset("'[]'", 'Empty JSON array'),
        DefaultPreset('NULL', 'SQL NULL'),
      ],
      DbEngineKind.duckDb => const [
        DefaultPreset('CURRENT_TIMESTAMP', 'Current timestamp'),
        DefaultPreset('CURRENT_DATE', 'Current date'),
        DefaultPreset('uuid()', 'Random UUID v4 (DuckDB)'),
        DefaultPreset('true', 'Boolean true'),
        DefaultPreset('false', 'Boolean false'),
        DefaultPreset('0', 'Integer zero'),
        DefaultPreset("''", 'Empty string'),
        DefaultPreset('NULL', 'SQL NULL'),
      ],
      DbEngineKind.mongoDb || DbEngineKind.redis => const [
        DefaultPreset("''", 'Empty string'),
        DefaultPreset('0', 'Integer zero'),
        DefaultPreset('NULL', 'Null'),
      ],
    };

List<String> presetTypesForEngine(DbEngineKind engine) => switch (engine) {
  DbEngineKind.postgres => const [
    'INTEGER',
    'BIGINT',
    'TEXT',
    'VARCHAR(255)',
    'BOOLEAN',
    'UUID',
    'JSONB',
    'NUMERIC(12, 2)',
    'TIMESTAMPTZ',
    'DATE',
    'BYTEA',
  ],
  DbEngineKind.mysql || DbEngineKind.mariaDb => const [
    'INT',
    'BIGINT',
    'VARCHAR(255)',
    'TEXT',
    'TINYINT(1)',
    'DECIMAL(12, 2)',
    'JSON',
    'DATETIME',
    'TIMESTAMP',
    'DATE',
    'BLOB',
  ],
  DbEngineKind.sqlite => const [
    'INTEGER',
    'TEXT',
    'REAL',
    'NUMERIC',
    'BLOB',
    'VARCHAR(255)',
  ],
  DbEngineKind.duckDb => const [
    'INTEGER',
    'BIGINT',
    'VARCHAR',
    'DOUBLE',
    'DECIMAL(12, 2)',
    'BOOLEAN',
    'UUID',
    'TIMESTAMP',
    'DATE',
    'JSON',
    'BLOB',
  ],
  DbEngineKind.mongoDb || DbEngineKind.redis => const [
    'STRING',
    'INT64',
    'DOUBLE',
    'BOOL',
    'OBJECT',
    'ARRAY',
  ],
};

class _EditableColRow {
  _EditableColRow({
    required this.nameCtrl,
    required this.typeCtrl,
    required this.defaultCtrl,
    this.nullable = true,
    this.isPrimaryKey = false,
    this.autoIncrement = false,
  });

  final TextEditingController nameCtrl;
  final TextEditingController typeCtrl;
  final TextEditingController defaultCtrl;
  bool nullable;
  bool isPrimaryKey;
  bool autoIncrement;
  bool autoUuid = false;

  void dispose() {
    nameCtrl.dispose();
    typeCtrl.dispose();
    defaultCtrl.dispose();
  }
}

String _uuidTypeForEngine(DbEngineKind engine) => switch (engine) {
  DbEngineKind.postgres || DbEngineKind.mariaDb || DbEngineKind.duckDb => 'UUID',
  DbEngineKind.mysql => 'CHAR(36)',
  DbEngineKind.sqlite || DbEngineKind.mongoDb || DbEngineKind.redis => 'TEXT',
};

String _uuidHintForEngine(DbEngineKind engine) => switch (engine) {
  DbEngineKind.postgres => 'gen_random_uuid()',
  DbEngineKind.duckDb => 'uuid()',
  DbEngineKind.mysql => '(UUID())',
  DbEngineKind.mariaDb => 'UUID()',
  DbEngineKind.sqlite || DbEngineKind.mongoDb || DbEngineKind.redis =>
    'Auto UUID v4 (randomblob)',
};

String _autoIncHintForEngine(DbEngineKind engine) => switch (engine) {
  DbEngineKind.postgres => 'GENERATED BY DEFAULT AS IDENTITY',
  DbEngineKind.mysql || DbEngineKind.mariaDb => 'AUTO_INCREMENT',
  DbEngineKind.sqlite => 'INTEGER PRIMARY KEY AUTOINCREMENT',
  DbEngineKind.duckDb || DbEngineKind.mongoDb || DbEngineKind.redis => 'Sequence / Auto ID',
};

class CreateTableDialogResult {
  const CreateTableDialogResult({
    this.schema,
    required this.table,
    required this.columns,
  });

  final String? schema;
  final String table;
  final List<ColumnDefModel> columns;
}

class CreateTableDialog extends StatefulWidget {
  const CreateTableDialog({
    super.key,
    required this.engine,
    this.defaultSchema,
  });

  final DbEngineKind engine;
  final String? defaultSchema;

  @override
  State<CreateTableDialog> createState() => _CreateTableDialogState();
}

class _CreateTableDialogState extends State<CreateTableDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _schemaCtrl;
  final _tableCtrl = TextEditingController();
  final List<_EditableColRow> _rows = [];

  @override
  void initState() {
    super.initState();
    _schemaCtrl = TextEditingController(text: widget.defaultSchema ?? '');
    final types = presetTypesForEngine(widget.engine);
    _rows.add(
      _EditableColRow(
        nameCtrl: TextEditingController(text: 'id'),
        typeCtrl: TextEditingController(text: types.first),
        defaultCtrl: TextEditingController(),
        nullable: false,
        isPrimaryKey: true,
        autoIncrement: true,
      ),
    );
    _rows.add(
      _EditableColRow(
        nameCtrl: TextEditingController(text: 'name'),
        typeCtrl: TextEditingController(
          text: widget.engine == DbEngineKind.sqlite ? 'TEXT' : 'VARCHAR(255)',
        ),
        defaultCtrl: TextEditingController(),
        nullable: false,
      ),
    );
  }

  @override
  void dispose() {
    _schemaCtrl.dispose();
    _tableCtrl.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _addRow() {
    setState(() {
      _rows.add(
        _EditableColRow(
          nameCtrl: TextEditingController(),
          typeCtrl: TextEditingController(
            text:
                widget.engine == DbEngineKind.sqlite ? 'TEXT' : 'VARCHAR(255)',
          ),
          defaultCtrl: TextEditingController(),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final presets = presetTypesForEngine(widget.engine);
    final screenSize = MediaQuery.sizeOf(context);
    final isCompactPhone = screenSize.width < 600;

    return Dialog(
      backgroundColor: c.surface,
      insetPadding:
          isCompactPhone
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 16)
              : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isCompactPhone ? screenSize.width : 740,
          maxHeight: isCompactPhone ? screenSize.height * 0.92 : 720,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.table_chart_outlined, color: c.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Create Table (${widget.engine.label})',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Row(
                      children: [
                        if (widget.engine != DbEngineKind.sqlite) ...[
                          Expanded(
                            child: TextFormField(
                              controller: _schemaCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Schema / Database (optional)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          flex: 2,
                          child: TextFormField(
                            key: const Key('create_table_name_field'),
                            controller: _tableCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Table Name',
                              hintText: 'e.g. audit_logs',
                            ),
                            validator:
                                (v) =>
                                    (v == null || v.trim().isEmpty)
                                        ? 'Table name is required'
                                        : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Text(
                          'COLUMNS (${_rows.length})',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: c.textMuted,
                          ),
                        ),
                        const Spacer(),
                        OutlinedButton.icon(
                          onPressed: _addRow,
                          icon: const Icon(Icons.add_rounded, size: 16),
                          label: const Text('Add Field'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(44, 34),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    for (var i = 0; i < _rows.length; i++)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.border),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: _rows[i].nameCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Field Name',
                                    ),
                                    validator:
                                        (v) =>
                                            (v == null || v.trim().isEmpty)
                                                ? 'Required'
                                                : null,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: _rows[i].typeCtrl,
                                    decoration: InputDecoration(
                                      labelText: 'Data Type',
                                      suffixIcon: PopupMenuButton<String>(
                                        tooltip: 'Pick preset type',
                                        icon: const Icon(
                                          Icons.arrow_drop_down_rounded,
                                        ),
                                        onSelected:
                                            (val) => setState(
                                              () => _rows[i].typeCtrl.text = val,
                                            ),
                                        itemBuilder:
                                            (_) =>
                                                presets
                                                    .map(
                                                      (t) => PopupMenuItem(
                                                        value: t,
                                                        child: Text(t),
                                                      ),
                                                    )
                                                    .toList(),
                                      ),
                                    ),
                                    validator:
                                        (v) =>
                                            (v == null || v.trim().isEmpty)
                                                ? 'Required'
                                                : null,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    controller: _rows[i].defaultCtrl,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    smartQuotesType: SmartQuotesType.disabled,
                                    smartDashesType: SmartDashesType.disabled,
                                    inputFormatters: const [
                                      CodeSmartPunctuationFormatter(),
                                    ],
                                    enabled:
                                        !_rows[i].autoIncrement &&
                                        !_rows[i].autoUuid,
                                    decoration: InputDecoration(
                                      labelText:
                                          _rows[i].autoIncrement
                                              ? 'Auto Increment'
                                              : (_rows[i].autoUuid
                                                  ? 'Auto UUID'
                                                  : 'Default'),
                                      hintText:
                                          _rows[i].autoIncrement
                                              ? _autoIncHintForEngine(
                                                widget.engine,
                                              )
                                              : (_rows[i].autoUuid
                                                  ? _uuidHintForEngine(
                                                    widget.engine,
                                                  )
                                                  : "e.g. CURRENT_TIMESTAMP"),
                                      suffixIcon:
                                          (_rows[i].autoIncrement ||
                                                  _rows[i].autoUuid)
                                              ? null
                                              : PopupMenuButton<String>(
                                                tooltip: 'Pick default preset',
                                                icon: const Icon(
                                                  Icons.arrow_drop_down_rounded,
                                                ),
                                                onSelected:
                                                    (val) => setState(
                                                      () =>
                                                          _rows[i]
                                                              .defaultCtrl
                                                              .text = val,
                                                    ),
                                                itemBuilder:
                                                    (_) =>
                                                        presetDefaultsForEngine(
                                                              widget.engine,
                                                            )
                                                            .map(
                                                              (p) => PopupMenuItem(
                                                                value: p.expr,
                                                                child: Column(
                                                                  crossAxisAlignment:
                                                                      CrossAxisAlignment
                                                                          .start,
                                                                  mainAxisSize:
                                                                      MainAxisSize
                                                                          .min,
                                                                  children: [
                                                                    Text(
                                                                      p.expr,
                                                                      style: const TextStyle(
                                                                        fontFamily:
                                                                            DbDeckTheme
                                                                                .monoFontFamily,
                                                                        fontSize:
                                                                            12.5,
                                                                        fontWeight:
                                                                            FontWeight
                                                                                .w600,
                                                                      ),
                                                                    ),
                                                                    Text(
                                                                      p.description,
                                                                      style: TextStyle(
                                                                        fontSize:
                                                                            11,
                                                                        color:
                                                                            c.textMuted,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                            )
                                                            .toList(),
                                              ),
                                    ),
                                  ),
                                ),
                                if (_rows.length > 1)
                                  IconButton(
                                    tooltip: 'Remove field',
                                    onPressed: () {
                                      setState(() {
                                        final removed = _rows.removeAt(i);
                                        removed.dispose();
                                      });
                                    },
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                      color: c.danger,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                FilterChip(
                                  label: const Text('Primary Key'),
                                  selected: _rows[i].isPrimaryKey,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (v) {
                                    setState(() {
                                      _rows[i].isPrimaryKey = v;
                                      if (v) _rows[i].nullable = false;
                                      if (!v &&
                                          widget.engine == DbEngineKind.sqlite) {
                                        _rows[i].autoIncrement = false;
                                      }
                                    });
                                  },
                                ),
                                FilterChip(
                                  label: const Text('Nullable'),
                                  selected: _rows[i].nullable,
                                  visualDensity: VisualDensity.compact,
                                  onSelected:
                                      (_rows[i].isPrimaryKey ||
                                              _rows[i].autoIncrement)
                                          ? null
                                          : (v) => setState(
                                            () => _rows[i].nullable = v,
                                          ),
                                ),
                                FilterChip(
                                  key: Key('create_col_ai_$i'),
                                  avatar: const Icon(
                                    Icons.exposure_plus_1_rounded,
                                    size: 15,
                                  ),
                                  label: const Text('Auto Increment'),
                                  selected: _rows[i].autoIncrement,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (v) {
                                    setState(() {
                                      _rows[i].autoIncrement = v;
                                      if (v) {
                                        _rows[i].autoUuid = false;
                                        _rows[i].nullable = false;
                                        _rows[i].defaultCtrl.clear();
                                        if (widget.engine ==
                                            DbEngineKind.sqlite) {
                                          _rows[i].isPrimaryKey = true;
                                          _rows[i].typeCtrl.text = 'INTEGER';
                                        } else if (!_rows[i].typeCtrl.text
                                            .toUpperCase()
                                            .contains('INT')) {
                                          _rows[i].typeCtrl.text =
                                              widget.engine ==
                                                      DbEngineKind.postgres
                                                  ? 'BIGINT'
                                                  : 'BIGINT';
                                        }
                                      }
                                    });
                                  },
                                ),
                                FilterChip(
                                  key: Key('create_col_uuid_$i'),
                                  avatar: const Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 15,
                                  ),
                                  label: const Text('Generate UUID'),
                                  selected: _rows[i].autoUuid,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (v) {
                                    setState(() {
                                      _rows[i].autoUuid = v;
                                      if (v) {
                                        _rows[i].autoIncrement = false;
                                        _rows[i].defaultCtrl.clear();
                                        _rows[i].typeCtrl.text =
                                            _uuidTypeForEngine(widget.engine);
                                      }
                                    });
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: SqlPreviewCard(
                initiallyExpanded: false,
                sql: previewCreateTableSql(
                  engine: widget.engine,
                  schema:
                      _schemaCtrl.text.trim().isEmpty
                          ? null
                          : _schemaCtrl.text.trim(),
                  table: _tableCtrl.text.trim(),
                  columns:
                      _rows
                          .map(
                            (r) => ColumnDefModel(
                              name: r.nameCtrl.text.trim(),
                              dataType: r.typeCtrl.text.trim(),
                              nullable: r.nullable,
                              defaultValue:
                                  (r.autoIncrement ||
                                          r.autoUuid ||
                                          r.defaultCtrl.text.trim().isEmpty)
                                      ? null
                                      : r.defaultCtrl.text.trim(),
                              isPrimaryKey: r.isPrimaryKey,
                              autoIncrement: r.autoIncrement,
                              autoUuid: r.autoUuid,
                            ),
                          )
                          .toList(),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('create_table_submit_btn'),
                    onPressed: () {
                      if (!_formKey.currentState!.validate()) return;
                      final cols =
                          _rows
                              .map(
                                (r) => ColumnDefModel(
                                  name: r.nameCtrl.text.trim(),
                                  dataType: r.typeCtrl.text.trim(),
                                  nullable: r.nullable,
                                  defaultValue:
                                      (r.autoIncrement ||
                                              r.autoUuid ||
                                              r.defaultCtrl.text.trim().isEmpty)
                                          ? null
                                          : r.defaultCtrl.text.trim(),
                                  isPrimaryKey: r.isPrimaryKey,
                                  autoIncrement: r.autoIncrement,
                                  autoUuid: r.autoUuid,
                                ),
                              )
                              .toList();
                      Navigator.of(context).pop(
                        CreateTableDialogResult(
                          schema:
                              _schemaCtrl.text.trim().isEmpty
                                  ? null
                                  : _schemaCtrl.text.trim(),
                          table: _tableCtrl.text.trim(),
                          columns: cols,
                        ),
                      );
                    },
                    icon: const Icon(Icons.check_rounded, size: 17),
                    label: const Text('Create Table'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ColumnEditorDialog extends StatefulWidget {
  const ColumnEditorDialog({
    super.key,
    required this.engine,
    required this.tableName,
    this.existingColumn,
  });

  final DbEngineKind engine;
  final String tableName;
  final TableColumnModel? existingColumn;

  @override
  State<ColumnEditorDialog> createState() => _ColumnEditorDialogState();
}

class _ColumnEditorDialogState extends State<ColumnEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _typeCtrl;
  late final TextEditingController _defaultCtrl;
  late final TextEditingController _commentCtrl;
  late bool _nullable;
  late bool _autoIncrement;
  late bool _autoUuid;

  bool get _isEdit => widget.existingColumn != null;

  @override
  void initState() {
    super.initState();
    final col = widget.existingColumn;
    _nameCtrl = TextEditingController(text: col?.name ?? '');
    _typeCtrl = TextEditingController(
      text:
          col?.dataType.isNotEmpty == true
              ? col!.dataType
              : (widget.engine == DbEngineKind.sqlite ? 'TEXT' : 'VARCHAR(255)'),
    );
    final rawDef = col?.defaultValue ?? '';
    final lowerDef = rawDef.toLowerCase();
    final lowerExtra = (col?.extra ?? '').toLowerCase();
    _autoIncrement =
        lowerExtra.contains('auto_increment') || lowerDef.contains('nextval(');
    _autoUuid =
        lowerDef.contains('gen_random_uuid') ||
        lowerDef.contains('uuid()') ||
        lowerDef.contains('randomblob(');
    _defaultCtrl = TextEditingController(
      text: (_autoIncrement || _autoUuid) ? '' : rawDef,
    );
    _commentCtrl = TextEditingController(text: col?.comment ?? '');
    _nullable = col?.nullable ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _typeCtrl.dispose();
    _defaultCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final presets = presetTypesForEngine(widget.engine);

    return AlertDialog(
      backgroundColor: c.surface,
      title: Text(
        _isEdit
            ? 'Edit Field on "${widget.tableName}"'
            : 'Add Field to "${widget.tableName}"',
      ),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const Key('column_editor_name_field'),
                  controller: _nameCtrl,
                  decoration: const InputDecoration(labelText: 'Field Name'),
                  validator:
                      (v) =>
                          (v == null || v.trim().isEmpty)
                              ? 'Field name is required'
                              : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('column_editor_type_field'),
                  controller: _typeCtrl,
                  decoration: InputDecoration(
                    labelText: 'Data Type',
                    suffixIcon: PopupMenuButton<String>(
                      tooltip: 'Preset data types',
                      icon: const Icon(Icons.arrow_drop_down_rounded),
                      onSelected: (t) => setState(() => _typeCtrl.text = t),
                      itemBuilder:
                          (_) =>
                              presets
                                  .map(
                                    (t) =>
                                        PopupMenuItem(value: t, child: Text(t)),
                                  )
                                  .toList(),
                    ),
                  ),
                  validator:
                      (v) =>
                          (v == null || v.trim().isEmpty)
                              ? 'Data type is required'
                              : null,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilterChip(
                      key: const Key('column_editor_ai_chip'),
                      avatar: const Icon(
                        Icons.exposure_plus_1_rounded,
                        size: 15,
                      ),
                      label: const Text('Auto Increment'),
                      selected: _autoIncrement,
                      onSelected: (v) {
                        setState(() {
                          _autoIncrement = v;
                          if (v) {
                            _autoUuid = false;
                            _nullable = false;
                            _defaultCtrl.clear();
                            if (widget.engine == DbEngineKind.sqlite) {
                              _typeCtrl.text = 'INTEGER';
                            } else if (!_typeCtrl.text
                                .toUpperCase()
                                .contains('INT')) {
                              _typeCtrl.text = 'BIGINT';
                            }
                          }
                        });
                      },
                    ),
                    FilterChip(
                      key: const Key('column_editor_uuid_chip'),
                      avatar: const Icon(Icons.auto_awesome_rounded, size: 15),
                      label: const Text('Generate UUID'),
                      selected: _autoUuid,
                      onSelected: (v) {
                        setState(() {
                          _autoUuid = v;
                          if (v) {
                            _autoIncrement = false;
                            _defaultCtrl.clear();
                            _typeCtrl.text = _uuidTypeForEngine(widget.engine);
                          }
                        });
                      },
                    ),
                  ],
                ),
                if (_autoIncrement || _autoUuid) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _autoIncrement
                          ? 'SQL (${widget.engine.label}): ${_autoIncHintForEngine(widget.engine)}'
                          : 'Default (${widget.engine.label}): ${_uuidHintForEngine(widget.engine)}',
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 11.5,
                        color: c.accent,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('column_editor_default_field'),
                  controller: _defaultCtrl,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartQuotesType: SmartQuotesType.disabled,
                  smartDashesType: SmartDashesType.disabled,
                  inputFormatters: const [CodeSmartPunctuationFormatter()],
                  enabled: !_autoIncrement && !_autoUuid,
                  decoration: InputDecoration(
                    labelText:
                        _autoIncrement
                            ? 'Default (managed by Auto Increment)'
                            : (_autoUuid
                                ? 'Default (managed by Generate UUID)'
                                : 'Default Value (SQL expression or preset)'),
                    hintText: "e.g. CURRENT_TIMESTAMP, NOW(), 0, ''",
                    suffixIcon:
                        (_autoIncrement || _autoUuid)
                            ? null
                            : PopupMenuButton<String>(
                              key: const Key('column_editor_default_preset_btn'),
                              tooltip: 'Pick default preset',
                              icon: const Icon(Icons.arrow_drop_down_rounded),
                              onSelected:
                                  (val) =>
                                      setState(() => _defaultCtrl.text = val),
                              itemBuilder:
                                  (_) =>
                                      presetDefaultsForEngine(widget.engine)
                                          .map(
                                            (p) => PopupMenuItem(
                                              value: p.expr,
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    p.expr,
                                                    style: const TextStyle(
                                                      fontFamily:
                                                          DbDeckTheme
                                                              .monoFontFamily,
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  Text(
                                                    p.description,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: c.textMuted,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          )
                                          .toList(),
                            ),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow NULL'),
                  value: _nullable,
                  onChanged:
                      _autoIncrement
                          ? null
                          : (v) => setState(() => _nullable = v),
                ),
                if (widget.engine != DbEngineKind.sqlite) ...[
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const Key('column_editor_comment_field'),
                    controller: _commentCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Column Comment (optional)',
                      hintText: 'Describe what this column stores',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                SqlPreviewCard(
                  sql: previewColumnEditorSql(
                    engine: widget.engine,
                    table: widget.tableName,
                    existingOldName: widget.existingColumn?.name,
                    name: _nameCtrl.text,
                    dataType: _typeCtrl.text,
                    nullable: _nullable,
                    defaultValue: _defaultCtrl.text,
                    autoIncrement: _autoIncrement,
                    autoUuid: _autoUuid,
                    comment: _commentCtrl.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('column_editor_submit_btn'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            final defVal =
                (_autoIncrement ||
                        _autoUuid ||
                        _defaultCtrl.text.trim().isEmpty)
                    ? null
                    : _defaultCtrl.text.trim();
            final commentVal =
                widget.engine == DbEngineKind.sqlite
                    ? null
                    : (_commentCtrl.text.trim().isEmpty
                        ? (_isEdit && widget.existingColumn?.comment != null
                            ? ''
                            : null)
                        : _commentCtrl.text.trim());
            if (_isEdit) {
              Navigator.of(context).pop(
                AlterColumnModel(
                  oldName: widget.existingColumn!.name,
                  newName: _nameCtrl.text.trim(),
                  dataType: _typeCtrl.text.trim(),
                  nullable: _nullable,
                  defaultValue: defVal,
                  autoIncrement: _autoIncrement,
                  autoUuid: _autoUuid,
                  comment: commentVal,
                ),
              );
            } else {
              Navigator.of(context).pop(
                ColumnDefModel(
                  name: _nameCtrl.text.trim(),
                  dataType: _typeCtrl.text.trim(),
                  nullable: _nullable,
                  defaultValue: defVal,
                  autoIncrement: _autoIncrement,
                  autoUuid: _autoUuid,
                  comment: commentVal,
                ),
              );
            }
          },
          child: Text(_isEdit ? 'Save Field' : 'Add Field'),
        ),
      ],
    );
  }
}

class ColumnFilterDialog extends StatefulWidget {
  const ColumnFilterDialog({
    super.key,
    required this.columnName,
    required this.columnType,
    this.existingFilter,
  });

  final String columnName;
  final String columnType;
  final TableFilterModel? existingFilter;

  @override
  State<ColumnFilterDialog> createState() => _ColumnFilterDialogState();
}

class _ColumnFilterDialogState extends State<ColumnFilterDialog> {
  late TableFilterOperator _op;
  late final TextEditingController _valCtrl;

  @override
  void initState() {
    super.initState();
    _op = widget.existingFilter?.operator ?? TableFilterOperator.contains;
    _valCtrl = TextEditingController(text: widget.existingFilter?.value ?? '');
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
      title: Row(
        children: [
          Icon(Icons.filter_alt_outlined, color: c.accent, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Filter "${widget.columnName}"',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<TableFilterOperator>(
              value: _op,
              decoration: const InputDecoration(labelText: 'Condition'),
              items:
                  TableFilterOperator.values
                      .map(
                        (op) =>
                            DropdownMenuItem(value: op, child: Text(op.label)),
                      )
                      .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _op = v);
              },
            ),
            if (_op.needsValue) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('column_filter_value_field'),
                controller: _valCtrl,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                decoration: InputDecoration(
                  labelText: 'Value (${widget.columnType})',
                  hintText: 'Type filter value...',
                ),
                onSubmitted: (_) => _apply(),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.existingFilter != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop(const _ClearFilterToken()),
            child: Text('Clear Filter', style: TextStyle(color: c.danger)),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('column_filter_apply_btn'),
          onPressed: _apply,
          child: const Text('Apply'),
        ),
      ],
    );
  }

  void _apply() {
    Navigator.of(context).pop(
      TableFilterModel(
        column: widget.columnName,
        operator: _op,
        value: _op.needsValue ? _valCtrl.text : null,
      ),
    );
  }
}

class _ClearFilterToken {
  const _ClearFilterToken();
}

bool isClearFilterResult(Object? res) => res is _ClearFilterToken;

class PageSizeSelection {
  const PageSizeSelection({
    required this.size,
    this.setGlobalDefault = false,
    this.setTableDefault = false,
  });

  final int size;
  final bool setGlobalDefault;
  final bool setTableDefault;
}

class PageSizeDialog extends StatefulWidget {
  const PageSizeDialog({
    super.key,
    required this.currentSize,
    required this.defaultSize,
    this.tableName,
  });

  final int currentSize;
  final int defaultSize;
  final String? tableName;

  @override
  State<PageSizeDialog> createState() => _PageSizeDialogState();
}

class _PageSizeDialogState extends State<PageSizeDialog> {
  static const _presets = [50, 100, 500, 1000];
  late final TextEditingController _customCtrl;

  @override
  void initState() {
    super.initState();
    _customCtrl = TextEditingController(text: '${widget.currentSize}');
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  int _parsedCustom() =>
      (int.tryParse(_customCtrl.text.trim()) ?? widget.currentSize).clamp(
        1,
        10000,
      );

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final preset in _presets)
                ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  title: Text(
                    '$preset rows',
                    style: TextStyle(
                      fontWeight:
                          widget.currentSize == preset
                              ? FontWeight.w700
                              : FontWeight.w500,
                    ),
                  ),
                  trailing:
                      widget.currentSize == preset
                          ? Icon(Icons.check_rounded, size: 17, color: c.accent)
                          : null,
                  onTap:
                      () => Navigator.of(
                        context,
                      ).pop(PageSizeSelection(size: preset)),
                ),
              Divider(color: c.border, height: 18),
              Text(
                'Custom rows',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
              Text(
                'Current: ${widget.currentSize} · Default: ${widget.defaultSize}',
                style: TextStyle(fontSize: 11.5, color: c.textMuted),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('custom_page_size_field'),
                      controller: _customCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(hintText: '100'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Apply for now',
                    onPressed:
                        () => Navigator.of(
                          context,
                        ).pop(PageSizeSelection(size: _parsedCustom())),
                    icon: const Icon(Icons.check_rounded, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed:
                          () => Navigator.of(
                            context,
                          ).pop(PageSizeSelection(size: _parsedCustom())),
                      child: const Text('For now'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed:
                          () => Navigator.of(context).pop(
                            PageSizeSelection(
                              size: _parsedCustom(),
                              setGlobalDefault: true,
                            ),
                          ),
                      child: const Text('Set default'),
                    ),
                  ),
                ],
              ),
              if (widget.tableName != null) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed:
                      () => Navigator.of(context).pop(
                        PageSizeSelection(
                          size: _parsedCustom(),
                          setTableDefault: true,
                        ),
                      ),
                  child: const Text('Set default for this table'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class CreateIndexDialog extends StatefulWidget {
  const CreateIndexDialog({
    super.key,
    required this.tableName,
    required this.availableColumns,
    this.engine = DbEngineKind.postgres,
    this.schema,
  });

  final String tableName;
  final List<String> availableColumns;
  final DbEngineKind engine;
  final String? schema;

  @override
  State<CreateIndexDialog> createState() => _CreateIndexDialogState();
}

class _CreateIndexDialogState extends State<CreateIndexDialog> {
  final _nameCtrl = TextEditingController();
  final List<String> _selectedCols = [];
  bool _isUnique = false;

  @override
  void initState() {
    super.initState();
    if (widget.availableColumns.isNotEmpty) {
      _selectedCols.add(widget.availableColumns.first);
      _nameCtrl.text =
          'idx_${widget.tableName}_${widget.availableColumns.first}';
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Create Index on "${widget.tableName}"'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('create_index_name_field'),
              controller: _nameCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Index Name'),
            ),
            const SizedBox(height: 12),
            Text(
              'COLUMNS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: c.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final col in widget.availableColumns)
                  FilterChip(
                    label: Text(col),
                    selected: _selectedCols.contains(col),
                    onSelected: (v) {
                      setState(() {
                        if (v) {
                          _selectedCols.add(col);
                        } else {
                          _selectedCols.remove(col);
                        }
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 10),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('UNIQUE Index'),
              value: _isUnique,
              onChanged: (v) => setState(() => _isUnique = v),
            ),
            const SizedBox(height: 10),
            SqlPreviewCard(
              sql: previewCreateIndexSql(
                engine: widget.engine,
                schema: widget.schema,
                table: widget.tableName,
                name: _nameCtrl.text,
                columns: _selectedCols,
                isUnique: _isUnique,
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
          key: const Key('create_index_submit_btn'),
          onPressed:
              (_nameCtrl.text.trim().isEmpty || _selectedCols.isEmpty)
                  ? null
                  : () => Navigator.of(context).pop(
                    CreateIndexModel(
                      name: _nameCtrl.text.trim(),
                      columns: List.of(_selectedCols),
                      isUnique: _isUnique,
                    ),
                  ),
          child: const Text('Create Index'),
        ),
      ],
    );
  }
}

class AddForeignKeyDialog extends StatefulWidget {
  const AddForeignKeyDialog({
    super.key,
    required this.tableName,
    required this.availableColumns,
    this.engine = DbEngineKind.postgres,
    this.schema,
    this.availableTables = const [],
    this.onLoadReferencedColumns,
  });

  final String tableName;
  final List<String> availableColumns;
  final DbEngineKind engine;
  final String? schema;
  final List<SchemaNodeModel> availableTables;
  final Future<List<TableColumnModel>> Function({
    String? schema,
    required String table,
  })?
  onLoadReferencedColumns;

  @override
  State<AddForeignKeyDialog> createState() => _AddForeignKeyDialogState();
}

class _AddForeignKeyDialogState extends State<AddForeignKeyDialog> {
  static const _actions = [
    'NO ACTION',
    'CASCADE',
    'RESTRICT',
    'SET NULL',
    'SET DEFAULT',
  ];

  final _nameCtrl = TextEditingController();
  final _refTableCtrl = TextEditingController();
  final _refColCtrl = TextEditingController(text: 'id');
  bool _nameEditedManually = false;
  String? _localCol;
  String? _selectedRefTableId;
  List<TableColumnModel> _refColumns = const [];
  String? _selectedRefCol;
  bool _loadingRefCols = false;
  String? _refColsError;
  int _loadSeq = 0;
  String _onDelete = 'NO ACTION';
  String _onUpdate = 'NO ACTION';

  bool get _hasTableDropdown => widget.availableTables.isNotEmpty;

  bool get _showSchemaPrefix {
    final schemas =
        widget.availableTables
            .map((t) => t.schema)
            .where((s) => s != null && s.isNotEmpty)
            .toSet();
    return schemas.length > 1;
  }

  SchemaNodeModel? get _selectedRefTable {
    final id = _selectedRefTableId;
    if (id == null) return null;
    for (final t in widget.availableTables) {
      if (t.id == id) return t;
    }
    return null;
  }

  String _tableLabel(SchemaNodeModel t) {
    if (_showSchemaPrefix && t.schema != null && t.schema!.isNotEmpty) {
      return '${t.schema}.${t.name}';
    }
    return t.name;
  }

  @override
  void initState() {
    super.initState();
    _localCol = _pickInitialLocalColumn();
    _nameCtrl.text = 'fk_${widget.tableName}_${_localCol ?? "ref"}';

    if (_hasTableDropdown) {
      final initialTable = _pickInitialRefTable();
      _selectedRefTableId = initialTable.id;
      _loadReferencedColumnsFor(initialTable);
    }
  }

  String? _pickInitialLocalColumn() {
    if (widget.availableColumns.isEmpty) return null;
    for (final col in widget.availableColumns) {
      if (col.toLowerCase().endsWith('_id') && col.toLowerCase() != 'id') {
        return col;
      }
    }
    return widget.availableColumns.first;
  }

  SchemaNodeModel _pickInitialRefTable() {
    final local = _localCol?.toLowerCase();
    if (local != null && local.endsWith('_id') && local.length > 3) {
      final stem = local.substring(0, local.length - 3);
      for (final t in widget.availableTables) {
        final lower = t.name.toLowerCase();
        if (lower == stem || lower == '${stem}s' || lower == '${stem}es') {
          return t;
        }
      }
    }
    for (final t in widget.availableTables) {
      if (t.name.toLowerCase() != widget.tableName.toLowerCase()) {
        return t;
      }
    }
    return widget.availableTables.first;
  }

  Future<void> _loadReferencedColumnsFor(SchemaNodeModel table) async {
    final loader = widget.onLoadReferencedColumns;
    if (loader == null) return;
    final seq = ++_loadSeq;
    setState(() {
      _loadingRefCols = true;
      _refColsError = null;
      _refColumns = const [];
      _selectedRefCol = null;
    });
    try {
      final cols = await loader(schema: table.schema, table: table.name);
      if (!mounted || seq != _loadSeq) return;
      String? autoCol;
      for (final col in cols) {
        if (col.isPrimaryKey) {
          autoCol = col.name;
          break;
        }
      }
      autoCol ??=
          cols
              .where((c) => c.name.toLowerCase() == 'id')
              .map((c) => c.name)
              .firstOrNull;
      autoCol ??= cols.isNotEmpty ? cols.first.name : null;

      setState(() {
        _refColumns = cols;
        _selectedRefCol = autoCol;
        if (autoCol != null) {
          _refColCtrl.text = autoCol;
        }
        _loadingRefCols = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loadingRefCols = false;
        _refColsError = 'Could not load columns';
      });
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _refTableCtrl.dispose();
    _refColCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final selectedTable = _selectedRefTable;
    final resolvedRefTable =
        _hasTableDropdown ? (selectedTable?.name ?? '') : _refTableCtrl.text.trim();
    final resolvedRefCol =
        (_hasTableDropdown && _refColumns.isNotEmpty)
            ? (_selectedRefCol ?? '')
            : _refColCtrl.text.trim();
    final canSubmit =
        !_loadingRefCols &&
        _localCol != null &&
        _nameCtrl.text.trim().isNotEmpty &&
        resolvedRefTable.isNotEmpty &&
        resolvedRefCol.isNotEmpty;

    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Add Foreign Key on "${widget.tableName}"'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('fk_constraint_name_field'),
                controller: _nameCtrl,
                onChanged: (_) {
                  _nameEditedManually = true;
                  setState(() {});
                },
                decoration: const InputDecoration(labelText: 'Constraint Name'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('fk_local_col_dropdown'),
                value: _localCol,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Local Column'),
                items:
                    widget.availableColumns
                        .map(
                          (col) => DropdownMenuItem(
                            value: col,
                            child: Text(col, overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                onChanged: (v) {
                  setState(() {
                    _localCol = v;
                    if (!_nameEditedManually && v != null) {
                      _nameCtrl.text = 'fk_${widget.tableName}_$v';
                    }
                  });
                },
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child:
                        _hasTableDropdown
                            ? DropdownButtonFormField<String>(
                              key: const Key('fk_ref_table_dropdown'),
                              value: _selectedRefTableId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Referenced Table',
                              ),
                              items:
                                  widget.availableTables
                                      .map(
                                        (t) => DropdownMenuItem(
                                          value: t.id,
                                          child: Text(
                                            _tableLabel(t),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      )
                                      .toList(),
                              onChanged: (tableId) {
                                if (tableId == null) return;
                                setState(() => _selectedRefTableId = tableId);
                                final chosen = _selectedRefTable;
                                if (chosen != null) {
                                  _loadReferencedColumnsFor(chosen);
                                }
                              },
                            )
                            : TextField(
                              key: const Key('fk_ref_table_field'),
                              controller: _refTableCtrl,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Referenced Table',
                                hintText: 'e.g. users',
                              ),
                            ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: _buildReferencedColumnField(c)),
                ],
              ),
              if (_refColsError != null) ...[
                const SizedBox(height: 6),
                Text(
                  '$_refColsError — you can type the column name manually.',
                  style: TextStyle(fontSize: 11.5, color: c.warning),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _onDelete,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'ON DELETE'),
                      items:
                          _actions
                              .map(
                                (a) =>
                                    DropdownMenuItem(value: a, child: Text(a)),
                              )
                              .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _onDelete = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _onUpdate,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'ON UPDATE'),
                      items:
                          _actions
                              .map(
                                (a) =>
                                    DropdownMenuItem(value: a, child: Text(a)),
                              )
                              .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _onUpdate = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SqlPreviewCard(
                sql: previewAddForeignKeySql(
                  engine: widget.engine,
                  schema: widget.schema,
                  table: widget.tableName,
                  name: _nameCtrl.text,
                  localCol: _localCol,
                  refSchema: selectedTable?.schema,
                  refTable: resolvedRefTable,
                  refCol: resolvedRefCol,
                  onDelete: _onDelete,
                  onUpdate: _onUpdate,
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
          key: const Key('fk_submit_btn'),
          onPressed:
              canSubmit
                  ? () {
                    Navigator.of(context).pop(
                      AddForeignKeyModel(
                        name: _nameCtrl.text.trim(),
                        columns: [_localCol!],
                        refSchema: selectedTable?.schema,
                        refTable: resolvedRefTable,
                        refColumns: [resolvedRefCol],
                        onDelete: _onDelete,
                        onUpdate: _onUpdate,
                      ),
                    );
                  }
                  : null,
          child: const Text('Add Foreign Key'),
        ),
      ],
    );
  }

  Widget _buildReferencedColumnField(DbDeckColors c) {
    if (_loadingRefCols) {
      return InputDecorator(
        decoration: const InputDecoration(labelText: 'Referenced Column'),
        child: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Loading...',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: c.textMuted),
              ),
            ),
          ],
        ),
      );
    }

    if (_hasTableDropdown && _refColumns.isNotEmpty) {
      return DropdownButtonFormField<String>(
        key: const Key('fk_ref_col_dropdown'),
        value: _selectedRefCol,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Referenced Column'),
        selectedItemBuilder:
            (_) =>
                _refColumns
                    .map(
                      (col) => Row(
                        children: [
                          if (col.isPrimaryKey) ...[
                            Icon(Icons.key_rounded, size: 13, color: c.warning),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              col.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    )
                    .toList(),
        items:
            _refColumns
                .map(
                  (col) => DropdownMenuItem<String>(
                    value: col.name,
                    child: Row(
                      children: [
                        if (col.isPrimaryKey) ...[
                          Icon(Icons.key_rounded, size: 13, color: c.warning),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            col.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight:
                                  col.isPrimaryKey
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          col.dataType,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 11,
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
        onChanged: (v) => setState(() => _selectedRefCol = v),
      );
    }

    return TextField(
      key: const Key('fk_ref_col_field'),
      controller: _refColCtrl,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(
        labelText: 'Referenced Column',
        hintText: 'e.g. id',
      ),
    );
  }
}

class AddConstraintDialog extends StatefulWidget {
  const AddConstraintDialog({
    super.key,
    required this.tableName,
    required this.availableColumns,
    this.engine = DbEngineKind.postgres,
    this.schema,
  });

  final String tableName;
  final List<String> availableColumns;
  final DbEngineKind engine;
  final String? schema;

  @override
  State<AddConstraintDialog> createState() => _AddConstraintDialogState();
}

class _AddConstraintDialogState extends State<AddConstraintDialog> {
  String _kind = 'CHECK';
  late final TextEditingController _nameCtrl;
  final _checkCtrl = TextEditingController();
  final List<String> _uniqueCols = [];

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: 'chk_${widget.tableName}_rule');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _checkCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Add Constraint on "${widget.tableName}"'),
      content: SizedBox(
        width: 450,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'CHECK', label: Text('CHECK')),
                ButtonSegment(value: 'UNIQUE', label: Text('UNIQUE')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) {
                setState(() {
                  _kind = s.first;
                  _nameCtrl.text =
                      _kind == 'CHECK'
                          ? 'chk_${widget.tableName}_rule'
                          : 'uq_${widget.tableName}_cols';
                });
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Constraint Name'),
            ),
            const SizedBox(height: 12),
            if (_kind == 'CHECK')
              TextField(
                controller: _checkCtrl,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                inputFormatters: const [CodeSmartPunctuationFormatter()],
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'CHECK Expression',
                  hintText: 'e.g. amount >= 0',
                ),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final col in widget.availableColumns)
                    FilterChip(
                      label: Text(col),
                      selected: _uniqueCols.contains(col),
                      onSelected: (v) {
                        setState(() {
                          if (v) {
                            _uniqueCols.add(col);
                          } else {
                            _uniqueCols.remove(col);
                          }
                        });
                      },
                    ),
                ],
              ),
            const SizedBox(height: 12),
            SqlPreviewCard(
              sql: previewAddConstraintSql(
                engine: widget.engine,
                schema: widget.schema,
                table: widget.tableName,
                name: _nameCtrl.text,
                kind: _kind,
                columns: _uniqueCols,
                checkExpression: _checkCtrl.text,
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
          onPressed: () {
            if (_nameCtrl.text.trim().isEmpty) return;
            if (_kind == 'CHECK' && _checkCtrl.text.trim().isEmpty) return;
            if (_kind == 'UNIQUE' && _uniqueCols.isEmpty) return;
            Navigator.of(context).pop(
              AddConstraintModel(
                name: _nameCtrl.text.trim(),
                kind: _kind,
                columns: List.of(_uniqueCols),
                checkExpression:
                    _kind == 'CHECK' ? _checkCtrl.text.trim() : null,
              ),
            );
          },
          child: const Text('Add Constraint'),
        ),
      ],
    );
  }
}

class CreateTriggerDialog extends StatefulWidget {
  const CreateTriggerDialog({
    super.key,
    required this.engine,
    required this.tableName,
    this.schema,
  });

  final DbEngineKind engine;
  final String tableName;
  final String? schema;

  @override
  State<CreateTriggerDialog> createState() => _CreateTriggerDialogState();
}

class _CreateTriggerDialogState extends State<CreateTriggerDialog> {
  late final TextEditingController _sqlCtrl;

  @override
  void initState() {
    super.initState();
    final t = widget.tableName;
    final template = switch (widget.engine) {
      DbEngineKind.sqlite =>
        'CREATE TRIGGER trg_${t}_after_insert\nAFTER INSERT ON "$t"\nFOR EACH ROW\nBEGIN\n  SELECT 1;\nEND;',
      DbEngineKind.postgres =>
        'CREATE TRIGGER trg_${t}_audit\nAFTER INSERT OR UPDATE ON "${widget.schema ?? "public"}"."$t"\nFOR EACH ROW\nEXECUTE FUNCTION my_trigger_fn();',
      DbEngineKind.mysql || DbEngineKind.mariaDb =>
        'CREATE TRIGGER trg_${t}_before_insert\nBEFORE INSERT ON `$t`\nFOR EACH ROW\nBEGIN\n  -- SET NEW.updated_at = CURRENT_TIMESTAMP;\nEND',
      DbEngineKind.duckDb || DbEngineKind.mongoDb || DbEngineKind.redis =>
        '-- Triggers are not supported on ${widget.engine.label}',
    };
    _sqlCtrl = TextEditingController(text: template);
  }

  @override
  void dispose() {
    _sqlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Create Trigger on "${widget.tableName}"'),
      content: SizedBox(
        width: 540,
        child: TextField(
          key: const Key('create_trigger_sql_field'),
          controller: _sqlCtrl,
          autocorrect: false,
          enableSuggestions: false,
          smartQuotesType: SmartQuotesType.disabled,
          smartDashesType: SmartDashesType.disabled,
          inputFormatters: const [CodeSmartPunctuationFormatter()],
          maxLines: 9,
          style: const TextStyle(
            fontFamily: DbDeckTheme.monoFontFamily,
            fontSize: 12.5,
          ),
          decoration: const InputDecoration(
            labelText: 'Trigger DDL SQL',
            alignLabelWithHint: true,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('create_trigger_submit_btn'),
          onPressed: () {
            final sql = _sqlCtrl.text.trim();
            if (sql.isNotEmpty) Navigator.of(context).pop(sql);
          },
          child: const Text('Create Trigger'),
        ),
      ],
    );
  }
}
