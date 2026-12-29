import 'package:flutter/material.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../../../core/widgets/db_engine_icon.dart';
import '../../../../core/widgets/dbdeck_logo.dart';
import '../../models/workspace_models.dart';
import 'create_database_object_dialog.dart';

class ConnectionSidebar extends StatefulWidget {
  const ConnectionSidebar({
    super.key,
    required this.activeSession,
    required this.schemaTree,
    required this.savedProfiles,
    required this.loadingSchema,
    required this.filterQuery,
    required this.onFilterChanged,
    required this.onRefreshSchema,
    required this.onPing,
    required this.onChangeAccessMode,
    required this.onDisconnect,
    this.onEditActiveSession,
    required this.onSelectTable,
    this.onSelectObject,
    required this.onCreateTable,
    this.onCreateObject,
    this.onCreateView,
    this.onCreateNamespace,
    this.onDropNamespace,
    this.onOpenErDiagram,
    this.onOpenDdlHistory,
    this.onOpenPostgresObjects,
    this.onRunSqlScript,
    this.onOpenMaintenance,
    this.onOpenBackupRestore,
    this.onOpenServerMonitor,
    this.autoDowngradeRemainingSeconds,
    this.ddlHistoryCount = 0,
    required this.onNewConnection,
    required this.onOpenDemo,
    required this.onConnectSaved,
    required this.onEditSaved,
    required this.onDeleteSaved,
  });

  final ActiveSessionModel? activeSession;
  final List<SchemaNodeModel> schemaTree;
  final List<ConnectionProfile> savedProfiles;
  final bool loadingSchema;
  final String filterQuery;
  final ValueChanged<String> onFilterChanged;
  final VoidCallback onRefreshSchema;
  final VoidCallback onPing;
  final void Function(DbAccessMode mode, {int? autoDowngradeMinutes})
  onChangeAccessMode;
  final VoidCallback onDisconnect;
  final VoidCallback? onEditActiveSession;
  final ValueChanged<SchemaNodeModel> onSelectTable;
  final ValueChanged<SchemaNodeModel>? onSelectObject;
  final VoidCallback onCreateTable;
  final void Function(CreateDatabaseObjectKind kind, {String? schema})?
  onCreateObject;
  final VoidCallback? onCreateView;
  final VoidCallback? onCreateNamespace;
  final ValueChanged<String>? onDropNamespace;
  final VoidCallback? onOpenErDiagram;
  final VoidCallback? onOpenDdlHistory;
  final VoidCallback? onOpenPostgresObjects;
  final VoidCallback? onRunSqlScript;
  final VoidCallback? onOpenMaintenance;
  final VoidCallback? onOpenBackupRestore;
  final VoidCallback? onOpenServerMonitor;
  final int? autoDowngradeRemainingSeconds;
  final int ddlHistoryCount;
  final VoidCallback onNewConnection;
  final VoidCallback onOpenDemo;
  final ValueChanged<ConnectionProfile> onConnectSaved;
  final ValueChanged<ConnectionProfile> onEditSaved;
  final ValueChanged<ConnectionProfile> onDeleteSaved;

  @override
  State<ConnectionSidebar> createState() => _ConnectionSidebarState();
}

class _ConnectionSidebarState extends State<ConnectionSidebar> {
  static const double _compactHeightBreakpoint = 740;

  /// `null` means auto-adapt based on available sidebar height
  /// (collapsed on short landscape tablet/laptop screens, expanded on tall screens).
  bool? _toolsExpandedOverride;

  @override
  void didUpdateWidget(covariant ConnectionSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSession?.sessionId != widget.activeSession?.sessionId) {
      _toolsExpandedOverride = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;

    return Material(
      color: c.surface,
      shape: Border(right: BorderSide(color: c.border)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isShortHeight =
              constraints.maxHeight < _compactHeightBreakpoint;
          final toolsExpanded = _toolsExpandedOverride ?? !isShortHeight;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context, c, compact: isShortHeight),
              if (widget.activeSession != null)
                Expanded(
                  child: _buildActiveSessionScrollBody(
                    context,
                    c,
                    widget.activeSession!,
                    isShortHeight: isShortHeight,
                    toolsExpanded: toolsExpanded,
                  ),
                )
              else
                Expanded(child: _buildSavedConnectionsList(context, c)),
              _buildFooterActions(
                context,
                c,
                hasActiveSession: widget.activeSession != null,
                compact: isShortHeight,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildActiveSessionScrollBody(
    BuildContext context,
    DbDeckColors c,
    ActiveSessionModel session, {
    required bool isShortHeight,
    required bool toolsExpanded,
  }) {
    final query = widget.filterQuery.trim().toLowerCase();

    return CustomScrollView(
      key: const Key('sidebar_active_scroll_view'),
      slivers: [
        SliverToBoxAdapter(
          child: _buildActiveSessionCard(
            context,
            c,
            session,
            isShortHeight: isShortHeight,
            toolsExpanded: toolsExpanded,
          ),
        ),
        SliverPersistentHeader(
          pinned: true,
          delegate: _PinnedFilterHeaderDelegate(
            height: 48,
            backgroundColor: c.surface,
            child: _buildFilterAndCreateBar(context, c, session),
          ),
        ),
        if (widget.loadingSchema && widget.schemaTree.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (widget.schemaTree.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'No tables or views found.',
                  style: TextStyle(fontSize: 13, color: c.textMuted),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 12),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildSchemaGroup(
                  context,
                  c,
                  widget.schemaTree[index],
                  query,
                ),
                childCount: widget.schemaTree.length,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFilterAndCreateBar(
    BuildContext context,
    DbDeckColors c,
    ActiveSessionModel session,
  ) {
    return Container(
      color: c.surface,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 36,
              child: TextField(
                onChanged: widget.onFilterChanged,
                decoration: InputDecoration(
                  hintText:
                      session.engine == DbEngineKind.redis
                          ? 'Filter keyspaces...'
                          : (session.engine == DbEngineKind.mongoDb
                              ? 'Filter collections...'
                              : 'Filter tables & views...'),
                  hintStyle: TextStyle(fontSize: 13, color: c.textMuted),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: c.textMuted,
                  ),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ),
          if (session.engine == DbEngineKind.redis &&
              session.accessMode != DbAccessMode.read) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: 'Add Redis Key (SET / HSET / LIST / SET / ZSET)',
              child: IconButton.filledTonal(
                key: const Key('sidebar_add_redis_key_btn'),
                onPressed: widget.onCreateTable,
                icon: const Icon(Icons.vpn_key_outlined, size: 18),
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                ),
              ),
            ),
            if (session.accessMode == DbAccessMode.full &&
                widget.onCreateObject != null) ...[
              const SizedBox(width: 4),
              PopupMenuButton<String>(
                key: const Key('sidebar_create_menu_btn'),
                tooltip: 'More Redis objects',
                onSelected: (val) {
                  if (val == 'key') widget.onCreateTable();
                  if (val == 'redis_function') {
                    widget.onCreateObject!(
                      CreateDatabaseObjectKind.redisFunction,
                    );
                  }
                },
                itemBuilder:
                    (_) => const [
                      PopupMenuItem(
                        value: 'key',
                        child: Row(
                          children: [
                            Icon(Icons.vpn_key_outlined, size: 17),
                            SizedBox(width: 8),
                            Expanded(child: Text('New Redis Key')),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: 'redis_function',
                        child: Row(
                          children: [
                            Icon(Icons.functions_rounded, size: 17),
                            SizedBox(width: 8),
                            Expanded(child: Text('New Lua Function')),
                          ],
                        ),
                      ),
                    ],
                icon: const Icon(Icons.more_vert_rounded, size: 18),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 36),
              ),
            ],
          ] else if (session.engine == DbEngineKind.mongoDb &&
              session.accessMode == DbAccessMode.full) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: 'Create MongoDB Collection (Full mode)',
              child: IconButton.filledTonal(
                key: const Key('sidebar_create_collection_btn'),
                onPressed: widget.onCreateTable,
                icon: const Icon(
                  Icons.create_new_folder_outlined,
                  size: 18,
                ),
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                ),
              ),
            ),
            if (widget.onCreateObject != null) ...[
              const SizedBox(width: 4),
              PopupMenuButton<String>(
                key: const Key('sidebar_create_menu_btn'),
                tooltip: 'More MongoDB objects',
                onSelected: (val) {
                  if (val == 'collection') widget.onCreateTable();
                  if (val == 'mongo_view') {
                    widget.onCreateObject!(
                      CreateDatabaseObjectKind.mongoView,
                    );
                  }
                },
                itemBuilder:
                    (_) => const [
                      PopupMenuItem(
                        value: 'collection',
                        child: Row(
                          children: [
                            Icon(Icons.folder_copy_outlined, size: 17),
                            SizedBox(width: 8),
                            Expanded(child: Text('New Collection')),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: 'mongo_view',
                        child: Row(
                          children: [
                            Icon(Icons.visibility_outlined, size: 17),
                            SizedBox(width: 8),
                            Expanded(child: Text('New Aggregation View')),
                          ],
                        ),
                      ),
                    ],
                icon: const Icon(Icons.more_vert_rounded, size: 18),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 36),
              ),
            ],
          ] else if (session.engine.isSql &&
              session.accessMode == DbAccessMode.full) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: 'Create new table (Full mode)',
              child: IconButton.filledTonal(
                key: const Key('sidebar_create_table_btn'),
                onPressed: widget.onCreateTable,
                icon: const Icon(Icons.add_box_outlined, size: 18),
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                ),
              ),
            ),
            const SizedBox(width: 4),
            PopupMenuButton<String>(
              key: const Key('sidebar_create_menu_btn'),
              tooltip: 'Create database objects & tools',
              onSelected: (val) {
                if (val == 'table') widget.onCreateTable();
                if (val == 'view') widget.onCreateView?.call();
                if (val == 'namespace') widget.onCreateNamespace?.call();
                if (val == 'run_sql') widget.onRunSqlScript?.call();
                if (val == 'maintenance') widget.onOpenMaintenance?.call();
                if (val.startsWith('obj:')) {
                  final kindName = val.substring(4);
                  final matched =
                      CreateDatabaseObjectKind.values
                          .where((k) => k.name == kindName)
                          .firstOrNull;
                  if (matched != null) {
                    widget.onCreateObject?.call(matched);
                  }
                }
              },
              itemBuilder:
                  (_) => [
                    const PopupMenuItem(
                      value: 'table',
                      child: Row(
                        children: [
                          Icon(Icons.table_chart_outlined, size: 17),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'New Table',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'view',
                      child: Row(
                        children: [
                          Icon(Icons.visibility_outlined, size: 17),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'New View / MatView',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (session.engine != DbEngineKind.sqlite)
                      PopupMenuItem(
                        value: 'namespace',
                        child: Row(
                          children: [
                            const Icon(
                              Icons.create_new_folder_outlined,
                              size: 17,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                (session.engine == DbEngineKind.postgres ||
                                        session.engine == DbEngineKind.duckDb)
                                    ? 'New Schema'
                                    : 'New Database',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (widget.onCreateObject != null) ...[
                      const PopupMenuDivider(),
                      for (final kind in supportedCreateObjectKindsForEngine(
                        session.engine,
                      ))
                        PopupMenuItem(
                          key: Key('sidebar_create_obj_${kind.name}'),
                          value: 'obj:${kind.name}',
                          child: Row(
                            children: [
                              Icon(kind.icon, size: 17),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  kind == CreateDatabaseObjectKind.extension
                                      ? 'Install Extension'
                                      : 'New ${kind.shortLabel}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'run_sql',
                      child: Row(
                        children: [
                          Icon(Icons.description_outlined, size: 17),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Run .sql Script',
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
                              'DB Maintenance',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
              child: Container(
                width: 34,
                height: 36,
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: c.borderStrong),
                ),
                child: Icon(
                  Icons.more_vert_rounded,
                  size: 18,
                  color: c.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    DbDeckColors c, {
    required bool compact,
  }) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        14,
        compact ? 8 : 14,
        10,
        compact ? 8 : 12,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          DbDeckLogo(size: compact ? 26 : 30, borderRadius: 8),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'DBDeck',
                  style: TextStyle(
                    fontSize: compact ? 14 : 15,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
                Text(
                  'Database Manager',
                  style: TextStyle(fontSize: 10.5, color: c.textMuted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'New connection',
            visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
            onPressed: widget.onNewConnection,
            icon: Icon(Icons.add_rounded, color: c.textPrimary, size: 20),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildSessionToolButtons(
    DbDeckColors c,
    ActiveSessionModel session,
  ) {
    return [
      if (session.engine.isSql && widget.onOpenErDiagram != null)
        _SessionQuickAction(
          key: const Key('sidebar_er_diagram_btn'),
          icon: Icons.hub_outlined,
          label: 'ER Map',
          tooltip: 'Visual ER Diagram (Pan & Pinch-Zoom)',
          color: c.accent,
          bg: c.accentSoft,
          onTap: widget.onOpenErDiagram!,
        ),
      if (session.engine.isSql && widget.onOpenBackupRestore != null)
        _SessionQuickAction(
          key: const Key('sidebar_backup_btn'),
          icon: Icons.backup_outlined,
          label: 'Backup',
          tooltip: 'Backup & Restore database (.sql / .sql.gz)',
          color: c.success,
          bg: c.successSoft,
          onTap: widget.onOpenBackupRestore!,
        ),
      if (widget.onOpenServerMonitor != null)
        _SessionQuickAction(
          key: const Key('sidebar_monitor_btn'),
          icon: Icons.monitor_heart_outlined,
          label: 'Monitor',
          tooltip:
              session.engine == DbEngineKind.redis
                  ? 'Redis INFO, Memory & Keyspace Monitor (Read-Only)'
                  : (session.engine == DbEngineKind.mongoDb
                      ? 'MongoDB Build Info, DB Stats & Collections (Read-Only)'
                      : 'Server Health, Table Sizes & Active Queries (Read-Only)'),
          color: c.textSecondary,
          onTap: widget.onOpenServerMonitor!,
        ),
      if (session.engine.isSql && widget.onOpenDdlHistory != null)
        _SessionQuickAction(
          key: const Key('sidebar_ddl_history_btn'),
          icon: Icons.history_edu_rounded,
          label:
              widget.ddlHistoryCount > 0
                  ? 'DDL (${widget.ddlHistoryCount})'
                  : 'DDL Log',
          tooltip: 'DDL Audit History & Migration Export',
          color: c.textSecondary,
          onTap: widget.onOpenDdlHistory!,
        ),
      if (session.engine == DbEngineKind.postgres &&
          widget.onOpenPostgresObjects != null)
        _SessionQuickAction(
          key: const Key('sidebar_pg_objects_btn'),
          icon: Icons.category_outlined,
          label: 'Enums/Seq',
          tooltip: 'PostgreSQL Enums & Sequences',
          color: c.textSecondary,
          onTap: widget.onOpenPostgresObjects!,
        ),
      if (session.engine.isSql && widget.onRunSqlScript != null)
        _SessionQuickAction(
          key: const Key('sidebar_run_sql_btn'),
          icon: Icons.description_outlined,
          label: 'Run .sql',
          tooltip: 'Run multi-statement .sql script',
          color: c.textSecondary,
          onTap: widget.onRunSqlScript!,
        ),
    ];
  }

  Widget _buildActiveSessionCard(
    BuildContext context,
    DbDeckColors c,
    ActiveSessionModel session, {
    required bool isShortHeight,
    required bool toolsExpanded,
  }) {
    final envColor = switch (session.environment) {
      DbEnvironmentTag.production => c.danger,
      DbEnvironmentTag.staging => c.warning,
      DbEnvironmentTag.development => c.accent,
      DbEnvironmentTag.local => c.success,
    };
    final toolButtons = _buildSessionToolButtons(c, session);

    return Container(
      margin: EdgeInsets.fromLTRB(12, isShortHeight ? 6 : 8, 12, 4),
      padding: EdgeInsets.all(isShortHeight ? 8 : 9),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DbEngineIcon(
                engine: session.engine,
                size: 20,
                showBadge: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  session.connectionName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Tooltip(
                message: 'Environment: ${session.environment.label}',
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: envColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              if (widget.onEditActiveSession != null) ...[
                const SizedBox(width: 6),
                _SessionQuickAction(
                  key: const Key('session_edit_connection_btn'),
                  icon: Icons.edit_outlined,
                  tooltip: 'Edit active connection',
                  color: c.textSecondary,
                  onTap: widget.onEditActiveSession!,
                ),
              ],
              if (toolButtons.isNotEmpty) ...[
                const SizedBox(width: 6),
                _SessionQuickAction(
                  key: const Key('sidebar_tools_toggle_btn'),
                  icon:
                      toolsExpanded
                          ? Icons.expand_less_rounded
                          : Icons.tune_rounded,
                  label: toolsExpanded ? null : 'Tools',
                  tooltip:
                      toolsExpanded
                          ? 'Collapse workspace tools to show more tables'
                          : 'Show workspace tools (${toolButtons.length})',
                  color: toolsExpanded ? c.textSecondary : c.accent,
                  bg: toolsExpanded ? null : c.accentSoft,
                  onTap: () {
                    setState(() => _toolsExpandedOverride = !toolsExpanded);
                  },
                ),
              ],
            ],
          ),
          SizedBox(height: isShortHeight ? 6 : 8),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    _Pill(
                      label: session.engine.label,
                      color: c.accent,
                      bg: c.accentSoft,
                      leading: DbEngineIcon(engine: session.engine, size: 12),
                    ),
                    _Pill(
                      label: session.environment.label,
                      color: envColor,
                      bg: envColor.withValues(alpha: 0.12),
                    ),
                    if (session.viaSshTunnel)
                      _Pill(
                        label: 'SSH',
                        icon: Icons.shield_outlined,
                        color: c.success,
                        bg: c.successSoft,
                      ),
                    _Pill(
                      label: session.accessMode.badge,
                      color: switch (session.accessMode) {
                        DbAccessMode.read => c.success,
                        DbAccessMode.readWrite => c.warning,
                        DbAccessMode.full => c.danger,
                      },
                      bg: switch (session.accessMode) {
                        DbAccessMode.read => c.successSoft,
                        DbAccessMode.readWrite => c.warningSoft,
                        DbAccessMode.full => c.dangerSoft,
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: isShortHeight ? 7 : 10),
          _buildLiveAccessModeSwitcher(
            context,
            c,
            session,
            compact: isShortHeight,
          ),
          if (widget.autoDowngradeRemainingSeconds != null) ...[
            const SizedBox(height: 6),
            Container(
              key: const Key('prod_auto_downgrade_badge'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: c.warningSoft,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: c.warning.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  Icon(Icons.shield_outlined, size: 14, color: c.warning),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Auto-Read in ${(widget.autoDowngradeRemainingSeconds! ~/ 60).toString().padLeft(2, "0")}:${(widget.autoDowngradeRemainingSeconds! % 60).toString().padLeft(2, "0")}',
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: c.warning,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (toolButtons.isNotEmpty && toolsExpanded) ...[
            SizedBox(height: isShortHeight ? 7 : 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: toolButtons,
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              _SessionQuickAction(
                key: const Key('session_refresh_btn'),
                icon: Icons.refresh_rounded,
                tooltip: 'Refresh schema',
                color: c.textSecondary,
                onTap: widget.onRefreshSchema,
              ),
              const SizedBox(width: 6),
              _SessionQuickAction(
                key: const Key('session_ping_btn'),
                icon: Icons.network_ping_rounded,
                tooltip: 'Ping server',
                color: c.textSecondary,
                onTap: widget.onPing,
              ),
              const Spacer(),
              _SessionQuickAction(
                key: const Key('session_disconnect_btn'),
                icon: Icons.power_settings_new_rounded,
                label: 'Disconnect',
                tooltip: 'Disconnect session',
                color: c.danger,
                bg: c.dangerSoft,
                onTap: widget.onDisconnect,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveAccessModeSwitcher(
    BuildContext context,
    DbDeckColors c,
    ActiveSessionModel session, {
    required bool compact,
  }) {
    final isLockedByTx = session.transaction.active;

    Future<void> handleTap(DbAccessMode target) async {
      if (target == session.accessMode) return;
      if (isLockedByTx) {
        widget.onChangeAccessMode(target);
        return;
      }

      final isElevatingProd =
          session.environment == DbEnvironmentTag.production &&
          target.index > session.accessMode.index;
      int? autoRevertMinutes;
      if (isElevatingProd) {
        var selectedMinutes = target == DbAccessMode.full ? 10 : 15;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) {
            final dc = ctx.deckColors;
            return StatefulBuilder(
              builder:
                  (ctx, setModal) => AlertDialog(
                    title: Row(
                      children: [
                        Icon(Icons.warning_amber_rounded, color: dc.warning),
                        const SizedBox(width: 8),
                        const Text('Elevate Production Access?'),
                      ],
                    ),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Switch active session from ${session.accessMode.label} to ${target.label}?',
                        ),
                        const SizedBox(height: 8),
                        Text(
                          target.description,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: dc.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'AUTO-DOWNGRADE TO READ WHEN IDLE',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: dc.textMuted,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final m in const [10, 15, 30, 0])
                              ChoiceChip(
                                key: Key('prod_auto_downgrade_opt_$m'),
                                label: Text(
                                  m == 0
                                      ? 'Off'
                                      : (m == 10 ? '10m (Recommended)' : '${m}m'),
                                ),
                                selected: selectedMinutes == m,
                                visualDensity: VisualDensity.compact,
                                onSelected:
                                    (_) => setModal(() => selectedMinutes = m),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'This only applies to the currently open session. Your saved Production profile default will not be changed.',
                          style: TextStyle(fontSize: 12, color: dc.textMuted),
                        ),
                      ],
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              target == DbAccessMode.full
                                  ? dc.danger
                                  : dc.warning,
                        ),
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text('Switch to ${target.label}'),
                      ),
                    ],
                  ),
            );
          },
        );
        if (confirmed != true) return;
        autoRevertMinutes = selectedMinutes > 0 ? selectedMinutes : null;
      }
      widget.onChangeAccessMode(target, autoDowngradeMinutes: autoRevertMinutes);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!compact || isLockedByTx) ...[
          Row(
            children: [
              Text(
                'SESSION ACCESS MODE',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: c.textMuted,
                ),
              ),
              if (isLockedByTx) ...[
                const SizedBox(width: 6),
                Tooltip(
                  message:
                      'Commit or rollback active transaction to switch mode',
                  child: Icon(
                    Icons.lock_clock_outlined,
                    size: 12,
                    color: c.warning,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
        ],
        Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              for (final mode in DbAccessMode.values)
                Expanded(
                  child: InkWell(
                    key: Key('live_mode_${mode.name}'),
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => handleTap(mode),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color:
                            session.accessMode == mode
                                ? switch (mode) {
                                  DbAccessMode.read => c.successSoft,
                                  DbAccessMode.readWrite => c.warningSoft,
                                  DbAccessMode.full => c.dangerSoft,
                                }
                                : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        switch (mode) {
                          DbAccessMode.read => 'Read',
                          DbAccessMode.readWrite => 'R/W',
                          DbAccessMode.full => 'Full',
                        },
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight:
                              session.accessMode == mode
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                          color:
                              session.accessMode == mode
                                  ? switch (mode) {
                                    DbAccessMode.read => c.success,
                                    DbAccessMode.readWrite => c.warning,
                                    DbAccessMode.full => c.danger,
                                  }
                                  : c.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  static const Set<String> _tabularKinds = {
    'table',
    'view',
    'materialized_view',
    'collection',
    'key_namespace',
  };

  bool _isPrimaryItem(SchemaNodeModel item, DbEngineKind? engine) {
    if (engine == DbEngineKind.redis) {
      return item.kind == 'table' || item.kind == 'key_namespace';
    }
    if (engine == DbEngineKind.mongoDb) {
      return item.kind == 'table' || item.kind == 'collection';
    }
    return item.kind == 'table';
  }

  List<({String key, String label, IconData icon, Color color, List<SchemaNodeModel> items, bool defaultExpanded})>
  _buildCategoryFolders(
    DbDeckColors c,
    DbEngineKind? engine,
    List<SchemaNodeModel> items,
  ) {
    final buckets = <String, List<SchemaNodeModel>>{};
    for (final item in items) {
      final bucketKey = switch (item.kind) {
        'table' || 'collection' || 'key_namespace' => 'primary',
        'view' => 'view',
        'materialized_view' => 'materialized_view',
        'function' => engine == DbEngineKind.duckDb ? 'macro_fn' : 'function',
        'macro' => 'macro_fn',
        'procedure' => 'procedure',
        'aggregate' => engine == DbEngineKind.duckDb ? 'macro_fn' : 'aggregate',
        'sequence' => 'sequence',
        'data_type' => 'data_type',
        'trigger' => 'trigger',
        'index' => 'index',
        'event' => 'event',
        'extension' => 'extension',
        'module' => 'module',
        _ => 'other',
      };
      buckets.putIfAbsent(bucketKey, () => []).add(item);
    }

    final primaryLabel = switch (engine) {
      DbEngineKind.mongoDb => 'Collections',
      DbEngineKind.redis => 'Key Namespaces',
      _ => 'Tables',
    };
    final primaryIcon = switch (engine) {
      DbEngineKind.mongoDb => Icons.folder_copy_outlined,
      DbEngineKind.redis => Icons.vpn_key_outlined,
      _ => Icons.table_chart_outlined,
    };

    final orderedDefs =
        <(String key, String label, IconData icon, Color color, bool expanded)>[
          ('primary', primaryLabel, primaryIcon, c.textSecondary, true),
          ('view', 'Views', Icons.visibility_outlined, c.warning, false),
          (
            'materialized_view',
            'Materialized Views',
            Icons.layers_outlined,
            c.accent,
            false,
          ),
          (
            'function',
            'Functions',
            Icons.functions_rounded,
            const Color(0xFF0891B2),
            false,
          ),
          (
            'macro_fn',
            'Macros & Functions',
            Icons.functions_rounded,
            const Color(0xFF0891B2),
            false,
          ),
          (
            'procedure',
            'Procedures',
            Icons.play_lesson_outlined,
            const Color(0xFF7C3AED),
            false,
          ),
          (
            'aggregate',
            'Aggregate Functions',
            Icons.calculate_outlined,
            const Color(0xFF0D9488),
            false,
          ),
          (
            'sequence',
            'Sequences',
            Icons.format_list_numbered_rounded,
            c.accent,
            false,
          ),
          (
            'data_type',
            'Types',
            Icons.category_outlined,
            const Color(0xFFDB2777),
            false,
          ),
          (
            'trigger',
            'Triggers',
            Icons.bolt_outlined,
            c.warning,
            false,
          ),
          (
            'index',
            'Indexes',
            Icons.manage_search_rounded,
            c.textSecondary,
            false,
          ),
          (
            'event',
            'Events',
            Icons.schedule_rounded,
            c.success,
            false,
          ),
          (
            'extension',
            'Extensions',
            Icons.extension_outlined,
            c.success,
            false,
          ),
          (
            'module',
            'Modules',
            Icons.extension_outlined,
            c.success,
            false,
          ),
          ('other', 'Other Objects', Icons.widgets_outlined, c.textMuted, false),
        ];

    return [
      for (final def in orderedDefs)
        if ((buckets[def.$1]?.isNotEmpty ?? false))
          (
            key: def.$1,
            label: def.$2,
            icon: def.$3,
            color: def.$4,
            items: buckets[def.$1]!,
            defaultExpanded: def.$5,
          ),
    ];
  }

  (IconData icon, Color color) _iconForNode(
    DbDeckColors c,
    DbEngineKind? engine,
    SchemaNodeModel item,
  ) {
    if (engine == DbEngineKind.redis &&
        (item.kind == 'table' || item.kind == 'key_namespace')) {
      return (Icons.vpn_key_outlined, c.textSecondary);
    }
    if (engine == DbEngineKind.mongoDb &&
        (item.kind == 'table' || item.kind == 'collection')) {
      return (Icons.folder_copy_outlined, c.textSecondary);
    }
    return switch (item.kind) {
      'materialized_view' => (Icons.layers_outlined, c.accent),
      'view' => (Icons.visibility_outlined, c.warning),
      'function' || 'macro' => (
        Icons.functions_rounded,
        const Color(0xFF0891B2),
      ),
      'procedure' => (Icons.play_lesson_outlined, const Color(0xFF7C3AED)),
      'aggregate' => (Icons.calculate_outlined, const Color(0xFF0D9488)),
      'sequence' => (Icons.format_list_numbered_rounded, c.accent),
      'data_type' => (Icons.category_outlined, const Color(0xFFDB2777)),
      'extension' || 'module' => (Icons.extension_outlined, c.success),
      'trigger' => (Icons.bolt_outlined, c.warning),
      'index' => (Icons.manage_search_rounded, c.textSecondary),
      'event' => (Icons.schedule_rounded, c.success),
      _ => (Icons.table_chart_outlined, c.textSecondary),
    };
  }

  Widget _buildObjectRow(
    DbDeckColors c,
    DbEngineKind? engine,
    SchemaNodeModel item, {
    double leftPadding = 10,
  }) {
    final (icon, iconColor) = _iconForNode(c, engine, item);
    final isTabular = _tabularKinds.contains(item.kind);

    return InkWell(
      key: Key('sidebar_node_${item.id}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        if (isTabular) {
          widget.onSelectTable(item);
        } else if (widget.onSelectObject != null) {
          widget.onSelectObject!(item);
        }
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(leftPadding, 8, 10, 8),
        child: Row(
          children: [
            Icon(icon, size: 15.5, color: iconColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                item.name,
                style: TextStyle(
                  fontSize: 12.8,
                  color: c.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (item.rowCountEstimate != null)
              Text(
                '${item.rowCountEstimate}',
                style: TextStyle(fontSize: 11, color: c.textMuted),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSchemaGroup(
    BuildContext context,
    DbDeckColors c,
    SchemaNodeModel root,
    String query,
  ) {
    final engine = widget.activeSession?.engine;
    final filteredChildren =
        query.isEmpty
            ? root.children
            : root.children
                .where((n) => n.name.toLowerCase().contains(query))
                .toList();

    // Global root folder (e.g. PostgreSQL/DuckDB Extensions, Redis Modules/Functions)
    if (root.kind == 'folder') {
      if (query.isNotEmpty && filteredChildren.isEmpty) {
        return const SizedBox.shrink();
      }
      final folderIcon =
          root.name.toLowerCase().contains('function')
              ? Icons.functions_rounded
              : Icons.extension_outlined;
      final folderColor =
          root.name.toLowerCase().contains('function')
              ? const Color(0xFF0891B2)
              : c.success;
      return Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: Key('sidebar_folder_${root.id}_${query.isNotEmpty}'),
          initiallyExpanded: query.isNotEmpty,
          tilePadding: const EdgeInsets.symmetric(horizontal: 8),
          childrenPadding: const EdgeInsets.only(left: 6),
          leading: Icon(folderIcon, size: 16, color: folderColor),
          title: Text(
            root.name,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: c.textSecondary,
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${filteredChildren.length}',
                style: TextStyle(fontSize: 11.5, color: c.textMuted),
              ),
              if (widget.activeSession?.accessMode == DbAccessMode.full &&
                  widget.onCreateObject != null &&
                  engine != null) ...[
                if (root.id == 'folder.extensions' &&
                    (engine == DbEngineKind.postgres ||
                        engine == DbEngineKind.duckDb))
                  IconButton(
                    tooltip: 'Install Extension',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    onPressed:
                        () => widget.onCreateObject!(
                          CreateDatabaseObjectKind.extension,
                        ),
                    icon: Icon(Icons.add_rounded, size: 15, color: c.accent),
                  )
                else if (root.id == 'folder.functions' &&
                    engine == DbEngineKind.redis)
                  IconButton(
                    tooltip: 'New Lua Function',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    onPressed:
                        () => widget.onCreateObject!(
                          CreateDatabaseObjectKind.redisFunction,
                        ),
                    icon: Icon(Icons.add_rounded, size: 15, color: c.accent),
                  ),
              ],
            ],
          ),
          children: [
            for (final item in filteredChildren)
              _buildObjectRow(c, engine, item),
          ],
        ),
      );
    }

    final hasSecondaryKinds = filteredChildren.any(
      (item) => !_isPrimaryItem(item, engine),
    );
    final folders =
        hasSecondaryKinds
            ? _buildCategoryFolders(c, engine, filteredChildren)
            : const <
              ({
                String key,
                String label,
                IconData icon,
                Color color,
                List<SchemaNodeModel> items,
                bool defaultExpanded,
              })
            >[];

    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        initiallyExpanded: true,
        tilePadding: const EdgeInsets.symmetric(horizontal: 8),
        childrenPadding: const EdgeInsets.only(left: 6),
        leading: Icon(
          Icons.storage_rounded,
          size: 16,
          color: c.textMuted,
        ),
        title: Text(
          root.name,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: c.textSecondary,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${filteredChildren.length}',
              style: TextStyle(fontSize: 11.5, color: c.textMuted),
            ),
            if (widget.activeSession?.accessMode == DbAccessMode.full &&
                widget.activeSession?.engine.isSql == true &&
                widget.activeSession?.engine != DbEngineKind.sqlite &&
                widget.onDropNamespace != null &&
                root.name != 'public')
              IconButton(
                tooltip:
                    widget.activeSession?.engine == DbEngineKind.postgres
                        ? 'Drop schema "${root.name}"'
                        : 'Drop database "${root.name}"',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                onPressed: () => widget.onDropNamespace!(root.name),
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 14,
                  color: c.danger,
                ),
              ),
          ],
        ),
        children:
            hasSecondaryKinds
                ? [
                  for (final folder in folders)
                    ExpansionTile(
                      key: Key(
                        'sidebar_cat_${root.name}_${folder.key}_${query.isNotEmpty}',
                      ),
                      initiallyExpanded:
                          folder.defaultExpanded || query.isNotEmpty,
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                      childrenPadding: const EdgeInsets.only(left: 8),
                      leading: Icon(
                        folder.icon,
                        size: 14.5,
                        color: folder.color,
                      ),
                      title: Text(
                        folder.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.textSecondary,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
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
                              '${folder.items.length}',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: c.textMuted,
                              ),
                            ),
                          ),
                          if (widget.activeSession?.accessMode ==
                                  DbAccessMode.full &&
                              widget.onCreateObject != null &&
                              engine != null)
                            Builder(
                              builder: (_) {
                                final createKind = createKindForSidebarFolder(
                                  engine,
                                  folder.key,
                                );
                                if (createKind == null) {
                                  return const SizedBox.shrink();
                                }
                                return IconButton(
                                  key: Key(
                                    'sidebar_folder_add_${root.name}_${folder.key}',
                                  ),
                                  tooltip: 'New ${createKind.shortLabel}',
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 24,
                                    minHeight: 24,
                                  ),
                                  onPressed:
                                      () => widget.onCreateObject!(
                                        createKind,
                                        schema: root.name,
                                      ),
                                  icon: Icon(
                                    Icons.add_rounded,
                                    size: 14.5,
                                    color: c.accent,
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                      children: [
                        for (final item in folder.items)
                          _buildObjectRow(c, engine, item, leftPadding: 8),
                      ],
                    ),
                ]
                : [
                  for (final item in filteredChildren)
                    _buildObjectRow(c, engine, item),
                ],
      ),
    );
  }

  Widget _buildSavedConnectionsList(BuildContext context, DbDeckColors c) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(
          'SAVED CONNECTIONS',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: c.textMuted,
          ),
        ),
        const SizedBox(height: 8),
        if (widget.savedProfiles.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.border),
            ),
            child: Text(
              'No saved profiles yet. Add PostgreSQL, MySQL, MariaDB, or SQLite—or launch the built-in Demo SQLite workspace.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: c.textSecondary),
            ),
          )
        else
          for (final profile in widget.savedProfiles)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: c.surfaceSubtle,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: c.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 2,
                ),
                leading: DbEngineIcon(
                  engine: profile.engine,
                  size: 30,
                  showBadge: true,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        profile.name,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (profile.hasStoredCredentials)
                      Tooltip(
                        message: 'Credentials saved in OS Keychain / Keystore',
                        child: Icon(
                          Icons.lock_outline_rounded,
                          size: 13.5,
                          color: c.success,
                        ),
                      ),
                  ],
                ),
                subtitle: Text(
                  '${profile.engine.label} · ${profile.accessMode.label}${profile.sshTunnel != null ? ' · SSH' : ''} · ${profile.host ?? profile.filePath ?? ":memory:"}',
                  style: TextStyle(fontSize: 11.5, color: c.textMuted),
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Edit connection',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 16,
                        color: c.textSecondary,
                      ),
                      onPressed: () => widget.onEditSaved(profile),
                    ),
                    IconButton(
                      tooltip: 'Delete connection',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.delete_outline,
                        size: 16,
                        color: c.textMuted,
                      ),
                      onPressed: () => widget.onDeleteSaved(profile),
                    ),
                  ],
                ),
                onTap: () => widget.onConnectSaved(profile),
              ),
            ),
            ),
      ],
    );
  }

  Widget _buildFooterActions(
    BuildContext context,
    DbDeckColors c, {
    required bool hasActiveSession,
    required bool compact,
  }) {
    if (hasActiveSession) {
      return Container(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: compact ? 6 : 8,
        ),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: FilledButton.tonalIcon(
          onPressed: widget.onNewConnection,
          icon: const Icon(Icons.add_link_rounded, size: 16),
          label: const Text('New Connection'),
          style: FilledButton.styleFrom(
            minimumSize: Size(0, compact ? 34 : 38),
            visualDensity: VisualDensity.compact,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: widget.onNewConnection,
            icon: const Icon(Icons.add_link_rounded, size: 17),
            label: const Text('New Connection'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: widget.onOpenDemo,
            icon: const DbEngineIcon(engine: DbEngineKind.sqlite, size: 17),
            label: const Text('Try Demo SQLite'),
          ),
        ],
      ),
    );
  }
}

class _PinnedFilterHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _PinnedFilterHeaderDelegate({
    required this.height,
    required this.backgroundColor,
    required this.child,
  });

  final double height;
  final Color backgroundColor;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return SizedBox.expand(
      child: ColoredBox(color: backgroundColor, child: child),
    );
  }

  @override
  bool shouldRebuild(covariant _PinnedFilterHeaderDelegate oldDelegate) {
    return height != oldDelegate.height ||
        backgroundColor != oldDelegate.backgroundColor ||
        child != oldDelegate.child;
  }
}

class _SessionQuickAction extends StatelessWidget {
  const _SessionQuickAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
    this.label,
    this.bg,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;
  final String? label;
  final Color? bg;

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: label != null ? 8 : 7,
            vertical: 5,
          ),
          decoration: BoxDecoration(
            color: bg ?? c.surface,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color:
                  bg != null ? color.withValues(alpha: 0.25) : c.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              if (label != null) ...[
                const SizedBox(width: 4),
                Text(
                  label!,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: color,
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

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.color,
    required this.bg,
    this.icon,
    this.leading,
  });

  final String label;
  final Color color;
  final Color bg;
  final IconData? icon;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: 4),
          ] else if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
