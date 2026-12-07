/// An `http.Client` that serves Gambit API calls in-process, so [HubClient] works unchanged on a
/// device with no PC: the phone on its own, and the desktop app itself.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api.dart';
import 'api_error.dart';

class InProcessClient extends http.BaseClient {
  InProcessClient(this.api);

  final GambitApi api;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final raw = request is http.Request ? request.body : await request.finalize().bytesToString();
    Object? body;
    if (raw.isNotEmpty) {
      try {
        body = jsonDecode(raw);
      } on FormatException {
        return _reply(request, 422, {'detail': 'body is not JSON'});
      }
    }
    try {
      final out = await api.handle(request.method, request.url.path, query: request.url.queryParameters, body: body);
      return _reply(request, 200, out);
    } on ApiError catch (e) {
      return _reply(request, e.status, {'detail': e.detail});
    } catch (e) {
      return _reply(request, 500, {'detail': '$e'});
    }
  }

  http.StreamedResponse _reply(http.BaseRequest req, int status, Object? json) {
    final bytes = utf8.encode(jsonEncode(json));
    return http.StreamedResponse(Stream.value(bytes), status,
        request: req, contentLength: bytes.length, headers: {'content-type': 'application/json; charset=utf-8'});
  }
}
