import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dbdeck/src/core/theme/dbdeck_theme.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';
import 'package:dbdeck/src/features/workspace/presentation/widgets/connection_sidebar.dart';

void main() {
  const pgSession = ActiveSessionModel(
    sessionId: 'sess_pg_landscape',
    connectionId: 'conn_pg_staging',
    connectionName: 'vps_absensi_staging',
    engine: DbEngineKind.postgres,
    environment: DbEnvironmentTag.development,
    accessMode: DbAccessMode.full,
    viaSshTunnel: true,
    supportsTransactions: true,
    supportsSavepoints: true,
    supportsForeignKeys: true,
    supportsTriggers: true,
    supportsPartitions: true,
  );

  final schemaWith38Tables = [
    SchemaNodeModel(
      id: 'schema.public',
      name: 'public',
      schema: 'public',
      kind: 'schema',
      children: [
        for (var i = 1; i <= 38; i++)
          SchemaNodeModel(
            id: 'public.table.tbl_$i',
            name: 'table_${i.toString().padLeft(2, "0")}',
            schema: 'public',
            kind: 'table',
            rowCountEstimate: i * 10,
          ),
      ],
    ),
  ];

  Widget buildSidebarHost({
    required double height,
    ActiveSessionModel? session = pgSession,
  }) {
    return MaterialApp(
      theme: DbDeckTheme.dark(),
      home: Scaffold(
        body: SizedBox(
          width: 280,
          height: height,
          child: ConnectionSidebar(
            activeSession: session,
            schemaTree: session != null ? schemaWith38Tables : const [],
            savedProfiles: const [],
            loadingSchema: false,
            filterQuery: '',
            onFilterChanged: (_) {},
            onRefreshSchema: () {},
            onPing: () {},
            onChangeAccessMode: (_, {autoDowngradeMinutes}) {},
            onDisconnect: () {},
            onSelectTable: (_) {},
            onCreateTable: () {},
            onOpenErDiagram: () {},
            onOpenDdlHistory: () {},
            onOpenPostgresObjects: () {},
            onRunSqlScript: () {},
            onOpenMaintenance: () {},
            onOpenBackupRestore: () {},
            onOpenServerMonitor: () {},
            onNewConnection: () {},
            onOpenDemo: () {},
            onConnectSaved: (_) {},
            onEditSaved: (_) {},
            onDeleteSaved: (_) {},
          ),
        ),
      ),
    );
  }

  testWidgets(
    'Android tablet landscape (short sidebar height) auto-collapses tools, shows many tables immediately, and scrolls smoothly to all 38 tables',
    (WidgetTester tester) async {
      await tester.pumpWidget(buildSidebarHost(height: 600));
      await tester.pumpAndSettle();

      // Tools start collapsed on short landscape height so tables have plenty of room
      expect(find.byKey(const Key('sidebar_tools_toggle_btn')), findsOneWidget);
      expect(find.byKey(const Key('sidebar_er_diagram_btn')), findsNothing);

      // Try Demo SQLite is hidden while connected to save vertical space
      expect(find.text('Try Demo SQLite'), findsNothing);
      expect(find.text('New Connection'), findsOneWidget);

      // First several tables must be visible INSIDE the 600dp viewport immediately!
      for (final tbl in const [
        'table_01',
        'table_02',
        'table_03',
        'table_04',
        'table_05',
      ]) {
        final finder = find.text(tbl);
        expect(finder, findsOneWidget);
        final rect = tester.getRect(finder);
        expect(rect.bottom, lessThanOrEqualTo(560));
      }

      // Tapping Tools expands all 6 tool actions cleanly
      await tester.tap(find.byKey(const Key('sidebar_tools_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sidebar_er_diagram_btn')), findsOneWidget);
      expect(find.byKey(const Key('sidebar_backup_btn')), findsOneWidget);
      expect(find.byKey(const Key('sidebar_pg_objects_btn')), findsOneWidget);

      // Unified CustomScrollView scrolls all the way down to table_38 while keeping filter bar pinned
      await tester.drag(
        find.byKey(const Key('sidebar_active_scroll_view')),
        const Offset(0, -1800),
      );
      await tester.pumpAndSettle();
      expect(find.text('table_38'), findsOneWidget);
      expect(find.text('Filter tables & views...'), findsOneWidget);
    },
  );

  testWidgets(
    'Tall viewport (desktop / tablet portrait) keeps tools expanded by default and shows Demo button when disconnected',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(buildSidebarHost(height: 920));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sidebar_er_diagram_btn')), findsOneWidget);
      expect(find.byKey(const Key('sidebar_backup_btn')), findsOneWidget);
      expect(find.byKey(const Key('sidebar_tools_toggle_btn')), findsOneWidget);
      expect(find.text('table_01'), findsOneWidget);

      // When disconnected, full footer including Try Demo SQLite is visible
      await tester.pumpWidget(buildSidebarHost(height: 920, session: null));
      await tester.pumpAndSettle();
      expect(find.text('New Connection'), findsOneWidget);
      expect(find.text('Try Demo SQLite'), findsOneWidget);
    },
  );
}
