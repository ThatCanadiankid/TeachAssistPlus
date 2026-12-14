/// Where the assistant's thinking happens: on the phone, or with an AI
/// company using the student's own API key.
library;

enum ProviderApi { anthropic, openAiCompatible }

class AiProvider {
  const AiProvider({
    required this.id,
    required this.name,
    required this.api,
    required this.baseUrl,
    required this.keyUrl,
    required this.blurb,
    this.models = const [],
    this.defaultModel,
    this.freeTier = false,
  });

  final String id;
  final String name;
  final ProviderApi api;

  /// API root, e.g. `https://openrouter.ai/api/v1`. Empty for "custom".
  final String baseUrl;

  /// Where the student creates a key.
  final String keyUrl;

  /// One line shown when choosing a provider.
  final String blurb;

  /// Suggested models (others can be typed in or fetched from the provider).
  final List<AiModelChoice> models;
  final String? defaultModel;

  /// Offers models that cost nothing (with limits).
  final bool freeTier;

  bool get isCustom => id == 'custom';
}

class AiModelChoice {
  const AiModelChoice(this.id, this.label, this.note);
  final String id;
  final String label;
  final String note;
}

const anthropicProvider = AiProvider(
  id: 'anthropic',
  name: 'Claude (Anthropic)',
  api: ProviderApi.anthropic,
  baseUrl: 'https://api.anthropic.com/v1',
  keyUrl: 'https://platform.claude.com/settings/keys',
  blurb: 'Very good at explaining. Paid per use; a question costs a fraction of a cent to a couple of cents.',
  models: [
    AiModelChoice('claude-opus-5-5', 'Claude Opus 5.5', 'Most capable'),
    AiModelChoice('claude-sonnet-5-5', 'Claude Sonnet 5.5', 'Fast and capable'),
    AiModelChoice('claude-haiku-5-5', 'Claude Haiku 5.5', 'Fastest and cheapest'),
  ],
  defaultModel: 'claude-opus-5-5',
);

const aiProviders = <AiProvider>[
  AiProvider(
    id: 'openrouter',
    name: 'OpenRouter',
    api: ProviderApi.openAiCompatible,
    baseUrl: 'https://openrouter.ai/api/v1',
    keyUrl: 'https://openrouter.ai/keys',
    blurb: 'One key for many AI models, including free ones (about 50 free questions a day).',
    freeTier: true,
  ),
  anthropicProvider,
  AiProvider(
    id: 'gemini',
    name: 'Google Gemini',
    api: ProviderApi.openAiCompatible,
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    keyUrl: 'https://aistudio.google.com/apikey',
    blurb: 'Google\'s models. Has a free tier; Google may use free-tier conversations to improve its products.',
    freeTier: true,
  ),
  AiProvider(
    id: 'groq',
    name: 'Groq',
    api: ProviderApi.openAiCompatible,
    baseUrl: 'https://api.groq.com/openai/v1',
    keyUrl: 'https://console.groq.com/keys',
    blurb: 'Very fast open models, with a free tier.',
    freeTier: true,
  ),
  AiProvider(
    id: 'openai',
    name: 'OpenAI',
    api: ProviderApi.openAiCompatible,
    baseUrl: 'https://api.openai.com/v1',
    keyUrl: 'https://platform.openai.com/api-keys',
    blurb: 'ChatGPT\'s models. Paid per use.',
  ),
  AiProvider(
    id: 'custom',
    name: 'Other (advanced)',
    api: ProviderApi.openAiCompatible,
    baseUrl: '',
    keyUrl: '',
    blurb: 'Any service with an OpenAI-compatible API, using its address.',
  ),
];

AiProvider? providerById(String? id) {
  for (final p in aiProviders) {
    if (p.id == id) return p;
  }
  return null;
}

const _notForChat = [
  'embed', 'tts', 'audio', 'realtime', 'transcribe', 'whisper', 'image', 'dall-e', 'moderation', 'guard',
  'search', 'davinci', 'babbage', 'aqa', 'imagen', 'veo', 'learnlm', 'computer-use', 'live',
];

/// Drops models from a provider's list that can't chat (speech, images,
/// embeddings and the like).
List<String> usableModels(AiProvider provider, List<String> ids) {
  if (provider.id == 'openrouter' || provider.isCustom) return ids;
  return [
    for (final id in ids)
      if (!_notForChat.any(id.toLowerCase().contains)) id,
  ];
}

/// A sensible first pick from a provider's model list: a fast, cheap,
/// current model when we can spot one.
String? suggestedModel(AiProvider provider, List<String> ids) {
  if (ids.isEmpty) return null;
  if (provider.defaultModel != null && ids.contains(provider.defaultModel)) return provider.defaultModel;
  const unstable = ['preview', 'exp', '-lite', 'nano', 'latest', 'audio'];
  final hints = switch (provider.id) {
    'gemini' => ['flash'],
    'openai' => ['mini'],
    'groq' => ['gpt-oss', 'llama'],
    _ => const <String>[],
  };
  for (final hint in hints) {
    final matches = [
      for (final id in ids)
        if (id.contains(hint) && !unstable.any(id.contains)) id,
    ]..sort();
    if (matches.isNotEmpty) return matches.last;
  }
  return ids.first;
}
