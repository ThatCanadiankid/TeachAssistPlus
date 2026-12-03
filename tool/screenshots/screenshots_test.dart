// Renders the main screens with demo data to PNGs, for reviewing the UI
// without a device:
//
//   flutter test tool/screenshots/screenshots_test.dart --update-goldens
//
// Images land in tool/screenshots/out/ (git-ignored).
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teach_assist_plus/app/app.dart';
import 'package:teach_assist_plus/app/app_controller.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/features/course_screen.dart';
import 'package:teach_assist_plus/features/final_calculator_screen.dart';
import 'package:teach_assist_plus/features/history_screens.dart';
import 'package:teach_assist_plus/features/onboarding_screen.dart';
import 'package:teach_assist_plus/app/theme.dart';
import 'package:teach_assist_plus/features/settings_screen.dart';
import 'package:teach_assist_plus/update/installer.dart';
import 'package:teach_assist_plus/features/update_ui.dart';
import 'package:teach_assist_plus/update/updates.dart';

Future<void> _loadFonts() async {
  final montserrat = FontLoader('Montserrat');
  for (final w in [400, 500, 600, 700, 800]) {
    montserrat.addFont(rootBundle.load('assets/fonts/Montserrat-$w.ttf'));
  }
  await montserrat.load();
  final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/home/user/sdk/flutter';
  final iconFile = File('$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(iconFile.readAsBytesSync())));
  await icons.load();
}

AppController _controller({required bool signedIn, String theme = 'light'}) {
  // ignore: invalid_use_of_visible_for_testing_member
  FlutterSecureStorage.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('shots');
  final c = AppController(
    credentials: CredentialStore(),
    snapshots: SnapshotStore(dir),
    settingsStore: SettingsStore(dir),
  );
  c.settings = AppSettings(demoMode: signedIn, themeMode: theme, onboardingVersion: 1);
  if (signedIn) {
    c.snapshot = demoSnapshot(DateTime(2026, 12, 1, 9, 30));
    c.history = demoHistory(c.snapshot!);
    c.savedUsername = '000000000';
  }
  c.auth = signedIn ? AuthState.signedIn : AuthState.signedOut;
  return c;
}

Future<void> _shot(WidgetTester tester, String name) async {
  try {
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2)).catchError((_) => 0);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/$name.png'));
  } finally {
    debugDisableShadows = true;
  }
}

void main() {
  setUpAll(_loadFonts);

  // Pixel-7-ish phone: 412 x 915 dp at 2x.
  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(824, 1830);
    t.view.devicePixelRatio = 2;
    // flutter_test draws shadows as solid shapes by default; show real ones.
    // (_shot puts the flag back before the test ends.)
    debugDisableShadows = false;
  }

  testWidgets('login', (t) async {
    phone(t);
    await t.pumpWidget(TeachAssistPlusApp(controller: _controller(signedIn: false)));
    await _shot(t, '1_login');
  });

  for (final theme in ['light', 'dark']) {
    testWidgets('home $theme', (t) async {
      phone(t);
      await t.pumpWidget(TeachAssistPlusApp(controller: _controller(signedIn: true, theme: theme)));
      await _shot(t, '2_home_$theme');
    });

    testWidgets('course $theme', (t) async {
      phone(t);
      final c = _controller(signedIn: true, theme: theme);
      await t.pumpWidget(TeachAssistPlusApp(controller: c));
      await t.pumpAndSettle();
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute<void>(
          builder: (_) => CourseScreen(course: c.snapshot!.home.courses.first)));
      await _shot(t, '3_course_$theme');
    });
  }

  testWidgets('course scrolled', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(
        builder: (_) => CourseScreen(course: c.snapshot!.home.courses.first)));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).last, const Offset(0, -700));
    await _shot(t, '4_course_scrolled');
  });

  testWidgets('level course', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    final chem = c.snapshot!.home.courses.firstWhere((x) => x.code.startsWith('SCH'));
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => CourseScreen(course: chem)));
    await _shot(t, '5_level_course');
  });

  testWidgets('settings', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    await _shot(t, '6_settings');
  });

  testWidgets('whats new', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    c.whatsNew = parseWhatsNew(File('assets/whats_new.json').readAsStringSync()).take(1).toList();
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await _shot(t, '7_whats_new');
  });

  testWidgets('update dialog', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    c.appVersion = '1.1.0';
    c.availableUpdate = ReleaseInfo(
      version: '1.2.0',
      build: 57,
      notes: const ['Faster login', 'Fixed marks not refreshing after midnight'],
      apkUrl: Uri.parse('https://example.invalid/app.apk'),
    );
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await _shot(t, '8_update_dialog');
  });

  for (final scroll in [false, true]) {
    testWidgets('final calculator ${scroll ? 'scrolled' : ''}', (t) async {
      phone(t);
      final c = _controller(signedIn: true);
      await t.pumpWidget(TeachAssistPlusApp(controller: c));
      await t.pumpAndSettle();
      final eng = c.snapshot!.home.courses.firstWhere((x) => x.code.startsWith('ENG'));
      t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(
          builder: (_) => FinalCalculatorScreen(course: eng, report: c.reportFor(eng)!)));
      await t.pumpAndSettle();
      if (scroll) await t.drag(find.byType(ListView).last, const Offset(0, -900));
      await _shot(t, scroll ? '10_calculator_scrolled' : '9_calculator');
    });
  }

  testWidgets('course with calculator button', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    final eng = c.snapshot!.home.courses.firstWhere((x) => x.code.startsWith('ENG'));
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => CourseScreen(course: eng)));
    await _shot(t, '11_course_with_calculator');
  });

  for (final mode in ['permission', 'downloading', 'error']) {
    testWidgets('update sheet $mode', (t) async {
      phone(t);
      final c = _controller(signedIn: true);
      await t.pumpWidget(TeachAssistPlusApp(controller: c));
      await t.pumpAndSettle();
      final ctx = t.element(find.byType(ListView).first);
      final release = ReleaseInfo(
        version: '1.3.0', build: 70, notes: const [], size: 54633636,
        apkUrl: Uri.parse('https://example.invalid/app.apk'));
      showModalBottomSheet<void>(
        context: ctx,
        builder: (_) => UpdateSheet(
            release: release, installer: _FakeInstaller(mode), downloadDir: () async => Directory.systemTemp),
      );
      await t.pump(const Duration(milliseconds: 600));
      await _shot(t, 'update_sheet_$mode');
    });
  }

  testWidgets('average history', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const AverageHistoryScreen()));
    await _shot(t, 'h1_average_history');
  });

  for (final overTime in [false, true]) {
    testWidgets('course history ${overTime ? 'time' : 'assessments'}', (t) async {
      phone(t);
      final c = _controller(signedIn: true);
      await t.pumpWidget(TeachAssistPlusApp(controller: c));
      await t.pumpAndSettle();
      final mhf = c.snapshot!.home.courses.first;
      t.state<NavigatorState>(find.byType(Navigator).first)
          .push(MaterialPageRoute<void>(builder: (_) => CourseHistoryScreen(course: mhf)));
      await t.pumpAndSettle();
      await t.tap(find.text(overTime ? 'Over time' : 'By assessment').first);
      await _shot(t, overTime ? 'h3_course_history_time' : 'h2_course_history_assessments');
    });
  }

  // Setup flow pages: 0 welcome, 1 privacy, 2 login, 3 theme, 4 notifications,
  // 5 permissions (only after saying yes to notifications), 6 goal, 7 done.
  for (final (i, name) in const ['welcome', 'privacy', 'login', 'theme', 'notifications', 'permissions', 'goal', 'done'].indexed) {
    testWidgets('setup $name', (t) async {
      phone(t);
      final c = _controller(signedIn: i > 2);
      c.settings = AppSettings(themeMode: 'light', notifyNewMarks: true, averageGoal: i > 6 ? 90 : null);
      c.passwordRemembered = true;
      if (i <= 2) c.snapshot = null;
      await t.pumpWidget(AppScope(
        controller: c,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          home: OnboardingScreen(initialStep: i),
        ),
      ));
      await t.pump(const Duration(seconds: 2));
      await _shot(t, 'setup_${i}_$name');
    });
  }

  testWidgets('home with goal', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    c.settings = c.settings.copyWith(averageGoal: 90, onboardingVersion: 1);
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await _shot(t, 'g1_home_goal');
  });

  testWidgets('average history with goal', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    c.settings = c.settings.copyWith(averageGoal: 88, onboardingVersion: 1);
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const AverageHistoryScreen()));
    await _shot(t, 'g2_average_history_goal');
  });

  testWidgets('course with goal', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    final mhf = c.snapshot!.home.courses.first;
    c.settings = c.settings.copyWith(onboardingVersion: 1, courseGoals: {mhf.key: 90});
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => CourseScreen(course: mhf)));
    await _shot(t, 'g3_course_goal');
  });

  for (final goal in [80.0, 95.0]) {
    testWidgets('home goal ring $goal', (t) async {
      phone(t);
      final c = _controller(signedIn: true);
      c.settings = c.settings.copyWith(averageGoal: goal, onboardingVersion: 1);
      await t.pumpWidget(TeachAssistPlusApp(controller: c));
      await _shot(t, 'ring_goal_${goal.round()}');
    });
  }

  testWidgets('course goal reached', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    final mhf = c.snapshot!.home.courses.first;
    c.settings = c.settings.copyWith(onboardingVersion: 1, courseGoals: {mhf.key: 85});
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => CourseScreen(course: mhf)));
    await _shot(t, 'g4_course_goal_reached');
  });

  testWidgets('home with a course goal reached', (t) async {
    phone(t);
    final c = _controller(signedIn: true);
    final mhf = c.snapshot!.home.courses.first;
    c.settings = c.settings.copyWith(onboardingVersion: 1, averageGoal: 95, courseGoals: {mhf.key: 85});
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await _shot(t, 'g5_home_course_gold');
  });

  for (final goal in [87.6, 89.0]) {
    testWidgets('ring nearly full $goal', (t) async {
      phone(t);
      final c = _controller(signedIn: true, theme: 'dark');
      c.settings = c.settings.copyWith(onboardingVersion: 1, averageGoal: goal);
      await t.pumpWidget(TeachAssistPlusApp(controller: c));
      await _shot(t, 'ring_near_${goal.toStringAsFixed(1)}');
    });
  }
}

class _FakeInstaller extends UpdateInstaller {
  _FakeInstaller(this.mode);
  final String mode;
  @override
  Future<bool> canInstall() async => mode != 'permission';
  @override
  Future<File> download(ReleaseInfo release, Directory dir, {void Function(double?)? onProgress}) async {
    if (mode == 'error') throw const UpdateException("Couldn't download the update. Check your connection.");
    onProgress?.call(0.42);
    return Completer<File>().future; // stays "downloading"
  }
}
