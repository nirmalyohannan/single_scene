part of 'bridge.dart';

class _Turn {
  _Turn(this.id);
  final String id;
  final clock = Stopwatch()..start();
  StreamSubscription<AgentEvent>? work;
  void Function()? revoke;
  String? session;
  var finished = false;

  /// For the computer's app: which AI, for what, and since when.
  final facts = <String, Object?>{};

  /// The tool it used last.
  String? step;
}

/// One phone and its request.
///
/// A turn keeps running while the phone is disconnected. Events and tool calls
/// the phone missed are sent again when it returns.
class _PhoneLink {
  _PhoneLink(this._bridge);
  final Bridge _bridge;
  var name = 'Phone';

  static const _maxEvents = 20000;

  final _events = <Map<String, Object?>>[];
  final _calls = <String, Completer<Map<String, Object?>>>{};
  final _openCalls = <String, Map<String, Object?>>{};
  final _seenTurns = <String>{};
  WebSocket? _phone;
  List<Object?> _tools = const [];
  _Turn? _turn;
  var _seq = 0;

  void _send(Map<String, Object?> message) {
    final phone = _phone;
    if (phone != null) _sendTo(phone, message);
  }

  void _onMessage(WebSocket socket, Map<String, Object?> m) {
    if (socket != _phone) return;
    switch (m['t']) {
      case 'prompt':
        _startTurn(m);
      case 'stop':
        _stop(m['turnId'] as String);
      case 'forget':
        unawaited(
          _bridge._forget(m['provider'] as String, m['sessionId'] as String),
        );
      case 'toolResult':
        _openCalls.remove(m['id']);
        _calls
            .remove(m['id'])
            ?.complete((m['result'] as Map).cast<String, Object?>());
    }
  }

  void _stop(String turnId) {
    final turn = _turn;
    if (turn == null || turn.id != turnId) return;
    turn.work?.cancel();
    _finish(turn, error: 'Stopped');
  }

  void _onHello(WebSocket socket, Map<String, Object?> m) {
    _phone?.close();
    _phone = socket;
    _tools = m['tools'] as List;
    name = m['deviceName'] as String? ?? 'Phone';
    _sendTo(socket, {
      't': 'ready',
      'instance': _bridge.instance,
      'activeTurn': _turn?.id,
      'computer': Platform.localHostname.replaceFirst(RegExp(r'\.local$'), ''),
      'providers': _bridge._toolsJson(),
    });
    if (_bridge._modelsAreOld) unawaited(_bridge._loadModels());
    final last = m['instance'] == _bridge.instance ? m['lastSeq'] as int : 0;
    for (final e in _events) {
      if ((e['seq'] as int) > last) _sendTo(socket, e);
    }
    for (final call in _openCalls.values) {
      _sendTo(socket, call);
    }
    _bridge._changed();
  }

  void _startTurn(Map<String, Object?> m) {
    final turn = _Turn(m['turnId'] as String);
    if (!_seenTurns.add(turn.id)) return; // Sent again after a reconnect.
    final provider = _bridge._providers[m['provider']];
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
    final tool = _bridge._aiTools[provider.id];
    final model = tool?.models.where((x) => x.id == m['model']).firstOrNull;
    turn.facts.addAll({
      'provider': provider.id,
      'label': provider.label,
      'model': ?model?.label,
      'effort': ?m['effort'],
      'project': ?m['project'],
      'device': name,
      'started': DateTime.now().toUtc().toIso8601String(),
      'steps': 0,
    });
    final token = _bridge._mcp.grant(
      McpGrant(_tools, (name, args) => _callPhone(turn, name, args)),
    );
    _bridge._workDir.createSync(recursive: true);
    // These become words of a command, so they must not look like options.
    String? choice(String name) => switch (m[name]) {
      final String s when RegExp(r'^\w[\w.\[\]-]*$').hasMatch(s) => s,
      _ => null,
    };
    void remember(String id) {
      turn.session = id;
      if (provider.id != desktopProvider) {
        _bridge._sessions.use(provider.id, id);
      }
    }

    turn.work = provider
        .run(
          AgentRequest(
            prompt: m['text'] as String,
            instructions:
                '$aiInstructions\n'
                'The phone shows your answer as plain text, so use no Markdown.',
            mcpUrl: _bridge._mcp.url,
            mcpToken: token,
            workDir: _bridge._workDir,
            sessionId: m['sessionId'] as String?,
            model: choice('model'),
            effort: choice('effort'),
          ),
        )
        .listen(
          (event) {
            switch (event) {
              case AgentText(:final text):
                _emit(turn.id, {'kind': 'text', 'text': text});
              case AgentSession(:final id):
                remember(id);
                _emit(turn.id, {'kind': 'session', 'id': id});
              case AgentUsage(:final read, :final written):
                turn.facts.addAll({'read': read, 'written': written});
              case AgentLimits(:final windows):
                _bridge._activity.setLimits(provider.id, [
                  for (final (:label, :used, :resets) in windows)
                    {
                      'label': label,
                      'used': used,
                      'resets': ?resets?.toIso8601String(),
                    },
                ]);
                _bridge._changed();
            }
          },
          onError: (Object e) =>
              _finish(turn, error: '$e', lost: e is AgentSessionLost),
          onDone: () => _finish(turn),
        );
    turn.revoke = () => _bridge._mcp.revoke(token);
    _bridge._changed();
  }

  void _finish(_Turn turn, {String? error, bool lost = false}) {
    if (turn.finished) return;
    turn.finished = true;
    turn.revoke?.call();
    if (_turn == turn) _turn = null;
    // One that had to be asked again never began.
    if (!lost) {
      _bridge._activity.addJob({
        ...turn.facts,
        'seconds': turn.clock.elapsed.inSeconds,
        'ended': ?switch (error) {
          null => null,
          'Stopped' => 'stopped',
          _ => 'failed',
        },
      });
    }
    for (final id in _openCalls.keys.toList()) {
      _openCalls.remove(id);
      _calls.remove(id)?.complete(_failure('The request ended'));
    }
    _emit(turn.id, {'kind': 'done', 'error': ?error, if (lost) 'lost': true});
    _bridge._changed();
  }

  Future<Map<String, Object?>> _callPhone(
    _Turn turn,
    String name,
    Map<String, Object?> args,
  ) {
    if (turn.finished) return Future.value(_failure('The request ended'));
    turn
      ..step = name
      ..facts['steps'] = (turn.facts['steps']! as int) + 1;
    _bridge._changed();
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
      _bridge.phoneTimeout,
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
