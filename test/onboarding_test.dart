import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teach_assist_plus/app/app.dart';
import 'package:teach_assist_plus/app/app_controller.dart';
import 'package:teach_assist_plus/app/theme.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/features/onboarding_screen.dart';

/// Keeps settings in memory (no file IO inside widget tests).
class _MemorySettings extends SettingsStore {
  _MemorySettings() : super(Directory.systemTemp);
  @override
  Future<void> save(AppSettings s) async {}
}

void main() {
  Future<AppController> pumpSetup(WidgetTester t) async {
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    final c = AppController(
      credentials: CredentialStore(),
      snapshots: SnapshotStore(Directory.systemTemp),
      settingsStore: _MemorySettings(),
    )
      ..auth = AuthState.signedIn
      ..passwordRemembered = true
      ..savedUsername = '123456789';
    await t.pumpWidget(AppScope(
      controller: c,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: const OnboardingScreen(initialStep: 4), // notifications page
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('Know when new marks arrive?'), findsOneWidget);
    return c;
  }

  testWidgets('saying yes to notifications leads to the permissions page, then the goal', (t) async {
    final c = await pumpSetup(t);
    await t.tap(find.text('Yes, notify me'));
    await t.pumpAndSettle();
    expect(c.settings.notifyNewMarks, isTrue);
    expect(find.text('Two quick permissions'), findsOneWidget);

    await t.tap(find.text('Continue anyway'));
    await t.pumpAndSettle();
    expect(find.text('Got an average goal?'), findsOneWidget);
  });

  testWidgets('"No thanks" skips the permissions page entirely', (t) async {
    final c = await pumpSetup(t);
    await t.tap(find.text('No thanks'));
    await t.pumpAndSettle();
    expect(c.settings.notifyNewMarks, isFalse);
    expect(find.text('Two quick permissions'), findsNothing);
    expect(find.text('Got an average goal?'), findsOneWidget);
  });
}
