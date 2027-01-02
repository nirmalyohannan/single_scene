import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_bridge/client.dart';
import 'package:scene_bridge/server.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/audio/audio_source.dart';
import 'package:single_scene/audio/search_filter.dart';
import 'package:single_scene/ai/ai_session.dart';
import 'package:single_scene/ai/attachment.dart';
import 'package:single_scene/ai/background.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/ai/edit_instructions.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/editor/sounds_sheet.dart' show soundEffects;
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/grading/scopes.dart';
import 'package:single_scene/photos/web_photos.dart';
import 'package:single_scene/smart/smart_models.dart';

typedef Tool = Future<Map<String, Object?>> Function(String name, Map args);

/// Stands in for Claude or Antigravity behind the real bridge.
class FakeAi implements AgentProvider {
  FakeAi([this.id = 'fake']);
  var _made = 0;

  /// Conversations it still has.
  final kept = <String>{};
  final forgotten = <String>[];
  late Future<String> Function(AgentRequest request, Tool tool) answer;
  final requests = <AgentRequest>[];

  @override
  final String id;
  @override
  String get label => 'Fake';
  @override
  Future<bool> isInstalled() async => true;
  @override
  Future<List<AiModel>> models() async {
    if (problem case final problem?) throw AgentException(problem);
    return const [
      AiModel('small', 'Small', efforts: ['low', 'high']),
    ];
  }

  String? problem;
  @override
  Future<void> forget(String sessionId, Directory workDir) async {
    kept.remove(sessionId);
    forgotten.add(sessionId);
  }

  @override
  Future<void> tidy(Directory workDir) async {}
  @override
  Stream<AgentEvent> run(AgentRequest request) async* {
    requests.add(request);
    final known = request.sessionId;
    if (known != null && !kept.contains(known)) throw AgentSessionLost();
    final session = known ?? '$id${++_made}';
    kept.add(session);
    yield AgentSession(session);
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

/// One video, whose files are empty.
class _YouTube implements AudioSourceProvider {
  _YouTube(this.dir);
  final Directory dir;
  SearchFilter? filter;
  var waits = false;
  var cancelled = 0;
  final _done = Completer<String>();

  /// The lines of every download, or null for sound.
  final fetched = <int?>[];

  @override
  Stream<(String, double)> get progress => const Stream.empty();
  @override
  Future<List<FoundSound>> search(
    String words, [
    SearchFilter filter = const SearchFilter(),
  ]) async {
    this.filter = filter;
    return const [
      FoundSound(
        id: 'abcdefghijk',
        title: 'Green screen',
        author: 'Someone',
        duration: 20 * ticksPerSecond,
        address: 'https://www.youtube.com/watch?v=abcdefghijk',
      ),
    ];
  }

  @override
  Future<List<VideoQuality>> qualities(FoundSound video) async => [
    for (final n in [2160, 1080, 360])
      VideoQuality(lines: n, rate: 30, bytes: 1, picture: '$n', sound: '140'),
  ];
  @override
  Future<String> download(FoundSound sound, [VideoQuality? quality]) async {
    fetched.add(quality?.lines);
    if (waits) return _done.future;
    final name = quality == null ? 'sound.webm' : 'film.mp4';
    return (await File('${dir.path}/$name').create()).path;
  }

  @override
  Future<void> cancel(FoundSound sound, [VideoQuality? quality]) async {
    cancelled++;
    if (!_done.isCompleted) {
      _done.completeError(PlatformException(code: 'cancelled'));
    }
  }

  @override
  Future<void> clear() async {}
}

/// Two photos, of which the second is not given out.
class _Photos implements PhotoSource {
  _Photos(this.dir, this.picture);
  final Directory dir;
  final Uint8List picture;
  PhotoFilter? filter;
  var closed = 0;

  static FoundPhoto _photo(String name) => FoundPhoto(
    title: name,
    file: Uri.parse('https://example.org/$name.png'),
    small: Uri.parse('https://example.org/small/$name'),
    page: Uri.parse('https://example.org/$name'),
    width: 2000,
    height: 1000,
    author: 'Someone',
    licence: 'CC BY 4.0',
  );

  @override
  Future<PhotoBatch> search(String words, PhotoFilter filter, int from) async {
    this.filter = filter;
    return (photos: [_photo('sky'), _photo('sea')], next: null);
  }

  @override
  Future<Uint8List> small(FoundPhoto photo) async => photo.title == 'sky'
      ? picture
      : throw const PhotoException('There is no small picture');
  @override
  Future<String> fetch(FoundPhoto photo, void Function(double) _) async =>
      photo.title == 'sky'
      ? (await File('${dir.path}/sky.png').writeAsBytes(picture)).path
      : throw const PhotoException('The site does not give it out');
  @override
  Future<void> close() async => closed++;
}

/// A picture that gets lighter and bluer from left to right.
Future<Uint8List> _shaded() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  for (var x = 0; x < 64; x++) {
    canvas.drawRect(
      ui.Rect.fromLTWH(x.toDouble(), 0, 1, 36),
      ui.Paint()..color = ui.Color.fromARGB(255, x * 3, x * 3, 20 + x * 3),
    );
  }
  final image = await recorder.endRecording().toImage(64, 36);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return Uint8List.sublistView(data!);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // Use the real network, on this computer only.
  late Directory dir;
  late Identity identity;
  late Bridge bridge;
  late FakeAi fake;
  late FakeAi other;
  late ProjectStore store;
  late AiSession ai;
  late _YouTube youTube;
  late _Photos photos;
  late Uint8List shaded;
  late EditorController c;
  final background = <String>[];
  var asked = const <Object?, Object?>{};

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('ai_test');
    identity = await Identity.load(Directory('${dir.path}/identity'));
    shaded = await _shaded();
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
    other = FakeAi('other');
    for (final a in [fake, other]) {
      a.answer = (_, _) async => 'Hi';
    }
    final chosen = File('${dir.path}/choices');
    if (chosen.existsSync()) chosen.deleteSync();
    bridge = await Bridge.start(
      identity: identity,
      providers: [fake, other],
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
      memories: Directory('${dir.path}/memories'),
      youTube: (_) => youTube,
      photos: () => photos,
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
    ai.send(c, used, text, useCopy: copy);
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
    expect(fake.requests.last.sessionId, 'fake1');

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
    ai.send(c, ai.chats.create(), 'Go', useCopy: false);
    ai.release(c);
    expect(ai.controllerFor(id), same(c));
    ai.release(c);
    leave.complete();
    await until(() => !ai.busy);
    await c.flush();
    expect((await store.load(id)).name, 'Renamed by AI');
    final saved = (await ai.chats.list(id)).single;
    expect(saved.messages.last.text, 'Done');
    expect(saved.memories.values.single.sessionId, 'fake1');
    expect(saved.messages.last.ai, 'Fake');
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
    ai.send(c, chat, 'Go', useCopy: false);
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

  test('files and instructions reach the AI', () async {
    final chat = ai.chats.create();
    final picked = File('${dir.path}/look.MP4')..writeAsStringSync('film');
    final path = await ai.chats.keepAttachment(
      c.project.id,
      chat.id,
      picked,
      'look.MP4',
    );
    expect(File(path).readAsStringSync(), 'film');
    final video = Attachment.ofMedia(
      MediaItem(
        id: 'r1',
        kind: MediaKind.video,
        path: path,
        name: 'look.MP4',
        duration: 4 * ticksPerSecond,
        width: 1920,
        height: 1080,
      ),
    );
    final script = File('${dir.path}/script')..writeAsStringSync('é' * 20005);
    final notes = Attachment(
      id: 'r3',
      kind: await Attachment.kindOfFile(script),
      path: script.path,
      name: 'script.txt',
      size: 1,
    );
    expect(notes.kind, AttachmentKind.text);
    late Map<String, Object?> read;
    late Map<String, Object?> rest;
    late Map<String, Object?> used;
    late Map<String, Object?> again;
    late Map<String, Object?> useless;
    late Map<String, Object?> seen;
    late Map<String, Object?> unknown;
    fake.answer = (_, tool) async {
      seen = await tool('open_attachment', {'attachmentId': 'r1', 'count': 2});
      unknown = await tool('open_attachment', {'attachmentId': 'r2'});
      read = await tool('open_attachment', {'attachmentId': 'r3'});
      rest = await tool('open_attachment', {
        'attachmentId': 'r3',
        'fromCharacter': 20000,
      });
      used = await tool('attachment_to_project', {'attachmentId': 'r1'});
      again = await tool('attachment_to_project', {'attachmentId': 'r1'});
      useless = await tool('attachment_to_project', {'attachmentId': 'r3'});
      return 'Seen';
    };
    await until(() => ai.connected && ai.providers.isNotEmpty);
    final before = c.project;
    ai.send(
      c,
      chat,
      '',
      useCopy: true,
      instructions: [editInstructions['Colour grade']!.first],
      attachments: [video, notes],
    );
    await until(() => !ai.busy);
    final prompt = fake.requests.last.prompt;
    expect(prompt, contains('r1 "look.MP4" (video, 4.0 s)'));
    expect(prompt, contains('Natural and clean: First make all shots match'));
    expect(((seen['content']! as List)[1] as Map)['data'], 'BAUG');
    expect(asked['timesUs'], [1000000, 3000000]);
    expect('${asked['scene']}', contains(path));
    expect(unknown['isError'], isTrue);
    String said(Map<String, Object?> result) =>
        ((result['content']! as List).first as Map)['text'] as String;
    expect(said(read), 'é' * 20000);
    expect('$read', contains('fromCharacter 20000'));
    expect(said(rest), 'é' * 5);
    expect(useless['isError'], isTrue);
    final media = jsonDecode(said(used)) as Map;
    expect((jsonDecode(said(again)) as Map)['mediaId'], media['mediaId']);
    final item = c.project.media.last;
    expect(item.id, media['mediaId']);
    expect(item.path, isNot(path), reason: 'the chat can be deleted');
    expect(File(item.path).readAsStringSync(), 'film');
    expect(c.project.media, hasLength(before.media.length + 1));
    c.undo();
    expect(c.project.timelines, before.timelines);
    expect(c.project.media.last, item, reason: 'files stay');

    // It is still there after a restart, and gone with the chat.
    await until(() => background.contains('end'));
    final saved = (await ai.chats.list(c.project.id)).single;
    expect(saved.title, 'Natural and clean');
    expect(saved.attachments.first.path, path);
    expect(saved.messages.first.attachments, ['r1', 'r3']);
    await ai.deleteChat(c.project.id, saved);
    expect(File(path).existsSync(), isFalse);
    await until(() => fake.forgotten.isNotEmpty);
    expect(fake.forgotten, ['fake1']);
  });

  test('the AI can select an object and blur behind it', () async {
    SmartModels.forget();
    addTearDown(SmartModels.forget);
    final engine = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('single_scene/engine'), (
          call,
        ) async {
          engine.add(call);
          return switch (call.method) {
            'modelSupport' => 'yes',
            'remake' => 0,
            'probe' => {
              'kind': 'video',
              'durationUs': 4000000,
              'width': 1920,
              'height': 1080,
              'hasAudio': false,
              'isHdr': false,
            },
            _ => null,
          };
        });
    await c.models.check();
    final media = c
        .run([
          const CommandCall('media_add', {
            'kind': 'video',
            'path': '/v',
            'name': 'v',
            'durationTicks': 4 * ticksPerSecond,
            'width': 1920,
            'height': 1080,
          }),
        ])!
        .createdIds
        .single;
    c.edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': media});
    final results = <Map<String, Object?>>[];
    fake.answer = (_, tool) async {
      // It edits a copy, whose clips have other ids.
      final clip = c.mainTrack.clips.last.id;
      Future<void> run(String name, [Map<String, Object?> more = const {}]) =>
          tool(name, {
            'timelineId': c.timeline.id,
            'clipId': clip,
            ...more,
          }).then(results.add);
      final at = {
        'atFrame':
            c.timeline.frameRate.floorFrame(c.mainTrack.clips.last.start) + 30,
        'x': 0.5,
        'y': 0.5,
        'name': 'Red car',
      };
      await run('object_find', at);
      for (final m in SmartModel.values) {
        Directory(c.models.path(m)).createSync(recursive: true);
      }
      await run('object_find', {...at, 'atFrame': 100000});
      await run('object_find', at);
      await run('find_depth');
      await run('object_remove', {'objectId': 'nothing'});
      await run('object_remove', {'objectId': c.project.findings.first.id});
      await run('clip_improve', {'what': 'less_noise'});
      // Four seconds of this size take too long to wait for.
      await run('clip_improve', {'what': 'more_pixels'});
      await run('clip_improve', {'what': 'brighter', 'strength': 0.5});
      await run('clip_improve', {'what': 'brighter', 'strength': 7});
      // It is not slow.
      await run('clip_improve', {'what': 'smooth_slow_motion'});
      await run('clip_split_sounds');
      await run('people_find', {'what': 'edges'});
      await run('people_find', {'what': 'body'});
      final body = c.project.findings.lastWhere(
        (f) => f.kind == FindingKind.body,
      );
      // Parts of people are for colours only.
      await run('object_remove', {'objectId': body.id});
      final object = {'objectId': c.project.findings.first.id};
      // The clip has other footage now.
      await run('clip_keep_middle', object);
      return 'Done';
    };
    addTearDown(() => c.models.folder.deleteSync(recursive: true));
    await ask('Select the car');
    expect(results.map((r) => r['isError'] ?? false), reason: '$results', [
      true,
      true,
      false,
      false,
      true,
      false,
      false,
      true,
      false,
      true,
      true,
      true,
      false,
      false,
      true,
      true,
    ]);
    expect('${results[7]}', contains('minutes'));
    expect('${results[13]}', allOf(contains('hair'), contains('clothes')));
    expect(
      [
        for (final call in engine)
          if (call.method == 'remake') (call.arguments as Map)['kind'],
      ],
      ['erase', 'denoise', 'brighten'],
    );
    expect('${results.first}', contains('Smart tools'));
    final followed =
        engine.singleWhere((c) => c.method == 'followObject').arguments as Map;
    expect(followed['touches'], [0.5, 0.5, 1]);
    expect(followed['atUs'], 1000000);
    final [object, depth] = [
      for (final f in c.project.findings)
        if (f.mediaId == media) f,
    ];
    expect(object.name, 'Red car');
    expect('${results[2]}', contains(object.id));
    final edited = c.mainTrack.clips.last;
    // Without the car the distances are others.
    expect(
      c.project.findings.firstWhere((f) => f.id == edited.depthId).path,
      isNot(depth.path),
    );
    expect(
      c.project.mediaById(edited.mediaId).name,
      'v without Red car, less noise, brighter',
    );
    expect(edited.valueAt(ClipProp.focusBlur, edited.start), 0.5);
  });

  test('the AI can hold clips still and let things follow', () async {
    final engine = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('single_scene/engine'), (
          call,
        ) async {
          engine.add(call);
          final args = call.arguments;
          return switch (call.method) {
            'modelSupport' => 'yes',
            'steadyZoom' => 1.0823,
            'filmedPlace' => Float64List.fromList([0.4, 0.6]),
            'objectPlaces' => Float64List.fromList([
              for (final t in (args as Map)['timesUs'] as Int64List) ...[
                0.3 + t / 1e7,
                0.5,
                0.2 + t / 1e7,
                0.4,
                0.4 + t / 1e7,
                0.6,
                1.0,
              ],
            ]),
            'scenePlaces' => Float64List.fromList([
              for (final _ in (args as Map)['timesUs'] as Int64List) ...[
                0.5,
                0.5,
                1.0,
                0.0,
                1.0,
              ],
            ]),
            _ => null,
          };
        });
    await c.models.check();
    for (final m in SmartModel.values) {
      Directory(c.models.path(m)).createSync(recursive: true);
    }
    addTearDown(() => c.models.folder.deleteSync(recursive: true));
    final media = c
        .run([
          const CommandCall('media_add', {
            'kind': 'video',
            'path': '/v',
            'name': 'v',
            'durationTicks': 4 * ticksPerSecond,
            'width': 1920,
            'height': 1080,
          }),
        ])!
        .createdIds
        .single;
    c.edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': media});
    final results = <Map<String, Object?>>[];
    late String text, clip;
    fake.answer = (_, tool) async {
      final timeline = c.timeline.id;
      clip = c.mainTrack.clips.last.id;
      final from = c.timeline.frameRate.floorFrame(
        c.mainTrack.clips.last.start,
      );
      Future<Map<String, Object?>> run(
        String name,
        Map<String, Object?> args,
      ) async {
        final result = await tool(name, {'timelineId': timeline, ...args});
        results.add(result);
        return result;
      }

      await run('clip_stabilise', {'clipId': clip, 'strength': 0.8});
      await run('object_find', {
        'clipId': clip,
        'atFrame': from + 30,
        'x': 0.5,
        'y': 0.5,
        'name': 'Face',
      });
      final face = c.project.findings
          .firstWhere((f) => f.kind == FindingKind.object)
          .id;
      c.editor.apply([
        CommandCall('text_add', {
          'timelineId': timeline,
          'startFrame': from,
          'durationFrames': 30,
          'text': 'Hi',
        }),
      ]);
      text = c.timeline.tracks.last.clips.last.id;
      await run('clip_follow', {
        'clipId': text,
        'objectId': face,
        'atFrame': from,
      });
      await run('clip_follow', {'clipId': text, 'atFrame': from});
      await run('clip_follow', {'clipId': clip, 'atFrame': from});
      await run('object_hide', {
        'clipId': clip,
        'objectId': face,
        'how': 'pixels',
      });
      await run('object_hide', {'clipId': clip, 'objectId': 'nothing'});
      await run('clip_keep_middle', {'clipId': clip, 'objectId': face});
      return 'Done';
    };
    await ask('Hold it still');
    expect(results.map((r) => r['isError'] ?? false), reason: '$results', [
      false, false, false, false, true, false, true, false, //
    ]);
    expect('${results.first}', contains('1.082'));
    // It chose a place on the steady picture.
    final followed =
        engine.singleWhere((c) => c.method == 'followObject').arguments as Map;
    expect(followed['touches'], [0.4, 0.6, 1]);
    final asked =
        engine.lastWhere((c) => c.method == 'objectPlaces').arguments as Map;
    expect((asked['steady'] as Map)['strength'], 0.8);
    final edited = c.mainTrack.clips.firstWhere((x) => x.id == clip);
    final area = edited.areas.single;
    expect(area.mask.shape, MaskShape.circle);
    expect(area.props[ClipProp.fxPixels]!.fixed, greaterThan(0.5));
    expect(area.props[ClipProp.maskX]!.moves, isTrue);
    expect(edited.prop(ClipProp.x).moves, isTrue);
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

  test('music and footage come from YouTube', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('single_scene/engine'),
          (call) async => call.method == 'probe'
              ? {
                  'kind': '${(call.arguments as Map)['path']}'.endsWith('mp4')
                      ? 'video'
                      : 'audio',
                  'durationUs': 20000000,
                  'width': 1920,
                  'height': 1080,
                  'hasAudio': true,
                }
              : null,
        );
    youTube = _YouTube(dir);
    final answers = <Map<String, Object?>>[];
    Map<String, Object?> read(Map<String, Object?> answer) => (jsonDecode(
      ((answer['content']! as List).first as Map)['text'] as String,
    ) as Map).cast<String, Object?>();
    fake.answer = (r, tool) async {
      final copy = RegExp(r'\(id (\w+)\)').firstMatch(r.prompt)![1]!;
      final found = read(
        await tool('search_youtube', {
          'query': 'green screen',
          'resolution': '4k',
          'reusable': true,
        }),
      );
      answers.add(found);
      final id = ((found['results']! as List).single as Map)['id'];
      for (final kind in ['video', 'sound', 'sound']) {
        answers.add(
          read(await tool('add_from_youtube', {'videoId': id, 'kind': kind})),
        );
      }
      final placed = await tool('clip_add', {
        'timelineId': copy,
        'trackId': c.project.timelineById(copy).tracks.first.id,
        'mediaId': answers[1]['mediaId'],
        'sourceInFrame': 30,
        'durationFrames': 60,
      });
      expect(placed['isError'], isNull);
      for (final wrong in [
        {'videoId': '../../etc', 'kind': 'video'},
        {'videoId': id, 'kind': 'all'},
      ]) {
        final refused = await tool('add_from_youtube', wrong);
        expect(refused['isError'], isTrue);
      }
      return 'Done';
    };
    final before = c.project;
    await ask('Add a green screen clip');
    expect(youTube.filter!.lines, FoundLines.fourK);
    expect(youTube.filter!.reusable, isTrue);
    expect(youTube.fetched, [1080, null], reason: 'the same sound only once');
    expect(answers[3]['mediaId'], answers[2]['mediaId']);
    expect(answers[1]['resolution'], '1080p');
    final added = c.project.mediaById(answers[1]['mediaId']! as String);
    expect(added.sourceUrl, 'https://www.youtube.com/watch?v=abcdefghijk');
    expect(added.sourceAuthor, 'Someone');
    expect(c.timeline.tracks.first.clips, hasLength(2));
    c.undo();
    expect(c.project.timelines, before.timelines);
    expect(c.project.media, contains(added), reason: 'files stay');
  });

  test('the AI reads playlists and adds to them when asked', () async {
    youTube = _YouTube(dir);
    await c.playlists.add('Travel', [
      const FoundSound(
        id: 'zzzzzzzzzzz',
        title: 'Road song',
        author: 'A band',
        duration: 20 * ticksPerSecond,
        address: 'https://www.youtube.com/watch?v=zzzzzzzzzzz',
      ),
    ]);
    late Object? read;
    late Map<String, Object?> added;
    fake.answer = (r, tool) async {
      Map<String, Object?> of(Map<String, Object?> a) => (jsonDecode(
        ((a['content']! as List).first as Map)['text'] as String,
      ) as Map).cast();
      read = of(await tool('list_playlists', {}))['playlists'];
      // Known from the playlist, so nothing is searched.
      added = await tool('add_from_youtube', {
        'videoId': 'zzzzzzzzzzz',
        'kind': 'sound',
      });
      expect(youTube.filter, isNull);
      final saved = await tool('save_to_playlist', {
        'playlist': 'Green',
        'videoId': 'abcdefghijk',
      });
      expect(saved['isError'], isNull);
      for (final wrong in [
        {'playlist': ' ', 'videoId': 'abcdefghijk'},
        {'playlist': 'Green', 'videoId': 'nope'},
      ]) {
        expect((await tool('save_to_playlist', wrong))['isError'], isTrue);
      }
      return 'Done';
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('single_scene/engine'),
          (call) async => call.method == 'probe'
              ? {
                  'kind': 'audio',
                  'durationUs': 20000000,
                  'width': 0,
                  'height': 0,
                  'hasAudio': true,
                }
              : null,
        );
    await ask('Use my travel playlist');
    expect(read, [
      {
        'name': 'Travel',
        'sounds': [
          {
            'id': 'zzzzzzzzzzz',
            'title': 'Road song',
            'author': 'A band',
            'seconds': 20,
          },
        ],
      },
    ]);
    expect(added['isError'], isNull);
    expect(c.project.media.last.name, 'Road song');
    final kept = await ProjectStore(store.root).loadPlaylists();
    expect(kept.last.name, 'Green');
    expect(kept.last.sounds.single.title, 'Green screen');
    store.playlistsFile.deleteSync();
  });

  // The app's own tools

  Map<String, Object?> read(Map<String, Object?> answer) {
    final text = ((answer['content']! as List).first as Map)['text'] as String;
    if (answer['isError'] == true) return {'refused': text};
    return (jsonDecode(text) as Map).cast<String, Object?>();
  }

  /// Answers the engine's calls that [answers] names.
  final calls = <String>[];
  void engine(Map<String, Object? Function(Map args)> answers) {
    calls.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        calls.add(call.method);
        return answers[call.method]?.call(call.arguments as Map? ?? const {});
      },
    );
  }

  /// Lets the AI use tools on its copy, and returns what [use] returns.
  Future<T> using<T>(
    Future<T> Function(
      Future<Map<String, Object?>> Function(String name, [Map args]) tool,
      String timeline,
      String clip,
    )
    use,
  ) async {
    late T result;
    Object? problem;
    fake.answer = (r, tool) async {
      try {
        final copy = RegExp(r'\(id (\w+)\)').firstMatch(r.prompt)![1]!;
        final clip = c.project.timelineById(copy).tracks.first.clips.first.id;
        result = await use(
          (name, [args = const {}]) async => read(
            await tool(name, {
              if (ToolHost.tools.firstWhere((t) => t['name'] == name) case {
                'inputSchema': {'properties': final Map properties},
              }) ...{
                if (properties.containsKey('timelineId')) 'timelineId': copy,
                if (properties.containsKey('clipId')) 'clipId': clip,
              },
              ...args,
            }),
          ),
          copy,
          clip,
        );
      } on Object catch (e) {
        problem = e;
      }
      return 'Done';
    };
    await ask('Do it');
    if (problem != null) fail('$problem');
    return result;
  }

  Clip clip() => c.timeline.tracks.first.clips.first;

  test('no tool of the app is out of reach for the AI', () {
    final tools = {for (final t in ToolHost.tools) t['name']! as String};
    // What files and measurements need goes through these instead.
    const instead = {
      'media_add': ToolHost.addWebPhoto,
      'lut_add': ToolHost.attachmentToProject,
      'font_add': ToolHost.attachmentToProject,
      'media_set_beats': ToolHost.findBeats,
      'finding_add': ToolHost.findObject,
      'clip_use_media': ToolHost.improveClip,
      'clip_split_audio': ToolHost.splitSound,
    };
    expect(commandSpecs.keys.where((n) => !tools.contains(n)).toSet(), {
      ...instead.keys,
      'media_remove', // Only the user takes files out of the project.
    });
    expect(tools, containsAll(instead.values.toSet()));
    expect(tools, hasLength(ToolHost.tools.length));
  });

  test('every tool has something behind it', () async {
    await using((tool, _, _) async {
      for (final t in ToolHost.tools) {
        final name = t['name']! as String;
        final answer = await tool(name, {'timelineId': 'none'});
        expect(
          '${answer['refused']}',
          isNot(contains('Unknown')),
          reason: name,
        );
      }
    });
  });

  test('the AI can look for photos on the web and add one', () async {
    photos = _Photos(dir, shaded);
    engine({
      'probe': (_) => {
        'kind': 'image',
        'durationUs': 0,
        'width': 64,
        'height': 36,
        'hasAudio': false,
      },
    });
    late List<Object?> shown;
    fake.answer = (r, tool) async {
      final found = await tool('search_web_photos', {
        'query': 'sky',
        'reusable': true,
        'shape': 'wide',
      });
      shown = found['content']! as List;
      final ids = [
        for (final part in shown)
          if (part case {'text': final String text})
            (jsonDecode(text) as Map)['id'],
      ];
      final first = read(await tool('add_web_photo', {'photoId': ids.first}));
      final again = read(await tool('add_web_photo', {'photoId': ids.first}));
      expect(first['mediaId'], again['mediaId']);
      expect(first['credit'], contains('Someone'));
      expect(
        read(await tool('add_web_photo', {'photoId': ids.last}))['refused'],
        contains('does not give it out'),
      );
      expect(
        read(await tool('add_web_photo', {'photoId': '../x'}))['refused'],
        isNotNull,
      );
      return 'Done';
    };
    await ask('Add a sky');
    expect(ai.busy, isFalse);
    expect(
      [for (final p in shown) (p! as Map)['type']],
      ['text', 'image', 'text'],
    );
    expect((shown[1]! as Map)['mimeType'], 'image/png');
    expect(photos.filter!.reusable, isTrue);
    expect(photos.filter!.shape, PhotoShape.wide);
    expect(photos.closed, 1);
    final added = c.project.media.where((m) => m.kind == MediaKind.image);
    expect(added.single.sourceUrl, 'https://example.org/sky');
    expect(added.single.duration, 0);
  });

  test('the AI can measure sound: beats, loudness and silences', () async {
    final id = c.project.media.single.id;
    c.editor.apply([
      CommandCall('media_add', const {
        'kind': 'video',
        'path': '/b',
        'name': 'b',
        'durationTicks': 10 * ticksPerSecond,
        'hasAudio': true,
      }),
    ]);
    final heard = c.project.media.firstWhere((m) => m.id != id).id;
    c.edit('clip_delete', {'clipId': clip().id});
    c.edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': heard});
    engine({
      // A beat every half second.
      'onsets': (_) => Float32List.fromList([
        for (var i = 0; i < 1000; i++) i % 50 == 0 ? 1 : 0,
      ]),
      'loudness': (_) => -20.0,
      // Loud, with silence from 4 to 6 seconds.
      'waveform': (_) => Uint8List.fromList([
        for (var i = 0; i < 1000; i++) i >= 400 && i < 600 ? 1 : 200,
      ]),
    });
    final (beats, loud, quiet, cut) = await using((tool, _, _) async {
      final beats = await tool('find_beats');
      final loud = await tool('match_loudness');
      final quiet = await tool('find_silences');
      final cut = await tool('clip_cut_out', {
        'parts': quiet['parts'],
        'ripple': true,
      });
      return (beats, loud, quiet, cut);
    });
    expect(beats['beats'], greaterThan(10));
    expect(c.project.mediaById(heard).beats, hasLength(beats['beats']! as int));
    expect(loud['volume'], closeTo(1.995, 0.01));
    expect(cut['refused'], isNull);
    expect((quiet['parts']! as List), hasLength(1));
    expect(c.timeline.duration / ticksPerSecond, closeTo(8.2, 0.3));
  });

  test('the AI can make captions from speech and from a file', () async {
    final heard = c.editor
        .apply([
          const CommandCall('media_add', {
            'kind': 'video',
            'path': '/b',
            'name': 'b',
            'durationTicks': 10 * ticksPerSecond,
            'hasAudio': true,
          }),
        ])
        .createdIds
        .single;
    c.edit('clip_add', {'trackId': c.mainTrack.id, 'mediaId': heard});
    var words = <Map<String, Object?>>[];
    engine({
      'speechLanguages': (_) => ['en-IN'],
      'mayReadSpeech': (_) => true,
      'startSpeech': (_) => words,
    });
    final chat = ai.chats.create();
    final file = File('${dir.path}/words.srt')
      ..writeAsStringSync('1\n00:00:01,000 --> 00:00:02,000\nFrom a file\n');
    final attached = Attachment(
      id: 's1',
      kind: AttachmentKind.text,
      path: file.path,
      name: 'words.srt',
      size: 1,
    );
    chat.attachments.add(attached);
    List<Clip> texts(String id) => [
      for (final t in c.project.timelineById(id).tracks)
        for (final x in t.clips)
          if (x.text != null) x,
    ];
    final tracks = c.timeline.tracks.length;
    fake.answer = (r, tool) async {
      final copy = RegExp(r'\(id (\w+)\)').firstMatch(r.prompt)![1]!;
      final none = read(await tool('captions_add', {'timelineId': copy}));
      expect(none['refused'], 'There are no captions');
      expect(c.project.timelineById(copy).tracks, hasLength(tracks));
      words = [
        {'timeUs': 0, 'text': 'Hello'},
        {'timeUs': 500000, 'text': 'there.'},
      ];
      final spoken = read(
        await tool('captions_add', {
          'timelineId': copy,
          'highlightWords': true,
        }),
      );
      expect(spoken['clipIds'], hasLength(1));
      expect(texts(copy).single.text!.text, 'Hello there.');
      expect(texts(copy).single.text!.highlight, '#FFCC00');
      final fromFile = read(
        await tool('captions_add', {
          'timelineId': copy,
          'attachmentId': attached.id,
        }),
      );
      expect(fromFile['clipIds'], hasLength(1));
      expect(texts(copy).map((x) => x.text!.text), contains('From a file'));
      return 'Done';
    };
    await ask('Add captions', chat: chat);
    expect(chat.messages.last.error, isNull);
    expect(chat.messages.last.text, 'Done');
  });

  test('the AI can correct, match, measure and pick colours', () async {
    final pixels = ScopePixels(
      2,
      1,
      Uint8List.fromList([20, 200, 30, 255, 20, 200, 30, 255]),
    );
    engine({
      'stills': (args) => [for (final _ in args['timesUs'] as List) shaded],
      'framePixels': (_) => {
        'width': pixels.width,
        'height': pixels.height,
        'bytes': pixels.bytes,
      },
    });
    final file = File('${dir.path}/style.png')..writeAsBytesSync(shaded);
    final photo = c.editor
        .apply([
          CommandCall('media_add', {
            'kind': 'image',
            'path': file.path,
            'name': 'style',
            'width': 64,
            'height': 36,
          }),
        ])
        .createdIds
        .single;
    final answers = await using(
      (tool, _, _) async => [
        await tool('colour_auto'),
        await tool('measure_colours', {'frame': 0}),
        await tool('colour_pick', {
          'atFrame': 0,
          'x': 0.5,
          'y': 0.5,
          'use': 'range',
        }),
        await tool('colour_match_photo', {'mediaId': photo}),
        await tool('colour_match_photo', {'mediaId': 'none'}),
        await tool('measure_colours', {'frame': 99999}),
      ],
    );
    expect(answers[0]['refused'], contains('too little'));
    final light = answers[1]['light']! as Map;
    expect(light['darkest'] as num, lessThan(0.1));
    expect(light['brightest'] as num, greaterThan(0.6));
    expect(answers[2]['range'], isNotNull);
    expect(answers[3]['grade'], isNotNull);
    expect(clip().grade.range, isNotNull, reason: 'a match keeps the range');
    expect(answers[4]['refused'], isNotNull);
    expect(answers[5]['refused'], isNotNull);
  });

  test('the AI can use and save filters and text styles', () async {
    engine(const {});
    c.addText('One');
    final text = c.timeline.tracks
        .expand((t) => t.clips)
        .firstWhere((x) => x.text != null)
        .id;
    expect(text, isNotEmpty);
    await using((tool, timeline, _) async {
      final all = await tool('list_styles');
      expect(all['filters'], contains('Golden'));
      expect(all['textStyles'], contains('Comic'));
      expect((await tool('filter_use', {'name': 'golden'}))['refused'], isNull);
      expect(
        (await tool('filter_use', {'name': 'Nothing'}))['refused'],
        contains('list_styles'),
      );
      final copied = c.project
          .timelineById(timeline)
          .tracks
          .expand((t) => t.clips)
          .firstWhere((x) => x.text != null)
          .id;
      final used = await tool('text_style_use', {
        'clipId': copied,
        'name': 'Comic',
      });
      expect(used['changed'], 1);
      expect(
        (await tool('style_save', {'kind': 'filter', 'name': 'Mine'}))['saved'],
        'Mine',
      );
      for (final name in ['mine', 'Golden']) {
        expect(
          (await tool('style_save', {
            'kind': 'filter',
            'name': name,
          }))['refused'],
          contains('in use'),
        );
      }
    });
    expect(clip().grade.isNone, isFalse);
    expect(c.savedLooks.map((l) => l.name), contains('Mine'));
    expect(
      c.timeline.tracks
          .expand((t) => t.clips)
          .firstWhere((x) => x.text != null)
          .text!
          .color,
      '#FFCC00',
    );
  });

  test('the AI exports only to the gallery, and reports problems', () async {
    Map<Object?, Object?>? exported;
    engine({
      'encoderFor': (args) =>
          (args['width'] as int) * (args['height'] as int) > 1920 * 1080
          ? null
          : {'mime': 'video/hevc', 'bitRate': 1},
      'export': (args) {
        exported = args;
        return 'content://saved';
      },
    });
    final (done, large) = await using(
      (tool, _, _) async => (
        await tool('export_video', {'quality': 'best'}),
        await tool('export_video', {'lines': 2160}),
      ),
    );
    expect(done['saved'], contains('gallery'));
    expect((exported!['settings']! as Map)['quality'], 'best');
    expect(large['refused'], contains('1080'));
    expect(calls, isNot(contains('share')));
    expect(c.engine.work.now, isNull);
  });

  test('an export of the AI ends with the request', () async {
    final started = Completer<void>();
    final end = Completer<Object?>();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        switch (call.method) {
          case 'encoderFor':
            return {'mime': 'video/hevc', 'bitRate': 1};
          case 'export':
            started.complete();
            return end.future;
          case 'cancelExport':
            if (!end.isCompleted) {
              end.completeError(PlatformException(code: 'cancelled'));
            }
        }
        return null;
      },
    );
    fake.answer = (r, tool) async {
      final copy = RegExp(r'\(id (\w+)\)').firstMatch(r.prompt)![1]!;
      await tool('export_video', {'timelineId': copy});
      return 'Done';
    };
    await until(() => ai.connected && ai.providers.isNotEmpty);
    ai.send(c, ai.chats.create(), 'Export it', useCopy: true);
    await started.future;
    expect(c.engine.work.now?.title, 'Exporting');
    ai.stop();
    await until(() => c.engine.work.now == null);
    expect(end.isCompleted, isTrue);
  });

  test('a download ends with the request', () async {
    youTube = _YouTube(dir)..waits = true;
    fake.answer = (r, tool) async {
      await tool('add_from_youtube', {
        'videoId': 'abcdefghijk',
        'kind': 'sound',
      });
      return 'Done';
    };
    await until(() => ai.connected && ai.providers.isNotEmpty);
    ai.send(c, ai.chats.create(), 'Add music', useCopy: true);
    await until(() => youTube.fetched.isNotEmpty);
    ai.stop();
    await until(() => youTube.cancelled == 1);
    expect(c.project.media, hasLength(1));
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

    // As if it had been written with another computer.
    final memory = chat.memories.values.single;
    chat.memories
      ..clear()
      ..[('another', 'fake')] = memory;
    await ask('Two', chat: chat);
    expect(fake.requests.last.sessionId, isNull);
    expect(fake.requests.last.prompt, contains('User: One'));
    expect(chat.memories, hasLength(2));

    final again = AiSession(
      chats: ai.chats,
      background: Background(),
      pairingFile: File('${dir.path}/none'),
      choicesFile: File('${dir.path}/choices'),
      memories: Directory('${dir.path}/memories'),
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
    await ai.chooseProvider(desktopProvider);
    final chat = ai.chats.create();
    ai.send(c, chat, 'Let desktop apps edit', useCopy: true);
    await until(() => File('${folder.path}/desktop.json').existsSync());
    await until(() => File('${folder.path}/desktop.json').lengthSync() > 0);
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

  test('a chat goes on with another AI, and back', () async {
    fake.answer = (_, _) async => 'It is blue';
    other.answer = (_, _) async => 'It is green';
    final chat = await ask('One');
    await ai.chooseProvider('other');
    await ask('Two', chat: chat);
    expect(fake.requests, hasLength(1));
    var prompt = other.requests.single.prompt;
    expect(other.requests.single.sessionId, isNull);
    expect(prompt, contains('User: One'));
    expect(prompt, contains('AI: It is blue'));

    // The first AI still knows its part, and hears only of the rest.
    await ai.chooseProvider('fake');
    await ask('Three', chat: chat);
    prompt = fake.requests.last.prompt;
    expect(fake.requests.last.sessionId, 'fake1');
    expect(prompt, isNot(contains('User: One')));
    expect(prompt, contains('User: Two'));
    expect(prompt, contains('AI: It is green'));
    await ask('Four', chat: chat);
    expect(fake.requests.last.prompt, isNot(contains('User: ')));
    expect(chat.messages.where((m) => !m.fromUser).map((m) => m.ai), [
      'Fake', 'Fake', 'Fake', 'Fake', //
    ]);

    // Everything is there after a restart, and gone from both with the chat.
    await until(() => background.where((b) => b == 'end').length == 4);
    final saved = (await ai.chats.list(c.project.id)).single;
    expect(saved.messages, hasLength(8));
    await ai.deleteChat(c.project.id, saved);
    await until(() => other.forgotten.isNotEmpty && fake.forgotten.isNotEmpty);
    expect(fake.kept, isEmpty);
    expect(other.kept, isEmpty);
  });

  test('another model goes on with the same conversation', () async {
    await until(() => ai.providers['fake']?.ready ?? false);
    final chat = await ask('One');
    await ai.choose('fake', (model: 'small', effort: 'high'));
    await ask('Two', chat: chat);
    expect(fake.requests.last.sessionId, 'fake1');
    expect(fake.requests.last.model, 'small');
    expect(chat.messages.last.ai, 'Fake · Small · High');
  });

  test('a conversation that the computer lost starts anew by itself', () async {
    fake.answer = (_, tool) async {
      await tool('project_rename', {'name': 'New name'});
      return 'It is blue';
    };
    final chat = await ask('One', copy: false);
    fake.kept.clear();
    await ask('Two', chat: chat, copy: false);
    expect(fake.requests.map((r) => r.sessionId), [null, 'fake1', null]);
    expect(fake.requests.last.prompt, contains('AI: It is blue'));
    expect(chat.messages, hasLength(4));
    expect(chat.messages.last.error, isNull);
    expect(chat.messages.last.text, 'It is blue');
    expect(c.editor.lastGroup, chat.messages.last.turnId);
    expect(chat.memories.values.single.sessionId, 'fake2');
  });

  test('stopping keeps the memory, a failure starts anew', () async {
    final chat = await ask('One');
    final started = Completer<void>();
    fake.answer = (_, _) {
      started.complete();
      return Completer<String>().future;
    };
    ai.send(c, chat, 'Two', useCopy: true);
    await started.future;
    // The phone has to hear of the conversation first.
    await until(() => chat.memories.values.single.seen == 4);
    ai.stop();
    fake.answer = (_, _) async => throw AgentException('Limit reached');
    await ask('Three', chat: chat);
    expect(fake.requests.last.sessionId, 'fake1');
    expect(chat.messages.last.error, 'Limit reached');
    expect(chat.memories, isEmpty);
    fake.answer = (_, _) async => 'Fine';
    await ask('Four', chat: chat);
    expect(fake.requests.last.sessionId, isNull);
    expect(fake.requests.last.prompt, contains('User: Three'));
  });

  test('an old memory is not used, and long chats are cut', () async {
    final chat = await ask('First words');
    final key = chat.memories.keys.single;
    chat.memories[key] = AiMemory(
      'fake1',
      seen: 2,
      used: DateTime.now().subtract(sessionLife),
    );
    fake.answer = (_, _) async => 'x' * 30000;
    await ask('Two', chat: chat);
    expect(fake.requests.last.sessionId, isNull);
    chat.memories.clear();
    await ask('Three', chat: chat);
    final prompt = fake.requests.last.prompt;
    expect(prompt.length, lessThan(25000));
    expect(prompt, contains('3 older messages are left out'));
    expect(prompt, endsWith('Three'));
  });

  test('an AI with a problem is never used', () async {
    other.problem = 'Not signed in';
    await bridge.close();
    bridge = await Bridge.start(
      identity: identity,
      providers: [other, fake],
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
    await until(() => ai.providers['other']?.problem != null);
    expect(ai.provider!.id, 'fake');
    await ai.chooseProvider('other');
    expect(ai.canSend, isFalse);
    ai.send(c, ai.chats.create(), 'Go', useCopy: false);
    expect(ai.busy, isFalse);

    // Signing in is noticed when the phone connects again.
    other.problem = null;
    await ai.pair(ai.pairing!.encode());
    await until(() => ai.canSend);
  });

  test('chats from before can go on, and unsent files are deleted', () async {
    final chats = Directory('${dir.path}/projects/${c.project.id}/chats')
      ..createSync(recursive: true);
    final sent = File('${chats.path}/old/a.jpg')..createSync(recursive: true);
    final unsent = File('${chats.path}/old/b.jpg')..createSync();
    final alone = File('${chats.path}/new/c.jpg')..createSync(recursive: true);
    final photo = MediaItem(
      id: 'r',
      kind: MediaKind.image,
      path: sent.path,
      name: 'a.jpg',
    );
    Map<String, Object?> message(bool fromUser) => {
      'fromUser': fromUser,
      'turnId': 't',
      'text': 'Old',
      'edits': 0,
      'done': true,
      if (fromUser) 'references': ['r'],
    };
    File('${chats.path}/old.json').writeAsStringSync(
      jsonEncode({
        'id': 'old',
        'updated': '${DateTime.now()}',
        'provider': 'fake',
        'sessionId': 'fake7',
        'computer': identity.certificateFingerprint,
        'references': [photo.toJson()],
        'timelineIds': <String>[],
        'messages': [message(true), message(false)],
      }),
    );
    await ai.chats.tidy(c.project.id);
    expect(sent.existsSync(), isTrue);
    expect(unsent.existsSync(), isFalse);
    expect(alone.parent.existsSync(), isFalse);

    final chat = (await ai.chats.list(c.project.id)).single;
    expect(chat.messages.first.attachments, ['r']);
    expect(chat.attachments.single.kind, AttachmentKind.photo);
    fake.kept.add('fake7');
    await ask('Go on', chat: chat);
    expect(fake.requests.single.sessionId, 'fake7');
    expect(fake.requests.single.prompt, isNot(contains('User: Old')));
  });

  test('files are told apart by what is in them', () async {
    Future<AttachmentKind> kindOf(List<int> bytes) =>
        Attachment.kindOfFile(File('${dir.path}/any')..writeAsBytesSync(bytes));
    expect(await kindOf(utf8.encode('%PDF-1.7')), AttachmentKind.pdf);
    expect(await kindOf([80, 75, 3, 4, 0]), AttachmentKind.document);
    expect(await kindOf([1, 2, 0, 255]), AttachmentKind.other);
    expect(await kindOf([0xff, 0xfe, 65, 0]), AttachmentKind.text);
    expect(await kindOf(utf8.encode('ü' * 70000)), AttachmentKind.text);
    expect(await kindOf(latin1.encode('für')), AttachmentKind.text);
    expect(await kindOf([]), AttachmentKind.text);
  });
}
