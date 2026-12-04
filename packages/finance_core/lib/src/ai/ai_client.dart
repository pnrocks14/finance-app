import 'dart:convert';

/// One HTTP request to an AI provider. `finance_data` sends it; this
/// package only builds it and reads the answer.
final class AiHttpRequest {
  const AiHttpRequest({
    required this.url,
    required this.headers,
    required this.body,
  });

  final Uri url;
  final Map<String, String> headers;
  final String body;
}

final class AiHttpResponse {
  const AiHttpResponse(this.status, this.body);

  final int status;
  final String body;
}

/// Sends one request. Throws [AiException] with [AiFailure.network] when
/// the provider can't be reached.
typedef AiTransport = Future<AiHttpResponse> Function(AiHttpRequest request);

/// Why a request didn't work. Never carries what was sent or received.
enum AiFailure {
  /// No key saved.
  noKey,

  /// The provider rejected the key.
  badKey,

  /// Too many requests, or the account is out of credit.
  rateLimited,

  /// The provider is busy or down.
  unavailable,

  /// No connection, or it timed out.
  network,

  /// The model declined to answer.
  refused,

  /// The answer was cut off or wasn't in the expected shape.
  badReply,
}

final class AiException implements Exception {
  const AiException(this.failure);

  final AiFailure failure;

  /// Worth trying the backup key for.
  bool get tryBackup => switch (failure) {
    AiFailure.badKey ||
    AiFailure.rateLimited ||
    AiFailure.unavailable ||
    AiFailure.network => true,
    _ => false,
  };

  @override
  String toString() => 'AiException(${failure.name})';
}

/// A structured answer.
final class AiReply {
  const AiReply({
    required this.json,
    required this.provider,
    required this.model,
    required this.inputTokens,
    required this.outputTokens,
  });

  final Map<String, Object?> json;
  final String provider;
  final String model;
  final int inputTokens;
  final int outputTokens;

  int get tokens => inputTokens + outputTokens;
}

/// What any AI provider adapter offers: one question in, one JSON object
/// matching [schema] out.
abstract interface class AiProvider {
  /// Short id stored with requests and proposals, e.g. `anthropic`.
  String get id;
  String get model;

  Future<AiReply> askJson({
    required String apiKey,
    required String system,
    required String prompt,
    required Map<String, Object?> schema,
    int maxTokens,
  });
}

/// Claude, through the Messages API over plain HTTPS (there is no Dart SDK).
class AnthropicProvider implements AiProvider {
  AnthropicProvider(this._send, {this.model = defaultModel});

  static const defaultModel = 'claude-opus-5-5';
  static final endpoint = Uri.parse('https://api.anthropic.com/v1/messages');
  static const apiVersion = '2026-10-21';

  final AiTransport _send;

  @override
  String get id => 'anthropic';

  @override
  final String model;

  /// The request body, without the key.
  Map<String, Object?> body({
    required String system,
    required String prompt,
    required Map<String, Object?> schema,
    int maxTokens = 4000,
  }) => {
    'model': model,
    'max_tokens': maxTokens,
    'system': system,
    'messages': [
      {'role': 'user', 'content': prompt},
    ],
    'output_config': {
      'effort': 'low',
      'format': {'type': 'json_schema', 'schema': schema},
    },
  };

  @override
  Future<AiReply> askJson({
    required String apiKey,
    required String system,
    required String prompt,
    required Map<String, Object?> schema,
    int maxTokens = 4000,
  }) async {
    final res = await _send(
      AiHttpRequest(
        url: endpoint,
        headers: {
          'x-api-key': apiKey,
          'anthropic-version': apiVersion,
          'content-type': 'application/json',
        },
        body: jsonEncode(
          body(
            system: system,
            prompt: prompt,
            schema: schema,
            maxTokens: maxTokens,
          ),
        ),
      ),
    );
    return readReply(res);
  }

  AiReply readReply(AiHttpResponse res) {
    switch (res.status) {
      case 200:
        break;
      case 401 || 403:
        throw const AiException(AiFailure.badKey);
      case 402 || 429:
        throw const AiException(AiFailure.rateLimited);
      case >= 500:
        throw const AiException(AiFailure.unavailable);
      default:
        throw const AiException(AiFailure.badReply);
    }
    final Map<String, Object?> data;
    try {
      data = jsonDecode(res.body) as Map<String, Object?>;
    } on FormatException {
      throw const AiException(AiFailure.badReply);
    }
    final stop = data['stop_reason'];
    if (stop == 'refusal') throw const AiException(AiFailure.refused);
    if (stop == 'max_tokens') throw const AiException(AiFailure.badReply);
    final text = [
      for (final b
          in (data['content'] as List? ?? const [])
              .cast<Map<String, Object?>>())
        if (b['type'] == 'text') b['text'] as String,
    ].join();
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const AiException(AiFailure.badReply);
    }
    if (json is! Map<String, Object?>) {
      throw const AiException(AiFailure.badReply);
    }
    final usage = data['usage'] as Map? ?? const {};
    return AiReply(
      json: json,
      provider: id,
      model: data['model'] as String? ?? model,
      inputTokens: usage['input_tokens'] as int? ?? 0,
      outputTokens: usage['output_tokens'] as int? ?? 0,
    );
  }
}

/// Tries the primary key, then the backup when the primary is refused,
/// rate limited or unreachable.
Future<AiReply> askWithKeys(
  AiProvider provider, {
  required List<String> keys,
  required String system,
  required String prompt,
  required Map<String, Object?> schema,
  int maxTokens = 4000,
}) async {
  final usable = [
    for (final k in keys)
      if (k.trim().isNotEmpty) k.trim(),
  ];
  if (usable.isEmpty) throw const AiException(AiFailure.noKey);
  AiException? last;
  for (final key in usable) {
    try {
      return await provider.askJson(
        apiKey: key,
        system: system,
        prompt: prompt,
        schema: schema,
        maxTokens: maxTokens,
      );
    } on AiException catch (e) {
      last = e;
      if (!e.tryBackup) rethrow;
    }
  }
  throw last!;
}
