part of 'connection_dialog.dart';

extension _ConnectionDialogEnginePicker on _ConnectionDialogState {
  String _engineSubtitle(DbEngineKind kind) => switch (kind) {
    DbEngineKind.postgres => 'Port 5432 · Relational',
    DbEngineKind.mysql => 'Port 3306 · Relational',
    DbEngineKind.mariaDb => 'Port 3306 · Relational',
    DbEngineKind.sqlite => 'Local File / :memory:',
    DbEngineKind.duckDb => 'Local File / :memory: · OLAP',
    DbEngineKind.mongoDb => 'Port 27017 · Document',
    DbEngineKind.redis => 'Port 6379 · Key-Value',
  };

  List<DbEngineKind> _filteredEngines() {
    final q = _engineSearchCtrl.text.trim().toLowerCase();
    return DbEngineKind.values.where((kind) {
      if (_selectedCategory != null && kind.category != _selectedCategory) {
        return false;
      }
      if (q.isEmpty) return true;
      return kind.label.toLowerCase().contains(q) ||
          kind.category.label.toLowerCase().contains(q) ||
          _engineSubtitle(kind).toLowerCase().contains(q);
    }).toList();
  }

  Widget _buildEnginePickerStep(
    DbDeckColors c, {
    required bool isCompactPhone,
  }) {
    final engines = _filteredEngines();
    final categories = <({DbEngineCategory? cat, String label, int count})>[
      (cat: null, label: 'All', count: DbEngineKind.values.length),
      for (final cat in DbEngineCategory.values)
        (cat: cat, label: cat.label, count: cat.engines.length),
    ];

    Widget buildEngineGridOrList() {
      if (engines.isEmpty) {
        return Center(
          child: Text(
            'No matching database engines.',
            style: TextStyle(color: c.textMuted),
          ),
        );
      }
      if (_gridView) {
        return GridView.builder(
          padding: EdgeInsets.all(isCompactPhone ? 12 : 16),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: isCompactPhone ? 180 : 155,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: isCompactPhone ? 1.08 : 1.05,
          ),
          itemCount: engines.length,
          itemBuilder: (ctx, idx) {
            final kind = engines[idx];
            final selected = _engine == kind;
            return InkWell(
              key: Key('engine_chip_${kind.name}'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _handleEngineCardTap(kind),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color:
                      selected
                          ? c.accentSoft.withValues(alpha: 0.45)
                          : c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected ? c.accent : c.border,
                    width: selected ? 1.8 : 1.0,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    DbEngineIcon(
                      engine: kind,
                      size: isCompactPhone ? 34 : 40,
                      showBadge: true,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      kind.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: selected ? c.accent : c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _engineSubtitle(kind),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      }
      return ListView.separated(
        padding: EdgeInsets.all(isCompactPhone ? 12 : 14),
        itemCount: engines.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (ctx, idx) {
          final kind = engines[idx];
          final selected = _engine == kind;
          return InkWell(
            key: Key('engine_chip_${kind.name}'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => _handleEngineCardTap(kind),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color:
                    selected
                        ? c.accentSoft.withValues(alpha: 0.45)
                        : c.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected ? c.accent : c.border,
                  width: selected ? 1.6 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  DbEngineIcon(
                    engine: kind,
                    size: 30,
                    showBadge: true,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          kind.label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: selected ? c.accent : c.textPrimary,
                          ),
                        ),
                        Text(
                          _engineSubtitle(kind),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: c.accent,
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Wizard Step 1 Header
        Container(
          padding: EdgeInsets.fromLTRB(isCompactPhone ? 14 : 20, 12, 10, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'New Connection',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        // View Toggle + Search Bar
        Container(
          padding: EdgeInsets.fromLTRB(
            isCompactPhone ? 12 : 16,
            10,
            isCompactPhone ? 12 : 16,
            10,
          ),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('wizard_view_grid_btn'),
                      tooltip: 'Grid view',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      onPressed: () => _update(() => _gridView = true),
                      icon: Icon(
                        Icons.grid_view_rounded,
                        size: 17,
                        color: _gridView ? c.accent : c.textMuted,
                      ),
                    ),
                    IconButton(
                      key: const Key('wizard_view_list_btn'),
                      tooltip: 'List view',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      onPressed: () => _update(() => _gridView = false),
                      icon: Icon(
                        Icons.view_list_rounded,
                        size: 18,
                        color: !_gridView ? c.accent : c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    key: const Key('wizard_engine_search_field'),
                    controller: _engineSearchCtrl,
                    onChanged: (_) => _update(() {}),
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Search database types',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded, size: 17),
                      suffixIcon:
                          _engineSearchCtrl.text.isNotEmpty
                              ? IconButton(
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.close_rounded, size: 15),
                                onPressed: () {
                                  _engineSearchCtrl.clear();
                                  _update(() {});
                                },
                              )
                              : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('connection_paste_url_btn'),
                onPressed: _openPasteConnectionUrlDialog,
                icon: const Icon(Icons.link_rounded, size: 16),
                label: Text(isCompactPhone ? 'URL' : 'Paste URL'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompactPhone ? 8 : 12,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (isCompactPhone) ...[
          // Compact Smartphone: horizontal category pills above full-width grid
          Container(
            height: 46,
            decoration: BoxDecoration(
              color: c.surfaceSubtle.withValues(alpha: 0.45),
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              itemCount: categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (ctx, idx) {
                final entry = categories[idx];
                final active = _selectedCategory == entry.cat;
                return InkWell(
                  key: Key('engine_category_${entry.cat?.name ?? 'all'}'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: () {
                    _update(() {
                      _selectedCategory = entry.cat;
                      final visible = _filteredEngines();
                      if (visible.isNotEmpty && !visible.contains(_engine)) {
                        _selectEngine(visible.first);
                      }
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? c.accentSoft : c.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: active ? c.accent : c.border,
                      ),
                    ),
                    child: Text(
                      '${entry.label} (${entry.count})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active ? c.accent : c.textSecondary,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Expanded(child: buildEngineGridOrList()),
        ] else ...[
          // Tablet & Desktop 2-Pane Split: Left Category Rail | Right Database Cards
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 192,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle.withValues(alpha: 0.45),
                    border: Border(right: BorderSide(color: c.border)),
                  ),
                  child: ListView(
                    children: [
                      for (final entry in categories)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: InkWell(
                            key: Key(
                              'engine_category_${entry.cat?.name ?? 'all'}',
                            ),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () {
                              _update(() {
                                _selectedCategory = entry.cat;
                                final visible = _filteredEngines();
                                if (visible.isNotEmpty &&
                                    !visible.contains(_engine)) {
                                  _selectEngine(visible.first);
                                }
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    _selectedCategory == entry.cat
                                        ? c.accentSoft
                                        : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      entry.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight:
                                            _selectedCategory == entry.cat
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                        color:
                                            _selectedCategory == entry.cat
                                                ? c.accent
                                                : c.textSecondary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${entry.count}',
                                    style: TextStyle(
                                      fontFamily: DbDeckTheme.monoFontFamily,
                                      fontSize: 11,
                                      color:
                                          _selectedCategory == entry.cat
                                              ? c.accent
                                              : c.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(child: buildEngineGridOrList()),
              ],
            ),
          ),
        ],
        // Wizard Step 1 Footer
        Container(
          padding: EdgeInsets.fromLTRB(
            isCompactPhone ? 12 : 20,
            10,
            isCompactPhone ? 12 : 20,
            12,
          ),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              DbEngineIcon(engine: _engine, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isCompactPhone ? _engine.label : 'Selected: ${_engine.label}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.textSecondary,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: const Key('wizard_next_btn'),
                onPressed: () => _update(() => _step = 1),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Next'),
                    SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
