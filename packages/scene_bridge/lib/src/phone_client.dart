import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'ai_tool.dart';

/// Whether [host] is an address that Tailscale gives (100.64.0.0/10).
bool isTailscale(String host) {
  final parts = host.split('.').map(int.tryParse).toList();
  return parts.length == 4 && parts[0] == 100 && (parts[1] ?? 0) & 0xc0 == 64;
}

/// What the QR code on the computer contains.
class Pairing {
  const Pairing({
    required this.hosts,
    required this.port,
    required this.token,
    required this.fingerprint,
  });

  final List<String> hosts;
  final int port;
  final String token;

  /// SHA-256 of the computer's certificate.
  final String fingerprint;

  String encode() => Uri(
    scheme: 'singlescene',
    host: 'pair',
    queryParameters: {
      'h': hosts.join(','),
      'p': '$port',
      't': token,
      'f': fingerprint,
    },
  ).toString();

  /// Trusts exactly the certificate from the QR code, nothing else.
  HttpClient newClient() => HttpClient(context: SecurityContext())
    ..connectionTimeout = const Duration(seconds: 5)
    ..badCertificateCallback = (cert, _, _) =>
        '${sha256.convert(cert.der)}' == fingerprint;

  /// Asks the computer for something, at the first address that answers.
  /// Closing [client] cancels it.
  Future<HttpClientResponse> get(HttpClient client, Uri what) async {
    Object? problem;
    for (final host in hosts) {
      try {
        final request = await client.getUrl(
          what.replace(scheme: 'https', host: host, port: port),
        );
        request.headers.set('Authorization', 'Bearer $token');
        return await request.close();
      } on IOException catch (e) {
        problem = e;
      }
    }
    throw problem!;
  }

  factory Pairing.decode(String text) {
    final uri = Uri.tryParse(text);
    final q = uri?.queryParameters ?? const {};
    final port = int.tryParse(q['p'] ?? '');
    final hosts = (q['h'] ?? '').split(',').where((h) => h.isNotEmpty).toList();
    final token = q['t'];
    final fingerprint = q['f'];
    if (uri?.scheme != 'singlescene' ||
        port == null ||
        hosts.isEmpty ||
        token == null ||
        fingerprint == null) {
      throw const FormatException('This is not a Single Scene pairing code');
    }
    return Pairing(
      hosts: hosts,
      port: port,
      token: token,
      fingerprint: fingerprint,
    );
  }
}

/// The provider that stands for AI apps on the computer. Its request goes on
/// until it is stopped, and the prompts are typed in those apps.
const desktopProvider = 'desktop';

sealed class BridgeEvent {}

class BridgeStatus extends BridgeEvent {
  BridgeStatus({
    required this.connected,
    this.computer = '',
    this.providers = const {},
  });
  final bool connected;

  /// The computer's name.
  final String computer;

  /// The AI tools found on the computer, by id.
  final Map<String, AiTool> providers;
}

class TurnText extends BridgeEvent {
  TurnText(this.turnId, this.text);
  final String turnId;
  final String text;
}

class TurnSession extends BridgeEvent {
  TurnSession(this.turnId, this.sessionId);
  final String turnId;
  final String sessionId;
}

class TurnTool extends BridgeEvent {
  TurnTool(this.turnId, this.name, {required this.ok});
  final String turnId;
  final String name;
  final bool ok;
}

/// What a request cost so far, in US dollars.
class TurnCost extends BridgeEvent {
  TurnCost(this.turnId, this.dollars);
  final String turnId;
  final double dollars;
}

class TurnDone extends BridgeEvent {
  TurnDone(this.turnId, this.error, {this.sessionLost = false});
  final String turnId;
  final String? error;

  /// Whether it failed only because the computer no longer has the
  /// conversation. Nothing was done then.
  final bool sessionLost;
}

/// Runs a tool on the project and returns MCP content, or throws.
typedef PhoneToolRunner = FutureOr<List<Map<String, Object?>>> Function(
  String name,
  Map<String, Object?> args, {
  required String turnId,
  required String callId,
});

/// Keeps a connection to the bridge and reconnects when it drops.
class PhoneClient {
  PhoneClient({
    required this.pairing,
    required this.tools,
    required this.runTool,
    this.deviceId,
    this.deviceName,
  });

  /// So that the computer can tell its phones apart, and name them.
  final String? deviceId;
  final String? deviceName;

  final Pairing pairing;
  final List<Map<String, Object?>> tools;
  final PhoneToolRunner runTool;

  final _events = StreamController<BridgeEvent>.broadcast();
  final _waiting = <String, Map<String, Object?>>{};
  WebSocket? _socket;
  Completer<void> _wake = Completer();
  String? _instance;
  var _computer = '';
  var _lastSeq = 0;
  var _running = false;

  Stream<BridgeEvent> get events => _events.stream;
  bool get connected => _socket != null;

  void start() {
    if (_running) return;
    _running = true;
    unawaited(_loop());
  }

  Future<void> close() async {
    _running = false;
    if (!_wake.isCompleted) _wake.complete();
    await _socket?.close();
    await _events.close();
  }

  /// Breaks the connection the way a network failure would.
  Future<void> dropConnectionForTest() async => _socket?.close();

  /// Tries again now, for example when the network changed.
  void retryNow() {
    if (!_wake.isCompleted) _wake.complete();
  }

  void prompt({
    required String turnId,
    required String provider,
    required String text,
    String? sessionId,
    String? model,
    String? effort,
    String? project,
  }) {
    final message = {
      't': 'prompt',
      'turnId': turnId,
      'provider': provider,
      'text': text,
      'sessionId': ?sessionId,
      'model': ?model,
      'effort': ?effort,
      'project': ?project,
    };
    _waiting[turnId] = message;
    _send(message);
  }

  void stop(String turnId) {
    final message = {'t': 'stop', 'turnId': turnId};
    // Replaces the prompt, so a lost connection does not start it again.
    if (_waiting.containsKey(turnId)) _waiting[turnId] = message;
    _send(message);
  }

  /// Deletes what the computer keeps of a conversation. While disconnected it
  /// does nothing, and the computer deletes it after [sessionLife].
  void forget(String provider, String sessionId) =>
      _send({'t': 'forget', 'provider': provider, 'sessionId': sessionId});

  /// Does nothing while disconnected; the bridge asks again after reconnecting.
  void _send(Map<String, Object?> message) {
    try {
      _socket?.add(jsonEncode(message));
    } on StateError {
      // The socket is closing. WebSocket.readyState does not show this.
    }
  }

  void _emit(BridgeEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  Future<void> _loop() async {
    var failures = 0;
    while (_running) {
      final socket = await _connect();
      if (socket != null) {
        failures = 0;
        await _serve(socket);
        _socket = null;
        _emit(BridgeStatus(connected: false));
      }
      if (!_running) return;
      _wake = Completer();
      final seconds = min(30, 1 << min(failures++, 5));
      await _wake.future.timeout(Duration(seconds: seconds), onTimeout: () {});
    }
  }

  Future<WebSocket?> _connect() async {
    for (final host in pairing.hosts) {
      final http = pairing.newClient();
      try {
        final socket = await WebSocket.connect(
          'wss://$host:${pairing.port}/phone',
          headers: {'Authorization': 'Bearer ${pairing.token}'},
          customClient: http,
        ).timeout(const Duration(seconds: 10));
        socket.pingInterval = const Duration(seconds: 15);
        return socket;
      } catch (_) {
        http.close(force: true);
      }
    }
    return null;
  }

  Future<void> _serve(WebSocket socket) async {
    _socket = socket;
    _send({
      't': 'hello',
      'instance': _instance,
      'lastSeq': _lastSeq,
      'device': ?deviceId,
      'deviceName': ?deviceName,
      'tools': tools,
    });
    try {
      await for (final data in socket) {
        _onMessage((jsonDecode(data as String) as Map).cast<String, Object?>());
      }
    } catch (_) {
      await socket.close();
    }
  }

  void _onMessage(Map<String, Object?> m) {
    switch (m['t']) {
      case 'ready':
        _onReady(m);
      case 'toolCall':
        unawaited(_onToolCall(m));
      case 'tools':
        _emitStatus(m['tools'] as List);
      case 'event':
        final seq = m['seq'] as int;
        if (seq <= _lastSeq) return;
        _lastSeq = seq;
        final turn = m['turnId'] as String;
        switch (m['kind']) {
          case 'text':
            _emit(TurnText(turn, m['text'] as String));
          case 'session':
            _emit(TurnSession(turn, m['id'] as String));
          case 'done':
            _waiting.remove(turn);
            _emit(
              TurnDone(
                turn,
                m['error'] as String?,
                sessionLost: m['lost'] == true,
              ),
            );
        }
    }
  }

  void _onReady(Map<String, Object?> m) {
    final restarted = _instance != null && _instance != m['instance'];
    if (_instance != m['instance']) _lastSeq = 0;
    _instance = m['instance'] as String;
    if (restarted) {
      // Repeating the prompt could repeat edits, so report it instead.
      for (final turn in _waiting.keys.toList()) {
        _waiting.remove(turn);
        _emit(TurnDone(turn, 'The computer restarted during this request'));
      }
    }
    // Left over from before the app was closed. Its edits would be refused.
    if (m['activeTurn'] case final String old when !_waiting.containsKey(old)) {
      _send({'t': 'stop', 'turnId': old});
    }
    // The bridge ignores prompts it already has.
    _waiting.values.forEach(_send);
    _computer = m['computer'] as String? ?? '';
    _emitStatus(m['providers'] as List);
  }

  void _emitStatus(List<Object?> tools) => _emit(
    BridgeStatus(
      connected: true,
      computer: _computer,
      providers: {
        for (final json in tools)
          if (AiTool.fromJson((json as Map).cast()) case final tool)
            tool.id: tool,
      },
    ),
  );

  Future<void> _onToolCall(Map<String, Object?> m) async {
    final turn = m['turnId'] as String;
    final name = m['name'] as String;
    Map<String, Object?> result;
    try {
      result = {
        'content': await runTool(
          name,
          (m['args'] as Map).cast<String, Object?>(),
          turnId: turn,
          callId: m['id'] as String,
        ),
      };
    } catch (e) {
      result = {
        'isError': true,
        'content': [
          {'type': 'text', 'text': '$e'},
        ],
      };
    }
    _emit(TurnTool(turn, name, ok: result['isError'] != true));
    _send({'t': 'toolResult', 'id': m['id'], 'result': result});
  }
}
