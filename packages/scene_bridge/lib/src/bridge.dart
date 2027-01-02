import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'activity.dart';
import 'ai_tool.dart';
import 'instructions.dart';
import 'mcp_server.dart';
import 'phone_client.dart' show desktopProvider;
import 'provider.dart';
import 'security.dart';
import 'sessions.dart';
import 'youtube.dart';

part 'phone_link.dart';

/// Links phones to the AI tools on this computer. Each works on its own.
class Bridge {
  Bridge._(
    this._identity,
    this._server,
    this._mcp,
    this._known,
    this._providers,
    this._youtube,
  ) {
    _server.listen(_onRequest);
    unawaited(_loadModels());
    _clearLeftovers();
    unawaited(_cleanUp());
    _daily = Timer.periodic(const Duration(days: 1), (_) => _cleanUp());
  }

  final Identity _identity;
  final HttpServer _server;
  final McpServer _mcp;
  final List<AgentProvider> _known;

  /// Those that are installed.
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
  Duration phoneTimeout = const Duration(minutes: 10);

  /// By the phone's id.
  final _links = <String, _PhoneLink>{};
  late final _activity = Activity(File('${_identity.dir.path}/activity.json'));

  /// Called when [status] changed.
  void Function()? onChange;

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
      providers,
      available,
      youtube ?? YouTubeOnComputer(Directory('${identity.dir.path}/youtube')),
    );
  }

  /// What the computer's app shows.
  Map<String, Object?> status() => {
    'port': port,
    'devices': [
      for (final MapEntry(key: id, value: device) in _activity.devices.entries)
        {'id': id, ...device, 'connected': _links[id]?._phone != null},
    ],
    'jobs': [
      for (final link in _links.values)
        if (link._turn case final turn?)
          {...turn.facts, 'id': turn.id, 'step': turn.step},
    ],
    'tools': [
      for (final p in _known)
        if (p.id != desktopProvider)
          {
            ...(_aiTools[p.id] ??
                    AiTool(id: p.id, label: p.label, ready: false))
                .toJson(),
            'installed': _providers.containsKey(p.id),
          },
    ],
    'history': _activity.jobs.reversed.toList(),
    'limits': _activity.limits,
  };

  void _changed() => onChange?.call();

  /// Ends a request, as if the user had pressed Stop on the phone.
  void stopJob(String turnId) {
    for (final link in _links.values) {
      link._stop(turnId);
    }
  }

  /// Shuts out every phone. They have to be paired again.
  Future<void> renewPairing() async {
    await _identity.renewToken();
    for (final link in _links.values.toList()) {
      if (link._turn case final turn?) link._stop(turn.id);
      await link._phone?.close();
    }
    _activity.devices.clear();
    _changed();
  }

  /// Looks again which AI tools there are and what they offer.
  Future<void> refreshTools() => _loadModels();

  int get port => _server.port;
  Iterable<AgentProvider> get providers => _providers.values;

  /// Asks the AI tools what they offer. The phone hears about each at once.
  Future<void> _loadModels() =>
      _loading ??= Future.wait([for (final p in _known) _loadModelsOf(p)])
          .whenComplete(() {
            _loading = null;
            _loaded = DateTime.now();
          });

  Future<void> _loadModelsOf(AgentProvider p) async {
    if (!await p.isInstalled()) {
      _providers.remove(p.id);
      _aiTools.remove(p.id);
      return _changed();
    }
    _providers[p.id] = p;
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
    for (final link in _links.values) {
      link._send({'t': 'tools', 'tools': _toolsJson()});
    }
    _changed();
  }

  /// The user may have signed in, or updated a tool, since the last time.
  bool get _modelsAreOld =>
      _loaded != null &&
      (_aiTools.values.any((t) => t.problem != null) ||
          DateTime.now().difference(_loaded!) > const Duration(hours: 1));

  List<Object?> _toolsJson() => [
    for (final p in _known)
      if (_providers.containsKey(p.id))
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
      if (_links.values.any((l) => l._turn != null)) return; // In use.
      try {
        await p.tidy(_workDir);
      } on IOException {
        // Tried again on another day.
      }
    }
  }

  /// Only conversations that this bridge began.
  Future<void> _forget(String provider, String id) async {
    if (!_sessions.contains(provider, id) ||
        _links.values.any((l) => l._turn?.session == id)) {
      return;
    }
    try {
      await _providers[provider]?.forget(id, _workDir);
      _sessions.remove(provider, id);
    } on IOException {
      // Tried again on another day.
    }
  }

  Future<void> close() async {
    onChange = null;
    _daily.cancel();
    for (final link in _links.values.toList()) {
      await link._turn?.work?.cancel();
      await link._phone?.close();
    }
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
    _PhoneLink? link;
    socket.listen(
      (data) {
        try {
          final m = (jsonDecode(data as String) as Map).cast<String, Object?>();
          if (m['t'] == 'hello') {
            // Apps from before phones had ids share one.
            final id = m['device'] as String? ?? Activity.unnamed;
            link = _links[id] ??= _PhoneLink(this);
            _activity.sawDevice(id, m['deviceName'] as String? ?? 'Phone');
            link!._onHello(socket, m);
          } else {
            link?._onMessage(socket, m);
          }
        } catch (_) {
          socket.close(WebSocketStatus.protocolError);
        }
      },
      onError: (_) {},
      onDone: () {
        if (link?._phone == socket) {
          link!._phone = null;
          _changed();
        }
      },
    );
  }

  /// `/youtube/search?q=&filter=` answers with JSON lines, `/youtube/formats?id=`
  /// with JSON, `/youtube/sound?id=` and `/youtube/format?id=&format=` with a
  /// file.
  Future<void> _onYouTube(HttpRequest request) async {
    final response = request.response;
    final query = request.uri.queryParameters;
    File? file;
    try {
      switch (request.uri.path) {
        case '/youtube/search' || '/youtube/formats':
          final found = request.uri.path.endsWith('search')
              ? await _youtube.search(query['q'] ?? '', query['filter'])
              : await _youtube.formats(query['id'] ?? '');
          response
            ..headers.contentType = ContentType(
              'text',
              'plain',
              charset: 'utf-8',
            )
            ..write(found);
        case '/youtube/sound' || '/youtube/format':
          file = request.uri.path.endsWith('sound')
              ? await _youtube.download(query['id'] ?? '')
              : await _youtube.download(
                  query['id'] ?? '',
                  query['format'] ?? '',
                );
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
}
