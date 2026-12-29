part of 'workspace_shell.dart';

extension _WorkspaceShellOverview on _WorkspaceShellState {
  Widget _buildConnectedOverview(
    BuildContext context,
    DbDeckColors c,
    WorkspaceController ctrl,
    ActiveSessionModel session,
  ) {
    final tables = ctrl.availableTables;
    var viewCount = 0;
    void countViews(List<SchemaNodeModel> nodes) {
      for (final n in nodes) {
        if (n.kind == 'view' || n.kind == 'materialized_view') viewCount++;
        if (n.children.isNotEmpty) countViews(n.children);
      }
    }

    countViews(ctrl.schemaTree);

    final modeColor = switch (session.accessMode) {
      DbAccessMode.read => c.success,
      DbAccessMode.readWrite => c.warning,
      DbAccessMode.full => c.danger,
    };
    final modeBg = switch (session.accessMode) {
      DbAccessMode.read => c.successSoft,
      DbAccessMode.readWrite => c.warningSoft,
      DbAccessMode.full => c.dangerSoft,
    };

    return Center(
      key: const Key('connected_overview_panel'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        DbEngineIcon(
                          engine: session.engine,
                          size: 44,
                          showBadge: true,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                session.connectionName,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: c.textPrimary,
                                  letterSpacing: -0.3,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 5),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  _overviewChip(
                                    session.engine.label,
                                    c.accent,
                                    c.accentSoft,
                                  ),
                                  _overviewChip(
                                    session.environment.label,
                                    c.textSecondary,
                                    c.surfaceSubtle,
                                  ),
                                  _overviewChip(
                                    session.accessMode.label,
                                    modeColor,
                                    modeBg,
                                  ),
                                  if (session.viaSshTunnel)
                                    _overviewChip(
                                      'SSH Tunnel',
                                      c.success,
                                      c.successSoft,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        _overviewStat(
                          c,
                          session.engine == DbEngineKind.redis
                              ? Icons.vpn_key_outlined
                              : Icons.table_chart_outlined,
                          '${tables.length}',
                          session.engine == DbEngineKind.redis
                              ? 'Keyspaces'
                              : (session.engine == DbEngineKind.mongoDb
                                  ? 'Collections'
                                  : 'Tables'),
                        ),
                        if (session.engine.isSql)
                          _overviewStat(
                            c,
                            Icons.visibility_outlined,
                            '$viewCount',
                            'Views',
                          ),
                        if (session.engine != DbEngineKind.redis)
                          _overviewStat(
                            c,
                            Icons.folder_outlined,
                            '${ctrl.availableSchemas.length}',
                            session.engine == DbEngineKind.mongoDb
                                ? 'Databases'
                                : 'Schemas',
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: const Key('overview_new_query_btn'),
                          onPressed: () => ctrl.addNewTab(initialSql: ''),
                          icon: const Icon(Icons.code_rounded, size: 17),
                          label: Text(
                            session.engine == DbEngineKind.redis
                                ? 'New Redis Console'
                                : (session.engine == DbEngineKind.mongoDb
                                    ? 'New MongoDB Query'
                                    : 'New SQL Query'),
                          ),
                        ),
                        if (session.engine == DbEngineKind.redis &&
                            session.accessMode != DbAccessMode.read)
                          OutlinedButton.icon(
                            key: const Key('overview_add_redis_key_btn'),
                            onPressed: _openCreateTableDialog,
                            icon: const Icon(Icons.vpn_key_outlined, size: 16),
                            label: const Text('Add Key'),
                          ),
                        if (session.engine == DbEngineKind.mongoDb &&
                            session.accessMode == DbAccessMode.full)
                          OutlinedButton.icon(
                            key: const Key('overview_create_collection_btn'),
                            onPressed: _openCreateTableDialog,
                            icon: const Icon(
                              Icons.create_new_folder_outlined,
                              size: 16,
                            ),
                            label: const Text('Create Collection'),
                          ),
                        OutlinedButton.icon(
                          key: const Key('overview_monitor_btn'),
                          onPressed: _openServerMonitorDialog,
                          icon: const Icon(
                            Icons.monitor_heart_outlined,
                            size: 16,
                          ),
                          label: const Text('Server Monitor'),
                        ),
                        if (session.engine.isSql) ...[
                          OutlinedButton.icon(
                            key: const Key('overview_er_map_btn'),
                            onPressed: _openErDiagramDialog,
                            icon: const Icon(Icons.hub_outlined, size: 16),
                            label: const Text('ER Diagram'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('overview_backup_btn'),
                            onPressed: _openBackupRestoreDialog,
                            icon: const Icon(Icons.backup_outlined, size: 16),
                            label: const Text('Backup'),
                          ),
                          if (session.accessMode == DbAccessMode.full)
                            OutlinedButton.icon(
                              key: const Key('overview_create_table_btn'),
                              onPressed: _openCreateTableDialog,
                              icon: const Icon(
                                Icons.add_box_outlined,
                                size: 16,
                              ),
                              label: const Text('Create Table'),
                            ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (tables.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  session.engine == DbEngineKind.redis
                      ? 'QUICK OPEN KEYSPACES'
                      : (session.engine == DbEngineKind.mongoDb
                          ? 'QUICK OPEN COLLECTIONS'
                          : 'QUICK OPEN TABLES'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tbl in tables.take(12))
                      InkWell(
                        key: Key('overview_table_${tbl.name}'),
                        borderRadius: BorderRadius.circular(9),
                        onTap: () => ctrl.openTable(tbl),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: c.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.table_chart_outlined,
                                size: 15,
                                color: c.accent,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                tbl.name,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.textPrimary,
                                ),
                              ),
                              if (tbl.rowCountEstimate != null) ...[
                                const SizedBox(width: 6),
                                Text(
                                  '${tbl.rowCountEstimate}',
                                  style: TextStyle(
                                    fontFamily: DbDeckTheme.monoFontFamily,
                                    fontSize: 11,
                                    color: c.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Text(
                'Select any table from the left sidebar or start a New SQL Query. No table data is queried automatically on connect so Production & SSH sessions stay fast and safe.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: c.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overviewChip(String label, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  Widget _overviewStat(
    DbDeckColors c,
    IconData icon,
    String value,
    String label,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: c.textSecondary),
          const SizedBox(width: 6),
          Text(
            value,
            style: TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 12, color: c.textMuted)),
        ],
      ),
    );
  }

  Widget _buildWelcomeCanvas(
    BuildContext context,
    DbDeckColors c,
    WorkspaceController ctrl,
  ) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const DbDeckLogo(size: 48, borderRadius: 13),
                  const SizedBox(width: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'SQL & NoSQL · SSH Tunnel · Local-First',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Welcome to DBDeck',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Connect to PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB, and Redis with encrypted SSH tunneling, pinned transactions, and an adaptive workspace across phones, tablets, and desktop.',
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.55,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed:
                        ctrl.isConnecting ? null : () => _openConnectionDialog(),
                    icon: const Icon(Icons.add_link_rounded, size: 18),
                    label: const Text('New Database Connection'),
                  ),
                  OutlinedButton.icon(
                    onPressed:
                        ctrl.isConnecting ? null : ctrl.connectDemoSqlite,
                    icon:
                        ctrl.isConnecting
                            ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                            : const Icon(Icons.science_outlined, size: 18),
                    label: const Text('Launch Demo SQLite Workspace'),
                  ),
                ],
              ),
              if (ctrl.savedProfiles.isNotEmpty) ...[
                const SizedBox(height: 28),
                Text(
                  'SAVED CONNECTIONS (1-TAP RECONNECT)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final profile in ctrl.savedProfiles)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap:
                            ctrl.isConnecting
                                ? null
                                : () => ctrl.connectProfile(profile),
                        child: Container(
                          width: 215,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: c.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  DbEngineIcon(
                                    engine: profile.engine,
                                    size: 24,
                                    showBadge: true,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      profile.name,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: c.textPrimary,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Edit connection',
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 28,
                                      minHeight: 28,
                                    ),
                                    icon: Icon(
                                      Icons.edit_outlined,
                                      size: 16,
                                      color: c.textSecondary,
                                    ),
                                    onPressed:
                                        () => _openConnectionDialog(
                                          initial: profile,
                                        ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${profile.engine.label} · ${profile.host ?? profile.filePath ?? ":memory:"}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: c.textSecondary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: switch (profile.accessMode) {
                                        DbAccessMode.read => c.successSoft,
                                        DbAccessMode.readWrite => c.warningSoft,
                                        DbAccessMode.full => c.dangerSoft,
                                      },
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      profile.accessMode.badge,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: switch (profile.accessMode) {
                                          DbAccessMode.read => c.success,
                                          DbAccessMode.readWrite => c.warning,
                                          DbAccessMode.full => c.danger,
                                        },
                                      ),
                                    ),
                                  ),
                                  if (profile.hasStoredCredentials)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.successSoft,
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.lock_outline_rounded,
                                            size: 11,
                                            color: c.success,
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            'Vault Saved',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: c.success,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (profile.sshTunnel != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.accentSoft,
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        'SSH',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.accent,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 28),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _FeatureCard(
                    icon: Icons.extension_outlined,
                    title: 'Modular Drivers',
                    subtitle: 'PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB & Redis.',
                  ),
                  _FeatureCard(
                    icon: Icons.shield_outlined,
                    title: 'Pure-Rust SSH Tunnel',
                    subtitle: 'Password or PEM private key with keepalive & host fingerprint.',
                  ),
                  _FeatureCard(
                    icon: Icons.lock_clock_outlined,
                    title: 'Pinned Transactions',
                    subtitle: 'Dedicated session per tab with Savepoints, Commit & Rollback.',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return Container(
      width: 210,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.accent),
          const SizedBox(height: 10),
          Text(
            title,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: c.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
