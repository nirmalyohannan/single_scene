import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_tool.dart';
import 'instructions.dart';
import 'mcp_server.dart';
import 'phone_client.dart' show desktopProvider;
import 'provider.dart';
import 'security.dart';
import 'sessions.dart';
import 'youtube.dart';

class _Turn {
  _Turn(this.id);
  final String id;
  StreamSubscription<AgentEvent>? work;
  void Function()? revoke;
  String? session;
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
    unawaited(_loadModels());
    _clearLeftovers();
    unawaited(_cleanUp());
    _daily = Timer.periodic(const Duration(days: 1), (_) => _cleanUp());
  }

  static const _maxEvents = 20000;

  final Identity _identity;
  final HttpServer _server;
  final McpServer _mcp;
  final Map<String, AgentProvider> _providers;
  final YouTubeOnComputer _youtube;
  final _aiTools = <String, AiTool>{};
  Future<void>? _loading;
  DateTime? _loaded;
  late final _sessions = Sessions(File('${_identity.dir.path}/sessions.json'));
  late final _workDir = Directory('${_identity.dir.path}/work');
  late final Timer _daily;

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

  /// Asks the AI tools what they offer. The phone hears about each at once.
  Future<void> _loadModels() => _loading ??=
      Future.wait([for (final p in _providers.values) _loadModelsOf(p)])
          .whenComplete(() {
            _loading = null;
            _loaded = DateTime.now();
          });

  Future<void> _loadModelsOf(AgentProvider p) async {
    var models = const <AiModel>[];
    String? problem;
    try {
      models = await p.models();
    } on AgentException catch (e) {
      problem = e.message;
    } catch (_) {
      problem = '${p.label} could not be started on the computer';
    }
    _aiTools[p.id] = AiTool(
      id: p.id,
      label: p.label,
      models: models,
      problem: problem,
    );
    final phone = _phone;
    if (phone != null) _sendTo(phone, {'t': 'tools', 'tools': _toolsJson()});
  }

  /// The user may have signed in, or updated a tool, since the last time.
  bool get _modelsAreOld =>
      _loaded != null &&
      (_aiTools.values.any((t) => t.problem != null) ||
          DateTime.now().difference(_loaded!) > const Duration(hours: 1));

  List<Object?> _toolsJson() => [
    for (final p in _providers.values)
      (_aiTools[p.id] ?? AiTool(id: p.id, label: p.label, ready: false))
          .toJson(),
  ];

  /// Deletes files left when the bridge was ended during its work.
  void _clearLeftovers() {
    _youtube.tidy();
    if (!_workDir.existsSync()) return;
    for (final file in _workDir.listSync()) {
      if (file.uri.pathSegments.last.startsWith('.mcp-')) file.deleteSync();
    }
  }

  /// Deletes old logs, and conversations not used for a long time. Both would
  /// pile up.
  Future<void> _cleanUp() async {
    for (final (provider, id) in _sessions.unusedFor(sessionLife)) {
      await _forget(provider, id);
    }
    for (final p in _providers.values) {
      if (_turn != null) return; // Its logs are in use.
      try {
        await p.tidy(_workDir);
      } on IOException {
        // Tried again on another day.
      }
    }
  }

  /// Only conversations that this bridge began.
  Future<void> _forget(String provider, String id) async {
    if (!_sessions.contains(provider, id) || _turn?.session == id) return;
    try {
      await _providers[provider]?.forget(id, _workDir);
      _sessions.remove(provider, id);
    } on IOException {
      // Tried again on another day.
    }
  }

  Future<void> close() async {
    _daily.cancel();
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
      case 'forget':
        unawaited(_forget(m['provider'] as String, m['sessionId'] as String));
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
      'computer': Platform.localHostname.replaceFirst(RegExp(r'\.local$'), ''),
      'providers': _toolsJson(),
    });
    if (_modelsAreOld) unawaited(_loadModels());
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
    _workDir.createSync(recursive: true);
    // These become words of a command, so they must not look like options.
    String? choice(String name) => switch (m[name]) {
      final String s when RegExp(r'^\w[\w.\[\]-]*$').hasMatch(s) => s,
      _ => null,
    };
    void remember(String id) {
      turn.session = id;
      if (provider.id != desktopProvider) _sessions.use(provider.id, id);
    }

    turn.work = provider
        .run(
          AgentRequest(
            prompt: m['text'] as String,
            instructions:
                '$aiInstructions\n'
                'The phone shows your answer as plain text, so use no Markdown.',
            mcpUrl: _mcp.url,
            mcpToken: token,
            workDir: _workDir,
            sessionId: m['sessionId'] as String?,
            model: choice('model'),
            effort: choice('effort'),
          ),
        )
        .listen(
          (event) {
            if (event is AgentSession) remember(event.id);
            _emit(turn.id, switch (event) {
              AgentText(:final text) => {'kind': 'text', 'text': text},
              AgentSession(:final id) => {'kind': 'session', 'id': id},
            });
          },
          onError: (Object e) =>
              _finish(turn, error: '$e', lost: e is AgentSessionLost),
          onDone: () => _finish(turn),
        );
    turn.revoke = () => _mcp.revoke(token);
  }

  void _finish(_Turn turn, {String? error, bool lost = false}) {
    if (turn.finished) return;
    turn.finished = true;
    turn.revoke?.call();
    if (_turn == turn) _turn = null;
    for (final id in _openCalls.keys.toList()) {
      _openCalls.remove(id);
      _calls.remove(id)?.complete(_failure('The request ended'));
    }
    _emit(turn.id, {'kind': 'done', 'error': ?error, if (lost) 'lost': true});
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
