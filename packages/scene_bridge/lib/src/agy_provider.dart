import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'provider.dart';

/// Runs the user's Antigravity CLI through the Agent Client Protocol.
class AgyProvider implements AgentProvider {
  AgyProvider({this.command = 'agy', this.args = const ['acp']});

  final String command;
  final List<String> args;

  @override
  String get id => 'agy';
  @override
  String get label => 'Antigravity';
  @override
  Future<bool> isInstalled() => commandExists(command);

  @override
  Stream<AgentEvent> run(AgentRequest request) => runProcess(
    () => Process.start(command, args, workingDirectory: request.workDir.path),
    (process, emit) async {
      final rpc = _Acp(process, emit);
      await rpc.call('initialize', {
        'protocolVersion': 1,
        'clientCapabilities': {
          'fs': {'readTextFile': false, 'writeTextFile': false},
          'terminal': false,
        },
      });
      final setup = {
        'cwd': request.workDir.path,
        'mcpServers': [
          {
            'type': 'http',
            'name': 'scene',
            'url': '${request.mcpUrl}',
            'headers': [
              {'name': 'Authorization', 'value': 'Bearer ${request.mcpToken}'},
            ],
          },
        ],
      };
      var session = request.sessionId;
      if (session == null) {
        final reply = await rpc.call('session/new', setup);
        session = reply['sessionId'] as String;
      } else {
        await rpc.call('session/resume', {...setup, 'sessionId': session});
      }
      // "default" asks before file edits and commands; _Acp refuses those.
      await rpc.call('session/set_mode', {
        'sessionId': session,
        'modeId': 'default',
      });
      emit(AgentSession(session));
      rpc.streaming = true;
      final reply = await rpc.call('session/prompt', {
        'sessionId': session,
        'prompt': [
          {
            'type': 'text',
            'text': request.sessionId == null
                ? '${request.instructions}\n\nRequest:\n${request.prompt}'
                : request.prompt,
          },
        ],
      });
      final reason = reply['stopReason'];
      if (reason != 'end_turn') {
        throw AgentException('Antigravity stopped early: $reason');
      }
    },
  );
}

class _Acp {
  _Acp(this._process, this._emit) {
    _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: _onDone);
    _process.stderr.drain<void>();
  }

  final Process _process;
  final void Function(AgentEvent) _emit;
  final _pending = <int, Completer<Map<String, Object?>>>{};
  var _nextId = 1;

  /// False while an old conversation is being reloaded.
  var streaming = false;

  Future<Map<String, Object?>> call(String method, Map<String, Object?> args) {
    final id = _nextId++;
    final reply = _pending[id] = Completer();
    _send({'id': id, 'method': method, 'params': args});
    return reply.future;
  }

  void _send(Map<String, Object?> message) =>
      _process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...message}));

  void _onLine(String line) {
    final Object? json;
    try {
      json = jsonDecode(line);
    } on FormatException {
      return; // Not part of the protocol.
    }
    if (json is! Map) return;
    final id = json['id'];
    final params = json['params'];
    switch (json['method']) {
      case null:
        final reply = _pending.remove(id);
        if (json['error'] case final Map error?) {
          reply?.completeError(AgentException('${error['message']}'));
        } else {
          final result = json['result'];
          reply?.complete(result is Map ? result.cast<String, Object?>() : {});
        }
      case 'session/update':
        if (params
            case {
              'update': {
                'sessionUpdate': 'agent_message_chunk',
                'content': {'type': 'text', 'text': final String text},
              },
            }
            when streaming) {
          _emit(AgentText(text));
        }
      case 'session/request_permission':
        _send({'id': id, 'result': answerPermission(params)});
      default:
        if (id != null) {
          _send({
            'id': id,
            'error': {'code': -32601, 'message': 'Not supported'},
          });
        }
    }
  }

  void _onDone() {
    for (final reply in _pending.values) {
      reply.completeError(AgentException('Antigravity stopped unexpectedly'));
    }
    _pending.clear();
  }
}

/// Refuses every permission request. Editing tools must not need one.
Map<String, Object?> answerPermission(Object? params) {
  if (params case {'options': final List options}) {
    for (final option in options) {
      if (option case {'kind': 'reject_once', 'optionId': final String id}) {
        return {
          'outcome': {'outcome': 'selected', 'optionId': id},
        };
      }
    }
  }
  return {
    'outcome': {'outcome': 'cancelled'},
  };
}
