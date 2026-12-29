import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/query_syntax_highlighter.dart';

/// Quotes a Redis command token cleanly so spaces, quotes, and newlines
/// round-trip safely through `tokenize_redis_command` in Rust.
String quoteRedisArg(String raw) {
  final escaped = raw
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r');
  return '"$escaped"';
}

class _RedisKeyEntry {
  const _RedisKeyEntry({
    required this.key,
    required this.type,
    required this.ttl,
    required this.rawValue,
  });

  final String key;
  final String type;
  final int ttl;
  final String rawValue;

  String get normalizedType => type.trim().toLowerCase();

  String get shortBadge => switch (normalizedType) {
    'string' => 'STR',
    'hash' => 'HASH',
    'list' => 'LIST',
    'set' => 'SET',
    'zset' => 'ZSET',
    'stream' => 'STRM',
    _ => normalizedType.toUpperCase(),
  };

  String get ttlLabel {
    if (ttl < 0) return '∞';
    if (ttl < 60) return '${ttl}s';
    if (ttl < 3600) return '${ttl ~/ 60}m ${ttl % 60}s';
    final hrs = ttl ~/ 3600;
    final mins = (ttl % 3600) ~/ 60;
    return '${hrs}h ${mins}m';
  }
}

class _KeyTreeFolder {
  _KeyTreeFolder(this.name, this.fullPath);

  final String name;
  final String fullPath;
  final Map<String, _KeyTreeFolder> folders = {};
  final List<_RedisKeyEntry> keys = [];

  int get totalKeyCount {
    var total = keys.length;
    for (final f in folders.values) {
      total += f.totalKeyCount;
    }
    return total;
  }
}

class RedisWorkspacePane extends StatefulWidget {
  const RedisWorkspacePane({
    super.key,
    required this.session,
    required this.tab,
    required this.cliVisible,
    required this.onToggleCli,
    required this.onRefresh,
    required this.onSetAutoRefresh,
    required this.onAddKey,
    required this.onSwitchDatabase,
    required this.onExecuteCommands,
    required this.onRunCliPreset,
  });

  final ActiveSessionModel session;
  final QueryTabModel tab;
  final bool cliVisible;
  final VoidCallback onToggleCli;
  final VoidCallback onRefresh;
  final ValueChanged<int?> onSetAutoRefresh;
  final VoidCallback onAddKey;
  final Future<void> Function(int dbIndex) onSwitchDatabase;
  final Future<bool> Function(List<String> commands, String successMessage)
  onExecuteCommands;
  final ValueChanged<String> onRunCliPreset;

  @override
  State<RedisWorkspacePane> createState() => _RedisWorkspacePaneState();
}

class _RedisWorkspacePaneState extends State<RedisWorkspacePane> {
  final TextEditingController _searchCtrl = TextEditingController();
  final QuerySyntaxTextController _stringEditCtrl = QuerySyntaxTextController(
    mode: QuerySyntaxMode.json,
    highlightingEnabled: false,
  );
  final TextEditingController _innerFilterCtrl = TextEditingController();

  bool _treeMode = true;
  String _typeFilter = 'all';
  String? _selectedKey;
  String _stringViewMode = 'text'; // 'text' | 'json_tree' | 'pretty'
  bool _stringDirty = false;
  bool _busy = false;
  final Set<String> _expandedFolders = {};

  bool get _canWrite => widget.session.accessMode != DbAccessMode.read;
  bool get _isFull => widget.session.accessMode == DbAccessMode.full;

  int get _currentDbIndex {
    final schema = widget.tab.selectedSchema ?? 'db0';
    final cleaned = schema.replaceFirst('db', '');
    return int.tryParse(cleaned) ?? 0;
  }

  List<_RedisKeyEntry> _parseKeys() {
    final result = widget.tab.result;
    if (result == null || !result.isTabular) return const [];
    final cols = result.columns;
    final keyIdx = cols.indexWhere((c) => c.name.toLowerCase() == 'key');
    final typeIdx = cols.indexWhere((c) => c.name.toLowerCase() == 'type');
    final ttlIdx = cols.indexWhere((c) => c.name.toLowerCase() == 'ttl');
    final valIdx = cols.indexWhere((c) => c.name.toLowerCase() == 'value');
    if (keyIdx < 0) return const [];

    final entries = <_RedisKeyEntry>[];
    for (final row in result.rows) {
      if (keyIdx >= row.length) continue;
      final k = row[keyIdx].displayText;
      final t =
          (typeIdx >= 0 && typeIdx < row.length)
              ? row[typeIdx].displayText
              : 'string';
      final ttlStr =
          (ttlIdx >= 0 && ttlIdx < row.length)
              ? row[ttlIdx].displayText
              : '-1';
      final v =
          (valIdx >= 0 && valIdx < row.length && !row[valIdx].isNull)
              ? row[valIdx].displayText
              : '';
      entries.add(
        _RedisKeyEntry(
          key: k,
          type: t,
          ttl: int.tryParse(ttlStr) ?? -1,
          rawValue: v,
        ),
      );
    }
    return entries;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _stringEditCtrl.dispose();
    _innerFilterCtrl.dispose();
    super.dispose();
  }

  void _selectKey(_RedisKeyEntry entry) {
    final trimmed = entry.rawValue.trim();
    final looksJson =
        entry.normalizedType == 'string' &&
        ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
            (trimmed.startsWith('[') && trimmed.endsWith(']')));
    setState(() {
      _selectedKey = entry.key;
      _stringEditCtrl.text = entry.rawValue;
      _stringEditCtrl.updateConfig(highlightingEnabled: looksJson);
      _stringDirty = false;
      _innerFilterCtrl.clear();
      _stringViewMode = looksJson ? 'json_tree' : 'text';
    });
  }

  Future<void> _runMutation(
    List<String> commands,
    String successMessage, {
    String? newSelectedKey,
  }) async {
    setState(() => _busy = true);
    try {
      final ok = await widget.onExecuteCommands(commands, successMessage);
      if (ok && mounted) {
        setState(() {
          _stringDirty = false;
          if (newSelectedKey != null) {
            _selectedKey = newSelectedKey.isEmpty ? null : newSelectedKey;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  (Color fg, Color bg) _typeColors(DbDeckColors c, String type) {
    return switch (type.toLowerCase()) {
      'string' => (c.accent, c.accentSoft),
      'hash' => (
        const Color(0xFF7C3AED),
        const Color(0xFF7C3AED).withValues(alpha: 0.14),
      ),
      'list' => (c.warning, c.warningSoft),
      'set' => (c.success, c.successSoft),
      'zset' => (
        const Color(0xFFDB2777),
        const Color(0xFFDB2777).withValues(alpha: 0.14),
      ),
      'stream' => (
        const Color(0xFF0891B2),
        const Color(0xFF0891B2).withValues(alpha: 0.14),
      ),
      _ => (c.textSecondary, c.surfaceSubtle),
    };
  }

  Future<void> _openEditTtlDialog(_RedisKeyEntry entry) async {
    final action = await showDialog<({String mode, int? seconds})>(
      context: context,
      builder:
          (_) => _ManagedDialog(
            initialTexts: [entry.ttl > 0 ? '${entry.ttl}' : ''],
            builder: (ctx, ctrls, _) {
              final ctrl = ctrls[0];
              return AlertDialog(
                title: Text('TTL for "${entry.key}"'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      key: const Key('redis_ttl_input_field'),
                      controller: ctrl,
                      keyboardType: TextInputType.number,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Expire in seconds',
                        hintText: 'e.g. 300 (5 min), 3600 (1 hour)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final preset in const [
                          ('1m', 60),
                          ('5m', 300),
                          ('1h', 3600),
                          ('24h', 86400),
                        ])
                          ActionChip(
                            label: Text(preset.$1),
                            onPressed: () => ctrl.text = '${preset.$2}',
                          ),
                      ],
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel'),
                  ),
                  OutlinedButton(
                    key: const Key('redis_ttl_persist_btn'),
                    onPressed:
                        () => Navigator.of(
                          ctx,
                        ).pop((mode: 'persist', seconds: null)),
                    child: const Text('Remove Expiry (Persist)'),
                  ),
                  FilledButton(
                    key: const Key('redis_ttl_apply_btn'),
                    onPressed: () {
                      final sec = int.tryParse(ctrl.text.trim());
                      if (sec != null && sec > 0) {
                        Navigator.of(ctx).pop((mode: 'expire', seconds: sec));
                      }
                    },
                    child: const Text('Set TTL'),
                  ),
                ],
              );
            },
          ),
    );
    if (action == null) return;
    if (action.mode == 'persist') {
      await _runMutation(
        ['PERSIST ${quoteRedisArg(entry.key)}'],
        'Removed TTL on "${entry.key}"',
      );
    } else if (action.seconds != null) {
      await _runMutation(
        ['EXPIRE ${quoteRedisArg(entry.key)} ${action.seconds}'],
        'Set TTL=${action.seconds}s on "${entry.key}"',
      );
    }
  }

  Future<void> _openRenameKeyDialog(_RedisKeyEntry entry) async {
    final newName = await showDialog<String>(
      context: context,
      builder:
          (_) => _ManagedDialog(
            initialTexts: [entry.key],
            builder: (ctx, ctrls, _) {
              final ctrl = ctrls[0];
              return AlertDialog(
                title: const Text('Rename Redis Key'),
                content: TextField(
                  key: const Key('redis_rename_key_field'),
                  controller: ctrl,
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartQuotesType: SmartQuotesType.disabled,
                  smartDashesType: SmartDashesType.disabled,
                  decoration: const InputDecoration(labelText: 'New Key Name'),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    key: const Key('redis_rename_confirm_btn'),
                    onPressed: () {
                      final v = ctrl.text.trim();
                      if (v.isNotEmpty && v != entry.key) {
                        Navigator.of(ctx).pop(v);
                      }
                    },
                    child: const Text('Rename'),
                  ),
                ],
              );
            },
          ),
    );
    if (newName == null) return;
    await _runMutation(
      ['RENAME ${quoteRedisArg(entry.key)} ${quoteRedisArg(newName)}'],
      'Renamed "${entry.key}" → "$newName"',
      newSelectedKey: newName,
    );
  }

  Future<void> _confirmDeleteKey(_RedisKeyEntry entry) async {
    final c = context.deckColors;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text('Delete Key "${entry.key}"?'),
            content: const Text(
              'This immediately executes DEL on Redis and cannot be undone.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('redis_delete_key_confirm_btn'),
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete Key'),
              ),
            ],
          ),
    );
    if (ok == true) {
      await _runMutation(
        ['DEL ${quoteRedisArg(entry.key)}'],
        'Deleted key "${entry.key}"',
        newSelectedKey: '',
      );
    }
  }

  Future<void> _confirmFlushDb() async {
    final c = context.deckColors;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (_) => _ManagedDialog(
            initialTexts: const [''],
            builder: (ctx, ctrls, setModal) {
              final confirmCtrl = ctrls[0];
              return AlertDialog(
                title: Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: c.danger),
                    const SizedBox(width: 8),
                    Text('Flush db$_currentDbIndex?'),
                  ],
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'FLUSHDB permanently deletes ALL keys in db$_currentDbIndex. Type FLUSHDB below to confirm.',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: confirmCtrl,
                      autofocus: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartQuotesType: SmartQuotesType.disabled,
                      smartDashesType: SmartDashesType.disabled,
                      onChanged: (_) => setModal(() {}),
                      decoration: const InputDecoration(
                        hintText: 'Type FLUSHDB',
                      ),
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
                        confirmCtrl.text.trim() == 'FLUSHDB'
                            ? () => Navigator.of(ctx).pop(true)
                            : null,
                    child: const Text('Flush Database'),
                  ),
                ],
              );
            },
          ),
    );
    if (ok == true) {
      await _runMutation(
        ['FLUSHDB'],
        'Flushed all keys in db$_currentDbIndex',
        newSelectedKey: '',
      );
    }
  }

  Future<void> _openHashFieldDialog(
    _RedisKeyEntry entry, {
    String? initialField,
    String? initialValue,
  }) async {
    final isEdit = initialField != null;
    final res = await showDialog<({String field, String value})>(
      context: context,
      builder:
          (_) => _ManagedDialog(
            initialTexts: [initialField ?? '', initialValue ?? ''],
            builder: (ctx, ctrls, _) {
              final fieldCtrl = ctrls[0];
              final valCtrl = ctrls[1];
              return AlertDialog(
                title: Text(isEdit ? 'Edit Hash Field' : 'Add Hash Field'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      key: const Key('redis_hash_field_input'),
                      controller: fieldCtrl,
                      readOnly: isEdit,
                      autofocus: !isEdit,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartQuotesType: SmartQuotesType.disabled,
                      smartDashesType: SmartDashesType.disabled,
                      decoration: const InputDecoration(labelText: 'Field'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('redis_hash_value_input'),
                      controller: valCtrl,
                      autofocus: isEdit,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartQuotesType: SmartQuotesType.disabled,
                      smartDashesType: SmartDashesType.disabled,
                      maxLines: 3,
                      minLines: 1,
                      decoration: const InputDecoration(labelText: 'Value'),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    key: const Key('redis_hash_save_btn'),
                    onPressed: () {
                      final f = fieldCtrl.text.trim();
                      if (f.isNotEmpty) {
                        Navigator.of(ctx).pop((field: f, value: valCtrl.text));
                      }
                    },
                    child: const Text('Save Field'),
                  ),
                ],
              );
            },
          ),
    );
    if (res == null) return;
    await _runMutation(
      [
        'HSET ${quoteRedisArg(entry.key)} ${quoteRedisArg(res.field)} ${quoteRedisArg(res.value)}',
      ],
      'Updated field "${res.field}" in "${entry.key}"',
    );
  }

  Future<void> _openListItemDialog(
    _RedisKeyEntry entry, {
    int? editIndex,
    String? initialValue,
    bool pushLeft = false,
  }) async {
    final val = await showDialog<String>(
      context: context,
      builder:
          (_) => _ManagedDialog(
            initialTexts: [initialValue ?? ''],
            builder: (ctx, ctrls, _) {
              final valCtrl = ctrls[0];
              return AlertDialog(
                title: Text(
                  editIndex != null
                      ? 'Edit List Item #$editIndex'
                      : (pushLeft
                          ? 'LPUSH (Prepend Item)'
                          : 'RPUSH (Append Item)'),
                ),
                content: TextField(
                  controller: valCtrl,
                  autofocus: true,
                  maxLines: 3,
                  minLines: 1,
                  decoration: const InputDecoration(labelText: 'Item Value'),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(valCtrl.text),
                    child: const Text('Save'),
                  ),
                ],
              );
            },
          ),
    );
    if (val == null) return;
    final cmd =
        editIndex != null
            ? 'LSET ${quoteRedisArg(entry.key)} $editIndex ${quoteRedisArg(val)}'
            : '${pushLeft ? 'LPUSH' : 'RPUSH'} ${quoteRedisArg(entry.key)} ${quoteRedisArg(val)}';
    await _runMutation([cmd], 'Updated list "${entry.key}"');
  }

  Future<void> _openAddSetMemberDialog(_RedisKeyEntry entry) async {
    final val = await showDialog<String>(
      context: context,
      builder:
          (_) => _ManagedDialog(
            initialTexts: const [''],
            builder: (ctx, ctrls, _) {
              final valCtrl = ctrls[0];
              return AlertDialog(
                title: const Text('Add Set Member (SADD)'),
                content: TextField(
                  controller: valCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Member'),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () {
                      if (valCtrl.text.trim().isNotEmpty) {
                        Navigator.of(ctx).pop(valCtrl.text.trim());
                      }
                    },
                    child: const Text('Add'),
                  ),
                ],
              );
            },
          ),
    );
    if (val == null) return;
    await _runMutation(
      ['SADD ${quoteRedisArg(entry.key)} ${quoteRedisArg(val)}'],
      'Added member to "${entry.key}"',
    );
  }

  Future<void> _openZSetMemberDialog(
    _RedisKeyEntry entry, {
    String? initialMember,
    String? initialScore,
  }) async {
    final res = await showDialog<({String score, String member})>(
      context: context,
      builder:
          (_) => _ManagedDialog(
            initialTexts: [initialScore ?? '1.0', initialMember ?? ''],
            builder: (ctx, ctrls, _) {
              final scoreCtrl = ctrls[0];
              final memberCtrl = ctrls[1];
              return AlertDialog(
                title: Text(
                  initialMember != null
                      ? 'Update ZSet Score'
                      : 'Add Sorted Set Member (ZADD)',
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: scoreCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      autofocus: initialMember != null,
                      decoration: const InputDecoration(
                        labelText: 'Score (number)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: memberCtrl,
                      readOnly: initialMember != null,
                      autofocus: initialMember == null,
                      decoration: const InputDecoration(labelText: 'Member'),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () {
                      final sc = double.tryParse(scoreCtrl.text.trim());
                      final m = memberCtrl.text.trim();
                      if (sc != null && m.isNotEmpty) {
                        Navigator.of(ctx).pop((score: '$sc', member: m));
                      }
                    },
                    child: const Text('Save'),
                  ),
                ],
              );
            },
          ),
    );
    if (res == null) return;
    await _runMutation(
      [
        'ZADD ${quoteRedisArg(entry.key)} ${res.score} ${quoteRedisArg(res.member)}',
      ],
      'Updated ZSet "${entry.key}"',
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final allKeys = _parseKeys();
    final query = _searchCtrl.text.trim().toLowerCase();

    final typeCounts = <String, int>{};
    for (final e in allKeys) {
      typeCounts[e.normalizedType] = (typeCounts[e.normalizedType] ?? 0) + 1;
    }

    final filtered =
        allKeys.where((e) {
          if (_typeFilter != 'all' && e.normalizedType != _typeFilter) {
            return false;
          }
          if (query.isNotEmpty && !e.key.toLowerCase().contains(query)) {
            return false;
          }
          return true;
        }).toList();

    _RedisKeyEntry? activeEntry;
    if (_selectedKey != null) {
      activeEntry =
          allKeys.where((e) => e.key == _selectedKey).firstOrNull ??
          filtered.firstOrNull;
    } else if (filtered.isNotEmpty) {
      activeEntry = filtered.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedKey == null && filtered.isNotEmpty) {
          _selectKey(filtered.first);
        }
      });
    }

    if (activeEntry != null &&
        !_stringDirty &&
        activeEntry.normalizedType == 'string' &&
        _stringEditCtrl.text != activeEntry.rawValue) {
      final trimmedRaw = activeEntry.rawValue.trim();
      _stringEditCtrl.highlightingEnabled =
          (trimmedRaw.startsWith('{') && trimmedRaw.endsWith('}')) ||
          (trimmedRaw.startsWith('[') && trimmedRaw.endsWith(']'));
      _stringEditCtrl.text = activeEntry.rawValue;
    }

    return Container(
      key: const Key('redis_workspace_pane'),
      color: c.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildToolbar(c, allKeys.length, typeCounts),
          if (widget.tab.error != null) _buildErrorBanner(c, widget.tab.error!),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isSplit = constraints.maxWidth >= 740;
                if (isSplit) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 316,
                        child: _buildKeyBrowserPane(c, filtered, activeEntry),
                      ),
                      Container(width: 1, color: c.border),
                      Expanded(
                        child: _buildKeyInspectorPane(
                          c,
                          activeEntry,
                          allKeys.length,
                        ),
                      ),
                    ],
                  );
                }
                return Column(
                  children: [
                    SizedBox(
                      height: 220,
                      child: _buildKeyBrowserPane(c, filtered, activeEntry),
                    ),
                    Container(height: 1, color: c.border),
                    Expanded(
                      child: _buildKeyInspectorPane(
                        c,
                        activeEntry,
                        allKeys.length,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(
    DbDeckColors c,
    int totalCount,
    Map<String, int> typeCounts,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              spacing: 8,
              children: [
                // DB0 - DB15 Switcher
                Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: c.borderStrong),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      key: const Key('redis_db_selector'),
                      value: _currentDbIndex.clamp(0, 15),
                      isDense: true,
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                      items: [
                        for (var i = 0; i < 16; i++)
                          DropdownMenuItem(value: i, child: Text('db$i')),
                      ],
                      onChanged: (idx) {
                        if (idx != null && idx != _currentDbIndex) {
                          setState(() => _selectedKey = null);
                          widget.onSwitchDatabase(idx);
                        }
                      },
                    ),
                  ),
                ),
                // Pattern / Key filter input
                SizedBox(
                  width: 220,
                  height: 34,
                  child: TextField(
                    key: const Key('redis_pattern_search_field'),
                    controller: _searchCtrl,
                    autocorrect: false,
                    enableSuggestions: false,
                    smartQuotesType: SmartQuotesType.disabled,
                    smartDashesType: SmartDashesType.disabled,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 12.5,
                      color: c.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Filter keys (e.g. user:*)',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded, size: 16),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      suffixIcon:
                          _searchCtrl.text.isNotEmpty
                              ? InkWell(
                                onTap: () {
                                  _searchCtrl.clear();
                                  setState(() {});
                                },
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 15,
                                ),
                              )
                              : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                    ),
                  ),
                ),
                // Tree vs Flat Toggle
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.account_tree_outlined, size: 15),
                      label: Text('Tree'),
                    ),
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.view_list_rounded, size: 15),
                      label: Text('Flat'),
                    ),
                  ],
                  selected: {_treeMode},
                  onSelectionChanged:
                      (s) => setState(() => _treeMode = s.first),
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    textStyle: WidgetStateProperty.all(
                      const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('redis_refresh_btn'),
                  onPressed: widget.tab.isRunning ? null : widget.onRefresh,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Refresh'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(40, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                ),
                PopupMenuButton<int>(
                  tooltip: 'Auto-refresh keys',
                  onSelected:
                      (sec) => widget.onSetAutoRefresh(sec <= 0 ? null : sec),
                  itemBuilder:
                      (_) => [
                        PopupMenuItem(
                          value: widget.tab.autoRefreshSeconds != null ? 0 : 10,
                          child: Text(
                            widget.tab.autoRefreshSeconds != null
                                ? 'Stop auto-refresh'
                                : 'Auto-refresh (10s)',
                          ),
                        ),
                        const PopupMenuDivider(),
                        for (final sec in const [5, 10, 30, 60])
                          PopupMenuItem(
                            value: sec,
                            child: Text('Every ${sec}s'),
                          ),
                      ],
                  child: Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color:
                          widget.tab.autoRefreshSeconds != null
                              ? c.successSoft
                              : c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: c.borderStrong),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.timer_outlined,
                          size: 15,
                          color:
                              widget.tab.autoRefreshSeconds != null
                                  ? c.success
                                  : c.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          widget.tab.autoRefreshSeconds != null
                              ? '${widget.tab.autoRefreshSeconds}s'
                              : 'Auto',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('redis_cli_toggle_btn'),
                  onPressed: widget.onToggleCli,
                  icon: Icon(
                    Icons.terminal_rounded,
                    size: 15,
                    color: widget.cliVisible ? c.accent : c.textSecondary,
                  ),
                  label: Text(
                    widget.cliVisible ? 'Hide CLI' : 'Redis CLI',
                    style: TextStyle(
                      color: widget.cliVisible ? c.accent : c.textPrimary,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(40, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    backgroundColor:
                        widget.cliVisible ? c.accentSoft : Colors.transparent,
                  ),
                ),
                if (_canWrite)
                  FilledButton.icon(
                    key: const Key('redis_add_key_btn'),
                    onPressed: widget.onAddKey,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add Key'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(40, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                  ),
                if (_isFull)
                  OutlinedButton.icon(
                    key: const Key('redis_flushdb_btn'),
                    onPressed: _busy ? null : _confirmFlushDb,
                    icon: Icon(
                      Icons.delete_sweep_outlined,
                      size: 16,
                      color: c.danger,
                    ),
                    label: Text('FLUSHDB', style: TextStyle(color: c.danger)),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(40, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      side: BorderSide(color: c.danger.withValues(alpha: 0.45)),
                    ),
                  ),
              ],
            ),
          ),
          // Type filter strip + quick CLI commands
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: c.surfaceSubtle.withValues(alpha: 0.7),
              border: Border(top: BorderSide(color: c.border)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 6,
                children: [
                  _buildTypeFilterChip(c, 'all', 'All ($totalCount)'),
                  for (final t in const [
                    'string',
                    'hash',
                    'list',
                    'set',
                    'zset',
                    'stream',
                  ])
                    if ((typeCounts[t] ?? 0) > 0 || _typeFilter == t)
                      _buildTypeFilterChip(
                        c,
                        t,
                        '${t.toUpperCase()} (${typeCounts[t] ?? 0})',
                      ),
                  const SizedBox(width: 10),
                  Container(width: 1, height: 18, color: c.borderStrong),
                  const SizedBox(width: 4),
                  for (final preset in const [
                    ('INFO', 'INFO'),
                    ('DBSIZE', 'DBSIZE'),
                    ('SLOWLOG', 'SLOWLOG GET 10'),
                    ('CLIENTS', 'CLIENT LIST'),
                  ])
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => widget.onRunCliPreset(preset.$2),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: c.border),
                        ),
                        child: Text(
                          preset.$1,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeFilterChip(DbDeckColors c, String id, String label) {
    final selected = _typeFilter == id;
    return InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: () => setState(() => _typeFilter = id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : c.surface,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.45) : c.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? c.accent : c.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBanner(DbDeckColors c, String error) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      color: c.dangerSoft,
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 16, color: c.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              error,
              style: TextStyle(fontSize: 12.5, color: c.danger),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKeyBrowserPane(
    DbDeckColors c,
    List<_RedisKeyEntry> keys,
    _RedisKeyEntry? activeEntry,
  ) {
    if (widget.tab.isRunning && keys.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (keys.isEmpty) {
      return Container(
        color: c.surface,
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.vpn_key_off_outlined, size: 36, color: c.textMuted),
            const SizedBox(height: 10),
            Text(
              'No keys in db$_currentDbIndex',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Add a new key or run SET in Redis CLI.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: c.textMuted),
            ),
            if (_canWrite) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: widget.onAddKey,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Add Key'),
              ),
            ],
          ],
        ),
      );
    }

    if (!_treeMode) {
      return Container(
        color: c.surface,
        child: ListView.separated(
          padding: const EdgeInsets.all(8),
          itemCount: keys.length,
          separatorBuilder: (_, __) => const SizedBox(height: 3),
          itemBuilder:
              (_, idx) => _buildKeyTile(
                c,
                keys[idx],
                keys[idx].key,
                selected: activeEntry?.key == keys[idx].key,
              ),
        ),
      );
    }

    // Build colon-delimited namespace tree (e.g. `user:100:profile`)
    final root = _KeyTreeFolder('', '');
    for (final entry in keys) {
      final parts = entry.key.split(':');
      if (parts.length == 1) {
        root.keys.add(entry);
      } else {
        var curr = root;
        final pathBuf = StringBuffer();
        for (var i = 0; i < parts.length - 1; i++) {
          final seg = parts[i].isEmpty ? ':' : parts[i];
          if (pathBuf.isNotEmpty) pathBuf.write(':');
          pathBuf.write(seg);
          final full = pathBuf.toString();
          curr = curr.folders.putIfAbsent(
            seg,
            () => _KeyTreeFolder(seg, full),
          );
        }
        curr.keys.add(entry);
      }
    }

    return Container(
      color: c.surface,
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          for (final folder in root.folders.values)
            _buildTreeFolderWidget(c, folder, activeEntry, depth: 0),
          for (final entry in root.keys)
            _buildKeyTile(
              c,
              entry,
              entry.key,
              selected: activeEntry?.key == entry.key,
            ),
        ],
      ),
    );
  }

  Widget _buildTreeFolderWidget(
    DbDeckColors c,
    _KeyTreeFolder folder,
    _RedisKeyEntry? activeEntry, {
    required int depth,
  }) {
    final isExpanded =
        _expandedFolders.contains(folder.fullPath) || depth == 0;
    return Padding(
      padding: EdgeInsets.only(left: depth * 12.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: () {
              setState(() {
                if (_expandedFolders.contains(folder.fullPath)) {
                  _expandedFolders.remove(folder.fullPath);
                } else {
                  _expandedFolders.add(folder.fullPath);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    isExpanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 16,
                    color: c.textMuted,
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    isExpanded
                        ? Icons.folder_open_rounded
                        : Icons.folder_outlined,
                    size: 15,
                    color: c.warning,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${folder.name}:*',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${folder.totalKeyCount}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            for (final child in folder.folders.values)
              _buildTreeFolderWidget(c, child, activeEntry, depth: depth + 1),
            for (final entry in folder.keys)
              Padding(
                padding: EdgeInsets.only(left: (depth + 1) * 12.0),
                child: _buildKeyTile(
                  c,
                  entry,
                  entry.key.split(':').last,
                  selected: activeEntry?.key == entry.key,
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildKeyTile(
    DbDeckColors c,
    _RedisKeyEntry entry,
    String displayLabel, {
    required bool selected,
  }) {
    final (fg, bg) = _typeColors(c, entry.type);
    return InkWell(
      key: Key('redis_key_item_${entry.key}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => _selectKey(entry),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 1.5),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color:
                selected ? c.accent.withValues(alpha: 0.4) : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: 2),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                entry.shortBadge,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                displayLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? c.accent : c.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              entry.ttlLabel,
              style: TextStyle(
                fontFamily: DbDeckTheme.monoFontFamily,
                fontSize: 10.5,
                color: entry.ttl > 0 ? c.warning : c.textMuted,
                fontWeight: entry.ttl > 0 ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKeyInspectorPane(
    DbDeckColors c,
    _RedisKeyEntry? entry,
    int totalCount,
  ) {
    if (entry == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.key_rounded, size: 42, color: c.textMuted),
              const SizedBox(height: 12),
              Text(
                totalCount == 0
                    ? 'Redis db$_currentDbIndex is empty'
                    : 'Select a key on the left to inspect or edit',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Supports String / JSON Tree, Hash fields, List items, Set members, Sorted Sets (ZSet), and interactive TTL editing.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: c.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    final (fg, bg) = _typeColors(c, entry.type);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Key Header Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      entry.type.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: SelectableText(
                      entry.key,
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Copy key name',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: entry.key));
                    },
                    icon: const Icon(Icons.copy_rounded, size: 15),
                  ),
                  if (_canWrite)
                    IconButton(
                      key: const Key('redis_rename_key_btn'),
                      tooltip: 'Rename key (RENAME)',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _openRenameKeyDialog(entry),
                      icon: const Icon(
                        Icons.drive_file_rename_outline,
                        size: 16,
                      ),
                    ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  InkWell(
                    key: const Key('redis_ttl_badge_btn'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: _canWrite ? () => _openEditTtlDialog(entry) : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: entry.ttl > 0 ? c.warningSoft : c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              entry.ttl > 0
                                  ? c.warning.withValues(alpha: 0.45)
                                  : c.borderStrong,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 14,
                            color: entry.ttl > 0 ? c.warning : c.textSecondary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            entry.ttl < 0
                                ? 'TTL: No Expiry'
                                : 'TTL: ${entry.ttlLabel} (${entry.ttl}s)',
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: entry.ttl > 0 ? c.warning : c.textPrimary,
                            ),
                          ),
                          if (_canWrite) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.edit_outlined,
                              size: 13,
                              color: c.textMuted,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_canWrite)
                    OutlinedButton.icon(
                      key: const Key('redis_delete_key_btn'),
                      onPressed: _busy ? null : () => _confirmDeleteKey(entry),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 16,
                        color: c.danger,
                      ),
                      label: Text('Delete', style: TextStyle(color: c.danger)),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(38, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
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
        // Type-Aware Value Editor Body
        Expanded(
          child: switch (entry.normalizedType) {
            'string' => _buildStringEditor(c, entry),
            'hash' => _buildHashEditor(c, entry),
            'list' => _buildListEditor(c, entry),
            'set' => _buildSetEditor(c, entry),
            'zset' => _buildZSetEditor(c, entry),
            _ => _buildRawViewer(c, entry),
          },
        ),
      ],
    );
  }

  Widget _buildStringEditor(DbDeckColors c, _RedisKeyEntry entry) {
    dynamic parsedJson;
    try {
      final trimmed = _stringEditCtrl.text.trim();
      if ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
          (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
        parsedJson = jsonDecode(trimmed);
      }
    } catch (_) {
      parsedJson = null;
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              SegmentedButton<String>(
                segments: [
                  const ButtonSegment(
                    value: 'text',
                    icon: Icon(Icons.notes_rounded, size: 14),
                    label: Text('Text'),
                  ),
                  ButtonSegment(
                    value: 'json_tree',
                    enabled: parsedJson != null,
                    icon: const Icon(Icons.account_tree_outlined, size: 14),
                    label: const Text('JSON Tree'),
                  ),
                  ButtonSegment(
                    value: 'pretty',
                    enabled: parsedJson != null,
                    icon: const Icon(Icons.data_object_rounded, size: 14),
                    label: const Text('Pretty JSON'),
                  ),
                ],
                selected: {
                  (_stringViewMode != 'text' && parsedJson == null)
                      ? 'text'
                      : _stringViewMode,
                },
                onSelectionChanged:
                    (s) => setState(() => _stringViewMode = s.first),
                style: ButtonStyle(visualDensity: VisualDensity.compact),
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(text: _stringEditCtrl.text),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 14),
                    label: const Text('Copy'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(36, 32),
                    ),
                  ),
                  if (_canWrite && parsedJson != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        const encoder = JsonEncoder.withIndent('  ');
                        setState(() {
                          _stringEditCtrl.text = encoder.convert(parsedJson);
                          _stringDirty = true;
                          _stringViewMode = 'text';
                        });
                      },
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 14),
                      label: const Text('Format JSON'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(36, 32),
                      ),
                    ),
                  if (_canWrite)
                    FilledButton.icon(
                      key: const Key('redis_string_save_btn'),
                      onPressed:
                          (!_stringDirty || _busy)
                              ? null
                              : () async {
                                final ttlPart =
                                    entry.ttl > 0 ? ' EX ${entry.ttl}' : '';
                                await _runMutation(
                                  [
                                    'SET ${quoteRedisArg(entry.key)} ${quoteRedisArg(_stringEditCtrl.text)}$ttlPart',
                                  ],
                                  'Saved value for "${entry.key}"',
                                );
                              },
                      icon: const Icon(Icons.save_outlined, size: 15),
                      label: const Text('Save Value'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(40, 32),
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child:
                  _stringViewMode == 'json_tree' && parsedJson != null
                      ? SingleChildScrollView(
                        padding: const EdgeInsets.all(14),
                        child: _RedisJsonTree(data: parsedJson),
                      )
                      : _stringViewMode == 'pretty' && parsedJson != null
                      ? SingleChildScrollView(
                        padding: const EdgeInsets.all(14),
                        child: SelectableText.rich(
                          buildHighlightedTextSpan(
                            text: const JsonEncoder.withIndent(
                              '  ',
                            ).convert(parsedJson),
                            mode: QuerySyntaxMode.json,
                            metadata: const QuerySyntaxMetadata(),
                            palette: QuerySyntaxPalette.of(context),
                            baseStyle: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 13,
                              height: 1.5,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                      )
                      : TextField(
                        key: const Key('redis_string_editor_field'),
                        controller: _stringEditCtrl,
                        readOnly: !_canWrite,
                        autocorrect: false,
                        enableSuggestions: false,
                        smartQuotesType: SmartQuotesType.disabled,
                        smartDashesType: SmartDashesType.disabled,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        onChanged: (val) {
                          final trimmedVal = val.trim();
                          final looksJsonNow =
                              (trimmedVal.startsWith('{') &&
                                  trimmedVal.endsWith('}')) ||
                              (trimmedVal.startsWith('[') &&
                                  trimmedVal.endsWith(']'));
                          _stringEditCtrl.updateConfig(
                            highlightingEnabled: looksJsonNow,
                          );
                          if (!_stringDirty) {
                            setState(() => _stringDirty = true);
                          }
                        },
                        style: TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 13,
                          height: 1.5,
                          color: c.textPrimary,
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.all(14),
                        ),
                      ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHashEditor(DbDeckColors c, _RedisKeyEntry entry) {
    final map = <String, String>{};
    try {
      final decoded = jsonDecode(entry.rawValue);
      if (decoded is Map) {
        decoded.forEach((k, v) => map[k.toString()] = v?.toString() ?? '');
      }
    } catch (_) {}

    final filter = _innerFilterCtrl.text.trim().toLowerCase();
    final rows =
        map.entries
            .where(
              (e) =>
                  filter.isEmpty ||
                  e.key.toLowerCase().contains(filter) ||
                  e.value.toLowerCase().contains(filter),
            )
            .toList();

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'HASH FIELDS (${map.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: c.textMuted,
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 200,
                height: 32,
                child: TextField(
                  controller: _innerFilterCtrl,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: 'Filter fields...',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                ),
              ),
              const Spacer(),
              if (_canWrite)
                FilledButton.icon(
                  key: const Key('redis_hash_add_field_btn'),
                  onPressed: () => _openHashFieldDialog(entry),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add Field'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(40, 32),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child:
                  rows.isEmpty
                      ? Center(
                        child: Text(
                          'No hash fields match.',
                          style: TextStyle(color: c.textMuted),
                        ),
                      )
                      : ListView.separated(
                        itemCount: rows.length,
                        separatorBuilder:
                            (_, __) => Divider(height: 1, color: c.border),
                        itemBuilder: (_, idx) {
                          final item = rows[idx];
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: SelectableText(
                                    item.key,
                                    style: TextStyle(
                                      fontFamily: DbDeckTheme.monoFontFamily,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: c.accent,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 4,
                                  child: SelectableText(
                                    item.value,
                                    style: TextStyle(
                                      fontFamily: DbDeckTheme.monoFontFamily,
                                      fontSize: 12.5,
                                      color: c.textPrimary,
                                    ),
                                  ),
                                ),
                                if (_canWrite) ...[
                                  IconButton(
                                    tooltip: 'Edit field (HSET)',
                                    visualDensity: VisualDensity.compact,
                                    onPressed:
                                        () => _openHashFieldDialog(
                                          entry,
                                          initialField: item.key,
                                          initialValue: item.value,
                                        ),
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 16,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete field (HDEL)',
                                    visualDensity: VisualDensity.compact,
                                    onPressed:
                                        () => _runMutation(
                                          [
                                            'HDEL ${quoteRedisArg(entry.key)} ${quoteRedisArg(item.key)}',
                                          ],
                                          'Deleted field "${item.key}"',
                                        ),
                                    icon: Icon(
                                      Icons.delete_outline_rounded,
                                      size: 16,
                                      color: c.danger,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildListEditor(DbDeckColors c, _RedisKeyEntry entry) {
    final items = <String>[];
    try {
      final decoded = jsonDecode(entry.rawValue);
      if (decoded is List) {
        for (final x in decoded) {
          items.add(x?.toString() ?? '');
        }
      }
    } catch (_) {}

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'LIST ITEMS (${items.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: c.textMuted,
                ),
              ),
              const Spacer(),
              if (_canWrite) ...[
                OutlinedButton.icon(
                  onPressed: () => _openListItemDialog(entry, pushLeft: true),
                  icon: const Icon(Icons.vertical_align_top_rounded, size: 15),
                  label: const Text('LPUSH'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(38, 32),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => _openListItemDialog(entry, pushLeft: false),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('RPUSH'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(38, 32),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: ListView.separated(
                itemCount: items.length,
                separatorBuilder: (_, __) => Divider(height: 1, color: c.border),
                itemBuilder: (_, idx) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          child: Text(
                            '#$idx',
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                        Expanded(
                          child: SelectableText(
                            items[idx],
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 12.5,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        if (_canWrite) ...[
                          IconButton(
                            tooltip: 'Edit index (LSET)',
                            visualDensity: VisualDensity.compact,
                            onPressed:
                                () => _openListItemDialog(
                                  entry,
                                  editIndex: idx,
                                  initialValue: items[idx],
                                ),
                            icon: const Icon(Icons.edit_outlined, size: 16),
                          ),
                          IconButton(
                            tooltip: 'Remove 1 occurrence (LREM)',
                            visualDensity: VisualDensity.compact,
                            onPressed:
                                () => _runMutation(
                                  [
                                    'LREM ${quoteRedisArg(entry.key)} 1 ${quoteRedisArg(items[idx])}',
                                  ],
                                  'Removed item from "${entry.key}"',
                                ),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: c.danger,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSetEditor(DbDeckColors c, _RedisKeyEntry entry) {
    final members = <String>[];
    try {
      final decoded = jsonDecode(entry.rawValue);
      if (decoded is List) {
        for (final x in decoded) {
          members.add(x?.toString() ?? '');
        }
      }
    } catch (_) {}

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'SET MEMBERS (${members.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: c.textMuted,
                ),
              ),
              const Spacer(),
              if (_canWrite)
                FilledButton.icon(
                  onPressed: () => _openAddSetMemberDialog(entry),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add Member'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(40, 32),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: ListView.separated(
                itemCount: members.length,
                separatorBuilder: (_, __) => Divider(height: 1, color: c.border),
                itemBuilder: (_, idx) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            members[idx],
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 12.5,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        if (_canWrite)
                          IconButton(
                            tooltip: 'Remove member (SREM)',
                            visualDensity: VisualDensity.compact,
                            onPressed:
                                () => _runMutation(
                                  [
                                    'SREM ${quoteRedisArg(entry.key)} ${quoteRedisArg(members[idx])}',
                                  ],
                                  'Removed member from "${entry.key}"',
                                ),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: c.danger,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildZSetEditor(DbDeckColors c, _RedisKeyEntry entry) {
    final rows = <MapEntry<String, String>>[];
    try {
      final decoded = jsonDecode(entry.rawValue);
      if (decoded is Map) {
        decoded.forEach(
          (k, v) => rows.add(MapEntry(k.toString(), v?.toString() ?? '0')),
        );
      }
    } catch (_) {}

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'SORTED SET MEMBERS (${rows.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: c.textMuted,
                ),
              ),
              const Spacer(),
              if (_canWrite)
                FilledButton.icon(
                  onPressed: () => _openZSetMemberDialog(entry),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add Member'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(40, 32),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: ListView.separated(
                itemCount: rows.length,
                separatorBuilder: (_, __) => Divider(height: 1, color: c.border),
                itemBuilder: (_, idx) {
                  final row = rows[idx];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 82,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: c.accentSoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            row.value,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: c.accent,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SelectableText(
                            row.key,
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 12.5,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        if (_canWrite) ...[
                          IconButton(
                            tooltip: 'Edit score (ZADD)',
                            visualDensity: VisualDensity.compact,
                            onPressed:
                                () => _openZSetMemberDialog(
                                  entry,
                                  initialMember: row.key,
                                  initialScore: row.value,
                                ),
                            icon: const Icon(Icons.edit_outlined, size: 16),
                          ),
                          IconButton(
                            tooltip: 'Remove member (ZREM)',
                            visualDensity: VisualDensity.compact,
                            onPressed:
                                () => _runMutation(
                                  [
                                    'ZREM ${quoteRedisArg(entry.key)} ${quoteRedisArg(row.key)}',
                                  ],
                                  'Removed "${row.key}" from ZSet',
                                ),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: c.danger,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRawViewer(DbDeckColors c, _RedisKeyEntry entry) {
    String display = entry.rawValue;
    try {
      display = const JsonEncoder.withIndent(
        '  ',
      ).convert(jsonDecode(entry.rawValue));
    } catch (_) {}
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.border),
        ),
        child: SingleChildScrollView(
          child: SelectableText(
            display,
            style: TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
              height: 1.5,
              color: c.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ManagedDialog extends StatefulWidget {
  const _ManagedDialog({required this.initialTexts, required this.builder});

  final List<String> initialTexts;
  final Widget Function(
    BuildContext context,
    List<TextEditingController> controllers,
    StateSetter setState,
  )
  builder;

  @override
  State<_ManagedDialog> createState() => _ManagedDialogState();
}

class _ManagedDialogState extends State<_ManagedDialog> {
  late final List<TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = [
      for (final t in widget.initialTexts) TextEditingController(text: t),
    ];
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _controllers, setState);
}

class _RedisJsonTree extends StatefulWidget {
  const _RedisJsonTree({required this.data, this.depth = 0});

  final dynamic data;
  final int depth;

  @override
  State<_RedisJsonTree> createState() => _RedisJsonTreeState();
}

class _RedisJsonTreeState extends State<_RedisJsonTree> {
  final Set<String> _collapsed = {};

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final data = widget.data;
    if (data is Map) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in data.entries)
            _buildEntry(c, entry.key.toString(), entry.value),
        ],
      );
    }
    if (data is List) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < data.length; i++) _buildEntry(c, '[$i]', data[i]),
        ],
      );
    }
    return _buildScalar(c, data);
  }

  Widget _buildEntry(DbDeckColors c, String keyLabel, dynamic val) {
    final isComposite = val is Map || val is List;
    final isCollapsed = _collapsed.contains(keyLabel);

    if (!isComposite) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$keyLabel: ',
              style: TextStyle(
                fontFamily: DbDeckTheme.monoFontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: c.accent,
              ),
            ),
            Expanded(child: _buildScalar(c, val)),
          ],
        ),
      );
    }

    final summary =
        val is Map ? '{${val.length} fields}' : '[${val.length} items]';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: () {
              setState(() {
                if (isCollapsed) {
                  _collapsed.remove(keyLabel);
                } else {
                  _collapsed.add(keyLabel);
                }
              });
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isCollapsed
                      ? Icons.keyboard_arrow_right_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: c.textMuted,
                ),
                Text(
                  keyLabel,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: c.accent,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  summary,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 11.5,
                    color: c.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (!isCollapsed)
            Padding(
              padding: const EdgeInsets.only(left: 18, top: 2),
              child: _RedisJsonTree(data: val, depth: widget.depth + 1),
            ),
        ],
      ),
    );
  }

  Widget _buildScalar(DbDeckColors c, dynamic val) {
    final (text, color) = switch (val) {
      null => ('null', c.textMuted),
      bool b => ('$b', const Color(0xFF7C3AED)),
      num n => ('$n', const Color(0xFF0284C7)),
      _ => ('"$val"', c.success),
    };
    return SelectableText(
      text,
      style: TextStyle(
        fontFamily: DbDeckTheme.monoFontFamily,
        fontSize: 12.5,
        color: color,
      ),
    );
  }
}
