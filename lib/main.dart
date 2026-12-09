import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'app/app.dart';
import 'app/app_controller.dart';
import 'assistant/assistant_controller.dart';
import 'assistant/memory.dart';
import 'background/background.dart';
import 'data/credential_store.dart';
import 'data/settings_store.dart';
import 'data/snapshot_store.dart';
import 'update/updates.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationSupportDirectory();

  try {
    await initBackground();
  } catch (_) {
    // Background checks are optional; the app works without them.
  }

  final controller = AppController(
    credentials: CredentialStore(),
    snapshots: SnapshotStore(dir),
    settingsStore: SettingsStore(dir),
    scheduleBackground: scheduleBackground,
    updates: UpdateService(),
    versionLoader: () async {
      final info = await PackageInfo.fromPlatform();
      return (info.version, int.tryParse(info.buildNumber) ?? 0);
    },
    whatsNewLoader: () => rootBundle.loadString('assets/whats_new.json'),
  );
  controller.assistant = AssistantController(
    app: controller,
    memory: AssistantMemory(dir),
    credentials: CredentialStore(),
  );
  runApp(TeachAssistPlusApp(controller: controller));
  await controller.init();
  await controller.assistant!.load();
}
