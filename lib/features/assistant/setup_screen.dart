/// The guided setup for the AI assistant: own API key, or the free
/// on-device model (with a check of the phone and the download size first).
library;

import 'package:flutter/services.dart' show Clipboard;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app.dart';
import '../../app/theme.dart';
import '../../app/widgets.dart';
import '../../assistant/assistant_controller.dart';
import '../../assistant/backends.dart';
import '../../assistant/device_check.dart';
import '../../assistant/providers.dart';
import 'chat_screen.dart';

enum SetupStep { intro, haveKey, keyOrLocal, device, download, provider, key, model, done }

/// Opens the setup. Returns true when the assistant was turned on.
Future<bool> openAssistantSetup(BuildContext context, {bool fromOnboarding = false, bool openChatWhenDone = false}) async {
  final done = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => AssistantSetupScreen(fromOnboarding: fromOnboarding, openChatWhenDone: openChatWhenDone),
    ),
  );
  return done ?? false;
}

class AssistantSetupScreen extends StatefulWidget {
  const AssistantSetupScreen({
    super.key,
    this.fromOnboarding = false,
    this.openChatWhenDone = false,
    this.initialStep,
    this.initialProvider,
  });

  final bool fromOnboarding;
  final bool openChatWhenDone;

  /// For previews/tests.
  final SetupStep? initialStep;
  final AiProvider? initialProvider;

  @override
  State<AssistantSetupScreen> createState() => _AssistantSetupScreenState();
}

class _AssistantSetupScreenState extends State<AssistantSetupScreen> {
  late final List<SetupStep> _trail;
  bool _noKey = false;

  // On-device
  bool _checking = false;
  bool _checked = false;
  DeviceInfo? _device;
  LocalTier? _tier;

  /// Basic mode (no AI) picked instead of the on-device AI.
  bool? _basic;
  final Map<LocalTier, bool> _installed = {};

  // Own key
  AiProvider? _provider;
  final _key = TextEditingController();
  final _url = TextEditingController();
  final _typedModel = TextEditingController();
  final _filter = TextEditingController();
  bool _showKey = false;
  List<String> _models = const [];
  String? _model;
  bool _working = false;
  String? _cloudError;

  AssistantController get _assistant => AppScope.read(context).assistant!;

  @override
  void initState() {
    super.initState();
    final assistant = AppScope.read(context).assistant;
    final start = widget.initialStep ??
        (assistant != null && assistant.downloading ? SetupStep.download : SetupStep.intro);
    _trail = [start];
    _provider = widget.initialProvider;
    if (start == SetupStep.device) _checkDevice();
  }

  @override
  void dispose() {
    _key.dispose();
    _url.dispose();
    _typedModel.dispose();
    _filter.dispose();
    super.dispose();
  }

  SetupStep get _step => _trail.last;

  void _go(SetupStep s) {
    setState(() {
      _trail.add(s);
      _cloudError = null;
    });
    if (s == SetupStep.device && !_checked) _checkDevice();
  }

  void _back() {
    if (_trail.length > 1 && _step != SetupStep.done) {
      setState(() => _trail.removeLast());
    } else {
      Navigator.of(context).pop(_step == SetupStep.done);
    }
  }

  void _finish() {
    if (widget.openChatWhenDone) {
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const AssistantChatScreen()));
    } else {
      Navigator.of(context).pop(true);
    }
  }

  // -------------------------------------------------------------------------
  // On-device
  // -------------------------------------------------------------------------

  Future<void> _checkDevice() async {
    setState(() => _checking = true);
    final app = AppScope.read(context);
    final info = await app.system.deviceInfo();
    for (final t in LocalTier.values) {
      try {
        _installed[t] = await app.assistant!.local.isInstalled(t);
      } catch (_) {
        _installed[t] = false;
      }
    }
    if (!mounted) return;
    setState(() {
      _device = info;
      // Basic mode when the on-device AI won't run well here.
      _basic ??= info != null && checkDevice(info).verdict == Verdict.unsupported;
      _checking = false;
      _checked = true;
    });
  }

  Future<void> _useBasic() async {
    await _assistant.useBasic();
    _go(SetupStep.done);
  }

  Future<void> _download(LocalTier tier) async {
    if (_installed[tier] ?? false) {
      if (await _assistant.useLocal(tier)) _go(SetupStep.done);
      return;
    }
    _go(SetupStep.download);
    // The page moves on by itself when the controller reports it finished.
    await _assistant.downloadLocal(tier);
  }

  // -------------------------------------------------------------------------
  // Own key
  // -------------------------------------------------------------------------

  String? get _baseUrl => _provider!.isCustom ? _url.text.trim() : _provider!.baseUrl;

  Future<void> _loadModels() async {
    final p = _provider!;
    if (p.isCustom && !(Uri.tryParse(_url.text.trim())?.hasScheme ?? false)) {
      setState(() => _cloudError = 'Enter the service address, starting with https://');
      return;
    }
    if (p.api == ProviderApi.anthropic) {
      setState(() {
        _models = [for (final m in p.models) m.id];
        _model = p.defaultModel;
      });
      _go(SetupStep.model);
      return;
    }
    final previous = AppScope.read(context).settings.aiModel;
    setState(() {
      _working = true;
      _cloudError = null;
    });
    try {
      final ids = usableModels(
        p,
        await OpenAiCompatibleBackend.listModels(
          provider: p,
          baseUrl: _baseUrl!,
          apiKey: _key.text.trim(),
          client: _assistant.httpClient,
        ),
      );
      if (!mounted) return;
      _models = ids;
      _model = ids.contains(previous) ? previous : suggestedModel(p, ids);
      _typedModel.clear();
      _filter.clear();
      _go(SetupStep.model);
    } on AssistantException catch (e) {
      // A rejected key stops here; anything else, let them type a model.
      if (e.message.contains('API key')) {
        setState(() => _cloudError = e.message);
      } else {
        _models = const [];
        _model = null;
        _go(SetupStep.model);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _connect() async {
    final model = _typedModel.text.trim().isNotEmpty ? _typedModel.text.trim() : _model;
    if (model == null || model.isEmpty) {
      setState(() => _cloudError = 'Pick a model or type its name.');
      return;
    }
    setState(() {
      _working = true;
      _cloudError = null;
    });
    try {
      final p = _provider!;
      await _assistant.testCloud(provider: p, key: _key.text.trim(), model: model, baseUrl: _baseUrl);
      await _assistant.useCloud(provider: p, key: _key.text.trim(), model: model, baseUrl: p.isCustom ? _baseUrl : null);
      _go(SetupStep.done);
    } on AssistantException catch (e) {
      setState(() => _cloudError = e.message);
    } catch (e) {
      setState(() => _cloudError = 'That didn\'t work: $e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final assistant = AppScope.of(context).assistant!;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: _trail.length > 1 && _step != SetupStep.done ? 'Back' : 'Close',
            icon: Icon(_trail.length > 1 && _step != SetupStep.done ? Icons.arrow_back_rounded : Icons.close_rounded),
            onPressed: _back,
          ),
          title: const Text('AI assistant'),
        ),
        body: SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: assistant,
            builder: (context, _) => AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
                  child: child,
                ),
              ),
              child: KeyedSubtree(key: ValueKey(_step), child: _page(assistant)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _page(AssistantController assistant) => switch (_step) {
        SetupStep.intro => _intro(),
        SetupStep.haveKey => _haveKey(),
        SetupStep.keyOrLocal => _keyOrLocal(),
        SetupStep.device => _devicePage(),
        SetupStep.download => _downloadPage(assistant),
        SetupStep.provider => _providerPage(),
        SetupStep.key => _keyPage(),
        SetupStep.model => _modelPage(),
        SetupStep.done => _donePage(assistant),
      };

  Widget _intro() => GuidePage(
        icon: Icons.auto_awesome_rounded,
        title: 'Meet your AI assistant',
        body: 'Ask about your marks in plain words. It looks up your courses and does the math, '
            'so the numbers come from your real marks.',
        content: const Column(
          children: [
            GuidePoint(Icons.trending_up_rounded, 'What-ifs',
                '"How much could my next test pull up my math mark?"'),
            GuidePoint(Icons.flag_outlined, 'Finals and goals', '"What do I need on the English exam to keep an 85?"'),
            GuidePoint(Icons.psychology_alt_outlined, 'Remembers what you tell it',
                'Say "my chem tests are usually worth 20%" and it keeps that in mind next time. '
                    'You can see and delete what it remembers.'),
            GuidePoint(Icons.balance_rounded, 'Honest about what it can\'t know',
                'When a teacher weighs tests unevenly, it asks you instead of guessing.'),
          ],
        ),
        actions: [
          FilledButton(onPressed: () => _go(SetupStep.haveKey), child: const Text('Get started')),
          if (widget.fromOnboarding)
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Not now')),
        ],
      );

  Widget _haveKey() => GuidePage(
        icon: Icons.key_rounded,
        title: 'Do you have an API key?',
        body: 'Some people already have a key from an AI company. If you don\'t, that\'s completely fine.',
        content: Column(
          children: [
            ChoiceCard(
              icon: Icons.key_rounded,
              title: 'Yes, I have an API key',
              text: 'From Anthropic (Claude), OpenRouter, Google, OpenAI, Groq or another service.',
              onTap: () {
                _noKey = false;
                _go(SetupStep.keyOrLocal);
              },
            ),
            ChoiceCard(
              icon: Icons.help_outline_rounded,
              title: 'No, or I don\'t know what that is',
              text: 'No problem. You can use a free AI that runs right on your phone.',
              onTap: () {
                _noKey = true;
                _go(SetupStep.device);
              },
            ),
          ],
        ),
        actions: const [],
      );

  Widget _keyOrLocal() => GuidePage(
        icon: Icons.alt_route_rounded,
        title: 'Which one do you want?',
        body: 'You can switch later in Settings.',
        content: Column(
          children: [
            ChoiceCard(
              icon: Icons.key_rounded,
              title: 'Use my API key',
              text: 'Smarter answers and nothing to download, but it needs internet. Your questions, and the '
                  'marks needed to answer them, are sent to the AI company you choose.',
              onTap: () => _go(SetupStep.provider),
            ),
            ChoiceCard(
              icon: Icons.phone_android_rounded,
              title: 'Use it free on this phone',
              text: 'Private: nothing leaves your phone. The on-device AI (a one-time '
                  '${gb(tierInfo[LocalTier.standard]!.sizeBytes)} download), or Basic mode with no download.',
              onTap: () => _go(SetupStep.device),
            ),
          ],
        ),
        actions: const [],
      );

  Widget _devicePage() {
    final colors = AppColors.of(context);
    final device = _device;
    const tier = LocalTier.standard;
    final info = tierInfo[tier]!;
    final verdict = device == null ? null : checkDevice(device);
    final unsupported = verdict?.verdict == Verdict.unsupported;
    final installed = _installed[tier] ?? false;
    final basic = _basic ?? false;

    final aiBadge = switch (verdict?.verdict) {
      Verdict.unsupported => ('Won\'t run here', Palette.coral),
      Verdict.mayBeSlow => ('May be slow', Palette.goldDeep),
      Verdict.recommended => ('Recommended', Palette.success),
      null => null,
    };

    return GuidePage(
      icon: Icons.phone_android_rounded,
      title: 'Free, on your phone',
      body: 'Two free options. Neither sends anything you ask anywhere.',
      content: _checking
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: Column(children: [CircularProgressIndicator(), SizedBox(height: 14), Text('Checking your phone…')])),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_noKey) ...[
                  const _WhatIsAKey(),
                  const SizedBox(height: 16),
                ],
                ChoiceCard(
                  icon: Icons.auto_awesome_rounded,
                  title: 'On-device AI · ${gb(info.sizeBytes)}',
                  text: 'Understands any question about your marks and explains things. Works offline. '
                      '(${info.modelName})${installed ? '\nAlready downloaded.' : ''}',
                  badge: aiBadge?.$1,
                  badgeColor: aiBadge?.$2,
                  selected: !basic,
                  onTap: () => setState(() => _basic = false),
                ),
                ChoiceCard(
                  icon: Icons.calculate_outlined,
                  title: 'Basic · no download',
                  text: 'No AI. The app answers what-ifs, final exam marks, goals and weights itself, exactly. '
                      'It can\'t chat or answer other questions.',
                  badge: unsupported ? 'Recommended' : null,
                  selected: basic,
                  onTap: () => setState(() => _basic = true),
                ),
                if (!basic) ...[
                  const SizedBox(height: 6),
                  Text('Your phone', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  if (verdict == null)
                    Text(
                      'Couldn\'t check this phone. The on-device AI needs Android 11 or newer, a 64-bit processor, '
                      'and about ${gb(info.minRamBytes + 400000000)} of RAM.',
                      style: TextStyle(color: colors.muted, fontSize: 13),
                    )
                  else
                    for (final c in verdict.checks) _CheckRow(c),
                  const SizedBox(height: 14),
                  if (unsupported)
                    Text(
                      'Sorry, this phone can\'t run the on-device AI. Basic mode works on any phone, or you can use '
                      'an API key (some services have free tiers).',
                      style: TextStyle(color: colors.muted, fontSize: 13),
                    )
                  else if (!installed)
                    SoftCard(
                      color: colors.softFill,
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.download_rounded, color: Palette.coral),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text.rich(
                              TextSpan(children: [
                                TextSpan(
                                  text: 'Download size: ${gb(info.sizeBytes)}\n',
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                TextSpan(
                                  text: 'It\'s free. Use Wi-Fi if you can: on mobile data this uses '
                                      '${gb(info.sizeBytes)} of your plan. It takes the same space on your phone '
                                      'and you can delete it any time in Settings.',
                                  style: TextStyle(color: colors.muted, fontSize: 12.5, height: 1.4),
                                ),
                              ]),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
      actions: [
        if (!_checking)
          FilledButton(
            onPressed: basic
                ? _useBasic
                : unsupported
                    ? null
                    : () => _download(tier),
            child: Text(basic
                ? 'Use Basic mode'
                : unsupported
                    ? 'Not available on this phone'
                    : installed
                        ? 'Turn it on'
                        : 'Download (${gb(info.sizeBytes)})'),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_noKey || unsupported)
              Flexible(
                child: TextButton(
                  onPressed: () => _go(SetupStep.provider),
                  child: const Text('Use an API key instead'),
                ),
              ),
            if (widget.fromOnboarding || _noKey)
              Flexible(
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Not now'),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _downloadPage(AssistantController a) {
    final colors = AppColors.of(context);
    final tier = a.downloadingTier ?? _tier ?? a.localTier;
    final info = tierInfo[tier]!;
    final percent = a.downloadPercent;
    if (!a.downloading && a.downloadFinished) {
      // Finished while this screen was open (possibly reopened mid-download).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _step == SetupStep.download) _go(SetupStep.done);
      });
    }
    final failed = !a.downloading && a.downloadError != null;
    final cancelled = !a.downloading && !failed;
    return GuidePage(
      icon: Icons.download_rounded,
      title: failed
          ? 'The download stopped'
          : cancelled
              ? 'Download cancelled'
              : 'Downloading ${info.modelName}',
      body: failed
          ? a.downloadError
          : cancelled
              ? 'Nothing was kept. You can start again whenever you like.'
              : 'Keep the app open until it finishes. You can leave this screen; the download keeps going and '
                  'the assistant turns on by itself when it\'s done.',
      content: a.downloading
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${percent ?? 0}%', style: Theme.of(context).textTheme.displaySmall),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: (percent ?? 0) / 100,
                    minHeight: 10,
                    backgroundColor: colors.track,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${gb(info.sizeBytes * (percent ?? 0) / 100)} of ${gb(info.sizeBytes)}',
                  style: TextStyle(color: colors.muted, fontSize: 13),
                ),
              ],
            )
          : null,
      actions: [
        if (a.downloading) ...[
          OutlinedButton(onPressed: a.cancelDownload, child: const Text('Cancel download')),
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep using the app')),
        ] else ...[
          FilledButton(onPressed: () => _download(tier), child: const Text('Try again')),
          TextButton(onPressed: _back, child: const Text('Back')),
        ],
      ],
    );
  }

  Widget _providerPage() => GuidePage(
        icon: Icons.hub_outlined,
        title: 'Who is your key from?',
        content: Column(
          children: [
            for (final p in aiProviders)
              ChoiceCard(
                icon: p.isCustom ? Icons.settings_ethernet_rounded : Icons.key_rounded,
                title: p.name,
                text: p.blurb,
                badge: p.freeTier ? 'Free tier' : null,
                onTap: () {
                  if (_provider?.id != p.id) _key.clear();
                  _provider = p;
                  _go(SetupStep.key);
                },
              ),
          ],
        ),
        actions: const [],
      );

  Widget _keyPage() {
    final p = _provider!;
    final colors = AppColors.of(context);
    final ready = _key.text.trim().isNotEmpty && (!p.isCustom || _url.text.trim().isNotEmpty);
    return GuidePage(
      icon: Icons.key_rounded,
      title: 'Paste your ${p.isCustom ? '' : '${p.name} '}key',
      body: 'Your key is encrypted on this phone and only ever sent to ${p.isCustom ? 'the address you enter' : p.name}.',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (p.isCustom) ...[
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Service address',
                hintText: 'https://example.com/v1',
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _key,
            obscureText: !_showKey,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'API key',
              errorText: _cloudError,
              errorMaxLines: 3,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: _showKey ? 'Hide' : 'Show',
                    icon: Icon(_showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    onPressed: () => setState(() => _showKey = !_showKey),
                  ),
                  IconButton(
                    tooltip: 'Paste',
                    icon: const Icon(Icons.content_paste_rounded),
                    onPressed: () async {
                      final data = await Clipboard.getData('text/plain');
                      final t = data?.text?.trim();
                      if (t != null && t.isNotEmpty) setState(() => _key.text = t);
                    },
                  ),
                ],
              ),
            ),
          ),
          if (p.keyUrl.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text('Don\'t have it handy?', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Sign in to ${p.name}, create a key, copy it, then come back and paste it here.'
              '${p.api == ProviderApi.anthropic ? ' Claude is paid per use from credit on your Anthropic account.' : ''}',
              style: TextStyle(color: colors.muted, fontSize: 13, height: 1.4),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => launchUrl(Uri.parse(p.keyUrl), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text('Get a key from ${p.name}'),
              ),
            ),
          ],
        ],
      ),
      actions: [
        FilledButton(
          onPressed: ready && !_working ? _loadModels : null,
          child: _working
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              : const Text('Next'),
        ),
      ],
    );
  }

  Widget _modelPage() {
    final p = _provider!;
    final colors = AppColors.of(context);
    final filter = _filter.text.trim().toLowerCase();
    final shown = [
      for (final id in _models)
        if (filter.isEmpty || id.toLowerCase().contains(filter)) id,
    ];
    String label(String id) => p.models.where((m) => m.id == id).map((m) => m.label).firstOrNull ?? id;
    String? note(String id) => p.models.where((m) => m.id == id).map((m) => m.note).firstOrNull;

    return GuidePage(
      icon: Icons.tune_rounded,
      title: 'Pick a model',
      body: switch (p.id) {
        'anthropic' => 'Opus is the smartest; Haiku is the cheapest. Opus is a good default.',
        'openrouter' => 'These are OpenRouter\'s free models that can use the app\'s tools to read your marks. '
            'Free models have daily limits.',
        _ when _models.isEmpty => 'Couldn\'t get the list of models. Type the name of the model to use.',
        _ => 'Pick the model to use. Bigger models answer better; smaller ones are faster and cheaper.',
      },
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_models.length > 12) ...[
            TextField(
              controller: _filter,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search models'),
            ),
            const SizedBox(height: 10),
          ],
          if (shown.isNotEmpty)
            SoftCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  for (final id in shown)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        _model == id && _typedModel.text.trim().isEmpty
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: Palette.coral,
                      ),
                      title: Text(label(id), style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: note(id) == null ? null : Text(note(id)!),
                      onTap: () => setState(() {
                        _model = id;
                        _typedModel.clear();
                      }),
                    ),
                ],
              ),
            ),
          if (p.api != ProviderApi.anthropic) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _typedModel,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: _models.isEmpty ? 'Model name' : 'Or type a model name',
                hintText: _models.isEmpty ? 'e.g. the model id from your provider' : null,
              ),
            ),
          ],
          if (_cloudError != null) ...[
            const SizedBox(height: 12),
            Text(_cloudError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13)),
          ],
          const SizedBox(height: 12),
          Text(
            'We\'ll send a tiny test message to check everything works.',
            style: TextStyle(color: colors.muted, fontSize: 12.5),
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: _working ? null : _connect,
          child: _working
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              : const Text('Connect'),
        ),
      ],
    );
  }

  Widget _donePage(AssistantController a) {
    final colors = AppColors.of(context);
    return GuidePage(
      icon: Icons.check_circle_outline_rounded,
      title: 'Your assistant is ready',
      body: a.isBasic
          ? 'Basic mode is on. Ask what-ifs, final exam marks, goals or weights, and the app works them out from '
              'your marks. You can switch to the on-device AI or an API key any time in Settings.'
          : a.isLocal
              ? 'It runs on this phone (${a.description.split(',').first}). The first answer takes a few seconds '
                  'while it loads.'
              : 'It uses ${a.description}. Your key is stored encrypted on this phone.',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Try asking', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 10),
          for (final q in const [
            'How much could my next test pull up my average?',
            'What do I need on my final to get an 85?',
            'Which course is pulling my average down?',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const Icon(Icons.chat_bubble_outline_rounded, size: 18, color: Palette.coral),
                  const SizedBox(width: 10),
                  Expanded(child: Text(q, style: TextStyle(color: colors.muted))),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'You can turn it off or remove it any time in Settings → AI assistant.',
            style: TextStyle(color: colors.muted, fontSize: 12.5),
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: _finish,
          child: Text(widget.openChatWhenDone ? 'Start chatting' : 'Continue'),
        ),
      ],
    );
  }
}

class _WhatIsAKey extends StatelessWidget {
  const _WhatIsAKey();

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SoftCard(
      color: colors.softFill,
      padding: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: const Icon(Icons.help_outline_rounded, color: Palette.coral),
          title: const Text('What\'s an API key?', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          children: [
            Text(
              'AI companies like Anthropic, Google and OpenAI let apps use their AI through an "API key": a long '
              'password tied to your account with them. Using it is usually paid (some have free tiers). '
              'You don\'t need one here: the free on-device AI works without any account. If you get a key '
              'later, you can switch in Settings.',
              style: TextStyle(color: colors.muted, fontSize: 13, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow(this.check);
  final DeviceCheck check;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (icon, color) = switch (check.level) {
      CheckLevel.ok => (Icons.check_circle_rounded, Palette.success),
      CheckLevel.warn => (Icons.error_outline_rounded, Palette.goldDeep),
      CheckLevel.fail => (Icons.cancel_rounded, Theme.of(context).colorScheme.error),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '${check.label}  ', style: const TextStyle(fontWeight: FontWeight.w600)),
                TextSpan(text: check.detail, style: TextStyle(color: colors.muted)),
              ]),
              style: const TextStyle(fontSize: 13.5, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
