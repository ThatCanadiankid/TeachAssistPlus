/// What the assistant remembers about the student, with delete buttons.
library;

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/theme.dart';
import '../../app/widgets.dart';

class AssistantMemoryScreen extends StatelessWidget {
  const AssistantMemoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final a = AppScope.of(context).assistant!;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) {
        final colors = AppColors.of(context);
        return Scaffold(
          appBar: AppBar(title: const Text('What it remembers')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            children: [
              Text(
                'When you tell the assistant something worth keeping, like "my physics tests are worth 25%" or '
                '"keep answers short", it saves a short note so it knows next time. It never saves your marks; '
                'it reads those fresh each time. ${a.isLocal ? 'Notes stay on this phone.' : 'Notes are stored on this phone and sent along with your questions to ${a.provider?.name ?? 'your AI service'}.'}',
                style: TextStyle(color: colors.muted, height: 1.45, fontSize: 13),
              ),
              const SizedBox(height: 18),
              if (a.facts.isEmpty)
                SoftCard(
                  child: Row(
                    children: [
                      Icon(Icons.psychology_alt_outlined, color: colors.muted),
                      const SizedBox(width: 12),
                      const Expanded(child: Text('Nothing yet.')),
                    ],
                  ),
                )
              else
                SoftCard(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    children: [
                      for (final f in a.facts)
                        ListTile(
                          leading: const Icon(Icons.sticky_note_2_outlined, color: Palette.coral),
                          title: Text(f.text),
                          subtitle: Text(
                            'Saved ${f.createdAt.year}-${f.createdAt.month.toString().padLeft(2, '0')}-${f.createdAt.day.toString().padLeft(2, '0')}',
                            style: TextStyle(color: colors.muted, fontSize: 12),
                          ),
                          trailing: IconButton(
                            tooltip: 'Forget this',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () => a.forgetFact(f.id),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 20),
              if (a.facts.isNotEmpty || a.entries.isNotEmpty)
                OutlinedButton.icon(
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('Forget everything (notes and conversation)'),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Forget everything?'),
                        content: const Text('Deletes every note and the whole conversation.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Forget')),
                        ],
                      ),
                    );
                    if (ok ?? false) await a.clearMemory();
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}
