import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../../../core/widgets/db_engine_icon.dart';
import '../../models/workspace_models.dart';

/// Quotes an argument safely for DBDeck's Redis command tokenizer.
String quoteRedisArg(String raw) {
  final escaped = raw.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  return '"$escaped"';
}

/// Dedicated dialog to create or set a Redis key (String, Hash, List, Set, ZSet)
/// with optional TTL and live Redis command preview.
class AddRedisKeyDialog extends StatefulWidget {
  const AddRedisKeyDialog({super.key, this.initialPrefix});

  final String? initialPrefix;

  @override
  State<AddRedisKeyDialog> createState() => _AddRedisKeyDialogState();
}

class _AddRedisKeyDialogState extends State<AddRedisKeyDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _keyCtrl;
  final TextEditingController _valueCtrl = TextEditingController();
  final TextEditingController _ttlCtrl = TextEditingController();

  String _dataType = 'string'; // string | hash | list | set | zset

  @override
  void initState() {
    super.initState();
    final prefix = widget.initialPrefix?.trim() ?? '';
    final initialKey =
        (prefix.isNotEmpty && prefix != '*')
            ? prefix.replaceAll('*', '')
            : '';
    _keyCtrl = TextEditingController(text: initialKey);
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _valueCtrl.dispose();
    _ttlCtrl.dispose();
    super.dispose();
  }

  List<String> _buildCommands() {
    final key = _keyCtrl.text.trim();
    final rawVal = _valueCtrl.text;
    final ttl = int.tryParse(_ttlCtrl.text.trim());
    if (key.isEmpty) return const [];

    final cmds = <String>[];
    final qKey = quoteRedisArg(key);

    switch (_dataType) {
      case 'string':
        if (ttl != null && ttl > 0) {
          cmds.add('SET $qKey ${quoteRedisArg(rawVal)} EX $ttl');
        } else {
          cmds.add('SET $qKey ${quoteRedisArg(rawVal)}');
        }
      case 'hash':
        final pairs = <String>[];
        final trimmed = rawVal.trim();
        if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
          try {
            final decoded = jsonDecode(trimmed);
            if (decoded is Map) {
              for (final entry in decoded.entries) {
                pairs.add(
                  '${quoteRedisArg(entry.key.toString())} ${quoteRedisArg(entry.value?.toString() ?? '')}',
                );
              }
            }
          } catch (_) {}
        }
        if (pairs.isEmpty) {
          for (final line in rawVal.split('\n')) {
            final l = line.trim();
            if (l.isEmpty) continue;
            final sepIdx = l.contains('=') ? l.indexOf('=') : l.indexOf(':');
            if (sepIdx > 0) {
              final f = l.substring(0, sepIdx).trim();
              final v = l.substring(sepIdx + 1).trim();
              if (f.isNotEmpty) {
                pairs.add('${quoteRedisArg(f)} ${quoteRedisArg(v)}');
              }
            }
          }
        }
        if (pairs.isNotEmpty) {
          cmds.add('HSET $qKey ${pairs.join(' ')}');
          if (ttl != null && ttl > 0) {
            cmds.add('EXPIRE $qKey $ttl');
          }
        }
      case 'list':
      case 'set':
        final items = _parseLinesOrJsonArray(rawVal);
        if (items.isNotEmpty) {
          final op = _dataType == 'list' ? 'RPUSH' : 'SADD';
          cmds.add('$op $qKey ${items.map(quoteRedisArg).join(' ')}');
          if (ttl != null && ttl > 0) {
            cmds.add('EXPIRE $qKey $ttl');
          }
        }
      case 'zset':
        final args = <String>[];
        for (final line in rawVal.split('\n')) {
          final l = line.trim();
          if (l.isEmpty) continue;
          final parts = l.split(RegExp(r'\s+'));
          if (parts.length >= 2 && double.tryParse(parts[0]) != null) {
            final score = parts[0];
            final member = l.substring(score.length).trim();
            args.add('$score ${quoteRedisArg(member)}');
          }
        }
        if (args.isNotEmpty) {
          cmds.add('ZADD $qKey ${args.join(' ')}');
          if (ttl != null && ttl > 0) {
            cmds.add('EXPIRE $qKey $ttl');
          }
        }
    }

    return cmds;
  }

  List<String> _parseLinesOrJsonArray(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is List) {
          return decoded.map((e) => e?.toString() ?? '').toList();
        }
      } catch (_) {}
    }
    return raw
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  String get _valueHint => switch (_dataType) {
    'string' => 'Hello Redis or {"plan": "pro"}',
    'hash' => 'One field=value per line or JSON:\nname=Budi\nrole=admin',
    'list' => 'One item per line or JSON array:\njob_1\njob_2',
    'set' => 'One unique member per line:\nrust\nflutter',
    'zset' => 'One "score member" per line:\n100 Budi\n85 Sari',
    _ => '',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final previewCmds = _buildCommands();
    final previewText =
        previewCmds.isEmpty
            ? '# Enter key & value to preview Redis command'
            : previewCmds.join('\n');

    return AlertDialog(
      backgroundColor: c.surface,
      title: Row(
        children: [
          const DbEngineIcon(
            engine: DbEngineKind.redis,
            size: 26,
            showBadge: true,
          ),
          const SizedBox(width: 10),
          const Expanded(child: Text('Add Redis Key')),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const Key('redis_key_name_field'),
                  controller: _keyCtrl,
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartQuotesType: SmartQuotesType.disabled,
                  smartDashesType: SmartDashesType.disabled,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Key Name',
                    hintText: 'e.g. user:1001 or session:abc',
                  ),
                  validator:
                      (v) =>
                          (v == null || v.trim().isEmpty)
                              ? 'Key name is required'
                              : null,
                ),
                const SizedBox(height: 12),
                Text(
                  'DATA TYPE',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final dt in const [
                      ('string', 'String'),
                      ('hash', 'Hash'),
                      ('list', 'List'),
                      ('set', 'Set'),
                      ('zset', 'Sorted Set'),
                    ])
                      ChoiceChip(
                        key: Key('redis_type_${dt.$1}'),
                        label: Text(dt.$2),
                        selected: _dataType == dt.$1,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _dataType = dt.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('redis_key_value_field'),
                  controller: _valueCtrl,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartQuotesType: SmartQuotesType.disabled,
                  smartDashesType: SmartDashesType.disabled,
                  maxLines: 4,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 12.5,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Value',
                    hintText: _valueHint,
                    alignLabelWithHint: true,
                  ),
                  validator: (v) {
                    if (_dataType != 'string' &&
                        (v == null || v.trim().isEmpty)) {
                      return 'Value is required for ${_dataType.toUpperCase()}';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const Key('redis_key_ttl_field'),
                        controller: _ttlCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'TTL in seconds (optional)',
                          hintText: 'Leave empty for no expiry',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    for (final preset in const [
                      ('60s', '60'),
                      ('1h', '3600'),
                      ('24h', '86400'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: ActionChip(
                          label: Text(preset.$1),
                          visualDensity: VisualDensity.compact,
                          onPressed:
                              () => setState(() => _ttlCtrl.text = preset.$2),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.editorBg,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: c.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'REDIS COMMAND PREVIEW',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: c.textMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        key: const Key('redis_cmd_preview_text'),
                        previewText,
                        style: TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 11.5,
                          color: c.textPrimary,
                        ),
                      ),
                    ],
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
        FilledButton.icon(
          key: const Key('redis_add_key_submit_btn'),
          onPressed:
              previewCmds.isEmpty
                  ? null
                  : () {
                    if (_formKey.currentState!.validate()) {
                      Navigator.of(context).pop(previewCmds);
                    }
                  },
          icon: const Icon(Icons.vpn_key_outlined, size: 16),
          label: const Text('Save Key'),
        ),
      ],
    );
  }
}

/// Dedicated dialog to create a MongoDB Collection (`db.createCollection(...)`).
class CreateMongoCollectionDialog extends StatefulWidget {
  const CreateMongoCollectionDialog({super.key});

  @override
  State<CreateMongoCollectionDialog> createState() =>
      _CreateMongoCollectionDialogState();
}

class _CreateMongoCollectionDialogState
    extends State<CreateMongoCollectionDialog> {
  final _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final name = _nameCtrl.text.trim();
    final cmd =
        name.isEmpty
            ? '// Enter a collection name'
            : 'db.createCollection("$name")';

    return AlertDialog(
      backgroundColor: c.surface,
      title: Row(
        children: [
          const DbEngineIcon(
            engine: DbEngineKind.mongoDb,
            size: 26,
            showBadge: true,
          ),
          const SizedBox(width: 10),
          const Expanded(child: Text('Create MongoDB Collection')),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('mongo_collection_name_field'),
              controller: _nameCtrl,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Collection Name',
                hintText: 'e.g. users, orders, events',
              ),
              onSubmitted: (_) {
                if (name.isNotEmpty) Navigator.of(context).pop(name);
              },
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: c.editorBg,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: c.border),
              ),
              child: SelectableText(
                cmd,
                style: TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12,
                  color: c.textPrimary,
                ),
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
          key: const Key('mongo_create_collection_submit_btn'),
          onPressed:
              name.isEmpty ? null : () => Navigator.of(context).pop(name),
          child: const Text('Create Collection'),
        ),
      ],
    );
  }
}
