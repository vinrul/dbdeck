import 'package:flutter/material.dart';

import 'src/core/theme/dbdeck_theme.dart';
import 'src/features/workspace/presentation/workspace_shell.dart';
import 'src/features/workspace/state/workspace_controller.dart';

class DbDeckApp extends StatelessWidget {
  const DbDeckApp({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'DBDeck',
          debugShowCheckedModeBanner: false,
          themeMode: controller.themeMode,
          theme: DbDeckTheme.light(),
          darkTheme: DbDeckTheme.dark(),
          home: WorkspaceShell(controller: controller),
        );
      },
    );
  }
}
