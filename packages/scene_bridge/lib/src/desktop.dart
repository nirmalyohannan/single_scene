import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:scene_core/scene_core.dart';

import 'ai_tool.dart';
import 'instructions.dart';
import 'mcp_server.dart';
import 'phone_client.dart';
import 'provider.dart';

File _sessionFile(Directory dir) => File('${dir.path}/desktop.json');

/// Lets AI apps on this computer edit the project, for as long as the user
/// allows it on the phone. The prompts are typed in those apps.
class DesktopProvider implements AgentProvider {
  DesktopProvider(this.dir);

  /// The bridge's private folder, where [serveDesktopApp] finds the session.
  final Directory dir;

  @override
  String get id => desktopProvider;
  @override
  String get label => 'Desktop apps';
  @override
  Future<bool> isInstalled() async => true;
  @override
  Future<List<AiModel>> models() async => const [];
  @override
  Future<void> forget(String sessionId, Directory workDir) async {}
  @override
  Future<void> tidy(Directory workDir) async {}

  var _open = false;

  @override
  Stream<AgentEvent> run(AgentRequest request) {
    if (_open) {
      return Stream.error(
        AgentException('Another phone is already open for desktop apps'),
      );
    }
    _open = true;
    final file = _sessionFile(dir);
    late final StreamController<AgentEvent> controller;
    controller = StreamController(
      onListen: () {
        try {
          file.writeAsStringSync('');
          final made = Process.runSync('chmod', ['600', file.path]);
          if (made.exitCode != 0) {
            throw AgentException('Could not protect ${file.path}');
          }
          file.writeAsStringSync(
            jsonEncode({'url': '${request.mcpUrl}', 'token': request.mcpToken}),
          );
          controller.add(AgentSession(desktopProvider));
        } catch (e) {
          controller.addError(e);
        }
      },
      onCancel: () {
        _open = false;
        if (file.existsSync()) file.deleteSync();
      },
    );
    return controller.stream;
  }
}

/// An MCP server on standard input and output, which AI apps start by
/// themselves. It passes tool calls to the running bridge.
Future<void> serveDesktopApp(
  Directory dir,
  Stream<List<int>> input,
  void Function(String line) output,
) async {
  final grant = McpGrant(
    ToolHost.tools,
    (name, args) => _forward(dir, name, args),
    instructions:
        '$aiInstructions\n'
        'The project is the one the user opened for desktop apps on the phone. '
        'Call get_project at the start of every request, because the user may '
        'have edited it or opened another one.',
  );
  final open = <Future<void>>{};
  await for (final line
      in input.transform(utf8.decoder).transform(const LineSplitter())) {
    final Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      continue; // Not part of the protocol.
    }
    if (message is! Map) continue;
    // Not awaited: a slow tool must not hold up the others.
    late final Future<void> work;
    work = answerMcp(message.cast<String, Object?>(), grant)
        .then((reply) {
          if (reply != null) output(jsonEncode({'jsonrpc': '2.0', ...reply}));
        })
        .whenComplete(() {
          open.remove(work);
        });
    open.add(work);
  }
  await Future.wait(open.toList());
}

Future<Map<String, Object?>> _forward(
  Directory dir,
  String name,
  Map<String, Object?> args,
) async {
  final http = HttpClient();
  try {
    final session = jsonDecode(await _sessionFile(dir).readAsString()) as Map;
    final request = await http.postUrl(Uri.parse(session['url'] as String));
    request.headers.set('authorization', 'Bearer ${session['token']}');
    request.write(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {'name': name, 'arguments': args},
      }),
    );
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode == HttpStatus.ok) {
      return ((jsonDecode(text) as Map)['result'] as Map)
          .cast<String, Object?>();
    }
  } on IOException {
    // The bridge is not running, or no project is open for desktop apps.
  } on FormatException {
    // The session is just starting.
  } finally {
    http.close();
  }
  return {
    'isError': true,
    'content': [
      {
        'type': 'text',
        'text':
            'No project is open for desktop apps. Ask the user to run '
            'scene_bridge on this computer, then on the phone open the project '
            'in Single Scene, open Auto Edit, choose "Desktop apps" and press '
            '"Let desktop apps edit".',
      },
    ],
  };
}
