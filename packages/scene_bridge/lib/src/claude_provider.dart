import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_tool.dart';
import 'provider.dart';
import 'security.dart';

/// Runs the user's own Claude Code installation. This class never reads or
/// handles their login.
class ClaudeProvider implements AgentProvider {
  ClaudeProvider({
    this.command = 'claude',
    Directory? settings,
    Directory? caches,
  }) : _settings =
           settings ??
           Directory(
             Platform.environment['CLAUDE_CONFIG_DIR'] ??
                 '${Platform.environment['HOME']}/.claude',
           ),
       _caches =
           caches ??
           Directory(
             '${Platform.environment['HOME']}/Library/Caches/claude-cli-nodejs',
           );

  final String command;
  final Directory _settings;
  final Directory _caches;

  @override
  String get id => 'claude';
  @override
  String get label => 'Claude Code';
  @override
  Future<bool> isInstalled() => commandExists(command);

  /// Asks without sending a prompt, so it costs nothing.
  @override
  Future<List<AiModel>> models() async {
    final process = await Process.start(command, [
      '--print',
      '--input-format',
      'stream-json',
      '--output-format',
      'stream-json',
      '--verbose',
      '--tools',
      '',
      '--strict-mcp-config',
      '--setting-sources',
      '',
      '--no-session-persistence',
    ], workingDirectory: Directory.systemTemp.path);
    try {
      unawaited(process.stderr.drain<void>());
      process.stdin.writeln(
        jsonEncode({
          'type': 'control_request',
          'request_id': 'models',
          'request': {'subtype': 'initialize'},
        }),
      );
      await process.stdin.flush();
      final lines = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(const Duration(seconds: 30));
      await for (final line in lines) {
        if (line.trim().isEmpty) continue;
        final json = jsonDecode(line);
        if (json case {
          'type': 'control_response',
          'response': {'response': final Map reply},
        }) {
          return readModels(reply);
        }
      }
      throw AgentException('Claude Code did not start');
    } on TimeoutException {
      throw AgentException('Claude Code did not answer');
    } finally {
      process.kill();
    }
  }

  static List<AiModel> readModels(Map reply) {
    if (reply case {'account': {'tokenSource': 'none'}}) {
      throw AgentException(
        'Claude Code is not signed in. Run "claude" in Terminal on the '
        'computer and sign in',
      );
    }
    return [
      for (final m in reply['models'] as List? ?? const [])
        // "default" is the automatic choice, "overflow" marks older models.
        if (m case {'value': final String id, 'displayName': final String name}
            when id != 'default' && m['overflow'] != true)
          AiModel(
            id,
            name,
            efforts: (m['supportedEffortLevels'] as List? ?? const []).cast(),
          ),
    ];
  }

  static String _place(Directory workDir) => workDir
      .resolveSymbolicLinksSync()
      .replaceAll(RegExp('[^A-Za-z0-9]'), '-');

  /// Claude Code writes a log of its tool servers for each run.
  @override
  Future<void> tidy(Directory workDir) async {
    if (!workDir.existsSync()) return;
    final logs = Directory('${_caches.path}/${_place(workDir)}');
    if (logs.existsSync()) await logs.delete(recursive: true);
  }

  /// Claude Code has no command for this. It keeps a file and sometimes a
  /// folder, named after the conversation, for each folder it runs in.
  @override
  Future<void> forget(String sessionId, Directory workDir) async {
    if (!RegExp(r'^[\w-]+$').hasMatch(sessionId)) return;
    final path = '${_settings.path}/projects/${_place(workDir)}/$sessionId';
    for (final FileSystemEntity item in [
      File('$path.jsonl'),
      Directory(path),
    ]) {
      if (item.existsSync()) await item.delete(recursive: true);
    }
  }

  @override
  Stream<AgentEvent> run(AgentRequest request) {
    // A file, because command lines are visible to other processes.
    final config = File('${request.workDir.path}/.mcp-${newSecret()}.json');
    return runProcess(
      () async {
        await config.create();
        await Process.run('chmod', ['600', config.path]);
        await config.writeAsString(
          jsonEncode({
            'mcpServers': {
              'scene': {
                'type': 'http',
                'url': '${request.mcpUrl}',
                'headers': {'Authorization': 'Bearer ${request.mcpToken}'},
              },
            },
          }),
        );
        return Process.start(command, [
          '--print',
          '--output-format',
          'stream-json',
          '--verbose',
          '--include-partial-messages',
          '--tools',
          '',
          '--strict-mcp-config',
          '--mcp-config',
          config.path,
          '--allowedTools',
          'mcp__scene',
          '--permission-mode',
          'dontAsk',
          '--setting-sources',
          '',
          '--disable-slash-commands',
          '--system-prompt',
          request.instructions,
          if (request.model case final model?) ...['--model', model],
          if (request.effort case final effort?) ...['--effort', effort],
          if (request.sessionId != null) ...['--resume', request.sessionId!],
        ], workingDirectory: request.workDir.path);
      },
      (process, emit) async {
        try {
          final errors = process.stderr.transform(utf8.decoder).join();
          process.stdin.write(request.prompt);
          await process.stdin.close();
          Map<String, Object?>? result;
          var spoke = false;
          final lines = process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter());
          await for (final line in lines) {
            if (line.trim().isEmpty) continue;
            final json = (jsonDecode(line) as Map).cast<String, Object?>();
            for (final event in parseLine(json)) {
              // A new part of the answer. The first needs no space above it.
              if (event is AgentText) {
                if (!spoke && event.text.trim().isEmpty) continue;
                spoke = true;
              }
              emit(event);
            }
            if (json['type'] == 'result') result = json;
          }
          final code = await process.exitCode;
          if (result == null || result['is_error'] == true || code != 0) {
            final detail = result?['result'] ?? (await errors).trim();
            if (request.sessionId != null &&
                '$detail'.startsWith('No conversation found')) {
              throw AgentSessionLost();
            }
            throw AgentException(
              '$detail'.isEmpty
                  ? 'Claude Code stopped with code $code'
                  : '$detail',
            );
          }
        } finally {
          if (config.existsSync()) await config.delete();
        }
      },
    );
  }

  static Iterable<AgentEvent> parseLine(Map<String, Object?> json) sync* {
    switch (json) {
      case {'type': 'system', 'subtype': 'init', 'session_id': final String id}:
        yield AgentSession(id);
      case {
        'type': 'stream_event',
        'event': {
          'type': 'content_block_delta',
          'delta': {'type': 'text_delta', 'text': final String text},
        },
      }:
        yield AgentText(text);
      case {
        'type': 'stream_event',
        'event': {
          'type': 'content_block_start',
          'content_block': {'type': 'text'},
        },
      }:
        yield AgentText('\n\n');
      case {'type': 'result', 'usage': final Map usage}:
        int count(String name) => switch (usage[name]) {
          final int n => n,
          _ => 0,
        };
        yield AgentUsage(
          read:
              count('input_tokens') +
              count('cache_creation_input_tokens') +
              count('cache_read_input_tokens'),
          written: count('output_tokens'),
        );
      case {
        'type': 'rate_limit_event',
        'rate_limit_info': {'unifiedWindows': final Map windows},
      }:
        yield AgentLimits([
          for (final MapEntry(:key, :value) in windows.entries)
            if (value case {'utilization': final num used})
              (
                label: switch (key) {
                  'five_hour' => '5 hours',
                  'seven_day' => 'Week',
                  _ => '$key'.replaceAll('_', ' '),
                },
                used: used.toDouble(),
                resets: switch (value['resetsAt']) {
                  final int s => DateTime.fromMillisecondsSinceEpoch(
                    s * 1000,
                    isUtc: true,
                  ),
                  _ => null,
                },
              ),
        ]);
    }
  }
}
