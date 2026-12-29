import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/code_input_formatters.dart';
import '../../services/query_syntax_highlighter.dart';
import 'ddl_sql_preview.dart';
import 'redis_workspace_pane.dart';

enum CreateDatabaseObjectKind {
  function,
  procedure,
  aggregate,
  sequence,
  dataType,
  extension,
  event,
  macro,
  trigger,
  tableIndex,
  mongoView,
  redisFunction;

  String labelFor(DbEngineKind engine) => switch (this) {
    CreateDatabaseObjectKind.function => 'Function',
    CreateDatabaseObjectKind.procedure => 'Procedure',
    CreateDatabaseObjectKind.aggregate => 'Aggregate Function',
    CreateDatabaseObjectKind.sequence => 'Sequence',
    CreateDatabaseObjectKind.dataType =>
      engine == DbEngineKind.postgres
          ? 'Type (ENUM / Composite / Domain)'
          : 'Type (ENUM / STRUCT)',
    CreateDatabaseObjectKind.extension => 'Extension',
    CreateDatabaseObjectKind.event => 'Scheduled Event',
    CreateDatabaseObjectKind.macro => 'Macro / Function',
    CreateDatabaseObjectKind.trigger => 'Trigger',
    CreateDatabaseObjectKind.tableIndex => 'Index',
    CreateDatabaseObjectKind.mongoView => 'Aggregation View',
    CreateDatabaseObjectKind.redisFunction => 'Lua Function',
  };

  String get shortLabel => switch (this) {
    CreateDatabaseObjectKind.function => 'Function',
    CreateDatabaseObjectKind.procedure => 'Procedure',
    CreateDatabaseObjectKind.aggregate => 'Aggregate',
    CreateDatabaseObjectKind.sequence => 'Sequence',
    CreateDatabaseObjectKind.dataType => 'Type',
    CreateDatabaseObjectKind.extension => 'Extension',
    CreateDatabaseObjectKind.event => 'Event',
    CreateDatabaseObjectKind.macro => 'Macro',
    CreateDatabaseObjectKind.trigger => 'Trigger',
    CreateDatabaseObjectKind.tableIndex => 'Index',
    CreateDatabaseObjectKind.mongoView => 'View',
    CreateDatabaseObjectKind.redisFunction => 'Lua Function',
  };

  IconData get icon => switch (this) {
    CreateDatabaseObjectKind.function ||
    CreateDatabaseObjectKind.macro ||
    CreateDatabaseObjectKind.redisFunction => Icons.functions_rounded,
    CreateDatabaseObjectKind.procedure => Icons.play_lesson_outlined,
    CreateDatabaseObjectKind.aggregate => Icons.calculate_outlined,
    CreateDatabaseObjectKind.sequence => Icons.format_list_numbered_rounded,
    CreateDatabaseObjectKind.dataType => Icons.category_outlined,
    CreateDatabaseObjectKind.extension => Icons.extension_outlined,
    CreateDatabaseObjectKind.event => Icons.schedule_rounded,
    CreateDatabaseObjectKind.trigger => Icons.bolt_outlined,
    CreateDatabaseObjectKind.tableIndex => Icons.manage_search_rounded,
    CreateDatabaseObjectKind.mongoView => Icons.visibility_outlined,
  };
}

/// Returns the exact list of creatable non-table object kinds supported by [engine].
List<CreateDatabaseObjectKind> supportedCreateObjectKindsForEngine(
  DbEngineKind engine,
) {
  return switch (engine) {
    DbEngineKind.postgres => const [
      CreateDatabaseObjectKind.function,
      CreateDatabaseObjectKind.procedure,
      CreateDatabaseObjectKind.aggregate,
      CreateDatabaseObjectKind.sequence,
      CreateDatabaseObjectKind.dataType,
      CreateDatabaseObjectKind.extension,
      CreateDatabaseObjectKind.trigger,
    ],
    DbEngineKind.mysql => const [
      CreateDatabaseObjectKind.function,
      CreateDatabaseObjectKind.procedure,
      CreateDatabaseObjectKind.event,
      CreateDatabaseObjectKind.trigger,
    ],
    DbEngineKind.mariaDb => const [
      CreateDatabaseObjectKind.function,
      CreateDatabaseObjectKind.procedure,
      CreateDatabaseObjectKind.sequence,
      CreateDatabaseObjectKind.event,
      CreateDatabaseObjectKind.trigger,
    ],
    DbEngineKind.sqlite => const [
      CreateDatabaseObjectKind.tableIndex,
      CreateDatabaseObjectKind.trigger,
    ],
    DbEngineKind.duckDb => const [
      CreateDatabaseObjectKind.macro,
      CreateDatabaseObjectKind.sequence,
      CreateDatabaseObjectKind.dataType,
      CreateDatabaseObjectKind.extension,
    ],
    DbEngineKind.mongoDb => const [CreateDatabaseObjectKind.mongoView],
    DbEngineKind.redis => const [CreateDatabaseObjectKind.redisFunction],
  };
}

/// Maps a sidebar folder bucket key to the matching [CreateDatabaseObjectKind], if any.
CreateDatabaseObjectKind? createKindForSidebarFolder(
  DbEngineKind engine,
  String folderKey,
) {
  return switch (folderKey) {
    'function' =>
      engine == DbEngineKind.redis
          ? CreateDatabaseObjectKind.redisFunction
          : CreateDatabaseObjectKind.function,
    'macro_fn' => CreateDatabaseObjectKind.macro,
    'procedure' => CreateDatabaseObjectKind.procedure,
    'aggregate' => CreateDatabaseObjectKind.aggregate,
    'sequence' => CreateDatabaseObjectKind.sequence,
    'data_type' => CreateDatabaseObjectKind.dataType,
    'extension' => CreateDatabaseObjectKind.extension,
    'event' => CreateDatabaseObjectKind.event,
    'trigger' => CreateDatabaseObjectKind.trigger,
    'index' => CreateDatabaseObjectKind.tableIndex,
    'view' =>
      engine == DbEngineKind.mongoDb
          ? CreateDatabaseObjectKind.mongoView
          : null,
    _ => null,
  };
}

/// Builds executable DDL / command statements to create an object for [engine].
List<String> buildCreateObjectStatements({
  required DbEngineKind engine,
  required CreateDatabaseObjectKind kind,
  String? schema,
  required String name,
  String parameters = '',
  String returnType = 'TEXT',
  String language = 'plpgsql',
  String body = '',
  String subType = 'enum', // enum | composite | domain | struct | scalar | table
  String typeSpec = '',
  String seqStart = '1',
  String seqIncrement = '1',
  String seqMin = '',
  String seqMax = '',
  bool seqCycle = false,
  bool extIfNotExists = true,
  bool extCascade = false,
  String tableName = '',
  String indexColumns = '',
  bool indexUnique = false,
  String eventSchedule = 'EVERY 1 DAY',
  String mongoSourceCollection = '',
  String mongoPipelineJson = '[]',
  String redisLibName = 'mylib',
}) {
  final trimmedName = name.trim();
  if (trimmedName.isEmpty) return const [];

  final effectiveSchema =
      (schema != null && schema.trim().isNotEmpty) ? schema.trim() : null;
  final qualified =
      effectiveSchema != null
          ? quoteSqlTable(effectiveSchema, trimmedName, engine)
          : quoteSqlIdent(trimmedName, engine);

  switch (kind) {
    case CreateDatabaseObjectKind.function:
      if (engine == DbEngineKind.postgres) {
        final lang = language.trim().isEmpty ? 'plpgsql' : language.trim();
        final ret = returnType.trim().isEmpty ? 'TEXT' : returnType.trim();
        final rawBody =
            body.trim().isEmpty
                ? (lang.toLowerCase() == 'sql'
                    ? 'SELECT 1;'
                    : 'BEGIN\n  RETURN NULL;\nEND;')
                : body.trim();
        return [
          'CREATE OR REPLACE FUNCTION $qualified(${parameters.trim()})\n'
              'RETURNS $ret\n'
              'LANGUAGE $lang\n'
              'AS \$\$\n'
              '$rawBody\n'
              '\$\$;',
        ];
      }
      // MySQL / MariaDB
      final ret =
          returnType.trim().isEmpty ? 'VARCHAR(255)' : returnType.trim();
      final rawBody =
          body.trim().isEmpty ? 'BEGIN\n  RETURN NULL;\nEND' : body.trim();
      return [
        'CREATE FUNCTION $qualified(${parameters.trim()})\n'
            'RETURNS $ret\n'
            'DETERMINISTIC\n'
            '$rawBody;',
      ];

    case CreateDatabaseObjectKind.procedure:
      if (engine == DbEngineKind.postgres) {
        final lang = language.trim().isEmpty ? 'plpgsql' : language.trim();
        final rawBody =
            body.trim().isEmpty ? 'BEGIN\n  -- procedure logic\nEND;' : body.trim();
        return [
          'CREATE OR REPLACE PROCEDURE $qualified(${parameters.trim()})\n'
              'LANGUAGE $lang\n'
              'AS \$\$\n'
              '$rawBody\n'
              '\$\$;',
        ];
      }
      final rawBody =
          body.trim().isEmpty
              ? 'BEGIN\n  SELECT 1;\nEND'
              : body.trim();
      return [
        'CREATE PROCEDURE $qualified(${parameters.trim()})\n'
            '$rawBody;',
      ];

    case CreateDatabaseObjectKind.aggregate:
      // PostgreSQL CREATE AGGREGATE
      final inputType =
          parameters.trim().isEmpty ? 'numeric' : parameters.trim();
      final sfunc =
          returnType.trim().isEmpty ? 'numeric_add' : returnType.trim();
      final stype = body.trim().isEmpty ? inputType : body.trim();
      return [
        'CREATE OR REPLACE AGGREGATE $qualified($inputType) (\n'
            '  SFUNC = $sfunc,\n'
            '  STYPE = $stype\n'
            ');',
      ];

    case CreateDatabaseObjectKind.macro:
      // DuckDB CREATE OR REPLACE MACRO
      final isTableMacro = subType == 'table';
      final expr =
          body.trim().isEmpty
              ? (isTableMacro ? 'SELECT 1 AS result' : 'x * 2')
              : body.trim();
      final params = parameters.trim().isEmpty ? 'x' : parameters.trim();
      if (isTableMacro) {
        return [
          'CREATE OR REPLACE MACRO $qualified($params) AS TABLE\n$expr;',
        ];
      }
      return ['CREATE OR REPLACE MACRO $qualified($params) AS ($expr);'];

    case CreateDatabaseObjectKind.sequence:
      final parts = <String>['CREATE SEQUENCE $qualified'];
      if (seqStart.trim().isNotEmpty) {
        parts.add('START WITH ${seqStart.trim()}');
      }
      if (seqIncrement.trim().isNotEmpty) {
        parts.add('INCREMENT BY ${seqIncrement.trim()}');
      }
      if (seqMin.trim().isNotEmpty) {
        parts.add('MINVALUE ${seqMin.trim()}');
      }
      if (seqMax.trim().isNotEmpty) {
        parts.add('MAXVALUE ${seqMax.trim()}');
      }
      parts.add(seqCycle ? 'CYCLE' : 'NO CYCLE');
      return ['${parts.join(' ')};'];

    case CreateDatabaseObjectKind.dataType:
      if (engine == DbEngineKind.postgres && subType == 'domain') {
        final base =
            returnType.trim().isEmpty ? 'TEXT' : returnType.trim();
        final check = typeSpec.trim();
        final checkClause = check.isEmpty ? '' : ' CHECK ($check)';
        return ['CREATE DOMAIN $qualified AS $base$checkClause;'];
      }
      if (engine == DbEngineKind.postgres && subType == 'composite') {
        final fields =
            typeSpec
                .split(RegExp(r'[\n,]'))
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .join(',\n  ');
        final spec = fields.isEmpty ? 'field_a text,\n  field_b integer' : fields;
        return ['CREATE TYPE $qualified AS (\n  $spec\n);'];
      }
      if (engine == DbEngineKind.duckDb && subType == 'struct') {
        final fields =
            typeSpec
                .split(RegExp(r'[\n,]'))
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .join(', ');
        final spec = fields.isEmpty ? 'id INTEGER, label VARCHAR' : fields;
        return ['CREATE TYPE $qualified AS STRUCT($spec);'];
      }
      // ENUM (PostgreSQL & DuckDB)
      final rawVals =
          typeSpec
              .split(RegExp(r'[\n,]'))
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
      final vals =
          (rawVals.isEmpty ? const ['active', 'inactive'] : rawVals)
              .map(quoteSqlString)
              .join(', ');
      return ['CREATE TYPE $qualified AS ENUM ($vals);'];

    case CreateDatabaseObjectKind.extension:
      if (engine == DbEngineKind.duckDb) {
        final safeExt = trimmedName.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '');
        if (safeExt.isEmpty) return const [];
        return ['INSTALL $safeExt;', 'LOAD $safeExt;'];
      }
      // PostgreSQL
      final ifNot = extIfNotExists ? 'IF NOT EXISTS ' : '';
      final schemaClause =
          effectiveSchema != null
              ? ' SCHEMA ${quoteSqlIdent(effectiveSchema, engine)}'
              : '';
      final cascadeClause = extCascade ? ' CASCADE' : '';
      return [
        'CREATE EXTENSION $ifNot${quoteSqlIdent(trimmedName, engine)}$schemaClause$cascadeClause;',
      ];

    case CreateDatabaseObjectKind.event:
      // MySQL / MariaDB CREATE EVENT
      final sched =
          eventSchedule.trim().isEmpty ? 'EVERY 1 DAY' : eventSchedule.trim();
      final rawBody =
          body.trim().isEmpty
              ? 'DO\n  SELECT 1;'
              : (body.trim().toUpperCase().startsWith('DO')
                  ? body.trim()
                  : 'DO\n  ${body.trim()}');
      return [
        'CREATE EVENT $qualified\n'
            'ON SCHEDULE $sched\n'
            '$rawBody',
      ];

    case CreateDatabaseObjectKind.tableIndex:
      final tbl =
          tableName.trim().isEmpty ? 'table_name' : tableName.trim();
      final cols =
          indexColumns
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .map((c) => quoteSqlIdent(c, engine))
              .join(', ');
      final uniqueKw = indexUnique ? 'UNIQUE ' : '';
      final qTbl =
          effectiveSchema != null && engine != DbEngineKind.sqlite
              ? quoteSqlTable(effectiveSchema, tbl, engine)
              : quoteSqlIdent(tbl, engine);
      return [
        'CREATE ${uniqueKw}INDEX ${quoteSqlIdent(trimmedName, engine)} ON $qTbl (${cols.isEmpty ? 'id' : cols});',
      ];

    case CreateDatabaseObjectKind.trigger:
      if (body.trim().isNotEmpty) {
        return [body.trim()];
      }
      final tbl = tableName.trim().isEmpty ? 'table_name' : tableName.trim();
      if (engine == DbEngineKind.sqlite) {
        return [
          'CREATE TRIGGER ${quoteSqlIdent(trimmedName, engine)}\n'
              'AFTER INSERT ON ${quoteSqlIdent(tbl, engine)}\n'
              'BEGIN\n'
              '  SELECT 1;\n'
              'END;',
        ];
      }
      if (engine == DbEngineKind.postgres) {
        final qTbl = quoteSqlTable(effectiveSchema, tbl, engine);
        return [
          'CREATE TRIGGER ${quoteSqlIdent(trimmedName, engine)}\n'
              'BEFORE UPDATE ON $qTbl\n'
              'FOR EACH ROW\n'
              'EXECUTE FUNCTION ${quoteSqlTable(effectiveSchema, "trigger_fn", engine)}();',
        ];
      }
      final qTbl = quoteSqlTable(effectiveSchema, tbl, engine);
      return [
        'CREATE TRIGGER $qualified\n'
            'BEFORE INSERT ON $qTbl\n'
            'FOR EACH ROW\n'
            'BEGIN\n'
            '  -- trigger statements\n'
            'END;',
      ];

    case CreateDatabaseObjectKind.mongoView:
      final source =
          mongoSourceCollection.trim().isEmpty
              ? 'source_collection'
              : mongoSourceCollection.trim();
      dynamic pipeline;
      try {
        pipeline = jsonDecode(
          mongoPipelineJson.trim().isEmpty ? '[]' : mongoPipelineJson.trim(),
        );
      } catch (_) {
        pipeline = const [];
      }
      final cmdObj = <String, dynamic>{
        'create': trimmedName,
        'viewOn': source,
        'pipeline': pipeline is List ? pipeline : const [],
      };
      return [
        if (effectiveSchema != null) 'use $effectiveSchema',
        jsonEncode(cmdObj),
      ];

    case CreateDatabaseObjectKind.redisFunction:
      final lib = redisLibName.trim().isEmpty ? 'mylib' : redisLibName.trim();
      final luaBody =
          body.trim().isEmpty
              ? "#!lua name=$lib\nredis.register_function('$trimmedName', function(keys, args)\n  return redis.call('GET', keys[1])\nend)"
              : body.trim();
      return ['FUNCTION LOAD REPLACE ${quoteRedisArg(luaBody)}'];
  }
}

/// Builds executable DROP statements for a non-tabular database object.
List<String> buildDropObjectStatements({
  required DbEngineKind engine,
  required SchemaNodeModel node,
  bool cascade = false,
}) {
  final rawName = _stripParens(node.name);
  final schema =
      (node.schema != null && node.schema!.trim().isNotEmpty)
          ? node.schema!.trim()
          : null;
  final qualified =
      schema != null
          ? quoteSqlTable(schema, rawName, engine)
          : quoteSqlIdent(rawName, engine);
  final casc = (cascade && engine == DbEngineKind.postgres) ? ' CASCADE' : '';

  if (engine == DbEngineKind.redis) {
    if (node.kind == 'function') {
      final lib = rawName.contains('.') ? rawName.split('.').first : rawName;
      return ['FUNCTION DELETE ${quoteRedisArg(lib)}'];
    }
    return const [];
  }

  switch (node.kind) {
    case 'function':
      if (engine == DbEngineKind.postgres && node.name.contains('(')) {
        final argsPart = node.name.substring(node.name.indexOf('('));
        return ['DROP FUNCTION $qualified$argsPart$casc;'];
      }
      return ['DROP FUNCTION $qualified$casc;'];
    case 'procedure':
      if (engine == DbEngineKind.postgres && node.name.contains('(')) {
        final argsPart = node.name.substring(node.name.indexOf('('));
        return ['DROP PROCEDURE $qualified$argsPart$casc;'];
      }
      return ['DROP PROCEDURE $qualified$casc;'];
    case 'aggregate':
      if (engine == DbEngineKind.postgres && node.name.contains('(')) {
        final argsPart = node.name.substring(node.name.indexOf('('));
        return ['DROP AGGREGATE $qualified$argsPart$casc;'];
      }
      return ['DROP AGGREGATE $qualified$casc;'];
    case 'macro':
      return ['DROP MACRO IF EXISTS $qualified;'];
    case 'sequence':
      return ['DROP SEQUENCE $qualified$casc;'];
    case 'data_type':
      return ['DROP TYPE $qualified$casc;'];
    case 'extension':
      if (engine == DbEngineKind.postgres) {
        return ['DROP EXTENSION ${quoteSqlIdent(rawName, engine)}$casc;'];
      }
      return const [];
    case 'event':
      return ['DROP EVENT $qualified;'];
    case 'index':
      return ['DROP INDEX $qualified$casc;'];
    case 'trigger':
      if (engine == DbEngineKind.postgres) {
        final tbl = _extractParens(node.name);
        if (tbl != null && tbl.isNotEmpty) {
          final qTbl =
              schema != null
                  ? quoteSqlTable(schema, tbl, engine)
                  : quoteSqlIdent(tbl, engine);
          return [
            'DROP TRIGGER ${quoteSqlIdent(rawName, engine)} ON $qTbl$casc;',
          ];
        }
      }
      return ['DROP TRIGGER $qualified$casc;'];
    default:
      return const [];
  }
}

bool canDropObjectKind(DbEngineKind engine, String kind) {
  if (engine == DbEngineKind.redis) {
    return kind == 'function';
  }
  if (engine == DbEngineKind.duckDb && kind == 'extension') {
    return false;
  }
  return const {
    'function',
    'procedure',
    'aggregate',
    'macro',
    'sequence',
    'data_type',
    'extension',
    'event',
    'index',
    'trigger',
  }.contains(kind);
}

String _stripParens(String name) {
  final idx = name.indexOf('(');
  return idx > 0 ? name.substring(0, idx).trim() : name.trim();
}

String? _extractParens(String name) {
  final open = name.indexOf('(');
  final close = name.lastIndexOf(')');
  if (open >= 0 && close > open + 1) {
    return name.substring(open + 1, close).trim();
  }
  return null;
}

/// Engine-adaptive GUI dialog for creating Functions, Procedures, Aggregates,
/// Sequences, Types, Extensions, Macros, Events, Triggers, Indexes, MongoDB
/// Views, and Redis Lua Functions.
class CreateDatabaseObjectDialog extends StatefulWidget {
  const CreateDatabaseObjectDialog({
    super.key,
    required this.engine,
    required this.kind,
    required this.availableSchemas,
    this.availableTables = const [],
    this.initialSchema,
    this.onLoadAvailableExtensions,
    required this.onExecuteStatements,
    required this.onOpenInEditor,
  });

  final DbEngineKind engine;
  final CreateDatabaseObjectKind kind;
  final List<String> availableSchemas;
  final List<String> availableTables;
  final String? initialSchema;
  final Future<List<({String name, String detail})>> Function()?
  onLoadAvailableExtensions;
  final Future<void> Function(List<String> statements, String description)
  onExecuteStatements;
  final ValueChanged<String> onOpenInEditor;

  @override
  State<CreateDatabaseObjectDialog> createState() =>
      _CreateDatabaseObjectDialogState();
}

class _CreateDatabaseObjectDialogState
    extends State<CreateDatabaseObjectDialog> {
  final _nameCtrl = TextEditingController();
  final _paramsCtrl = TextEditingController();
  final _returnTypeCtrl = TextEditingController();
  final _typeSpecCtrl = TextEditingController();
  final _seqStartCtrl = TextEditingController(text: '1');
  final _seqIncCtrl = TextEditingController(text: '1');
  final _seqMinCtrl = TextEditingController();
  final _seqMaxCtrl = TextEditingController();
  final _indexColsCtrl = TextEditingController();
  final _eventScheduleCtrl = TextEditingController(text: 'EVERY 1 DAY');
  final _redisLibCtrl = TextEditingController(text: 'mylib');

  late final QuerySyntaxTextController _bodyCtrl;
  late final QuerySyntaxTextController _mongoPipelineCtrl;

  String? _schema;
  String? _selectedTable;
  String _language = 'plpgsql';
  String _subType = 'enum';
  bool _seqCycle = false;
  bool _extIfNotExists = true;
  bool _extCascade = false;
  bool _indexUnique = false;
  bool _submitting = false;
  String? _error;

  bool _loadingExtensions = false;
  List<({String name, String detail})> _availableExtensions = const [];

  @override
  void initState() {
    super.initState();
    _schema =
        widget.initialSchema ??
        (widget.availableSchemas.isNotEmpty
            ? widget.availableSchemas.first
            : null);
    _selectedTable =
        widget.availableTables.isNotEmpty ? widget.availableTables.first : null;

    if (widget.kind == CreateDatabaseObjectKind.macro) {
      _subType = 'scalar';
      _paramsCtrl.text = 'x';
    } else if (widget.kind == CreateDatabaseObjectKind.dataType) {
      _subType = 'enum';
      _typeSpecCtrl.text = 'active, pending, archived';
    } else if (widget.kind == CreateDatabaseObjectKind.function) {
      _returnTypeCtrl.text =
          widget.engine == DbEngineKind.postgres ? 'TEXT' : 'VARCHAR(255)';
      _paramsCtrl.text =
          widget.engine == DbEngineKind.postgres
              ? 'input_val text'
              : 'input_val VARCHAR(100)';
    } else if (widget.kind == CreateDatabaseObjectKind.aggregate) {
      _paramsCtrl.text = 'numeric';
      _returnTypeCtrl.text = 'numeric_add';
    }

    _bodyCtrl = QuerySyntaxTextController(
      text: _defaultBody(),
      mode:
          widget.engine == DbEngineKind.redis
              ? QuerySyntaxMode.redis
              : QuerySyntaxMode.sql,
    );
    _mongoPipelineCtrl = QuerySyntaxTextController(
      text: '[\n  {"\$match": {}}\n]',
      mode: QuerySyntaxMode.mongoJson,
    );

    if (widget.kind == CreateDatabaseObjectKind.extension &&
        widget.onLoadAvailableExtensions != null) {
      _loadExtensions();
    }
  }

  String _defaultBody() {
    switch (widget.kind) {
      case CreateDatabaseObjectKind.function:
        return widget.engine == DbEngineKind.postgres
            ? 'BEGIN\n  RETURN input_val;\nEND;'
            : 'BEGIN\n  RETURN input_val;\nEND';
      case CreateDatabaseObjectKind.procedure:
        return widget.engine == DbEngineKind.postgres
            ? 'BEGIN\n  -- procedure body\nEND;'
            : 'BEGIN\n  SELECT 1;\nEND';
      case CreateDatabaseObjectKind.aggregate:
        return 'numeric';
      case CreateDatabaseObjectKind.macro:
        return 'x * 2';
      case CreateDatabaseObjectKind.event:
        return 'DO\n  SELECT 1;';
      case CreateDatabaseObjectKind.redisFunction:
        return "#!lua name=mylib\nredis.register_function('my_fn', function(keys, args)\n  return redis.call('GET', keys[1])\nend)";
      default:
        return '';
    }
  }

  Future<void> _loadExtensions() async {
    setState(() => _loadingExtensions = true);
    try {
      final items = await widget.onLoadAvailableExtensions!();
      if (mounted) {
        setState(() {
          _availableExtensions = items;
          _loadingExtensions = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingExtensions = false);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _paramsCtrl.dispose();
    _returnTypeCtrl.dispose();
    _typeSpecCtrl.dispose();
    _seqStartCtrl.dispose();
    _seqIncCtrl.dispose();
    _seqMinCtrl.dispose();
    _seqMaxCtrl.dispose();
    _indexColsCtrl.dispose();
    _eventScheduleCtrl.dispose();
    _redisLibCtrl.dispose();
    _bodyCtrl.dispose();
    _mongoPipelineCtrl.dispose();
    super.dispose();
  }

  List<String> _buildStatements() {
    return buildCreateObjectStatements(
      engine: widget.engine,
      kind: widget.kind,
      schema: _schema,
      name: _nameCtrl.text,
      parameters: _paramsCtrl.text,
      returnType: _returnTypeCtrl.text,
      language: _language,
      body: _bodyCtrl.text,
      subType: _subType,
      typeSpec: _typeSpecCtrl.text,
      seqStart: _seqStartCtrl.text,
      seqIncrement: _seqIncCtrl.text,
      seqMin: _seqMinCtrl.text,
      seqMax: _seqMaxCtrl.text,
      seqCycle: _seqCycle,
      extIfNotExists: _extIfNotExists,
      extCascade: _extCascade,
      tableName: _selectedTable ?? '',
      indexColumns: _indexColsCtrl.text,
      indexUnique: _indexUnique,
      eventSchedule: _eventScheduleCtrl.text,
      mongoSourceCollection: _selectedTable ?? '',
      mongoPipelineJson: _mongoPipelineCtrl.text,
      redisLibName: _redisLibCtrl.text,
    );
  }

  Future<void> _submit() async {
    final stmts = _buildStatements();
    if (stmts.isEmpty) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.onExecuteStatements(
        stmts,
        'Created ${widget.kind.shortLabel} "${_nameCtrl.text.trim()}"',
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final stmts = _buildStatements();
    final previewText =
        stmts.isEmpty
            ? '-- Enter a name to preview generated DDL'
            : stmts.join('\n');
    final previewMode = switch (widget.engine) {
      DbEngineKind.mongoDb => QuerySyntaxMode.mongoShell,
      DbEngineKind.redis => QuerySyntaxMode.redis,
      _ => QuerySyntaxMode.sql,
    };
    final showSchemaField =
        widget.availableSchemas.isNotEmpty &&
        widget.engine != DbEngineKind.sqlite &&
        widget.engine != DbEngineKind.redis &&
        !(widget.engine == DbEngineKind.duckDb &&
            widget.kind == CreateDatabaseObjectKind.extension);

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 680),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
              decoration: BoxDecoration(
                color: c.canvas,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(14),
                ),
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Icon(widget.kind.icon, size: 20, color: c.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.kind == CreateDatabaseObjectKind.extension
                              ? 'Install ${widget.engine.label} Extension'
                              : 'New ${widget.kind.labelFor(widget.engine)}',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: c.textPrimary,
                          ),
                        ),
                        Text(
                          '${widget.engine.label} · Full access mode',
                          style: TextStyle(fontSize: 11.5, color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showSchemaField) ...[
                      DropdownButtonFormField<String>(
                        key: const Key('create_obj_schema_dropdown'),
                        initialValue:
                            widget.availableSchemas.contains(_schema)
                                ? _schema
                                : widget.availableSchemas.first,
                        decoration: InputDecoration(
                          labelText:
                              (widget.engine == DbEngineKind.postgres ||
                                      widget.engine == DbEngineKind.duckDb)
                                  ? 'Schema'
                                  : 'Database',
                          isDense: true,
                        ),
                        items: [
                          for (final s in widget.availableSchemas)
                            DropdownMenuItem(value: s, child: Text(s)),
                        ],
                        onChanged: (v) => setState(() => _schema = v),
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      key: const Key('create_obj_name_field'),
                      controller: _nameCtrl,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: _nameFieldLabel(),
                        hintText: _nameFieldHint(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ..._buildKindSpecificFields(c),
                    const SizedBox(height: 14),
                    Text(
                      'GENERATED DDL / COMMAND PREVIEW',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: c.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.editorBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: c.border),
                      ),
                      child: SelectableText.rich(
                        buildHighlightedTextSpan(
                          text: previewText,
                          mode: previewMode,
                          metadata: const QuerySyntaxMetadata(),
                          palette: QuerySyntaxPalette.of(context),
                          baseStyle: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            height: 1.48,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: c.dangerSoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _error!,
                          style: TextStyle(fontSize: 12, color: c.danger),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: c.canvas,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed:
                        _submitting ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('create_obj_open_editor_btn'),
                    onPressed:
                        stmts.isEmpty || _submitting
                            ? null
                            : () {
                              Navigator.of(context).pop();
                              widget.onOpenInEditor(stmts.join('\n'));
                            },
                    icon: const Icon(Icons.code_rounded, size: 15),
                    label: const Text('Open in Editor'),
                  ),
                  FilledButton.icon(
                    key: const Key('create_obj_submit_btn'),
                    onPressed: stmts.isEmpty || _submitting ? null : _submit,
                    icon:
                        _submitting
                            ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                            : Icon(
                              widget.kind == CreateDatabaseObjectKind.extension
                                  ? Icons.download_done_rounded
                                  : Icons.check_rounded,
                              size: 16,
                            ),
                    label: Text(
                      widget.kind == CreateDatabaseObjectKind.extension
                          ? 'Install'
                          : 'Create',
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

  String _nameFieldLabel() => switch (widget.kind) {
    CreateDatabaseObjectKind.extension => 'Extension Name',
    CreateDatabaseObjectKind.dataType => 'Type Name',
    CreateDatabaseObjectKind.sequence => 'Sequence Name',
    CreateDatabaseObjectKind.mongoView => 'View Name',
    CreateDatabaseObjectKind.redisFunction => 'Function Name',
    _ => '${widget.kind.shortLabel} Name',
  };

  String _nameFieldHint() => switch (widget.kind) {
    CreateDatabaseObjectKind.function => 'e.g. calc_bonus',
    CreateDatabaseObjectKind.procedure => 'e.g. archive_old_orders',
    CreateDatabaseObjectKind.aggregate => 'e.g. sum_positive',
    CreateDatabaseObjectKind.sequence => 'e.g. invoice_number_seq',
    CreateDatabaseObjectKind.dataType => 'e.g. status_enum',
    CreateDatabaseObjectKind.extension =>
      widget.engine == DbEngineKind.duckDb
          ? 'e.g. httpfs, spatial, json'
          : 'e.g. uuid-ossp, pgcrypto, pg_trgm',
    CreateDatabaseObjectKind.event => 'e.g. cleanup_expired_sessions',
    CreateDatabaseObjectKind.macro => 'e.g. double_val',
    CreateDatabaseObjectKind.trigger => 'e.g. trg_updated_at',
    CreateDatabaseObjectKind.tableIndex => 'e.g. idx_personel_nrp',
    CreateDatabaseObjectKind.mongoView => 'e.g. active_users_view',
    CreateDatabaseObjectKind.redisFunction => 'e.g. get_or_default',
  };

  List<Widget> _buildKindSpecificFields(DbDeckColors c) {
    switch (widget.kind) {
      case CreateDatabaseObjectKind.function:
        return [
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _paramsCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Parameters',
                    hintText: 'e.g. a integer, b text',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _returnTypeCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Returns',
                    hintText: 'TEXT / INTEGER',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          if (widget.engine == DbEngineKind.postgres) ...[
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'plpgsql', label: Text('PL/pgSQL')),
                ButtonSegment(value: 'sql', label: Text('SQL')),
              ],
              selected: {_language},
              onSelectionChanged: (s) => setState(() => _language = s.first),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            key: const Key('create_obj_body_field'),
            controller: _bodyCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [CodeSmartPunctuationFormatter()],
            maxLines: 5,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
            ),
            decoration: const InputDecoration(
              labelText: 'Function Body',
              alignLabelWithHint: true,
            ),
          ),
        ];

      case CreateDatabaseObjectKind.procedure:
        return [
          TextField(
            controller: _paramsCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Parameters',
              hintText: 'e.g. IN target_id integer',
              isDense: true,
            ),
          ),
          if (widget.engine == DbEngineKind.postgres) ...[
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'plpgsql', label: Text('PL/pgSQL')),
                ButtonSegment(value: 'sql', label: Text('SQL')),
              ],
              selected: {_language},
              onSelectionChanged: (s) => setState(() => _language = s.first),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            key: const Key('create_obj_body_field'),
            controller: _bodyCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [CodeSmartPunctuationFormatter()],
            maxLines: 5,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
            ),
            decoration: const InputDecoration(
              labelText: 'Procedure Body',
              alignLabelWithHint: true,
            ),
          ),
        ];

      case CreateDatabaseObjectKind.aggregate:
        return [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _paramsCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Input Data Type',
                    hintText: 'e.g. numeric',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _returnTypeCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'State Function (SFUNC)',
                    hintText: 'e.g. numeric_add',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _bodyCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'State Type (STYPE)',
              hintText: 'e.g. numeric',
              isDense: true,
            ),
          ),
        ];

      case CreateDatabaseObjectKind.macro:
        return [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'scalar', label: Text('Scalar Macro')),
              ButtonSegment(value: 'table', label: Text('Table Macro')),
            ],
            selected: {_subType == 'table' ? 'table' : 'scalar'},
            onSelectionChanged: (s) => setState(() => _subType = s.first),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _paramsCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Parameters',
              hintText: 'e.g. x, y',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _bodyCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [CodeSmartPunctuationFormatter()],
            maxLines: 4,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
            ),
            decoration: InputDecoration(
              labelText:
                  _subType == 'table' ? 'SELECT Query Body' : 'Expression',
              alignLabelWithHint: true,
            ),
          ),
        ];

      case CreateDatabaseObjectKind.sequence:
        return [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _seqStartCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Start With',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _seqIncCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Increment By',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _seqMinCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Min Value (optional)',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _seqMaxCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Max Value (optional)',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('CYCLE when limit reached'),
            value: _seqCycle,
            onChanged: (v) => setState(() => _seqCycle = v),
          ),
        ];

      case CreateDatabaseObjectKind.dataType:
        final typeSegments =
            widget.engine == DbEngineKind.postgres
                ? const [
                  ButtonSegment(value: 'enum', label: Text('ENUM')),
                  ButtonSegment(value: 'composite', label: Text('Composite')),
                  ButtonSegment(value: 'domain', label: Text('Domain')),
                ]
                : const [
                  ButtonSegment(value: 'enum', label: Text('ENUM')),
                  ButtonSegment(value: 'struct', label: Text('STRUCT')),
                ];
        return [
          SegmentedButton<String>(
            segments: typeSegments,
            selected: {_subType},
            onSelectionChanged: (s) {
              setState(() {
                _subType = s.first;
                if (_subType == 'enum') {
                  _typeSpecCtrl.text = 'active, pending, archived';
                } else if (_subType == 'composite' || _subType == 'struct') {
                  _typeSpecCtrl.text =
                      widget.engine == DbEngineKind.postgres
                          ? 'street text,\ncity text'
                          : 'id INTEGER, label VARCHAR';
                } else if (_subType == 'domain') {
                  _returnTypeCtrl.text = 'INTEGER';
                  _typeSpecCtrl.text = 'VALUE > 0';
                }
              });
            },
          ),
          if (_subType == 'domain') ...[
            const SizedBox(height: 10),
            TextField(
              controller: _returnTypeCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Base Data Type',
                hintText: 'e.g. INTEGER, TEXT',
                isDense: true,
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            key: const Key('create_obj_type_spec_field'),
            controller: _typeSpecCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [CodeSmartPunctuationFormatter()],
            maxLines: 3,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: switch (_subType) {
                'enum' => 'ENUM Values (comma or newline separated)',
                'domain' => 'CHECK Expression (optional)',
                _ => 'Fields (name type, comma or newline separated)',
              },
              alignLabelWithHint: true,
            ),
          ),
        ];

      case CreateDatabaseObjectKind.extension:
        return [
          if (widget.engine == DbEngineKind.postgres) ...[
            Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('IF NOT EXISTS'),
                    value: _extIfNotExists,
                    onChanged:
                        (v) => setState(() => _extIfNotExists = v ?? true),
                  ),
                ),
                Expanded(
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('CASCADE'),
                    value: _extCascade,
                    onChanged: (v) => setState(() => _extCascade = v ?? false),
                  ),
                ),
              ],
            ),
          ],
          if (_loadingExtensions)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(minHeight: 2),
            )
          else if (_availableExtensions.isNotEmpty) ...[
            Text(
              'AVAILABLE EXTENSIONS (TAP TO SELECT)',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: c.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final ext in _availableExtensions.take(24))
                  ActionChip(
                    label: Text(ext.name),
                    tooltip: ext.detail,
                    onPressed: () => setState(() => _nameCtrl.text = ext.name),
                  ),
              ],
            ),
          ],
        ];

      case CreateDatabaseObjectKind.event:
        return [
          TextField(
            controller: _eventScheduleCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [CodeSmartPunctuationFormatter()],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'ON SCHEDULE',
              hintText: 'e.g. EVERY 1 HOUR or AT CURRENT_TIMESTAMP + INTERVAL 1 DAY',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _bodyCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [CodeSmartPunctuationFormatter()],
            maxLines: 4,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
            ),
            decoration: const InputDecoration(
              labelText: 'Event Action (DO ...)',
              alignLabelWithHint: true,
            ),
          ),
        ];

      case CreateDatabaseObjectKind.tableIndex:
        return [
          if (widget.availableTables.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              initialValue: _selectedTable,
              decoration: const InputDecoration(
                labelText: 'Target Table',
                isDense: true,
              ),
              items: [
                for (final t in widget.availableTables)
                  DropdownMenuItem(value: t, child: Text(t)),
              ],
              onChanged: (v) => setState(() => _selectedTable = v),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _indexColsCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Columns (comma separated)',
              hintText: 'e.g. nrp, created_at',
              isDense: true,
            ),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('UNIQUE Index'),
            value: _indexUnique,
            onChanged: (v) => setState(() => _indexUnique = v),
          ),
        ];

      case CreateDatabaseObjectKind.trigger:
        return [
          if (widget.availableTables.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              initialValue: _selectedTable,
              decoration: const InputDecoration(
                labelText: 'Target Table',
                isDense: true,
              ),
              items: [
                for (final t in widget.availableTables)
                  DropdownMenuItem(value: t, child: Text(t)),
              ],
              onChanged: (v) => setState(() => _selectedTable = v),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _bodyCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [CodeSmartPunctuationFormatter()],
            maxLines: 5,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
            ),
            decoration: const InputDecoration(
              labelText: 'Custom Trigger DDL (leave blank for dialect template)',
              alignLabelWithHint: true,
            ),
          ),
        ];

      case CreateDatabaseObjectKind.mongoView:
        return [
          if (widget.availableTables.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              initialValue: _selectedTable,
              decoration: const InputDecoration(
                labelText: 'Source Collection (viewOn)',
                isDense: true,
              ),
              items: [
                for (final t in widget.availableTables)
                  DropdownMenuItem(value: t, child: Text(t)),
              ],
              onChanged: (v) => setState(() => _selectedTable = v),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _mongoPipelineCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [
              CodeSmartPunctuationFormatter(normalizeSmartDashes: false),
            ],
            maxLines: 5,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
            ),
            decoration: const InputDecoration(
              labelText: 'Aggregation Pipeline (JSON Array)',
              alignLabelWithHint: true,
            ),
          ),
        ];

      case CreateDatabaseObjectKind.redisFunction:
        return [
          TextField(
            controller: _redisLibCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Lua Library Name',
              hintText: 'e.g. mylib',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _bodyCtrl,
            autocorrect: false,
            enableSuggestions: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            inputFormatters: const [CodeSmartPunctuationFormatter()],
            maxLines: 6,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
            ),
            decoration: const InputDecoration(
              labelText: 'Redis Lua Function Code',
              alignLabelWithHint: true,
            ),
          ),
        ];
    }
  }
}
