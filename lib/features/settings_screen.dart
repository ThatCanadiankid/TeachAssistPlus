import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/app_controller.dart';
import '../app/theme.dart';
import '../app/widgets.dart';
import '../data/settings_store.dart';
import 'assistant/assistant_settings.dart';
import 'update_ui.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = app.settings;
    final colors = AppColors.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          _Section('Account', [
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: Text(app.isDemo ? 'Demo account' : (app.savedUsername ?? 'Not signed in')),
              subtitle: Text(app.isDemo
                  ? 'Made-up marks'
                  : app.passwordRemembered
                      ? 'Password saved (encrypted) on this phone'
                      : 'Password not saved: you\'ll log in when TeachAssist signs you out'),
            ),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: Palette.coral),
              title: Text(app.isDemo ? 'Leave demo' : 'Sign out',
                  style: const TextStyle(color: Palette.coral, fontWeight: FontWeight.w600)),
              subtitle: app.isDemo ? null : const Text('Removes your password, session and saved marks from this phone'),
              onTap: () async {
                final ok = app.isDemo || await _confirmSignOut(context);
                if (!ok || !context.mounted) return;
                Navigator.of(context).popUntil((r) => r.isFirst);
                await app.signOut();
              },
            ),
          ]),
          _Section('Notifications', [
            SwitchListTile(
              secondary: const Icon(Icons.notifications_active_outlined),
              title: const Text('Tell me about new marks'),
              subtitle: Text(app.passwordRemembered
                  ? 'Checks every 30 minutes, 7 AM to 11 PM'
                  : 'Needs "Remember me" so the app can log in by itself'),
              value: s.notifyNewMarks && app.passwordRemembered,
              onChanged: app.passwordRemembered && !app.isDemo
                  ? (v) async {
                      if (v) await app.system.requestNotifications();
                      await app.updateSettings(s.copyWith(notifyNewMarks: v));
                    }
                  : null,
            ),
            if (s.notifyNewMarks && app.passwordRemembered && !app.isDemo) const _BackgroundTile(),
          ]),
          if (app.assistant != null) _Section('AI assistant', [AssistantSettingsTiles(assistant: app.assistant!)]),
          _Section('Appearance', [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'system', label: Text('System'), icon: Icon(Icons.brightness_auto_outlined)),
                  ButtonSegment(value: 'light', label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
                  ButtonSegment(value: 'dark', label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
                ],
                selected: {s.themeMode},
                showSelectedIcon: false,
                onSelectionChanged: (v) => app.updateSettings(s.copyWith(themeMode: v.first)),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.restaurant_outlined),
              title: const Text('Hide lunch and spares'),
              value: s.hidePlaceholders,
              onChanged: (v) => app.updateSettings(s.copyWith(hidePlaceholders: v)),
            ),
          ]),
          _Section('Advanced', [
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: const Text('TeachAssist server'),
              subtitle: Text(s.serverUrl),
              onTap: () => _editServer(context, s),
            ),
          ]),
          _Section('About', [
            ListTile(
              leading: const Icon(Icons.system_update_rounded),
              title: Text(app.availableUpdate != null
                  ? 'Update to ${app.availableUpdate!.label}'
                  : 'Check for updates'),
              subtitle: _VersionText(app: app),
              onTap: () async {
                final pending = app.availableUpdate;
                if (pending != null) return openUpdate(context, pending);
                await app.checkForUpdates(force: true);
                if (!context.mounted) return;
                final found = app.availableUpdate;
                if (found != null) {
                  if (await showUpdateDialog(context, found, currentVersion: app.appVersion) &&
                      context.mounted) {
                    await openUpdate(context, found);
                  }
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("You're on the latest version.")),
                  );
                }
              },
            ),
            if (app.showTestBuildsSwitch)
              SwitchListTile(
                secondary: const Icon(Icons.science_outlined),
                title: const Text('Test builds'),
                subtitle: Text(
                  app.testBuildsOn
                      ? 'You get new versions from the dev branch as soon as they\'re built. They may be unfinished.'
                      : 'Off: you get normal releases. If you\'re on a test build now, the next normal release '
                          'installs over it.',
                  style: TextStyle(color: colors.muted, fontSize: 12.5),
                ),
                value: app.testBuildsOn,
                onChanged: app.setTestBuilds,
              ),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('Teach Assist Plus'),
              subtitle: Text(
                'Unofficial and open source (MIT). Not affiliated with YRDSB or the TeachAssist '
                'Foundation. Your login and marks only travel between this phone and TeachAssist. '
                'The app also asks GitHub whether a new version exists; nothing about you is sent. The optional '
                'AI assistant either runs on this phone (downloaded once from Hugging Face) or, with your own '
                'API key, sends your questions to the AI company you chose.',
                style: TextStyle(color: colors.muted, fontSize: 12.5, height: 1.4),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Future<bool> _confirmSignOut(BuildContext context) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Sign out?'),
            content: const Text('Your password, session and saved marks will be removed from this phone.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _editServer(BuildContext context, AppSettings s) async {
    final controller = TextEditingController(text: s.serverUrl);
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('TeachAssist server'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Only change this if your board uses a different TeachAssist address.',
                  style: TextStyle(fontSize: 13)),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: 'Address', errorText: error),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, AppSettings.defaultServerUrl),
              child: const Text('Reset'),
            ),
            TextButton(
              onPressed: () {
                final v = AppSettings.normaliseServerUrl(controller.text);
                if (v == null) {
                  setState(() => error = 'Enter an https:// address');
                } else {
                  Navigator.pop(ctx, v);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (result != null && context.mounted) {
      await AppScope.read(context).updateSettings(s.copyWith(serverUrl: result));
    }
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 8),
              child: Text(title.toUpperCase(),
                  style: TextStyle(
                    color: AppColors.of(context).muted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                  )),
            ),
            SoftCard(padding: const EdgeInsets.symmetric(vertical: 6), child: Column(children: children)),
          ],
        ),
      );
}

/// Shows whether Android lets background checks run on time, and offers to
/// fix it.
class _BackgroundTile extends StatefulWidget {
  const _BackgroundTile();

  @override
  State<_BackgroundTile> createState() => _BackgroundTileState();
}

class _BackgroundTileState extends State<_BackgroundTile> with WidgetsBindingObserver {
  bool? _ok;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final ok = await AppScope.read(context).system.backgroundUnrestricted();
    if (mounted) setState(() => _ok = ok);
  }

  @override
  Widget build(BuildContext context) {
    final ok = _ok;
    return ListTile(
      leading: Icon(ok == true ? Icons.battery_charging_full_rounded : Icons.battery_alert_rounded,
          color: ok == true ? Palette.success : Palette.coral),
      title: const Text('Background checks'),
      subtitle: Text(ok == null
          ? 'Checking…'
          : ok
              ? 'Allowed to run on time'
              : 'Android may delay checks until you open the app. Tap to allow.'),
      onTap: ok == false ? () => AppScope.read(context).system.requestBackgroundUnrestricted() : null,
    );
  }
}

/// "You have version 1.5.0 (build 42)". Tapping it 7 times shows the
/// "Test builds" switch (it's always there on test builds).
class _VersionText extends StatefulWidget {
  const _VersionText({required this.app});
  final AppController app;

  @override
  State<_VersionText> createState() => _VersionTextState();
}

class _VersionTextState extends State<_VersionText> {
  int _taps = 0;

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final text = app.appVersion == null
        ? 'Version unknown'
        : 'You have version ${app.appVersion} (${AppController.isTestBuildApp ? 'test build' : 'build'} ${app.appBuild})';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: app.showTestBuildsSwitch
          ? null
          : () {
              if (++_taps < 7) return;
              app.updateSettings(app.settings.copyWith(testBuilds: false));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('"Test builds" is now in Settings → About.')),
              );
            },
      child: Text(text),
    );
  }
}
