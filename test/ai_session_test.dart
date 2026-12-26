import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_bridge/server.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/ai/ai_session.dart';
import 'package:single_scene/ai/background.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/ai/edit_instructions.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/editor/sounds_sheet.dart' show soundEffects;
import 'package:single_scene/engine/media_engine.dart';

typedef Tool = Future<Map<String, Object?>> Function(String name, Map args);

/// Stands in for Claude or Antigravity behind the real bridge.
class FakeAi implements AgentProvider {
  final forgotten = <String>[];
  late Future<String> Function(AgentRequest request, Tool tool) answer;
  final requests = <AgentRequest>[];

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
  Stream<AgentEvent> run(AgentRequest request) async* {
    requests.add(request);
    yield AgentSession('s1');
    yield AgentText(await answer(request, (n, a) => _call(request, n, a)));
  }

  static Future<Map<String, Object?>> _call(
    AgentRequest r,
    String name,
    Map args,
  ) async {
    final http = HttpClient();
    final request = await http.postUrl(r.mcpUrl);
    request.headers.set('authorization', 'Bearer ${r.mcpToken}');
    request.write(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {'name': name, 'arguments': args},
      }),
    );
    final response = await request.close();
    final body = jsonDecode(await response.transform(utf8.decoder).join());
    http.close();
    return ((body as Map)['result'] as Map).cast<String, Object?>();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // Use the real network, on this computer only.
  late Directory dir;
  late Identity identity;
  late Bridge bridge;
  late FakeAi fake;
  late ProjectStore store;
  late AiSession ai;
  late EditorController c;
  final background = <String>[];
  var asked = const <Object?, Object?>{};

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('ai_test');
    identity = await Identity.load(Directory('${dir.path}/identity'));
  });
  tearDownAll(() => dir.delete(recursive: true));

  setUp(() async {
    background.clear();
    for (final name in ['engine', 'background']) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel('single_scene/$name'),
        (call) async {
          if (name == 'background') background.add(call.method);
          if (call.arguments case final Map args) asked = args;
          return switch (call.method) {
            'stills' => [
              for (final _ in asked['timesUs'] as List)
                Uint8List.fromList([1, 2, 3]),
            ],
            'contactSheet' => Uint8List.fromList([4, 5, 6]),
            _ => null,
          };
        },
      );
    }
    fake = FakeAi();
    bridge = await Bridge.start(
      identity: identity,
      providers: [fake],
      address: '127.0.0.1',
      port: 0,
    );
    final projects = Directory('${dir.path}/projects');
    store = ProjectStore(projects);
    ai = AiSession(
      chats: ChatStore(projects),
      background: Background(),
      pairingFile: File('${dir.path}/pairing'),
      choicesFile: File('${dir.path}/choices'),
    );
    await ai.pair(
      Pairing(
        hosts: ['127.0.0.1'],
        port: bridge.port,
        token: identity.token,
        fingerprint: identity.certificateFingerprint,
      ).encode(),
    );
    c = EditorController(await store.create('P'), store, MediaEngine());
    final media = c
        .run([
          const CommandCall('media_add', {
            'kind': 'video',
            'path': '/a',
            'name': 'a',
            'durationTicks': 10 * ticksPerSecond,
          }),
        ])!
        .createdIds
        .single;
    c.edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': media});
  });
  tearDown(() async {
    ai.dispose();
    await bridge.close();
  });

  Future<void> until(bool Function() ready) async {
    final limit = DateTime.now().add(const Duration(seconds: 10));
    while (!ready()) {
      if (DateTime.now().isAfter(limit)) fail('Waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<Chat> ask(String text, {Chat? chat, bool copy = true}) async {
    await until(() => ai.connected && ai.providers.isNotEmpty);
    final used = chat ?? ai.chats.create();
    ai.send(c, used, text, provider: 'fake', useCopy: copy);
    await until(() => !ai.busy);
    return used;
  }

  test('edits go to a copy, and one undo removes them all', () async {
    final before = c.project;
    final original = c.timeline;
    late Map<String, Object?> refused;
    fake.answer = (r, tool) async {
      final copy = RegExp(r'\(id (\w+)\)').firstMatch(r.prompt)![1]!;
      refused = await tool('timeline_rename', {
        'timelineId': original.id,
        'name': 'Hacked',
      });
      await tool('timeline_rename', {'timelineId': copy, 'name': 'Better'});
      await tool('clip_split', {
        'timelineId': copy,
        'clipId': c.project.timelineById(copy).tracks.first.clips.single.id,
        'atFrame': 30,
      });
      return 'Done';
    };
    final chat = await ask('Split it');
    expect(refused['isError'], isTrue);
    expect(c.timeline.name, 'Better');
    expect(c.mainTrack.clips, hasLength(2));
    expect(c.project.timelineById(original.id), same(original));
    expect(chat.messages.last.text, 'Done');
    expect(chat.messages.last.edits, 2);
    // It ends only once the chat is saved.
    await until(() => background.length > 1);
    expect(background, ['begin', 'end']);

    // A second request keeps using the same copy and conversation.
    fake.answer = (_, _) async => 'Hello';
    await ask('Thanks', chat: chat);
    expect(c.project.timelines, hasLength(2));
    expect(fake.requests.last.sessionId, 's1');

    c.undo();
    expect(c.project, same(before));
  });

  test('a question leaves no copy behind', () async {
    final before = c.project;
    fake.answer = (_, tool) async {
      await tool('get_project', {});
      return 'One clip';
    };
    await ask('What is in it?');
    expect(c.project, same(before));
  });

  test('work goes on after the project is closed, and is saved', () async {
    final leave = Completer<void>();
    fake.answer = (r, tool) async {
      await leave.future;
      await tool('project_rename', {'name': 'Renamed by AI'});
      return 'Done';
    };
    await until(() => ai.providers.isNotEmpty);
    final id = c.project.id;
    ai.send(c, ai.chats.create(), 'Go', provider: 'fake', useCopy: false);
    ai.release(c);
    expect(ai.controllerFor(id), same(c));
    ai.release(c);
    leave.complete();
    await until(() => !ai.busy);
    await c.flush();
    expect((await store.load(id)).name, 'Renamed by AI');
    final saved = (await ai.chats.list(id)).single;
    expect(saved.messages.last.text, 'Done');
    expect(saved.sessionId, 's1');
  });

  test('stop ends the request and blocks later edits', () async {
    final started = Completer<Tool>();
    final end = Completer<String>();
    late Map<String, Object?> afterStop;
    fake.answer = (_, tool) {
      started.complete(tool);
      return end.future;
    };
    await until(() => ai.providers.isNotEmpty);
    final chat = ai.chats.create();
    ai.send(c, chat, 'Go', provider: 'fake', useCopy: false);
    await started.future;
    ai.stop();
    expect(ai.busy, isFalse);
    expect(chat.messages.last.error, 'Stopped');
    try {
      final tool = await started.future;
      afterStop = await tool('project_rename', {'name': 'Late'});
    } on Object {
      afterStop = {'isError': true}; // The bridge already refuses it.
    }
    expect(afterStop['isError'], isTrue);
    end.complete('');
    expect(c.project.name, 'P');
  });

  test('the AI can look at footage and at the result', () async {
    late Map<String, Object?> frames;
    late Map<String, Object?> outside;
    late Map<String, Object?> sheet;
    late Map<String, Object?> silent;
    fake.answer = (_, tool) async {
      final id = c.timeline.id;
      frames = await tool('view_frames', {
        'timelineId': id,
        'frames': [0, 30],
      });
      expect(asked['timesUs'], [0, 1000000]);
      expect((asked['scene']! as Map)['height'], lessThanOrEqualTo(640));
      outside = await tool('view_frames', {
        'timelineId': id,
        'frames': [9999],
      });
      sheet = await tool('contact_sheet', {'timelineId': id, 'count': 5});
      silent = await tool('get_transcript', {'timelineId': id});
      return 'Seen';
    };
    await ask('Look');
    final content = (frames['content']! as List).cast<Map>();
    expect(content.map((e) => e['type']), ['text', 'image', 'text', 'image']);
    expect(content[1]['data'], 'AQID');
    expect(outside['isError'], isTrue);
    expect(((sheet['content']! as List)[1] as Map)['data'], 'BAUG');
    expect(asked['timesUs'], [1000000, 3000000, 5000000, 7000000, 9000000]);
    expect(asked['labels'], contains('9.00s f270'));
    expect('$silent', contains('no speech model'));
  });

  test('references and instructions reach the AI', () async {
    final chat = ai.chats.create();
    final picked = File('${dir.path}/look.MP4')..writeAsStringSync('film');
    final path = await ai.chats.keepReference(
      c.project.id,
      chat.id,
      picked,
      'look.MP4',
    );
    expect(File(path).readAsStringSync(), 'film');
    final video = MediaItem(
      id: 'r1',
      kind: MediaKind.video,
      path: path,
      name: 'look.MP4',
      duration: 4 * ticksPerSecond,
      width: 1920,
      height: 1080,
    );
    late Map<String, Object?> seen;
    late Map<String, Object?> unknown;
    fake.answer = (_, tool) async {
      seen = await tool('view_reference', {'referenceId': 'r1', 'count': 2});
      unknown = await tool('view_reference', {'referenceId': 'r2'});
      return 'Seen';
    };
    await until(() => ai.connected && ai.providers.isNotEmpty);
    final before = c.project;
    ai.send(
      c,
      chat,
      '',
      provider: 'fake',
      useCopy: true,
      instructions: [editInstructions['Colour grade']!.first],
      references: [video],
    );
    await until(() => !ai.busy);
    final prompt = fake.requests.last.prompt;
    expect(prompt, contains('r1 (video, 4.0 s)'));
    expect(prompt, contains('Natural and clean: First make all shots match'));
    expect(((seen['content']! as List)[1] as Map)['data'], 'BAUG');
    expect(asked['timesUs'], [1000000, 3000000]);
    expect('${asked['scene']}', contains(path));
    expect(unknown['isError'], isTrue);
    expect(c.project, same(before), reason: 'it is not part of the project');

    // It is still there after a restart, and gone with the chat.
    await until(() => background.contains('end'));
    final saved = (await ai.chats.list(c.project.id)).single;
    expect(saved.title, 'Natural and clean');
    expect(saved.references.single.path, path);
    expect(saved.messages.first.references, ['r1']);
    await ai.deleteChat(c.project.id, saved);
    expect(File(path).existsSync(), isFalse);
    await until(() => fake.forgotten.isNotEmpty);
    expect(fake.forgotten, ['s1']);
  });

  test('the AI can place sound effects', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('single_scene/engine'),
          (call) async => call.method == 'probe'
              ? {
                  'kind': 'audio',
                  'durationUs': 500000,
                  'width': 0,
                  'height': 0,
                  'hasAudio': true,
                }
              : null,
        );
    final original = c.timeline.id;
    late Map<String, Object?> refused;
    fake.answer = (r, tool) async {
      final copy = RegExp(r'\(id (\w+)\)').firstMatch(r.prompt)![1]!;
      Future<Map<String, Object?>> add(String to, int at, [num? volume]) =>
          tool('sound_effect_add', {
            'timelineId': to,
            'name': 'pop',
            'atFrame': at,
            'volume': ?volume,
          });
      refused = await add(original, 0);
      expect((await add(copy, 30, 0.5))['isError'], isNull);
      // No room beside the first, so it gets a track of its own.
      expect((await add(copy, 35))['isError'], isNull);
      return 'Done';
    };
    final before = c.project;
    final chat = await ask('Add pops');
    expect(refused['isError'], isTrue);
    expect(chat.messages.last.edits, 2);
    expect(c.project.media.where((m) => m.name == 'Pop'), hasLength(1));
    final sounds = [
      for (final t in c.timeline.tracks)
        if (t.kind == TrackKind.audio) ...t.clips,
    ];
    expect(sounds.map((s) => s.start / ticksPerSecond), [
      1,
      closeTo(1.17, .01),
    ]);
    c.undo();
    expect(c.project, same(before));
  });

  test('the chosen model is used, and another computer starts anew', () async {
    await until(() => ai.providers['fake']?.models.isNotEmpty ?? false);
    final tool = ai.provider!;
    await ai.choose('fake', (model: 'small', effort: 'max'));
    expect(ai.choiceFor(tool), (model: 'small', effort: null));
    await ai.choose('fake', (model: 'small', effort: 'low'));
    fake.answer = (_, _) async => 'Hi';
    final chat = await ask('One');
    expect(fake.requests.last.model, 'small');
    expect(fake.requests.last.effort, 'low');
    expect(ai.computer, isNotEmpty);

    chat.computer = 'another';
    await ask('Two', chat: chat);
    expect(fake.requests.last.sessionId, isNull);
    expect(fake.requests.last.prompt, contains('User: One'));

    final again = AiSession(
      chats: ai.chats,
      background: Background(),
      pairingFile: File('${dir.path}/none'),
      choicesFile: File('${dir.path}/choices'),
    );
    await again.load();
    expect(again.choiceFor(tool), (model: 'small', effort: 'low'));
    again.dispose();
  });

  test('the sound effects have the same names everywhere', () {
    expect(soundEffects.keys, ToolHost.soundEffects);
  });

  test('desktop apps edit a copy until the user stops them', () async {
    final folder = Directory('${dir.path}/identity');
    await bridge.close();
    bridge = await Bridge.start(
      identity: identity,
      providers: [fake, DesktopProvider(folder)],
      address: '127.0.0.1',
      port: 0,
    );
    await ai.pair(
      Pairing(
        hosts: ['127.0.0.1'],
        port: bridge.port,
        token: identity.token,
        fingerprint: identity.certificateFingerprint,
      ).encode(),
    );
    final input = StreamController<List<int>>();
    final replies = <int, Map<String, Object?>>{};
    final served = serveDesktopApp(folder, input.stream, (line) {
      final reply = (jsonDecode(line) as Map).cast<String, Object?>();
      replies[reply['id']! as int] = reply;
    });
    var next = 0;
    Future<Map<String, Object?>> rpc(String method, [Object? params]) async {
      final id = ++next;
      input.add(
        utf8.encode(
          '${jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': ?params})}\n',
        ),
      );
      await until(() => replies.containsKey(id));
      return (replies[id]!['result']! as Map).cast();
    }

    Future<Map<String, Object?>> tool(String name, [Map? args]) =>
        rpc('tools/call', {'name': name, 'arguments': args ?? {}});

    expect(
      (await rpc('initialize', {
        'protocolVersion': '2025-06-18',
      }))['instructions'],
      contains('contact_sheet'),
    );
    expect('${await rpc('tools/list')}', contains('get_transcript'));
    final early = await tool('get_project');
    expect(early['isError'], isTrue);
    expect('$early', contains('Let desktop apps edit'));

    await until(() => ai.providers.containsKey(desktopProvider));
    final original = c.timeline;
    final chat = ai.chats.create();
    ai.send(
      c,
      chat,
      'Let desktop apps edit',
      provider: desktopProvider,
      useCopy: true,
    );
    await until(() => chat.sessionId != null);
    final read = '${await tool('get_project')}';
    expect(read, contains('id ${c.timeline.id}'));
    expect(read, contains('copy made for you'));
    final refused = await tool('timeline_rename', {
      'timelineId': original.id,
      'name': 'Hacked',
    });
    expect(refused['isError'], isTrue);
    await tool('timeline_rename', {
      'timelineId': c.timeline.id,
      'name': 'From the desk',
    });
    expect(c.timeline.name, 'From the desk');
    expect(chat.messages.last.edits, 1);
    // Undoing the edits leaves the copy itself.
    await tool('undo_my_edits');
    expect(c.project.timelines, hasLength(2));
    expect(c.timeline.name, isNot('From the desk'));

    ai.stop();
    expect(ai.busy, isFalse);
    expect(chat.messages.last.error, isNull);
    await until(() => !File('${folder.path}/desktop.json').existsSync());
    expect((await tool('get_project'))['isError'], isTrue);
    await input.close();
    await served;
  });

  test('another AI gets the earlier conversation as text', () async {
    fake.answer = (_, _) async => 'It is blue';
    final chat = await ask('What colour?');
    chat.sessionId = null;
    await ask('And now?', chat: chat);
    expect(fake.requests.last.prompt, contains('You: It is blue'));
  });
}
