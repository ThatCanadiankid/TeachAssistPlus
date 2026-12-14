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
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show CancelToken;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teach_assist_plus/app/app.dart';
import 'package:teach_assist_plus/assistant/assistant_controller.dart';
import 'package:teach_assist_plus/assistant/backends.dart';
import 'package:teach_assist_plus/assistant/device_check.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/assistant/providers.dart';
import 'package:teach_assist_plus/features/assistant/chat_screen.dart';
import 'package:teach_assist_plus/features/assistant/memory_screen.dart';
import 'package:teach_assist_plus/features/assistant/setup_screen.dart';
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

  // ---------------------------------------------------------------------
  // AI assistant
  // ---------------------------------------------------------------------

  const s25 = {'totalRam': 11600000000, 'freeStorage': 120000000000, 'sdk': 36, 'abis': ['arm64-v8a'], 'model': 'S25 Ultra'};
  const budget = {'totalRam': 3700000000, 'freeStorage': 20000000000, 'sdk': 31, 'abis': ['arm64-v8a'], 'model': 'A15'};
  const old = {'totalRam': 3000000000, 'freeStorage': 9000000000, 'sdk': 29, 'abis': ['arm64-v8a', 'armeabi-v7a'], 'model': 'Old'};

  Future<AppController> aiApp(WidgetTester t, {Map<String, Object> device = s25, String theme = 'light', String mode = 'off', _ShotLocal? local}) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('teachassistplus/system'), (call) async {
      if (call.method == 'deviceInfo') return device;
      return true;
    });
    final c = _controller(signedIn: true, theme: theme);
    c.settings = c.settings.copyWith(
      aiMode: mode,
      aiProvider: mode == 'cloud' ? 'anthropic' : null,
      aiModel: mode == 'cloud' ? 'claude-opus-5-5' : null,
      localTier: 'standard',
      averageGoal: 88,
    );
    final dir = Directory.systemTemp.createTempSync('ai_shots');
    c.assistant = AssistantController(
      app: c,
      memory: AssistantMemory(dir),
      credentials: CredentialStore(),
      local: local ?? _ShotLocal(),
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
    return c;
  }

  Future<void> pushOn(WidgetTester t, AppController c, Widget screen) async {
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(builder: (_) => screen));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  for (final (name, step) in const [
    ('1_intro', SetupStep.intro),
    ('2_have_key', SetupStep.haveKey),
    ('3_key_or_local', SetupStep.keyOrLocal),
    ('5_provider', SetupStep.provider),
  ]) {
    testWidgets('ai setup $name', (t) async {
      phone(t);
      final c = await aiApp(t);
      await pushOn(t, c, AssistantSetupScreen(initialStep: step));
      await _shot(t, 'ai_$name');
    });
  }

  for (final (name, device) in [('flagship', s25), ('budget', budget), ('old', old)]) {
    testWidgets('ai setup device $name', (t) async {
      phone(t);
      final c = await aiApp(t, device: device);
      await pushOn(t, c, const AssistantSetupScreen(initialStep: SetupStep.haveKey));
      await t.tap(find.text('No, or I don\'t know what that is'));
      await t.pump(const Duration(milliseconds: 600));
      await _shot(t, 'ai_4_device_$name');
    });
  }

  testWidgets('ai setup downloading', (t) async {
    phone(t);
    final c = await aiApp(t, local: _ShotLocal(hang: true));
    await pushOn(t, c, const AssistantSetupScreen(initialStep: SetupStep.device));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.textContaining('Download ('));
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, 'ai_4b_downloading');
  });

  testWidgets('ai setup key', (t) async {
    phone(t);
    final c = await aiApp(t);
    await pushOn(t, c, const AssistantSetupScreen(initialStep: SetupStep.key, initialProvider: anthropicProvider));
    await t.enterText(find.byType(TextField), 'sk-ant-api03-xxxxxxxxxxxxxxxx');
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, 'ai_6_key');
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, 'ai_7_model');
  });

  testWidgets('ai setup done', (t) async {
    phone(t);
    final c = await aiApp(t, mode: 'local');
    await pushOn(t, c, const AssistantSetupScreen(initialStep: SetupStep.done, openChatWhenDone: true));
    await _shot(t, 'ai_8_done');
  });

  for (final theme in ['light', 'dark']) {
    testWidgets('ai chat empty $theme', (t) async {
      phone(t);
      final c = await aiApp(t, mode: 'local', theme: theme);
      await pushOn(t, c, const AssistantChatScreen());
      await _shot(t, 'ai_9_chat_empty_$theme');
    });

    testWidgets('ai chat conversation $theme', (t) async {
      phone(t);
      final c = await aiApp(t, mode: 'cloud', theme: theme);
      final at = DateTime(2026, 12, 1, 12);
      c.assistant!.entries = [
        ChatEntry(fromUser: true, text: 'How much could my next math test pull up my grade?', at: at),
        ChatEntry(
          fromUser: false,
          at: at,
          steps: const ['Worked out what-ifs for Advanced Functions'],
          text: 'Your Advanced Functions tests have all been weighted about the same, so assuming the next one is too '
              '(you\'re at 86.7% now):\n- **100%** → 89.0% (+2.3)\n- **90%** → 87.3% (+0.6)\n- **80%** → 85.6% (−1.1)\n'
              'So anything above about 87% on the test raises your mark.',
        ),
        ChatEntry(fromUser: true, text: 'What about chem? My chem tests are usually worth 25% of the K/U category.', at: at),
        ChatEntry(
          fromUser: false,
          at: at,
          steps: const ['Saved a note: Chemistry tests are usually worth 25% of K/U', 'Worked out what-ifs for Chemistry'],
          text: 'Got it, I\'ll remember that. With a test worth 25% of K/U, a 90% would take Chemistry from 86.6% to '
              'about **88.4%**. Your teacher reports levels, so this is an estimate from the percentages behind them.',
        ),
      ];
      await pushOn(t, c, const AssistantChatScreen());
      await _shot(t, 'ai_10_chat_$theme');
    });
  }

  testWidgets('ai chat basic mode', (t) async {
    phone(t);
    final c = await aiApp(t, mode: 'basic');
    final at = DateTime(2026, 12, 1, 12);
    c.assistant!.entries = [
      ChatEntry(fromUser: true, text: 'What would my math grade be if I got a 95% on my next test?', at: at),
      ChatEntry(
        fromUser: false,
        at: at,
        steps: const ['Worked out what-ifs for Advanced Functions'],
        text: 'If you get 95% on your next test in Advanced Functions, your mark would go from 86.7% to 88.4% (up 1.7), '
            'and your semester average from 85.9% to 86.3%. This assumes it\'s weighted like your past tests, so it '
            'counts for about 16.8% of your mark.',
      ),
      ChatEntry(fromUser: true, text: 'Sonion', at: at),
      ChatEntry(
        fromUser: false,
        at: at,
        text: 'In Basic mode the app answers these itself, from your marks:\n'
            '- What-ifs: "What if I get 85% on my next Advanced Functions test?"\n'
            '- Something not marked yet: "What if Bonus Identity gets 9/10?"\n'
            '- Finals: "What do I need on the Physics exam to get 85?"\n'
            '- Goals and your average: "How close am I to my goal?"\n'
            '- Weights: "What do the weights mean in Advanced Functions?"\n'
            'For other questions, turn on the on-device AI or use an API key in Settings → AI assistant.',
      ),
    ];
    await pushOn(t, c, const AssistantChatScreen());
    await _shot(t, 'ai_17_chat_basic');
  });

  testWidgets('ai chat thinking', (t) async {
    phone(t);
    final c = await aiApp(t, mode: 'cloud');
    c.assistant!
      ..entries = [ChatEntry(fromUser: true, text: 'What do I need on my English final to get an 82?', at: DateTime(2026, 12))]
      ..busy = true
      ..liveSteps = const ['Looked at English'];
    await pushOn(t, c, const AssistantChatScreen());
    await _shot(t, 'ai_11_chat_thinking');
  });

  testWidgets('ai memory', (t) async {
    phone(t);
    final c = await aiApp(t, mode: 'local');
    c.assistant!.facts = [
      MemoryFact(id: 'a1', text: 'Chemistry tests are usually worth 25% of K/U', createdAt: DateTime(2026, 11, 28)),
      MemoryFact(id: 'a2', text: 'Prefers short answers', createdAt: DateTime(2026, 11, 30)),
    ];
    await pushOn(t, c, const AssistantMemoryScreen());
    await _shot(t, 'ai_12_memory');
  });

  for (final mode in ['local', 'off']) {
    testWidgets('ai settings $mode', (t) async {
      phone(t);
      final c = await aiApp(t, mode: mode, local: _ShotLocal(installed: false));
      await pushOn(t, c, const SettingsScreen());
      await t.drag(find.byType(ListView).last, const Offset(0, -260));
      await t.pump(const Duration(milliseconds: 400));
      await _shot(t, 'ai_13_settings_$mode');
      if (mode == 'local') {
        await t.tap(find.text('Turn off'));
        await t.pump(const Duration(milliseconds: 600));
        await _shot(t, 'ai_14_turn_off_dialog');
      }
    });
  }

  testWidgets('ai home button', (t) async {
    phone(t);
    final c = await aiApp(t, mode: 'local');
    await t.pumpWidget(TeachAssistPlusApp(controller: c));
    await _shot(t, 'ai_15_home');
  });

  testWidgets('ai onboarding step', (t) async {
    phone(t);
    final c = await aiApp(t);
    c.settings = AppSettings(themeMode: 'light', notifyNewMarks: false, demoMode: true);
    await t.pumpWidget(AppScope(
      controller: c,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        home: const OnboardingScreen(initialStep: 6),
      ),
    ));
    await t.pump(const Duration(seconds: 2));
    await _shot(t, 'ai_16_onboarding');
  });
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

class _ShotLocal implements LocalModels {
  _ShotLocal({this.hang = false, this.installed = false});
  final bool hang;
  final bool installed;

  @override
  Future<bool> isInstalled(LocalTier tier) async => installed;

  @override
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel}) async {
    onProgress(34);
    if (hang) await Completer<void>().future;
  }

  @override
  Future<void> removeAll() async {}

  @override
  AssistantBackend backend(LocalTier tier, {bool thinkHarder = false}) => throw UnimplementedError();
}
