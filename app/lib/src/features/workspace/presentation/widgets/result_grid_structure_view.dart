part of 'result_grid_pane.dart';

extension _ResultGridStructureView on _ResultGridPaneState {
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
                              () => _update(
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
}
