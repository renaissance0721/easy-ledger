import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'app.dart';
import 'state/ledger_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = LedgerController();

  Future<String> resolveLocalDbPath() async {
    final dir = await getApplicationSupportDirectory();
    return p.join(dir.path, 'ledger.sqlite');
  }

  Future<void> openLocalFile() async {
    final dbPath = await resolveLocalDbPath();
    await controller.switchToLocalFile(dbPath);
  }

  // Open persistent local SQLite ledger in app-private storage on startup.
  try {
    await openLocalFile();
  } catch (_) {
    // A failed database open must never turn real entries into temporary demo data.
    runApp(const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Text(
              '无法打开本机账本，记账已暂停。请检查存储空间、文件权限与应用版本后重新启动。请保留原有账本文件。',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    ));
    return;
  }

  // Ensure clean SQLite close before application exits.
  final listener = AppLifecycleListener(
    onExitRequested: () async {
      await controller.ledger.close();
      return AppExitResponse.exit;
    },
  );
  // Keep reference alive for app lifetime.
  assert(listener.onExitRequested != null);

  runApp(
    EasyLedgerApp(
      controller: controller,
      onSwitchToLocalFile: openLocalFile,
    ),
  );
}
