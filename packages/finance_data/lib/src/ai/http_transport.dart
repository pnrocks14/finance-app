import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:finance_core/finance_core.dart';

/// Sends an AI request over HTTPS with `dart:io`. Times out after a minute.
Future<AiHttpResponse> sendOverHttp(AiHttpRequest request) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.postUrl(request.url);
    request.headers.forEach(req.headers.set);
    req.add(utf8.encode(request.body));
    final res = await req.close().timeout(const Duration(seconds: 60));
    final body = await res.transform(utf8.decoder).join();
    return AiHttpResponse(res.statusCode, body);
  } on Object {
    // Never include the request or the error text: they can hold the key.
    throw const AiException(AiFailure.network);
  } finally {
    client.close(force: true);
  }
}
