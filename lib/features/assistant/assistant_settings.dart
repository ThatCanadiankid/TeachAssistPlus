/// The "AI assistant" section in Settings: set up, change, see what it
/// remembers, and turn it off (or remove everything) in one tap.
library;

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../assistant/assistant_controller.dart';
import '../../assistant/device_check.dart';
import '../../assistant/providers.dart';
import 'chat_screen.dart';
import 'memory_screen.dart';
import 'setup_screen.dart';

class AssistantSettingsTiles extends StatefulWidget {
  const AssistantSettingsTiles({super.key, required this.assistant});
  final AssistantController assistant;

  @override
  State<AssistantSettingsTiles> createState() => _AssistantSettingsTilesState();
}

class _AssistantSettingsTilesState extends State<AssistantSettingsTiles> {
  LocalTier? _leftoverModel;
  AiProvider? _leftoverKey;
  late String _seen = _state;

  AssistantController get a => widget.assistant;
  String get _state => '${a.enabled}/${a.isLocal}/${a.downloading}';

  @override
  void initState() {
    super.initState();
    a.addListener(_changed);
    _refresh();
  }

  @override
  void dispose() {
    a.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (_state != _seen) {
      _seen = _state;
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final model = await a.installedTier();
    final key = await a.savedCloud();
    if (mounted) {
      setState(() {
        _leftoverModel = model;
        _leftoverKey = key;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) {
        final colors = AppColors.of(context);
        final muted = TextStyle(color: colors.muted, fontSize: 12.5);
        return Column(
          children: [
            if (a.downloading)
              ListTile(
                leading: const Icon(Icons.download_rounded, color: Palette.coral),
                title: Text('Downloading ${tierInfo[a.downloadingTier ?? LocalTier.standard]!.modelName}…'),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: LinearProgressIndicator(
                    value: (a.downloadPercent ?? 0) / 100,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                trailing: TextButton(onPressed: a.cancelDownload, child: const Text('Cancel')),
              ),
            if (a.enabled) ...[
              ListTile(
                leading: const Icon(Icons.auto_awesome_rounded, color: Palette.coral),
                title: Text(a.description),
                subtitle: Text(
                  a.isBasic
                      ? 'What-ifs, finals, goals and weights, worked out by the app. Tap Change for an AI'
                      : a.isLocal
                      ? 'Runs on this phone; nothing you ask leaves it'
                      : 'Uses your API key (encrypted on this phone)',
                  style: muted,
                ),
                trailing: TextButton(onPressed: () => openAssistantSetup(context), child: const Text('Change')),
              ),
              if (!a.isBasic)
                SwitchListTile(
                  secondary: const Icon(Icons.psychology_rounded),
                  title: const Text('Think longer'),
                  subtitle: Text(
                    a.isLocal
                        ? 'Thinks before answering. More careful, but noticeably slower on a phone'
                        : 'More careful answers. A little slower, and uses more of your API credit',
                    style: muted,
                  ),
                  value: a.app.settings.aiThinkHarder,
                  onChanged: a.setThinkHarder,
                ),
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: const Text('Open the assistant'),
                onTap: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AssistantChatScreen())),
              ),
              if (!a.isBasic)
                ListTile(
                  leading: const Icon(Icons.psychology_alt_outlined),
                  title: const Text('What it remembers'),
                  subtitle: Text(
                    a.facts.isEmpty ? 'Nothing yet' : '${a.facts.length} note${a.facts.length == 1 ? '' : 's'}',
                    style: muted,
                  ),
                  onTap: () =>
                      Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => const AssistantMemoryScreen())),
                ),
              ListTile(
                leading: const Icon(Icons.power_settings_new_rounded, color: Palette.coral),
                title: const Text(
                  'Turn off',
                  style: TextStyle(color: Palette.coral, fontWeight: FontWeight.w600),
                ),
                subtitle: a.isBasic
                    ? null
                    : Text(
                        a.isLocal
                            ? 'You can also delete the download (${gb(tierInfo[a.localTier]!.sizeBytes)}) and everything it remembers'
                            : 'You can also delete your key and everything it remembers',
                        style: muted,
                      ),
                onTap: () => a.isBasic ? a.turnOff(removeEverything: true) : _turnOff(context),
              ),
            ] else if (!a.downloading) ...[
              ListTile(
                leading: const Icon(Icons.auto_awesome_rounded, color: Palette.coral),
                title: const Text('Set up the AI assistant'),
                subtitle: Text(
                  'Ask questions about your marks. Free on your phone, or with your own API key.',
                  style: muted,
                ),
                onTap: () => openAssistantSetup(context, openChatWhenDone: true),
              ),
              if (_leftoverModel != null) ...[
                ListTile(
                  leading: const Icon(Icons.play_circle_outline_rounded),
                  title: const Text('Turn back on'),
                  subtitle: Text('${tierInfo[_leftoverModel!]!.modelName} is still downloaded', style: muted),
                  onTap: () => a.useLocal(_leftoverModel!),
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: const Text('Delete the downloaded AI'),
                  subtitle: Text('Frees ${gb(tierInfo[_leftoverModel!]!.sizeBytes)}', style: muted),
                  onTap: () async {
                    await a.removeDownload();
                    await _refresh();
                  },
                ),
              ],
              if (_leftoverKey != null)
                ListTile(
                  leading: const Icon(Icons.play_circle_outline_rounded),
                  title: Text('Turn back on with your ${_leftoverKey!.name} key'),
                  onTap: a.resumeCloud,
                ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _turnOff(BuildContext context) async {
    final local = a.isLocal;
    final size = gb(tierInfo[a.localTier]!.sizeBytes);
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final muted = TextStyle(color: AppColors.of(ctx).muted, height: 1.4);
        return AlertDialog(
          title: const Text('Turn off the assistant?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(
                      text: 'Turn off: ',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(
                      text: local
                          ? 'hides it. The download stays, so turning it back on is instant.'
                          : 'hides it. Your key stays saved, so turning it back on is instant.',
                      style: muted,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(
                      text: 'Delete everything: ',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(
                      text: local
                          ? 'also deletes the downloaded AI (frees $size), the conversation and what it remembers.'
                          : 'also deletes your API key, the conversation and what it remembers.',
                      style: muted,
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, 'off'), child: const Text('Turn off')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              style: TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error),
              child: const Text('Delete everything'),
            ),
          ],
        );
      },
    );
    if (choice == null) return;
    await a.turnOff(removeEverything: choice == 'delete');
    await _refresh();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            choice == 'delete' ? 'The assistant is off and everything was deleted.' : 'The assistant is off.',
          ),
        ),
      );
    }
  }
}
