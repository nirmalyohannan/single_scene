import 'dart:convert';
import 'dart:io';

import 'ai_tool.dart';
import 'provider.dart';
import 'security.dart';

/// Runs the user's own Claude Code installation. This class never reads or
/// handles their login.
class ClaudeProvider implements AgentProvider {
  ClaudeProvider({this.command = 'claude', Directory? settings})
    : _settings =
          settings ??
          Directory(
            Platform.environment['CLAUDE_CONFIG_DIR'] ??
                '${Platform.environment['HOME']}/.claude',
          );

  final String command;
  final Directory _settings;

  static const _efforts = ['low', 'medium', 'high', 'xhigh', 'max'];

  @override
  String get id => 'claude';
  @override
  String get label => 'Claude Code';
  @override
  Future<bool> isInstalled() => commandExists(command);

  /// Claude Code cannot list its models. These names always mean the newest.
  @override
  Future<List<AiModel>> models() async => const [
    AiModel('haiku', 'Haiku', efforts: _efforts),
    AiModel('sonnet', 'Sonnet', efforts: _efforts),
    AiModel('opus', 'Opus', efforts: _efforts),
    AiModel('fable', 'Fable', efforts: _efforts),
  ];

  /// Claude Code has no command for this. It keeps a file and sometimes a
  /// folder, named after the conversation, for each folder it runs in.
  @override
  Future<void> forget(String sessionId, Directory workDir) async {
    if (!RegExp(r'^[\w-]+$').hasMatch(sessionId)) return;
    final place = workDir.resolveSymbolicLinksSync().replaceAll(
      RegExp('[^A-Za-z0-9]'),
      '-',
    );
    final path = '${_settings.path}/projects/$place/$sessionId';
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
          final lines = process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter());
          await for (final line in lines) {
            if (line.trim().isEmpty) continue;
            final json = (jsonDecode(line) as Map).cast<String, Object?>();
            for (final event in parseLine(json)) {
              emit(event);
            }
            if (json['type'] == 'result') result = json;
          }
          final code = await process.exitCode;
          if (result == null || result['is_error'] == true || code != 0) {
            final detail = result?['result'] ?? (await errors).trim();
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
              'index': final int index,
              'content_block': {'type': 'text'},
            },
          }
          when index > 0:
        yield AgentText('\n\n');
    }
  }
}
