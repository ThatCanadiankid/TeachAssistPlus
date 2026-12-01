/// Non-secret preferences, stored as a small JSON file.
library;

import 'dart:convert';
import 'dart:io';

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
  });

  static const defaultServerUrl = 'https://ta.yrdsb.ca';

  /// TeachAssist base URL (configurable for other TA installs).
  final String serverUrl;

  /// Check every ~2 h in the background and notify on new marks.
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

  AppSettings copyWith({
    String? serverUrl,
    bool? notifyNewMarks,
    String? themeMode,
    bool? hidePlaceholders,
    bool? demoMode,
    String? lastSeenVersion,
    int? dismissedUpdateBuild,
    DateTime? lastUpdateCheck,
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
