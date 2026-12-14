/// Non-secret preferences, stored as a small JSON file.
library;

import 'dart:convert';
import 'dart:io';

const _keep = Object();

class AppSettings {
  const AppSettings({
    this.serverUrl = defaultServerUrl,
    this.notifyNewMarks = true,
    this.themeMode = 'system',
    this.hidePlaceholders = true,
    this.demoMode = false,
    this.lastSeenVersion,
    this.dismissedUpdateBuild,
    this.lastUpdateCheck,
    this.onboardingVersion = 0,
    this.averageGoal,
    this.courseGoals = const {},
    this.aiMode = 'off',
    this.aiProvider,
    this.aiModel,
    this.aiBaseUrl,
    this.localTier,
    this.aiThinkHarder = true,
    this.testBuilds,
    this.lastSeenBuild,
  });

  static const defaultServerUrl = 'https://ta.yrdsb.ca';

  /// Bump to send everyone (new and existing users) through setup again.
  static const currentOnboardingVersion = 1;

  /// TeachAssist base URL (configurable for other TA installs).
  final String serverUrl;

  /// Check for new marks in the background and notify.
  final bool notifyNewMarks;

  /// `system`, `light` or `dark`.
  final String themeMode;

  /// Hide lunch / spare rows from the course list.
  final bool hidePlaceholders;

  /// Offline demo account with made-up data.
  final bool demoMode;

  /// App version whose "What's new" the user has already seen.
  final String? lastSeenVersion;

  /// Build number of an update the user chose "Later" on (no more pop-ups
  /// for it; the banner stays).
  final int? dismissedUpdateBuild;

  /// When we last asked GitHub for a newer release.
  final DateTime? lastUpdateCheck;

  /// Which version of the setup flow the user has completed (0 = never).
  final int onboardingVersion;

  /// Target semester average in percent, if the user set one.
  final double? averageGoal;

  /// Course key → target mark in percent.
  final Map<String, double> courseGoals;

  /// AI assistant: `off`, `local` (on-device model) or `cloud` (own API key).
  final String aiMode;

  /// For `cloud`: provider id (see `assistant/providers.dart`), model id, and
  /// the API address for a custom provider. The key itself is in secure storage.
  final String? aiProvider;
  final String? aiModel;
  final String? aiBaseUrl;

  /// For `local`: `standard` or `lite`.
  final String? localTier;

  bool get aiEnabled => aiMode != 'off';

  /// Let the AI think before answering (more careful, slower).
  final bool aiThinkHarder;

  /// Update to test builds from the `dev` branch. Null: the default for this
  /// app (on for test builds, off otherwise). Non-null also means the switch
  /// is shown in Settings.
  final bool? testBuilds;

  /// The last build whose notes were shown (test builds all share one
  /// version number, so "What's new" for them goes by build).
  final int? lastSeenBuild;

  bool get needsOnboarding => onboardingVersion < currentOnboardingVersion;

  /// Pass `null` for [averageGoal] to clear it; leave it out to keep it.
  AppSettings copyWith({
    String? serverUrl,
    bool? notifyNewMarks,
    String? themeMode,
    bool? hidePlaceholders,
    bool? demoMode,
    String? lastSeenVersion,
    int? dismissedUpdateBuild,
    DateTime? lastUpdateCheck,
    int? onboardingVersion,
    Object? averageGoal = _keep,
    Map<String, double>? courseGoals,
    String? aiMode,
    String? aiProvider,
    String? aiModel,
    String? aiBaseUrl,
    String? localTier,
    bool? aiThinkHarder,
    bool? testBuilds,
    int? lastSeenBuild,
  }) =>
      AppSettings(
        serverUrl: serverUrl ?? this.serverUrl,
        notifyNewMarks: notifyNewMarks ?? this.notifyNewMarks,
        themeMode: themeMode ?? this.themeMode,
        hidePlaceholders: hidePlaceholders ?? this.hidePlaceholders,
        demoMode: demoMode ?? this.demoMode,
        lastSeenVersion: lastSeenVersion ?? this.lastSeenVersion,
        dismissedUpdateBuild: dismissedUpdateBuild ?? this.dismissedUpdateBuild,
        lastUpdateCheck: lastUpdateCheck ?? this.lastUpdateCheck,
        onboardingVersion: onboardingVersion ?? this.onboardingVersion,
        averageGoal: identical(averageGoal, _keep) ? this.averageGoal : (averageGoal as num?)?.toDouble(),
        courseGoals: courseGoals ?? this.courseGoals,
        aiMode: aiMode ?? this.aiMode,
        aiProvider: aiProvider ?? this.aiProvider,
        aiModel: aiModel ?? this.aiModel,
        aiBaseUrl: aiBaseUrl ?? this.aiBaseUrl,
        localTier: localTier ?? this.localTier,
        aiThinkHarder: aiThinkHarder ?? this.aiThinkHarder,
        testBuilds: testBuilds ?? this.testBuilds,
        lastSeenBuild: lastSeenBuild ?? this.lastSeenBuild,
      );

  Map<String, Object?> toJson() => {
        'serverUrl': serverUrl,
        'notifyNewMarks': notifyNewMarks,
        'themeMode': themeMode,
        'hidePlaceholders': hidePlaceholders,
        'demoMode': demoMode,
        'lastSeenVersion': lastSeenVersion,
        'dismissedUpdateBuild': dismissedUpdateBuild,
        'lastUpdateCheck': lastUpdateCheck?.toIso8601String(),
        'onboardingVersion': onboardingVersion,
        'averageGoal': averageGoal,
        'courseGoals': courseGoals,
        'aiMode': aiMode,
        'aiProvider': aiProvider,
        'aiModel': aiModel,
        'aiBaseUrl': aiBaseUrl,
        'localTier': localTier,
        'aiThinkHarder': aiThinkHarder,
        'testBuilds': testBuilds,
        'lastSeenBuild': lastSeenBuild,
      };

  factory AppSettings.fromJson(Map<String, Object?> j) => AppSettings(
        serverUrl: j['serverUrl'] as String? ?? defaultServerUrl,
        notifyNewMarks: j['notifyNewMarks'] as bool? ?? true,
        themeMode: j['themeMode'] as String? ?? 'system',
        hidePlaceholders: j['hidePlaceholders'] as bool? ?? true,
        demoMode: j['demoMode'] as bool? ?? false,
        lastSeenVersion: j['lastSeenVersion'] as String?,
        dismissedUpdateBuild: j['dismissedUpdateBuild'] as int?,
        lastUpdateCheck: j['lastUpdateCheck'] == null
            ? null
            : DateTime.tryParse(j['lastUpdateCheck'] as String),
        onboardingVersion: j['onboardingVersion'] as int? ?? 0,
        averageGoal: (j['averageGoal'] as num?)?.toDouble(),
        courseGoals: {
          for (final e in ((j['courseGoals'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toDouble(),
        },
        aiMode: j['aiMode'] as String? ?? 'off',
        aiProvider: j['aiProvider'] as String?,
        aiModel: j['aiModel'] as String?,
        aiBaseUrl: j['aiBaseUrl'] as String?,
        localTier: j['localTier'] as String?,
        aiThinkHarder: j['aiThinkHarder'] as bool? ?? true,
        testBuilds: j['testBuilds'] as bool?,
        lastSeenBuild: (j['lastSeenBuild'] as num?)?.toInt(),
      );

  /// Validates and normalises a user-entered server URL.
  static String? normaliseServerUrl(String input) {
    var s = input.trim();
    if (s.isEmpty) return defaultServerUrl;
    if (!s.contains('://')) s = 'https://$s';
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty || uri.scheme != 'https') return null;
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  }
}

class SettingsStore {
  SettingsStore(this.directory);
  final Directory directory;

  File get _file => File('${directory.path}/settings.json');

  Future<AppSettings> load() async {
    try {
      if (!await _file.exists()) return const AppSettings();
      return AppSettings.fromJson(
          (jsonDecode(await _file.readAsString()) as Map).cast<String, Object?>());
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings s) async {
    await directory.create(recursive: true);
    await _file.writeAsString(jsonEncode(s.toJson()));
  }
}
