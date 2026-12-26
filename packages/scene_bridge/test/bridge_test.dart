import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:scene_bridge/client.dart';
import 'package:scene_bridge/server.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Runs a script in place of an AI tool.
class ScriptedProvider implements AgentProvider {
  final forgotten = <String>[];
  late Future<void> Function(AgentRequest, void Function(AgentEvent)) script;
  var cancelled = false;

  @override
  String get id => 'fake';
  @override
  String get label => 'Fake';
  @override
  Future<bool> isInstalled() async => true;
  @override
  Future<List<AiModel>> models() async => const [
    AiModel('small', 'Small', efforts: ['low', 'high']),
  ];
  @override
  Future<void> forget(String sessionId, Directory workDir) async =>
      forgotten.add(sessionId);
  @override
  Future<void> tidy(Directory workDir) async {}
  @override
  Stream<AgentEvent> run(AgentRequest request) {
    late final StreamController<AgentEvent> c;
    c = StreamController(
      onListen: () async {
        try {
          await script(request, (e) {
            if (!c.isClosed) c.add(e);
          });
        } catch (e) {
          c.addError(e);
        }
        unawaited(c.close());
      },
      onCancel: () => cancelled = true,
    );
    return c.stream;
  }
}

Future<(int, Object?)> post(
  Uri url,
  Object body, {
  String? token,
  String? origin,
}) async {
  final http = HttpClient();
  final request = await http.postUrl(url);
  if (token != null) request.headers.set('authorization', 'Bearer $token');
  if (origin != null) request.headers.set('origin', origin);
  request.write(jsonEncode(body));
  final response = await request.close();
  final text = await response.transform(utf8.decoder).join();
  http.close();
  return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
}

Map<String, Object?> rpc(String method, [Object? params]) => {
  'jsonrpc': '2.0',
  'id': 1,
  'method': method,
  'params': ?params,
};

Future<Map> callTool(AgentRequest r, String name, Map args) async {
  final (_, reply) = await post(
    r.mcpUrl,
    rpc('tools/call', {'name': name, 'arguments': args}),
    token: r.mcpToken,
  );
  return (reply as Map)['result'] as Map;
}

void main() {
  late Directory dir;
  late Identity identity;
  late ScriptedProvider provider;
  late Bridge bridge;
  late FakePhone phone;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('bridge_test');
    identity = await Identity.load(dir);
  });
  tearDownAll(() => dir.delete(recursive: true));

  setUp(() async {
    provider = ScriptedProvider();
    bridge = await Bridge.start(
      identity: identity,
      providers: [provider],
      address: '127.0.0.1',
      port: 0,
    );
    phone = FakePhone(
      pairingFor(bridge.port, identity.token, identity.certificateFingerprint),
    );
  });
  tearDown(() async {
    await phone.client.close();
    await bridge.close();
  });

  Future<TurnDone> prompt([String turn = 't1']) async {
    final done = phone.client.events
        .where((e) => e is TurnDone && e.turnId == turn)
        .cast<TurnDone>()
        .first;
    phone.client.start();
    phone.client.prompt(turnId: turn, provider: 'fake', text: 'Go');
    return done.timeout(const Duration(seconds: 15));
  }

  test('an AI tool call edits the project on the phone', () async {
    final text = StringBuffer();
    phone.client.events.listen((e) {
      if (e is TurnText) text.write(e.text);
    });
    provider.script = (r, emit) async {
      final result = await callTool(r, 'clip_add', {
        'timelineId': 'main',
        'trackId': 'v1',
        'mediaId': 'beach',
      });
      expect(result['isError'], isNull);
      emit(AgentText('Do'));
      emit(AgentText('ne'));
    };
    expect((await prompt()).error, isNull);
    expect('$text', 'Done');
    expect(
      phone.editor.project.timelines.single.tracks.single.clips,
      hasLength(1),
    );
  });

  test('the chosen model and effort reach the AI tool', () async {
    final tools = phone.client.events
        .where(
          (e) => e is BridgeStatus && e.providers['fake']!.models.isNotEmpty,
        )
        .cast<BridgeStatus>()
        .first;
    phone.client.start();
    final model = (await tools).providers['fake']!.models.single;
    expect(model.label, 'Small');
    expect(model.efforts, ['low', 'high']);
    final asked = <AgentRequest>[];
    provider.script = (r, _) async => asked.add(r);
    for (final (turn, model) in [('t1', 'small'), ('t2', '--evil')]) {
      final done = phone.client.events.where((e) => e is TurnDone).first;
      phone.client.prompt(
        turnId: turn,
        provider: 'fake',
        text: 'Go',
        model: model,
        effort: 'high',
      );
      await done;
    }
    expect(asked.map((r) => r.model), ['small', null]);
    expect(asked.first.effort, 'high');
  });

  test('conversations are deleted on request and with age', () async {
    provider.script = (_, emit) async => emit(AgentSession('mine'));
    await prompt();
    phone.client
      ..forget('fake', 'of-the-user')
      ..forget('fake', 'mine');
    while (provider.forgotten.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(provider.forgotten, ['mine']);

    File('${dir.path}/sessions.json').writeAsStringSync(
      jsonEncode({
        'fake old': '2020-01-01T00:00:00',
        'fake new': '${DateTime.now()}',
      }),
    );
    final left = File('${dir.path}/work/.mcp-left.json')..createSync();
    await bridge.close();
    bridge = await Bridge.start(
      identity: identity,
      providers: [provider],
      address: '127.0.0.1',
      port: 0,
    );
    expect(left.existsSync(), isFalse);
    while (provider.forgotten.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(provider.forgotten, ['mine', 'old']);
  });

  test("Claude Code's own list becomes models", () {
    final models = ClaudeProvider.readModels({
      'account': {'subscriptionType': 'x'},
      'models': [
        {'value': 'default', 'displayName': 'Default'},
        {
          'value': 'opus',
          'displayName': 'Opus 9',
          'supportedEffortLevels': ['low', 'max'],
        },
        {'value': 'old', 'displayName': 'Old', 'overflow': true},
        {'value': 'plain', 'displayName': 'Plain'},
      ],
    });
    expect(models.map((m) => (m.id, m.label, m.efforts.length)), [
      ('opus', 'Opus 9', 2),
      ('plain', 'Plain', 0),
    ]);
    expect(
      () => ClaudeProvider.readModels({
        'account': {'tokenSource': 'none'},
      }),
      throwsA(isA<AgentException>()),
    );
  });

  test('Antigravity leaves nothing of a deleted conversation', () async {
    final data = Directory('${dir.path}/agy');
    final work = Directory('${dir.path}/w')..createSync();
    for (final name in ['brain/x-1/p.jpg', 'brain/x-2/p.jpg']) {
      File('${data.path}/$name').createSync(recursive: true);
    }
    File('${data.path}/annotations/x-1.pbtxt').createSync(recursive: true);
    final log = File('${work.path}/agy.log')..createSync();
    Future<AgyProvider> tool(String script) async {
      final file = File('${dir.path}/fake_agy')
        ..writeAsStringSync('#!/bin/sh\n$script\n');
      await Process.run('chmod', ['755', file.path]);
      return AgyProvider(command: file.path, data: data);
    }

    // It is tried again later if its command fails, unless it is gone already.
    final broken = await tool('echo busy >&2; exit 1');
    await expectLater(broken.forget('x-1', work), throwsA(isA<IOException>()));
    await expectLater(broken.models(), throwsA(isA<AgentException>()));
    final agy = await tool('echo "conversation not found" >&2; exit 1');
    await agy.forget('../x-2', work);
    await agy.forget('x-1', work);
    await agy.tidy(work);
    expect(log.existsSync(), isFalse);
    expect(
      data
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.path.substring(data.path.length + 1)),
      ['brain/x-2/p.jpg'],
    );
  });

  test('forgetting deletes only that conversation of Claude Code', () async {
    final work = Directory('${dir.path}/a b')..createSync();
    final place = work.resolveSymbolicLinksSync().replaceAll(
      RegExp('[^A-Za-z0-9]'),
      '-',
    );
    final kept = Directory('${dir.path}/claude/projects/$place')
      ..createSync(recursive: true);
    for (final name in ['x-1.jsonl', 'x-2.jsonl', 'x-1/tool/y']) {
      File('${kept.path}/$name').createSync(recursive: true);
    }
    final claude = ClaudeProvider(settings: Directory('${dir.path}/claude'));
    await claude.forget('../$place', work);
    await claude.forget('x-1', work);
    expect(kept.listSync().map((e) => e.path.split('/').last), ['x-2.jsonl']);
  });

  test("Antigravity's list becomes models with efforts", () {
    final models = AgyProvider.readModels(
      'Fetching available models...\n'
      'gemini-x-high\tGemini X (High)\n'
      'gemini-x-xhigh\tGemini X (XHigh)\n'
      'gemini-x-low\tGemini X (Low)\n'
      'plain\tPlain (beta)\n',
    );
    expect(models.map((m) => (m.id, m.label)), [
      ('gemini-x', 'Gemini X'),
      ('plain', 'Plain (beta)'),
    ]);
    expect(models.first.efforts, ['low', 'high', 'xhigh']);
    expect(models.last.efforts, isEmpty);
  });

  test('edit errors reach the AI', () async {
    late Map result;
    provider.script = (r, _) async =>
        result = await callTool(r, 'timeline_clone', {'timelineId': 'no'});
    await prompt();
    expect(result['isError'], isTrue);
    expect('${result['content']}', contains('No timeline'));
  });

  test('a turn survives the phone disconnecting during it', () async {
    final offline = Completer<void>();
    final texts = <String>[];
    phone.client.events.listen((e) {
      if (e is TurnText) texts.add(e.text);
    });
    provider.script = (r, emit) async {
      emit(AgentText('a'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await phone.client.dropConnectionForTest();
      offline.complete();
      emit(AgentText('b'));
      final result = await callTool(r, 'project_rename', {'name': 'Renamed'});
      expect(result['isError'], isNull);
      emit(AgentText('c'));
    };
    expect((await prompt()).error, isNull);
    expect(offline.isCompleted, isTrue);
    expect(texts, ['a', 'b', 'c']);
    expect(phone.editor.project.name, 'Renamed');
    expect(phone.editor.revision, 1);
  });

  test('stop ends the AI tool and its access', () async {
    final started = Completer<AgentRequest>();
    provider.script = (r, _) {
      started.complete(r);
      return Completer<void>().future;
    };
    final done = prompt();
    final request = await started.future;
    phone.client.stop('t1');
    expect((await done).error, 'Stopped');
    expect(provider.cancelled, isTrue);
    final (status, _) = await post(
      request.mcpUrl,
      rpc('tools/list'),
      token: request.mcpToken,
    );
    expect(status, 401);
  });

  test('a request from before the app was closed is ended', () async {
    final started = Completer<void>();
    provider.script = (r, _) {
      started.complete();
      return Completer<void>().future; // Never ends by itself.
    };
    unawaited(prompt().then((_) {}, onError: (_) {}));
    await started.future;
    await phone.client.close();
    phone = FakePhone(
      pairingFor(bridge.port, identity.token, identity.certificateFingerprint),
    );
    phone.client.start();
    while (!provider.cancelled) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    provider.script = (_, _) async {};
    expect((await prompt('t2')).error, isNull);
  });

  test('a second prompt is refused while one is running', () async {
    final release = Completer<void>();
    provider.script = (_, _) => release.future;
    final first = prompt();
    expect((await prompt('t2')).error, contains('still running'));
    release.complete();
    expect((await first).error, isNull);
  });

  test('two phones work at the same time, and the app sees both', () async {
    final a = FakePhone(phone.client.pairing, id: 'a');
    final b = FakePhone(phone.client.pairing, id: 'b');
    addTearDown(a.client.close);
    addTearDown(b.client.close);
    final both = Completer<void>();
    var running = 0;
    provider.script = (r, emit) async {
      if (++running == 2) both.complete();
      await both.future;
      final result = await callTool(r, 'project_rename', {'name': r.prompt});
      expect(result['isError'], isNull);
      emit(AgentUsage(read: 10, written: 2));
      emit(AgentLimits([(label: 'Week', used: 0.5, resets: null)]));
    };
    Future<TurnDone> ask(FakePhone p, String text) {
      final done = p.client.events.where((e) => e is TurnDone).first;
      p.client
        ..start()
        ..prompt(
          turnId: text,
          provider: 'fake',
          text: text,
          model: 'small',
          project: 'Film',
        );
      return done.then((e) => e as TurnDone);
    }

    var most = 0;
    bridge.onChange = () {
      final n = (bridge.status()['jobs']! as List).length;
      if (n > most) most = n;
    };
    final done = await Future.wait([
      ask(a, 'First wish'),
      ask(b, 'Second wish'),
    ]).timeout(const Duration(seconds: 15));
    expect(done.map((d) => d.error), [null, null]);
    expect(a.editor.project.name, 'First wish');
    expect(b.editor.project.name, 'Second wish');
    expect(most, 2);

    final status = jsonDecode(jsonEncode(bridge.status())) as Map;
    expect(status['jobs'], isEmpty);
    expect(
      (status['devices'] as List).map((d) => (d['name'], d['connected'])),
      containsAll([('Phone a', true), ('Phone b', true)]),
    );
    final job = (status['history'] as List).first as Map;
    expect(job['project'], 'Film');
    expect((job['read'], job['written'], job['steps']), (10, 2, 1));
    expect(job.containsKey('ended'), isFalse);
    expect(((status['limits'] as Map)['fake'] as Map)['windows'], [
      {'label': 'Week', 'used': 0.5},
    ]);
    expect(
      File('${dir.path}/activity.json').readAsStringSync(),
      isNot(contains('wish')),
      reason: 'no words of requests are kept',
    );
  });

  test('the app can stop a job and shut out phones', () async {
    final started = Completer<void>();
    provider.script = (_, _) {
      started.complete();
      return Completer<void>().future;
    };
    final done = prompt();
    await started.future;
    bridge.stopJob('other');
    bridge.stopJob('t1');
    expect((await done).error, 'Stopped');
    expect((bridge.status()['history']! as List).first['ended'], 'stopped');

    final before = identity.token;
    final gone = phone.client.events.firstWhere(
      (e) => e is BridgeStatus && !e.connected,
    );
    await bridge.renewPairing();
    await gone;
    phone.client.retryNow();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(phone.client.connected, isFalse);
    expect(identity.token, isNot(before));
    expect((await Identity.load(dir)).token, identity.token);
  });

  test('Claude Code tells its use and the limits of the plan', () {
    final usage =
        ClaudeProvider.parseLine({
              'type': 'result',
              'usage': {
                'input_tokens': 1,
                'cache_read_input_tokens': 20,
                'output_tokens': 3,
              },
            }).single
            as AgentUsage;
    expect((usage.read, usage.written), (21, 3));
    final limits =
        ClaudeProvider.parseLine({
              'type': 'rate_limit_event',
              'rate_limit_info': {
                'unifiedWindows': {
                  'five_hour': {'utilization': 0.13, 'resetsAt': 1798302600},
                  'other': {'status': 'allowed'},
                },
              },
            }).single
            as AgentLimits;
    expect(limits.windows.single.label, '5 hours');
    expect(limits.windows.single.used, 0.13);
  });

  test('the MCP server needs its token and refuses web pages', () async {
    provider.script = (r, _) async {
      final list = rpc('tools/list');
      expect((await post(r.mcpUrl, list)).$1, 401);
      expect((await post(r.mcpUrl, list, token: 'wrong')).$1, 401);
      expect(
        (await post(
          r.mcpUrl,
          list,
          token: r.mcpToken,
          origin: 'https://example.com',
        )).$1,
        401,
      );
      expect((await post(r.mcpUrl, list, token: r.mcpToken)).$1, 200);
    };
    expect((await prompt()).error, isNull);
  });

  test('a wrong token or certificate never connects', () async {
    final wrong = [
      pairingFor(bridge.port, 'wrong', identity.certificateFingerprint),
      pairingFor(bridge.port, identity.token, '0' * 64),
    ];
    for (final pairing in wrong) {
      final other = FakePhone(pairing);
      var connected = false;
      other.client.events.listen((_) => connected = true);
      other.client.start();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(connected, isFalse);
      await other.client.close();
    }
  });

  test('pairing codes round-trip and reject other QR codes', () {
    final p = pairingFor(1234, identity.token, 'ab');
    final decoded = Pairing.decode(p.encode());
    expect(decoded.encode(), p.encode());
    expect(decoded.token, identity.token);
    for (final text in ['', 'https://example.com', 'singlescene://pair?p=1']) {
      expect(() => Pairing.decode(text), throwsFormatException);
    }
  });

  test('Antigravity may only use our own tools', () {
    String choose(Map toolCall) =>
        '${answerPermission({
          'toolCall': toolCall,
          'options': [
            {'kind': 'allow_once', 'optionId': 'yes'},
            {'kind': 'allow_always', 'optionId': 'always'},
            {'kind': 'reject_once', 'optionId': 'no'},
          ],
        })}';
    expect(
      choose({
        'name': 'call_mcp_tool',
        'rawInput': {'ServerName': 'scene', 'ToolName': 'get_project'},
      }),
      contains('yes'),
    );
    for (final other in [
      {
        'name': 'call_mcp_tool',
        'rawInput': {'ServerName': 'other'},
      },
      {
        'name': 'run_command',
        'rawInput': {'CommandLine': 'ls', 'ServerName': 'scene'},
      },
      {'name': 'write_file'},
      <String, Object?>{},
    ]) {
      expect(choose(other), contains('no'), reason: '$other');
    }
  });
}
