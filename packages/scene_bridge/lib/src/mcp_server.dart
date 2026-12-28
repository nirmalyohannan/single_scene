import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'security.dart';

const _versions = ['2025-06-18', '2025-03-26', '2024-11-05'];

typedef ToolCaller = Future<Map<String, Object?>> Function(
  String name,
  Map<String, Object?> args,
);

/// Access to the project for one AI turn.
class McpGrant {
  McpGrant(this.tools, this.call, {this.instructions});
  final List<Object?> tools;
  final String? instructions;

  /// Returns an MCP tool result.
  final ToolCaller call;
}

/// A minimal MCP server (Streamable HTTP), reachable from this computer only.
class McpServer {
  McpServer._(this._http) {
    _http.listen(_handle);
  }

  static const _maxBody = 4 * 1024 * 1024;

  final HttpServer _http;
  final _grants = <String, McpGrant>{};

  static Future<McpServer> start() async =>
      McpServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  Uri get url => Uri.parse('http://127.0.0.1:${_http.port}/mcp');

  /// Returns a token that works until [revoke].
  String grant(McpGrant grant) {
    final token = newSecret();
    _grants[token] = grant;
    return token;
  }

  void revoke(String token) => _grants.remove(token);

  Future<void> close() => _http.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final grant = _authorize(request);
      if (request.uri.path != '/mcp') {
        response.statusCode = HttpStatus.notFound;
      } else if (grant == null) {
        response.statusCode = HttpStatus.unauthorized;
      } else if (request.method != 'POST') {
        response.statusCode = HttpStatus.methodNotAllowed;
      } else {
        final body = await _readBody(request);
        final reply = body == null ? null : await answerMcp(body, grant);
        if (reply == null) {
          response.statusCode = body == null
              ? HttpStatus.badRequest
              : HttpStatus.accepted;
        } else {
          response.headers.contentType = ContentType.json;
          response.write(jsonEncode({'jsonrpc': '2.0', ...reply}));
        }
      }
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
    }
    await response.close().catchError((_) {});
  }

  McpGrant? _authorize(HttpRequest request) {
    // Browsers always send Origin; no web page may use this server.
    if (request.headers.value('origin') != null) return null;
    final header = request.headers.value('authorization') ?? '';
    if (!header.startsWith('Bearer ')) return null;
    final token = header.substring(7);
    for (final entry in _grants.entries) {
      if (sameSecret(entry.key, token)) return entry.value;
    }
    return null;
  }

  static Future<Map<String, Object?>?> _readBody(HttpRequest request) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request) {
      bytes.add(chunk);
      if (bytes.length > _maxBody) return null;
    }
    try {
      final json = jsonDecode(utf8.decode(bytes.takeBytes()));
      return json is Map ? json.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }
}

/// Answers one MCP message, without the "jsonrpc" field. Returns null for
/// notifications, which get no reply.
Future<Map<String, Object?>?> answerMcp(
  Map<String, Object?> message,
  McpGrant grant,
) async {
  final id = message['id'];
  if (id == null) return null;
  final params = message['params'];
  final args = params is Map ? params : const {};
  switch (message['method']) {
    case 'initialize':
      final asked = args['protocolVersion'];
      return {
        'id': id,
        'result': {
          'protocolVersion': _versions.contains(asked)
              ? asked
              : _versions.first,
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': 'single-scene', 'version': '0.0.1'},
          'instructions': ?grant.instructions,
        },
      };
    case 'ping':
      return {'id': id, 'result': <String, Object?>{}};
    case 'tools/list':
      return {
        'id': id,
        'result': {'tools': grant.tools},
      };
    case 'tools/call':
      final name = args['name'];
      final input = args['arguments'] ?? const <String, Object?>{};
      if (name is! String || input is! Map) {
        return {
          'id': id,
          'error': {'code': -32602, 'message': 'Invalid tool call'},
        };
      }
      return {
        'id': id,
        'result': await grant.call(name, input.cast<String, Object?>()),
      };
    default:
      return {
        'id': id,
        'error': {'code': -32601, 'message': 'Unknown method'},
      };
  }
}
