import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app.dart';
import '../app/app_controller.dart';
import '../app/theme.dart';
import '../update/updates.dart';

/// Opens the new APK in the browser, which downloads it; tapping the
/// download installs the update over the current app.
Future<void> openUpdate(BuildContext context, ReleaseInfo release) async {
  final ok = await launchUrl(release.apkUrl, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Couldn't open the download. Try again from Settings.")),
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
          title: const Text('Update available'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  currentVersion == null
                      ? 'Version ${update.version} is ready.'
                      : 'Version ${update.version} is ready (you have $currentVersion).',
                ),
                if (update.notes.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  ..._bullets(update.notes),
                ],
                const SizedBox(height: 14),
                Text(
                  'Your browser will download the update. Open the download to install it; '
                  'your login and marks stay as they are.',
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
