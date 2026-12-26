import 'package:flutter/material.dart';

import 'app.dart';
import 'src/core/services/rust_frb_backend.dart';
import 'src/features/workspace/state/workspace_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = WorkspaceController(backend: RustFrbBackend());
  await controller.bootstrap();
  runApp(DbDeckApp(controller: controller));
}
