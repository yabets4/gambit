/// The PC's API server for paired phones (shelf). Port of the hub's auth rules (`security.py`):
///
/// - A call is *local* only when it comes from loopback, names a loopback host in `Host`, and did
///   not pass through a proxy. A web page that rebinds its own domain to 127.0.0.1 still sends its
///   own name in `Host`, so it is not local.
/// - Local calls that change something must send `X-Gambit-Client`. Browsers cannot add that
///   header to a cross-site request without a CORS preflight, which this server never allows, so
///   other websites cannot trigger syncs, shutdowns or settings changes.
/// - Every other call needs a device token (`X-Hub-Token`), except ping and the pairing claim.
///
/// The server listens on loopback only unless the user allows phones (`lan: true`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'api.dart';
import 'api_error.dart';
import 'pairing.dart';

const clientHeader = 'x-gambit-client';
const tokenHeader = 'x-hub-token';
const _localHosts = {'127.0.0.1', '::1', 'localhost'};
const _safeMethods = {'GET', 'HEAD', 'OPTIONS'};
const _proxyHeaders = ['x-forwarded-for', 'forwarded', 'x-real-ip'];
const _publicPaths = {'/api/ping', '/api/pair/claim'};
const maxBodyBytes = 4 << 20;

/// '127.0.0.1:8765' -> '127.0.0.1', '[::1]:8765' -> '::1', 'Example.com' -> 'example.com'.
String hostName(String hostHeader) {
  final h = hostHeader.trim().toLowerCase();
  if (h.startsWith('[')) return h.contains(']') ? h.substring(1, h.indexOf(']')) : h;
  return ':'.allMatches(h).length == 1 ? h.substring(0, h.lastIndexOf(':')) : h;
}

bool isLocalCall(String clientIp, Map<String, String> headers) {
  if (!_localHosts.contains(clientIp)) return false;
  if (_proxyHeaders.any((h) => (headers[h] ?? '').isNotEmpty)) return false;
  return _localHosts.contains(hostName(headers['host'] ?? ''));
}

/// This PC's LAN addresses, for the pairing screen.
Future<List<String>> lanAddresses() async {
  final out = <String>{};
  try {
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.isLinkLocal) out.add(a.address);
      }
    }
  } on SocketException {
    // no network
  }
  return out.toList()..sort();
}

class HubServer {
  HubServer(this.api, this.pairing, {this.port = 8765});

  final GambitApi api;
  final PairingService pairing;
  final int port;
  HttpServer? _server;

  bool get running => _server != null;

  /// Listen on loopback, or on every interface when [lan] (phones allowed).
  Future<void> start({bool lan = false}) async {
    await stop();
    _server = await shelf_io.serve(handle, lan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4, port);
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<Response> handle(Request req) async {
    final info = req.context['shelf.io.connection_info'] as HttpConnectionInfo?;
    final ip = info?.remoteAddress.address ?? '';
    final local = isLocalCall(ip, req.headers);
    final path = '/${req.url.path}';
    if (local) {
      if (!_safeMethods.contains(req.method) && (req.headers[clientHeader] ?? '').isEmpty) {
        return _json(403, {'detail': 'missing X-Gambit-Client header'});
      }
    } else if (!_publicPaths.contains(path) && !pairing.check(req.headers[tokenHeader])) {
      return _json(401, {'detail': 'missing or wrong X-Hub-Token'});
    }
    if (path == '/api/tools/run') {
      // the coding agents' sandbox scripts: this PC only, with the secret written into the sandbox
      final token = api.coach?.toolToken;
      if (!local || token == null || req.headers['x-tool-token'] != token) return _json(403, {'detail': 'not allowed'});
    }
    if ((req.contentLength ?? 0) > maxBodyBytes) return _json(413, {'detail': 'request too large'});
    Object? body;
    final raw = await req.readAsString();
    if (raw.length > maxBodyBytes) return _json(413, {'detail': 'request too large'});
    if (raw.isNotEmpty) {
      try {
        body = jsonDecode(raw);
      } on FormatException {
        return _json(422, {'detail': 'body is not JSON'});
      }
    }
    try {
      return _json(200, await api.handle(req.method, path, query: req.url.queryParameters, body: body, local: local, client: ip));
    } on ApiError catch (e) {
      return _json(e.status, {'detail': e.detail});
    } catch (e) {
      return _json(500, {'detail': '$e'});
    }
  }

  static Response _json(int status, Object? body) =>
      Response(status, body: jsonEncode(body), headers: {'content-type': 'application/json; charset=utf-8'});
}
