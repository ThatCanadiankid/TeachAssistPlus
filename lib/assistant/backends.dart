/// Assistant backends: an interface plus the two cloud implementations.
/// The on-device one lives in `local_model.dart`.
///
/// Every backend runs the same loop: send the question with the tool list,
/// run any tool calls through the [Toolbox], send the results back, repeat
/// until the model answers in words (or [maxToolRounds] is reached).
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'providers.dart';
import 'toolbox.dart';

class ChatTurn {
  const ChatTurn({required this.fromUser, required this.text});
  final bool fromUser;
  final String text;
}

class AssistantReply {
  const AssistantReply(this.text, this.steps);
  final String text;

  /// What the assistant looked at, for the chat screen.
  final List<String> steps;
}

class AssistantException implements Exception {
  const AssistantException(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef ToolRunner = Future<ToolOutcome> Function(String name, Map<String, Object?> args);

/// Enough rounds for "look up the course, then try two weights".
const maxToolRounds = 6;

abstract class AssistantBackend {
  String get label;

  /// Whether the model calls the app's tools itself. Small models don't:
  /// they get a short prompt and the app's results as plain sentences.
  bool get usesTools => true;

  Future<AssistantReply> respond({
    required String system,
    required List<ChatTurn> history,
    required String message,
    required ToolRunner runTool,
    void Function(String step)? onStep,
  });

  Future<void> close() async {}
}

Map<String, Object?> _decode(http.Response res) {
  try {
    return (jsonDecode(utf8.decode(res.bodyBytes)) as Map).cast<String, Object?>();
  } catch (_) {
    return const {};
  }
}

String? _errorMessage(Map<String, Object?> body) {
  final e = body['error'];
  if (e is Map) return e['message'] as String?;
  if (e is String) return e;
  return null;
}

/// Turns HTTP failures into messages a student can act on.
AssistantException _httpError(String provider, http.Response res) {
  final detail = _errorMessage(_decode(res));
  return AssistantException(switch (res.statusCode) {
    401 || 403 => '$provider didn\'t accept the API key. Check it in Settings → AI assistant.',
    402 => '$provider says the account is out of credit.',
    404 => '$provider couldn\'t find that model. Pick another one in Settings → AI assistant.',
    429 => '$provider says you\'ve hit its usage limit for now. Try again later.',
    >= 500 => '$provider is having trouble right now. Try again in a minute.',
    _ => '$provider returned an error${detail == null ? '' : ': $detail'}',
  });
}

Future<http.Response> _post(http.Client client, Uri url, Map<String, String> headers, Object body) async {
  try {
    return await client
        .post(url, headers: {'content-type': 'application/json', ...headers}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 180));
  } on TimeoutException {
    throw const AssistantException('The AI took too long to answer. Try again.');
  } catch (e) {
    throw const AssistantException('Couldn\'t reach the AI service. Check your internet connection.');
  }
}

// ---------------------------------------------------------------------------
// Claude, through Anthropic's Messages API
// ---------------------------------------------------------------------------

class AnthropicBackend extends AssistantBackend {
  AnthropicBackend({required this.apiKey, required this.model, this.thinkHarder = false, http.Client? client})
      : _http = client ?? http.Client();

  final String apiKey;
  final String model;

  /// More effort (Claude always thinks; effort sets how much).
  final bool thinkHarder;
  final http.Client _http;

  static final _url = Uri.parse('https://api.anthropic.com/v1/messages');

  /// Server-side refusal fallbacks are available on these models.
  bool get _fallbacks => model == 'claude-opus-5-5' || model == 'claude-sonnet-5-5';

  @override
  String get label => anthropicProvider.models.firstWhere((m) => m.id == model,
      orElse: () => AiModelChoice(model, model, '')).label;

  @override
  Future<AssistantReply> respond({
    required String system,
    required List<ChatTurn> history,
    required String message,
    required ToolRunner runTool,
    void Function(String step)? onStep,
  }) async {
    final messages = <Map<String, Object?>>[
      for (final t in history) {'role': t.fromUser ? 'user' : 'assistant', 'content': t.text},
      {'role': 'user', 'content': message},
    ];
    final steps = <String>[];

    for (var round = 0; round <= maxToolRounds; round++) {
      final res = await _post(
        _http,
        _url,
        {
          'x-api-key': apiKey,
          'anthropic-version': '2026-10-21',
          if (_fallbacks) 'anthropic-beta': 'server-side-fallback-2026-07-01',
        },
        {
          'model': model,
          'max_tokens': 16000,
          'system': system,
          'messages': messages,
          'tools': [
            for (final t in toolSpecs) {'name': t.name, 'description': t.description, 'input_schema': t.parameters},
          ],
          'output_config': {'effort': thinkHarder ? 'high' : 'medium'},
          if (_fallbacks) 'fallbacks': 'default',
        },
      );
      if (res.statusCode != 200) throw _httpError('Anthropic', res);
      final body = _decode(res);
      final content = (body['content'] as List? ?? const []).cast<Map>();
      final stop = body['stop_reason'] as String?;

      String text() => [
            for (final b in content)
              if (b['type'] == 'text') b['text'] as String,
          ].join('\n').trim();

      if (stop == 'refusal') {
        return AssistantReply('Sorry, I can\'t help with that one.', steps);
      }
      if (stop != 'tool_use') {
        final t = text();
        if (t.isEmpty) throw const AssistantException('The AI sent an empty answer. Try asking again.');
        return AssistantReply(stop == 'max_tokens' ? '$t…' : t, steps);
      }
      if (round == maxToolRounds) break;

      // Keep the assistant turn exactly as returned (thinking and fallback
      // blocks included), then answer every tool call in one user turn.
      messages.add({'role': 'assistant', 'content': content});
      final results = <Map<String, Object?>>[];
      for (final b in content) {
        if (b['type'] != 'tool_use') continue;
        final outcome = await runTool(b['name'] as String, (b['input'] as Map? ?? const {}).cast<String, Object?>());
        if (outcome.step.isNotEmpty) {
          steps.add(outcome.step);
          onStep?.call(outcome.step);
        }
        results.add({
          'type': 'tool_result',
          'tool_use_id': b['id'],
          'content': jsonEncode(outcome.result),
          if (outcome.isError) 'is_error': true,
        });
      }
      messages.add({'role': 'user', 'content': results});
    }
    throw const AssistantException('The AI went in circles looking things up. Try asking more simply.');
  }

  @override
  Future<void> close() async => _http.close();
}

// ---------------------------------------------------------------------------
// OpenRouter, Gemini, Groq, OpenAI and others (OpenAI-compatible APIs)
// ---------------------------------------------------------------------------

class OpenAiCompatibleBackend extends AssistantBackend {
  OpenAiCompatibleBackend({
    required this.providerName,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    this.thinkHarder = false,
    http.Client? client,
  }) : _http = client ?? http.Client();

  final String providerName;
  final String baseUrl;
  final String apiKey;
  final String model;

  /// Ask reasoning models to think more. Models that don't take the
  /// setting reject it; then it's dropped and the request sent again.
  final bool thinkHarder;
  final http.Client _http;

  bool _sendReasoning = true;
  String _maxTokensKey = 'max_tokens';

  Map<String, Object?> get _options => {
        _maxTokensKey: thinkHarder ? 4000 : 2000,
        if (thinkHarder && _sendReasoning)
          ...(baseUrl.contains('openrouter.ai')
              ? {
                  'reasoning': {'effort': 'high'},
                }
              : {'reasoning_effort': 'high'}),
      };

  /// Sends one request, adjusting for models that reject an option.
  Future<http.Response> _complete(Uri url, Map<String, Object?> body) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final res = await _post(_http, url, _headers, {...body, ..._options});
      if (res.statusCode != 400) return res;
      final detail = (_errorMessage(_decode(res)) ?? '').toLowerCase();
      if (thinkHarder && _sendReasoning && detail.contains('reason')) {
        _sendReasoning = false;
      } else if (_maxTokensKey == 'max_tokens' && detail.contains('max_tokens')) {
        _maxTokensKey = 'max_completion_tokens';
      } else {
        return res;
      }
    }
    return _post(_http, url, _headers, {...body, ..._options});
  }

  @override
  String get label => model;

  Map<String, String> get _headers => {
        'authorization': 'Bearer $apiKey',
        // OpenRouter shows these in its dashboard; harmless elsewhere.
        'x-title': 'Teach Assist Plus',
      };

  @override
  Future<AssistantReply> respond({
    required String system,
    required List<ChatTurn> history,
    required String message,
    required ToolRunner runTool,
    void Function(String step)? onStep,
  }) async {
    final messages = <Map<String, Object?>>[
      {'role': 'system', 'content': system},
      for (final t in history) {'role': t.fromUser ? 'user' : 'assistant', 'content': t.text},
      {'role': 'user', 'content': message},
    ];
    final steps = <String>[];
    final url = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions');

    for (var round = 0; round <= maxToolRounds; round++) {
      final res = await _complete(url, {
        'model': model,
        'messages': messages,
        'tools': [
          for (final t in toolSpecs)
            {
              'type': 'function',
              'function': {'name': t.name, 'description': t.description, 'parameters': t.parameters},
            },
        ],
        'tool_choice': 'auto',
      });
      if (res.statusCode != 200) throw _httpError(providerName, res);
      final body = _decode(res);
      final choices = body['choices'] as List?;
      if (choices == null || choices.isEmpty) {
        throw AssistantException(_errorMessage(body) ?? '$providerName sent an empty answer. Try again.');
      }
      final msg = ((choices.first as Map)['message'] as Map? ?? const {}).cast<String, Object?>();
      final calls = (msg['tool_calls'] as List? ?? const []).cast<Map>();
      final text = (msg['content'] is String ? msg['content'] as String : '').trim();

      if (calls.isEmpty) {
        if (text.isEmpty) throw AssistantException('$providerName sent an empty answer. Try again.');
        return AssistantReply(text, steps);
      }
      if (round == maxToolRounds) break;

      messages.add({'role': 'assistant', 'content': msg['content'], 'tool_calls': calls});
      for (final call in calls) {
        final fn = (call['function'] as Map? ?? const {}).cast<String, Object?>();
        Map<String, Object?> args;
        try {
          final raw = fn['arguments'];
          args = raw is String && raw.isNotEmpty
              ? (jsonDecode(raw) as Map).cast<String, Object?>()
              : raw is Map
                  ? raw.cast<String, Object?>()
                  : <String, Object?>{};
        } catch (_) {
          args = const {};
        }
        final outcome = await runTool('${fn['name']}', args);
        if (outcome.step.isNotEmpty) {
          steps.add(outcome.step);
          onStep?.call(outcome.step);
        }
        messages.add({'role': 'tool', 'tool_call_id': call['id'], 'content': jsonEncode(outcome.result)});
      }
    }
    throw const AssistantException('The AI went in circles looking things up. Try asking more simply.');
  }

  /// Model ids the provider offers. For OpenRouter, only the free ones that
  /// support tools (its model list is public).
  static Future<List<String>> listModels({
    required AiProvider provider,
    required String baseUrl,
    required String apiKey,
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    try {
      final root = baseUrl.replaceAll(RegExp(r'/+$'), '');
      final res = await c
          .get(Uri.parse('$root/models'), headers: {'authorization': 'Bearer $apiKey'})
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw _httpError(provider.name, res);
      final data = (_decode(res)['data'] as List? ?? const []).cast<Map>();
      final ids = <String>[];
      for (final m in data) {
        final id = '${m['id']}'.replaceFirst('models/', '');
        if (provider.id == 'openrouter') {
          final pricing = (m['pricing'] as Map?) ?? const {};
          final params = (m['supported_parameters'] as List?) ?? const [];
          final free = '${pricing['prompt']}' == '0' && '${pricing['completion']}' == '0';
          if (!free || !params.contains('tools')) continue;
        }
        ids.add(id);
      }
      ids.sort();
      return ids;
    } on AssistantException {
      rethrow;
    } catch (_) {
      throw AssistantException('Couldn\'t get the model list from ${provider.name}.');
    } finally {
      if (client == null) c.close();
    }
  }

  @override
  Future<void> close() async => _http.close();
}
