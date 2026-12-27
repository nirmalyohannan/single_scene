import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/ai/ai_session.dart';
import 'package:single_scene/ai/background.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/ai/claude_api.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/engine/media_engine.dart';

const _goodKey = 'not-a-real-key-1234';

Map<String, Object?> _text(String text) => {'type': 'text', 'text': text};
Map<String, Object?> _call(
  String id,
  String name, [
  Map<String, Object?> input = const {},
]) => {'type': 'tool_use', 'id': id, 'name': name, 'input': input};

/// Speaks like the Messages API, and checks what it is sent as strictly.
class _Service {
  late final HttpServer _server;
  final requests = <Map<String, Object?>>[];
  final problems = <String>[];

  /// Called for each request with its number, from 0.
  FutureOr<void> Function(int, HttpResponse) answer = (_, r) =>
      say(r, [_text('Done')]);

  Uri get address => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> start() async {
    _server = await HttpServer.bind('127.0.0.1', 0);
    _server.listen((request) async {
      final response = request.response;
      if (request.headers.value('x-api-key') != _goodKey) {
        return fail(response, 401, 'authentication_error');
      }
      if (request.headers.value('anthropic-version') != '2026-10-21') {
        problems.add('No version');
      }
      if (request.uri.path == '/v1/models') {
        response.write(
          jsonEncode({
            'data': [
              for (final (id, name, at) in [
                ('claude-opus-5-5', 'Claude Opus 5.5', '2026-06-01'),
                ('claude-haiku-5-5', 'Claude Haiku 5.5', '2026-06-01'),
                ('claude-opus-5-6', 'Claude Opus 5.6', '2026-11-01'),
              ])
                {
                  'id': id,
                  'display_name': name,
                  'created_at': '${at}T00:00:00Z',
                  'capabilities': {
                    'image_input': {'supported': true},
                    'thinking': {
                      'types': {
                        'adaptive': {'supported': true},
                      },
                    },
                    'effort': {
                      'supported': true,
                      'low': {'supported': true},
                      'high': {'supported': true},
                      'max': {'supported': false},
                    },
                  },
                },
            ],
          }),
        );
        return response.close();
      }
      final body = (jsonDecode(await utf8.decodeStream(request)) as Map)
          .cast<String, Object?>();
      _check(body);
      requests.add(body);
      await answer(requests.length - 1, response);
    });
  }

  Future<void> stop() => _server.close(force: true);

  void _check(Map<String, Object?> body) {
    final messages = (body['messages'] as List).cast<Map>();
    if (messages.first['role'] != 'user') problems.add('Starts wrong');
    for (final (i, m) in messages.indexed) {
      final calls = {
        for (final b in (m['content'] as List).cast<Map>())
          if (b['type'] == 'tool_use') b['id'],
      };
      if (calls.isEmpty) continue;
      final next = i + 1 < messages.length ? messages[i + 1] : const {};
      final results = {
        for (final b in (next['content'] as List? ?? const []).cast<Map>())
          if (b['type'] == 'tool_result') b['tool_use_id'],
      };
      if (!results.containsAll(calls)) problems.add('A call has no result');
    }
  }

  /// Whether each request only added to the one before.
  bool grows(int from, int to) {
    List<String> parts(int i) => [
      for (final m in requests[i]['messages'] as List) jsonEncode(m),
    ];
    final (a, b) = (parts(from), parts(to));
    return a.length < b.length &&
        Iterable<int>.generate(a.length).every((i) => a[i] == b[i]) &&
        jsonEncode(requests[from]['tools']) ==
            jsonEncode(requests[to]['tools']) &&
        jsonEncode(requests[from]['system']) ==
            jsonEncode(requests[to]['system']);
  }

  static Future<void> fail(
    HttpResponse r,
    int status,
    String type, [
    String message = 'No',
  ]) {
    r.statusCode = status;
    r.write(
      jsonEncode({
        'type': 'error',
        'error': {'type': type, 'message': message},
      }),
    );
    return r.close();
  }

  static void send(HttpResponse r, Map<String, Object?> event) =>
      r.write('event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n');

  static Future<void> say(
    HttpResponse r,
    List<Map<String, Object?>> blocks, {
    String? stop,
    int read = 0,
  }) {
    r.headers.set('content-type', 'text/event-stream; charset=utf-8');
    send(r, {
      'type': 'message_start',
      'message': {
        'model': 'claude-opus-5-6',
        'usage': {
          'input_tokens': 1000,
          'cache_read_input_tokens': read,
          'output_tokens': 1,
        },
      },
    });
    send(r, {'type': 'ping'});
    for (final (i, b) in blocks.indexed) {
      final (empty, deltas) = switch (b['type']) {
        'text' => (
          {...b, 'text': ''},
          [
            for (final word in '${b['text']}'.split(RegExp('(?<= )')))
              {'type': 'text_delta', 'text': word},
          ],
        ),
        'thinking' => (
          {'type': 'thinking', 'thinking': '', 'signature': ''},
          [
            {'type': 'thinking_delta', 'thinking': b['thinking']},
            {'type': 'signature_delta', 'signature': b['signature']},
          ],
        ),
        'tool_use' => (
          {...b, 'input': const <String, Object?>{}},
          [
            for (final part in jsonEncode(b['input']).split(RegExp('(?<=:)')))
              {'type': 'input_json_delta', 'partial_json': part},
          ],
        ),
        _ => (b, const <Map<String, Object?>>[]),
      };
      send(r, {
        'type': 'content_block_start',
        'index': i,
        'content_block': empty,
      });
      for (final d in deltas) {
        send(r, {'type': 'content_block_delta', 'index': i, 'delta': d});
      }
      send(r, {'type': 'content_block_stop', 'index': i});
    }
    final calls = blocks.any((b) => b['type'] == 'tool_use');
    send(r, {
      'type': 'message_delta',
      'delta': {'stop_reason': stop ?? (calls ? 'tool_use' : 'end_turn')},
      'usage': {'output_tokens': 500},
    });
    send(r, {'type': 'message_stop'});
    return r.close();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // Use the real network, on this computer only.
  late Directory dir;
  late _Service service;
  late AiSession ai;
  late EditorController c;
  final secrets = <String, String>{};

  AiSession session() => AiSession(
    chats: ChatStore(Directory('${dir.path}/projects')),
    background: Background(),
    pairingFile: File('${dir.path}/pairing'),
    choicesFile: File('${dir.path}/choices'),
    memories: Directory('${dir.path}/memories'),
    apiServer: service.address,
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('claude_api_test');
    secrets.clear();
    for (final name in ['engine', 'background', 'secrets']) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel('single_scene/$name'),
        (call) async {
          if (name == 'secrets') {
            final args = call.arguments as Map;
            final key = args['name'] as String;
            if (call.method == 'load') return secrets[key];
            if (call.method == 'delete') secrets.remove(key);
            if (call.method == 'save') secrets[key] = args['text'] as String;
          }
          return call.method == 'contactSheet'
              ? Uint8List.fromList([4, 5, 6])
              : null;
        },
      );
    }
    service = _Service();
    await service.start();
    final store = ProjectStore(Directory('${dir.path}/projects'));
    ai = session();
    await ai.load();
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
    await c.flush();
    await service.stop();
    await dir.delete(recursive: true);
    expect(service.problems, isEmpty);
  });

  Future<void> until(bool Function() ready) async {
    final limit = DateTime.now().add(const Duration(seconds: 15));
    while (!ready()) {
      if (DateTime.now().isAfter(limit)) fail('Waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<Chat> ask(String text, {Chat? chat}) async {
    final used = chat ?? ai.chats.create();
    ai.send(c, used, text, useCopy: false);
    await until(() => !ai.busy);
    return used;
  }

  test('a key is kept only if it is accepted', () async {
    expect(ai.isSetUp, isFalse);
    await expectLater(ai.useKey('two words'), throwsA(isA<ApiProblem>()));
    await expectLater(
      ai.useKey('another-key'),
      throwsA(
        isA<ApiProblem>().having((e) => e.message, 'message', contains('not')),
      ),
    );
    expect(secrets, isEmpty);

    await ai.useKey(' $_goodKey\n');
    expect(secrets.values, [_goodKey]);
    expect(ai.canSend, isTrue);
    expect(ai.keyEnd, isEmpty); // Too short to show a part of it.
    // Only the newest of each kind.
    final tool = ai.provider!;
    expect(tool.models.map((m) => m.label), ['Opus 5.6', 'Haiku 5.5']);
    expect(tool.models.first.efforts, ['low', 'high']);

    final again = session();
    await again.load();
    expect(again.usesKey, isTrue);
    await until(() => again.provider!.ready);
    again.dispose();

    await ai.removeKey();
    expect(secrets, isEmpty);
    expect(ai.isSetUp, isFalse);
    // The key is nowhere else.
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains(_goodKey)));
    }
  });

  test('Claude sees, edits and goes on in the same conversation', () async {
    await ai.useKey(_goodKey);
    final timeline = c.timeline.id;
    service.answer = (i, r) => _Service.say(r, switch (i) {
      0 => [
        {'type': 'thinking', 'thinking': 'I look first.', 'signature': 's1'},
        _call('t1', 'contact_sheet', {'timelineId': timeline}),
        _call('t2', 'timeline_rename', {'timelineId': 'none', 'name': 'x'}),
      ],
      1 => [
        _call('t3', 'timeline_rename', {
          'timelineId': timeline,
          'name': 'Schön, “gut”',
        }),
      ],
      _ => [_text('All done now')],
    });
    final chat = await ask('Rename it');
    expect(c.timeline.name, 'Schön, “gut”');
    final reply = chat.messages.last;
    expect(reply.error, isNull);
    expect(reply.text, 'I look first.\n\nAll done now');
    expect(reply.edits, 1);
    // 3 × (1000 × $4 + 500 × $20) for a million.
    expect(reply.dollars, closeTo(0.042, 1e-9));

    final sent = service.requests[1];
    final [_, said, results] = sent['messages'] as List;
    expect((said as Map)['content'][0], {
      'type': 'thinking',
      'thinking': 'I look first.',
      'signature': 's1',
    });
    final [seen, failed] = (results as Map)['content'] as List;
    expect(
      (seen['content'] as List).where((b) => b['type'] == 'image').single,
      {
        'type': 'image',
        'source': {
          'type': 'base64',
          'media_type': 'image/jpeg',
          'data': base64Encode([4, 5, 6]),
        },
      },
    );
    expect(failed['is_error'], isTrue);
    expect(sent['model'], 'claude-opus-5-6');
    expect(sent['fallbacks'], 'default');
    expect(sent.keys, isNot(contains('temperature')));

    await ask('Thanks', chat: chat);
    for (var i = 1; i < 4; i++) {
      expect(service.grows(i - 1, i), isTrue, reason: '$i');
    }

    // Another model, with fewer options.
    await ai.choose(apiProvider, (model: 'claude-haiku-5-5', effort: 'low'));
    await ask('More', chat: chat);
    expect(service.requests.last['model'], 'claude-haiku-5-5');
    expect(service.requests.last.keys, isNot(contains('fallbacks')));
    expect(service.requests.last['output_config'], {'effort': 'low'});

    final memories = Directory('${dir.path}/memories');
    expect(memories.listSync(), hasLength(1));
    await ai.deleteChat(c.project.id, chat);
    await until(() => memories.listSync().isEmpty);

    // Nothing stays without the key.
    await ask('Once more');
    expect(memories.listSync(), hasLength(1));
    await ai.removeKey();
    expect(memories.existsSync(), isFalse);
  });

  test('a failing network is tried again, a refusal is not', () async {
    await ai.useKey(_goodKey);
    service.answer = (i, r) async {
      if (i == 0) return _Service.fail(r, 529, 'overloaded_error');
      if (i == 1) {
        // Breaks off in the middle, so its call must not run.
        _Service.send(r, {
          'type': 'message_start',
          'message': {'model': 'claude-opus-5-6', 'usage': <String, int>{}},
        });
        return r.close();
      }
      if (i == 2) return _Service.say(r, [_text('Fine')]);
      if (i == 3) return _Service.say(r, [], stop: 'refusal');
      return _Service.fail(
        r,
        400,
        'invalid_request_error',
        'Your credit balance is too low',
      );
    };
    final chat = await ask('Hello');
    expect(chat.messages.last.text, 'Fine');
    expect(service.requests, hasLength(3));
    await ask('Again', chat: chat);
    expect(chat.messages.last.error, contains('declined'));
    expect(service.requests, hasLength(4));
    await ask('Again', chat: chat);
    expect(chat.messages.last.error, contains('no credit'));
  });

  test('a conversation that the service rejects is started anew', () async {
    await ai.useKey(_goodKey);
    final chat = await ask('One');
    service.answer = (i, r) => i == 1
        ? _Service.fail(r, 400, 'invalid_request_error')
        : _Service.say(r, [_text('Good')]);
    await ask('Two', chat: chat);
    expect(chat.messages.last.text, 'Good');
    final messages = service.requests.last['messages'] as List;
    expect(messages, hasLength(1));
    expect(jsonEncode(messages), contains('One'));
  });

  test('a too large conversation goes on with an account of it', () async {
    await ai.useKey(_goodKey);
    service.answer = (i, r) => i == 0
        ? _Service.say(r, [
            _text('Half is done'),
            _call('t1', 'get_project'),
          ], read: 260000)
        : _Service.say(r, [_text('Finished')]);
    final chat = await ask('Long work');
    expect(chat.messages.last.text, 'Half is done\n\nFinished');
    final messages = service.requests.last['messages'] as List;
    expect(messages, hasLength(1));
    expect(jsonEncode(messages), contains('Half is done'));
    expect(jsonEncode(messages), contains('Long work'));
  });

  test('stopping ends the request at once', () async {
    await ai.useKey(_goodKey);
    final open = Completer<void>();
    service.answer = (_, r) => open.future;
    final chat = ai.chats.create();
    ai.send(c, chat, 'Go', useCopy: false);
    await until(() => service.requests.isNotEmpty);
    ai.stop();
    expect(ai.busy, isFalse);
    open.complete();
    service.answer = (_, r) => _Service.say(r, [_text('Hi')]);
    await ask('Again', chat: chat);
    expect(chat.messages.last.text, 'Hi');
  });
}
