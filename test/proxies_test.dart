import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/proxies.dart';
import 'package:single_scene/engine/media_engine.dart';

MediaItem _video(String id, {int height = 2160}) => MediaItem(
  id: id,
  kind: MediaKind.video,
  path: '/original/$id',
  name: id,
  duration: 10 * ticksPerSecond,
  width: height * 16 ~/ 9,
  height: height,
);

Timeline _timeline(String id, List<Track> tracks) => Timeline(
  id: id,
  name: id,
  width: 1920,
  height: 1080,
  frameRate: const FrameRate(30),
  tracks: tracks,
);

Clip _clip(String id, String media, {int start = 0, int seconds = 2}) => Clip(
  id: id,
  mediaId: media,
  start: start * ticksPerSecond,
  duration: seconds * ticksPerSecond,
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ProjectStore store;
  final made = <String>[];
  final reports = <String>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('proxies_test');
    store = ProjectStore(dir);
    made.clear();
    reports.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async {
        if (call.method == 'makeProxy') {
          final args = call.arguments as Map;
          final source = args['path'] as String;
          made.add(source);
          if (source.endsWith('broken')) {
            throw PlatformException(code: 'failed', message: 'No decoder');
          }
          await File(args['target'] as String).writeAsString('small');
        }
        return null;
      },
    );
  });
  tearDown(() => dir.delete(recursive: true));

  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 500 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue);
  }

  Proxies open() => Proxies(store, MediaEngine(), 'p', reports.add)
    ..use([_video('a'), _video('small', height: 720), _video('broken')])
    ..open = true;

  test('copies are made only if wanted, and kept', () async {
    final first = open();
    await first.load();
    expect(first.on, isFalse);
    expect(made, isEmpty);

    await first.turn(true);
    await until(() => first.left == 0 && !first.making);
    expect(made, ['/original/a', '/original/broken']);
    expect(first.shown.keys, ['a']);
    expect(reports.single, contains('No decoder'));
    first.dispose();

    // The choice and the copy are found again.
    made.clear();
    final again = open();
    await again.load();
    await until(() => again.shown.isNotEmpty);
    expect(made, isNot(contains('/original/a')));

    final copy = File(again.shown['a']!);
    await again.clear();
    expect(again.shown, isEmpty);
    expect(copy.existsSync(), isFalse);
    again.dispose();
  });

  test('the preview says so only where a copy is visible', () {
    final inner = _timeline('inner', [
      Track(id: 'v2', kind: TrackKind.video, clips: [_clip('c3', 'a')]),
    ]);
    final main = _timeline('main', [
      Track(
        id: 'v',
        kind: TrackKind.video,
        clips: [
          _clip('c1', 'a'),
          _clip('c2', 'b', start: 2),
          _clip('c4', 'inner', start: 4),
        ],
      ),
    ]);
    final project = Project(
      id: 'p',
      name: 'P',
      media: [
        _video('a'),
        _video('b'),
        const MediaItem(
          id: 'inner',
          kind: MediaKind.timeline,
          path: '',
          name: 'inner',
          duration: 2 * ticksPerSecond,
          width: 1920,
          height: 1080,
        ),
      ],
      timelines: [main, inner],
    );
    bool at(int second, [Map<String, String> copies = const {'a': '/copy'}]) =>
        showsProxy(project, main, second * ticksPerSecond, copies);
    expect([at(1), at(3), at(5), at(9)], [true, false, true, false]);
    expect(at(1, const {}), isFalse);

    // Only the preview passes copies on, so an export has the original.
    String path(Map<String, Object?> scene) =>
        ((scene['videoTracks'] as List).first as List).first['path'] as String;
    expect(path(sceneOf(project, main, proxies: {'a': '/copy'})), '/copy');
    expect(path(sceneOf(project, main)), '/original/a');
  });
}
