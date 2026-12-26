import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_tool.dart';
import 'provider.dart';

/// Runs the user's Antigravity CLI through the Agent Client Protocol.
class AgyProvider implements AgentProvider {
  AgyProvider({this.command = 'agy', Directory? data})
    : _data =
          data ??
          Directory('${Platform.environment['HOME']}/.gemini/antigravity-cli');

  final String command;
  final Directory _data;

  @override
  String get id => 'agy';
  @override
  String get label => 'Antigravity';
  @override
  Future<bool> isInstalled() => commandExists(command);

  /// Otherwise each command adds a file to its own folder.
  static const _noLog = ['--log-file', '/dev/null'];

  @override
  Future<List<AiModel>> models() async {
    final result = await Process.run(command, [..._noLog, 'models']);
    final found = readModels('${result.stdout}');
    if (result.exitCode != 0 || found.isEmpty) {
      throw AgentException(
        'Antigravity does not list its models. Run "agy" in Terminal on the '
        'computer, and sign in if it asks',
      );
    }
    return found;
  }

  /// Lines such as "gemini-x-high	Gemini X (High)": one for each model and
  /// effort.
  static List<AiModel> readModels(String text) {
    const order = ['none', 'low', 'medium', 'high', 'xhigh', 'max'];
    final found = <String, (String, List<String>)>{};
    for (final line in const LineSplitter().convert(text)) {
      final parts = line.split('\t');
      if (parts.length != 2) continue;
      final [id, label] = parts;
      final effort = id.split('-').last;
      final known = order.contains(effort);
      final (_, efforts) = found.putIfAbsent(
        known ? id.substring(0, id.length - effort.length - 1) : id,
        () => (
          known ? label.replaceFirst(RegExp(r' \([^)]*\)$'), '') : label,
          [],
        ),
      );
      if (known) efforts.add(effort);
    }
    return [
      for (final MapEntry(key: id, value: (label, efforts)) in found.entries)
        AiModel(
          id,
          label,
          efforts: efforts..sort((a, b) => order.indexOf(a) - order.indexOf(b)),
        ),
    ];
  }

  /// Its own command leaves a folder with the pictures it was shown and the
  /// answers of tools.
  @override
  Future<void> forget(String sessionId, Directory workDir) async {
    if (!RegExp(r'^[\w-]+$').hasMatch(sessionId)) return;
    final result = await Process.run(command, [
      ..._noLog,
      'conversations',
      'clean',
      '--yes',
      '--',
      sessionId,
    ]);
    final said = '${result.stdout}${result.stderr}';
    // The user may have deleted it already.
    if (result.exitCode != 0 && !said.contains('not found')) {
      throw FileSystemException(said.trim());
    }
    for (final FileSystemEntity item in [
      Directory('${_data.path}/brain/$sessionId'),
      File('${_data.path}/annotations/$sessionId.pbtxt'),
    ]) {
      if (item.existsSync()) await item.delete(recursive: true);
    }
  }

  static final _logName = RegExp(r'/agy[^/]*\.log$');

  @override
  Future<void> tidy(Directory workDir) async {
    if (!workDir.existsSync()) return;
    for (final file in workDir.listSync()) {
      if (_logName.hasMatch(file.path)) await file.delete();
    }
  }

  @override
  Stream<AgentEvent> run(AgentRequest request) => runProcess(
    () => Process.start(command, [
      'acp',
      // Otherwise it adds a file to its own folder for each run.
      '--log-file',
      '${request.workDir.path}/agy-${DateTime.now().microsecondsSinceEpoch}.log',
    ], workingDirectory: request.workDir.path),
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
        try {
          await rpc.call('session/resume', {...setup, 'sessionId': session});
        } on AgentException {
          // A stopped process also ends up here, but then the next one works.
          throw AgentSessionLost();
        }
      }
      // "default" asks before file edits and commands; _Acp refuses those.
      await rpc.call('session/set_mode', {
        'sessionId': session,
        'modeId': 'default',
      });
      for (final (option, value) in [
        ('model', request.model),
        ('thought_level', request.effort),
      ]) {
        if (value == null) continue;
        await rpc.call('session/set_config_option', {
          'sessionId': session,
          'configId': option,
          'value': value,
        });
      }
      emit(AgentSession(session));
      rpc.streaming = true;
      final reply = await rpc.call('session/prompt', {
        'sessionId': session,
        'prompt': [
          {
            'type': 'text',
            'text': request.sessionId == null
                ? '${request.instructions}\nUse only the scene tools. Never run '
                      'commands or open files, except tool descriptions.'
                      '\n\nRequest:\n${request.prompt}'
                : request.prompt,
          },
        ],
      });
      if (reply['usage'] case {
        'inputTokens': final int read,
        'outputTokens': final int written,
      }) {
        final cached = (reply['usage'] as Map)['cachedReadTokens'];
        emit(
          AgentUsage(
            read: read + (cached is int ? cached : 0),
            written: written,
          ),
        );
      }
      if (rpc.refused) {
        // Antigravity ends its turn without a word after a refusal.
        throw AgentException(
          'Antigravity tried to use something other than the project tools. '
          'That was refused and the request ended.',
        );
      }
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

  /// Whether something other than project editing was refused.
  var refused = false;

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
        if (!isSceneCall(params)) refused = true;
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

/// Allows calls to our own MCP server and refuses everything else, such as
/// shell commands and file changes.
Map<String, Object?> answerPermission(Object? params) {
  final allowed = isSceneCall(params);
  if (params case {'options': final List options}) {
    for (final option in options) {
      if (option case {'kind': final String kind, 'optionId': final String id}
          when kind == (allowed ? 'allow_once' : 'reject_once')) {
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

bool isSceneCall(Object? params) => switch (params) {
  {
    'toolCall': {'name': 'call_mcp_tool', 'rawInput': {'ServerName': 'scene'}},
  } =>
    true,
  _ => false,
};
