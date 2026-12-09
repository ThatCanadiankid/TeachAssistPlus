import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app.dart';
import '../app/app_controller.dart';
import '../app/theme.dart';
import '../update/installer.dart';
import '../update/updates.dart';

/// Downloads and installs [release] in place, showing progress in a sheet.
Future<void> openUpdate(BuildContext context, ReleaseInfo release) => showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: AppColors.of(context).card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => UpdateSheet(release: release),
    );

/// Fallback: let the browser download the APK, and the user opens it.
Future<void> openUpdateInBrowser(BuildContext context, ReleaseInfo release) async {
  final ok = await launchUrl(release.apkUrl, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Couldn't open the download. Try again from Settings.")),
    );
  }
}

enum _Step { starting, permission, downloading, installing, error }

class UpdateSheet extends StatefulWidget {
  const UpdateSheet({super.key, required this.release, this.installer, this.downloadDir});
  final ReleaseInfo release;
  final UpdateInstaller? installer;

  /// Where to put the download (defaults to the app's cache).
  final Future<Directory> Function()? downloadDir;

  @override
  State<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<UpdateSheet> with WidgetsBindingObserver {
  late final UpdateInstaller _installer = widget.installer ?? UpdateInstaller();
  StreamSubscription<(InstallStatus, String?)>? _sub;
  _Step _step = _Step.starting;
  double? _progress;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = _installer.statuses.listen(_onStatus);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    super.dispose();
  }

  // Coming back from the "install unknown apps" settings page.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _step == _Step.permission) _start();
  }

  Future<void> _start() async {
    if (_step != _Step.starting) {
      setState(() {
        _step = _Step.starting;
        _error = null;
      });
    }
    try {
      if (!await _installer.canInstall()) {
        if (mounted) setState(() => _step = _Step.permission);
        return;
      }
      if (!mounted) return;
      setState(() {
        _step = _Step.downloading;
        _progress = null;
      });
      final dir = await (widget.downloadDir?.call() ??
          getTemporaryDirectory().then((d) => Directory('${d.path}/updates')));
      final apk = await _installer.download(
        widget.release,
        dir,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() => _step = _Step.installing);
      await _installer.install(apk);
    } on UpdateException catch (e) {
      _fail(e.message);
    } on MissingPluginException {
      _fail("This device can't install updates from inside the app.");
    } catch (e) {
      _fail('Something went wrong: $e');
    }
  }

  void _onStatus((InstallStatus, String?) event) {
    final (status, message) = event;
    switch (status) {
      case InstallStatus.confirming:
      case InstallStatus.success:
        break;
      case InstallStatus.cancelled:
        _fail('The update was cancelled.');
      case InstallStatus.failed:
        final m = (message ?? '').toLowerCase();
        _fail(m.contains('conflict') || m.contains('signature') || m.contains('incompatible')
            ? "Android won't install this over your current copy (it was installed from a "
                'different build). Uninstall the app once and install the latest release.'
            : "Android couldn't install the update${message == null ? '' : ': $message'}.");
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _step = _Step.error;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final r = widget.release;

    Widget body;
    List<Widget> actions;
    switch (_step) {
      case _Step.starting:
        body = const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()));
        actions = const [];
      case _Step.permission:
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('One-time setup', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              'Android needs your OK before Teach Assist Plus can install its own updates. '
              'Tap "Allow", switch on "Allow from this source", then come back here.',
              style: TextStyle(color: colors.muted, height: 1.4),
            ),
          ],
        );
        actions = [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not now')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(110, 48)),
            onPressed: _installer.openInstallSettings,
            child: const Text('Allow'),
          ),
        ];
      case _Step.downloading:
        final p = _progress;
        final mb = r.size == null ? null : r.size! / (1024 * 1024);
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p == null ? 'Downloading…' : 'Downloading… ${(p * 100).round()}%',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: p, minHeight: 10, backgroundColor: colors.track),
            ),
            if (mb != null && p != null) ...[
              const SizedBox(height: 8),
              Text('${(mb * p).toStringAsFixed(1)} of ${mb.toStringAsFixed(1)} MB',
                  style: TextStyle(color: colors.muted, fontSize: 12.5)),
            ],
          ],
        );
        actions = const [];
      case _Step.installing:
        body = Row(
          children: [
            const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                'Installing… If Android asks, tap "Update". The app will close for a moment; '
                'a notification lets you jump back in.',
                style: TextStyle(color: colors.muted, height: 1.4),
              ),
            ),
          ],
        );
        actions = const [];
      case _Step.error:
        body = Text(_error ?? 'Something went wrong.', style: const TextStyle(height: 1.4));
        actions = [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              openUpdateInBrowser(context, r);
            },
            child: const Text('Use browser'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(110, 48)),
            onPressed: _start,
            child: const Text('Try again'),
          ),
        ];
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.system_update_rounded, color: Palette.coral),
                ),
                const SizedBox(width: 14),
                Expanded(child: Text('Updating to ${r.label}', style: text.titleLarge)),
              ],
            ),
            const SizedBox(height: 20),
            body,
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 20),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(width: 8), a],
              ]),
            ],
          ],
        ),
      ),
    );
  }
}

/// Wraps the signed-in screens: shows "What's new" once after an update,
/// then offers any newer release. Re-checks for updates when the app returns
/// to the foreground.
class UpdatePrompts extends StatefulWidget {
  const UpdatePrompts({super.key, required this.child});
  final Widget child;

  @override
  State<UpdatePrompts> createState() => _UpdatePromptsState();
}

class _UpdatePromptsState extends State<UpdatePrompts> with WidgetsBindingObserver {
  bool _showing = false;
  int? _promptedBuild;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) AppScope.read(context).checkForUpdates();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context); // rebuild when the controller changes
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePrompt(app));
  }

  Future<void> _maybePrompt(AppController app) async {
    if (_showing || !mounted) return;
    if (app.whatsNew.isNotEmpty) {
      _showing = true;
      await showWhatsNew(context, app.whatsNew);
      await app.dismissWhatsNew();
      _showing = false;
    }
    final update = app.availableUpdate;
    if (!mounted || update == null || !app.shouldPromptUpdate || _promptedBuild == update.build) return;
    _showing = true;
    _promptedBuild = update.build;
    final accept = await showUpdateDialog(context, update, currentVersion: app.appVersion);
    _showing = false;
    if (!mounted) return;
    if (accept) {
      await openUpdate(context, update);
    } else {
      await app.postponeUpdate();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<bool> showUpdateDialog(BuildContext context, ReleaseInfo update, {String? currentVersion}) async {
  final colors = AppColors.of(context);
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.system_update_rounded, color: Palette.coral, size: 32),
          title: Text(update.isTestBuild ? 'Test build available' : 'Update available'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  update.isTestBuild
                      ? 'Test build ${update.build} (${update.version}) from the dev branch is ready. '
                          'It may be unfinished.'
                      : currentVersion == null
                          ? 'Version ${update.version} is ready.'
                          : 'Version ${update.version} is ready (you have $currentVersion).',
                ),
                if (update.notes.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  ..._bullets(update.notes),
                ],
                const SizedBox(height: 14),
                Text(
                  'The app downloads and installs it for you. Your login and marks stay as they are.',
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(110, 44)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Update'),
            ),
          ],
        ),
      ) ??
      false;
}

Future<void> showWhatsNew(BuildContext context, List<WhatsNewEntry> entries) {
  final text = Theme.of(context).textTheme;
  final colors = AppColors.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: colors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.auto_awesome_rounded, color: Palette.coral),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text("What's new in ${entries.first.version}", style: text.titleLarge),
                ),
              ],
            ),
            const SizedBox(height: 18),
            for (final (i, e) in entries.indexed) ...[
              if (i > 0) ...[
                const SizedBox(height: 10),
                Text('Version ${e.version}', style: text.titleSmall?.copyWith(color: colors.muted)),
                const SizedBox(height: 8),
              ],
              ..._bullets(e.changes),
            ],
            const SizedBox(height: 18),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Got it')),
          ],
        ),
      ),
    ),
  );
}

List<Widget> _bullets(List<String> items) => [
      for (final item in items)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 7, right: 10),
                width: 6,
                height: 6,
                decoration: const BoxDecoration(color: Palette.coral, shape: BoxShape.circle),
              ),
              Expanded(child: Text(item, style: const TextStyle(height: 1.4))),
            ],
          ),
        ),
    ];
