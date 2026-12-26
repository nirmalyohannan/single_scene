import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'instructions.dart';
import 'mcp_server.dart';
import 'provider.dart';
import 'security.dart';
import 'youtube.dart';

class _Turn {
  _Turn(this.id);
  final String id;
  StreamSubscription<AgentEvent>? work;
  void Function()? revoke;
  var finished = false;
}

/// Links one phone to the AI tools on this computer.
///
/// A turn keeps running while the phone is disconnected. Events and tool calls
/// the phone missed are sent again when it returns.
class Bridge {
  Bridge._(
    this._identity,
    this._server,
    this._mcp,
    this._providers,
    this._youtube,
  ) {
    _server.listen(_onRequest);
  }

  static const _maxEvents = 20000;

  final Identity _identity;
  final HttpServer _server;
  final McpServer _mcp;
  final Map<String, AgentProvider> _providers;
  final YouTubeOnComputer _youtube;

  /// Changes on restart, so the phone knows when old turns are gone.
  final String instance = newSecret();

  /// How long an AI tool call waits for a disconnected phone.
  Duration phoneTimeout = const Duration(minutes: 2);

  final _events = <Map<String, Object?>>[];
  final _calls = <String, Completer<Map<String, Object?>>>{};
  final _openCalls = <String, Map<String, Object?>>{};
  final _seenTurns = <String>{};
  WebSocket? _phone;
  List<Object?> _tools = const [];
  _Turn? _turn;
  var _seq = 0;

  static Future<Bridge> start({
    required Identity identity,
    required List<AgentProvider> providers,
    YouTubeOnComputer? youtube,
    Object address = '0.0.0.0',
    int port = 47800,
  }) async {
    final available = <String, AgentProvider>{
      for (final p in providers)
        if (await p.isInstalled()) p.id: p,
    };
    return Bridge._(
      identity,
      await HttpServer.bindSecure(address, port, identity.securityContext),
      await McpServer.start(),
      available,
      youtube ?? YouTubeOnComputer(Directory('${identity.dir.path}/youtube')),
    );
  }

  int get port => _server.port;
  Iterable<AgentProvider> get providers => _providers.values;

  Future<void> close() async {
    await _turn?.work?.cancel();
    await _phone?.close();
    await _server.close(force: true);
    await _mcp.close();
  }

  Future<void> _onRequest(HttpRequest request) async {
    final auth = request.headers.value('authorization') ?? '';
    if (!sameSecret(auth, 'Bearer ${_identity.token}')) {
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
      return;
    }
    if (request.uri.path.startsWith('/youtube/')) return _onYouTube(request);
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    socket.pingInterval = const Duration(seconds: 15);
    socket.listen(
      (data) {
        try {
          _onMessage(
            socket,
            (jsonDecode(data as String) as Map).cast<String, Object?>(),
          );
        } catch (_) {
          socket.close(WebSocketStatus.protocolError);
        }
      },
      onError: (_) {},
      onDone: () {
        if (_phone == socket) _phone = null;
      },
    );
  }

  /// `/youtube/search?q=` answers with JSON lines, `/youtube/sound?id=` with
  /// the file.
  Future<void> _onYouTube(HttpRequest request) async {
    final response = request.response;
    final query = request.uri.queryParameters;
    File? file;
    try {
      switch (request.uri.path) {
        case '/youtube/search':
          final found = await _youtube.search(query['q'] ?? '');
          response
            ..headers.contentType = ContentType(
              'text',
              'plain',
              charset: 'utf-8',
            )
            ..write(found);
        case '/youtube/sound':
          file = await _youtube.download(query['id'] ?? '');
          response
            ..contentLength = file.lengthSync()
            ..headers.set('x-file-name', file.uri.pathSegments.last);
          await response.addStream(file.openRead());
        default:
          response.statusCode = HttpStatus.notFound;
      }
    } on YouTubeProblem catch (e) {
      response
        ..statusCode = HttpStatus.badGateway
        ..headers.contentType = ContentType('text', 'plain', charset: 'utf-8')
        ..write(e.message);
    } catch (_) {
      // The phone is gone.
    } finally {
      file?.parent.deleteSync(recursive: true);
      await response.close().catchError((Object _) {});
    }
  }

  void _onMessage(WebSocket socket, Map<String, Object?> m) {
    if (m['t'] == 'hello') return _onHello(socket, m);
    if (socket != _phone) return;
    switch (m['t']) {
      case 'prompt':
        _startTurn(m);
      case 'stop':
        final turn = _turn;
        if (turn != null && turn.id == m['turnId']) {
          turn.work?.cancel();
          _finish(turn, error: 'Stopped');
        }
      case 'toolResult':
        _openCalls.remove(m['id']);
        _calls
            .remove(m['id'])
            ?.complete((m['result'] as Map).cast<String, Object?>());
    }
  }

  void _onHello(WebSocket socket, Map<String, Object?> m) {
    _phone?.close();
    _phone = socket;
    _tools = m['tools'] as List;
    _sendTo(socket, {
      't': 'ready',
      'instance': instance,
      'activeTurn': _turn?.id,
      'providers': [
        for (final p in _providers.values) {'id': p.id, 'label': p.label},
      ],
    });
    final last = m['instance'] == instance ? m['lastSeq'] as int : 0;
    for (final e in _events) {
      if ((e['seq'] as int) > last) _sendTo(socket, e);
    }
    for (final call in _openCalls.values) {
      _sendTo(socket, call);
    }
  }

  void _startTurn(Map<String, Object?> m) {
    final turn = _Turn(m['turnId'] as String);
    if (!_seenTurns.add(turn.id)) return; // Sent again after a reconnect.
    final provider = _providers[m['provider']];
    if (provider == null || _turn != null) {
      _emit(turn.id, {
        'kind': 'done',
        'error': provider == null
            ? 'That AI tool is not installed on the computer'
            : 'Another request is still running',
      });
      return;
    }
    _turn = turn;
    final token = _mcp.grant(
      McpGrant(_tools, (name, args) => _callPhone(turn, name, args)),
    );
    final workDir = Directory('${_identity.dir.path}/work')
      ..createSync(recursive: true);
    turn.work = provider
        .run(
          AgentRequest(
            prompt: m['text'] as String,
            instructions:
                '$aiInstructions\n'
                'The phone shows your answer as plain text, so use no Markdown.',
            mcpUrl: _mcp.url,
            mcpToken: token,
            workDir: workDir,
            sessionId: m['sessionId'] as String?,
          ),
        )
        .listen(
          (event) => _emit(turn.id, switch (event) {
            AgentText(:final text) => {'kind': 'text', 'text': text},
            AgentSession(:final id) => {'kind': 'session', 'id': id},
          }),
          onError: (Object e) => _finish(turn, error: '$e'),
          onDone: () => _finish(turn),
        );
    turn.revoke = () => _mcp.revoke(token);
  }

  void _finish(_Turn turn, {String? error}) {
    if (turn.finished) return;
    turn.finished = true;
    turn.revoke?.call();
    if (_turn == turn) _turn = null;
    for (final id in _openCalls.keys.toList()) {
      _openCalls.remove(id);
      _calls.remove(id)?.complete(_failure('The request ended'));
    }
    _emit(turn.id, {'kind': 'done', 'error': ?error});
  }

  Future<Map<String, Object?>> _callPhone(
    _Turn turn,
    String name,
    Map<String, Object?> args,
  ) {
    if (turn.finished) return Future.value(_failure('The request ended'));
    final id = newSecret();
    final call = {
      't': 'toolCall',
      'id': id,
      'turnId': turn.id,
      'name': name,
      'args': args,
    };
    final reply = _calls[id] = Completer();
    _openCalls[id] = call;
    final phone = _phone;
    if (phone != null) _sendTo(phone, call);
    return reply.future.timeout(
      phoneTimeout,
      onTimeout: () {
        _calls.remove(id);
        _openCalls.remove(id);
        return _failure(
          'The phone did not answer. The edit may or may not have been made.',
        );
      },
    );
  }

  static Map<String, Object?> _failure(String text) => {
    'isError': true,
    'content': [
      {'type': 'text', 'text': text},
    ],
  };

  void _emit(String turnId, Map<String, Object?> event) {
    final message = {'t': 'event', 'seq': ++_seq, 'turnId': turnId, ...event};
    _events.add(message);
    if (_events.length > _maxEvents) _events.removeAt(0);
    final phone = _phone;
    if (phone != null) _sendTo(phone, message);
  }

  /// Anything not sent here is sent again when the phone reconnects.
  static void _sendTo(WebSocket socket, Map<String, Object?> message) {
    try {
      socket.add(jsonEncode(message));
    } on StateError {
      // The socket is closing. WebSocket.readyState does not show this.
    }
  }
}
