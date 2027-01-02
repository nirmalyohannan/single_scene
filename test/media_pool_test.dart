import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/editor_controller.dart';
import 'package:single_scene/editor/media_pool.dart';
import 'package:single_scene/editor/media_pool_page.dart';
import 'package:single_scene/engine/media_engine.dart';
import 'package:single_scene/widgets/choice_row.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ProjectStore store;
  late EditorController c;

  /// Widget tests cannot wait for files, so they end without saving.
  var inWidgets = false;

  /// Adds a file of [bytes] bytes as an import does, without placing it.
  String add(String name, String kind, {int bytes = 1000}) {
    final folder = Directory('${store.folder(c.project.id).path}/media')
      ..createSync(recursive: true);
    final file = File('${folder.path}/$name')
      ..writeAsBytesSync(List.filled(bytes, 0));
    return c.editor.addMedia(
      CommandCall('media_add', {
        'kind': kind,
        'path': file.path,
        'name': name,
        if (kind != 'image') 'durationTicks': 2 * ticksPerSecond,
        'width': kind == 'audio' ? 0 : 1080,
        'height': kind == 'audio' ? 0 : 1920,
        'hasAudio': kind != 'image',
      }),
    );
  }

  setUp(() async {
    inWidgets = false;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('single_scene/engine'),
      (call) async => call.method == 'fileFacts'
          ? {'picture': 'HEVC', 'framesPerSecond': 29.97}
          : null,
    );
    dir = await Directory.systemTemp.createTemp('pool');
    store = ProjectStore(dir);
    c = EditorController(await store.create('P'), store, MediaEngine());
  });

  tearDown(() async {
    if (!inWidgets) {
      await c.suspend(); // Saves everything, so nothing writes later.
      c.dispose();
    }
    await dir.delete(recursive: true);
  });

  MediaItem media(String id) => c.project.mediaById(id);
  PoolItem item(String id) =>
      poolOf(c.project).firstWhere((i) => i.media.id == id);

  test('the pool knows where files are used, and how large they are', () {
    final film = add('film.mp4', 'video', bytes: 5000);
    final photo = add('photo.jpg', 'image');
    final gone = add('gone.mp4', 'video');
    File(media(gone).path).deleteSync();
    c.addFromPool([media(film)]);
    c.addFromPool([media(film)]);
    final first = c.timeline;
    c.edit('timeline_clone', const {});
    expect(c.project.timelines, hasLength(2));

    final all = poolOf(c.project);
    expect([for (final i in all) i.media.id], [gone, photo, film]);
    expect(item(film).clips, 4);
    expect(item(film).uses.first.timeline.id, first.id);
    expect(item(film).uses.first.first.start, 0);
    expect(item(film).bytes, 5000);
    expect(item(photo).isUnused, isTrue);
    expect(item(gone).isMissing, isTrue);

    List<String> ids(List<PoolItem> of) => [for (final i in of) i.media.id];
    expect(ids(chosenFrom(all, filter: PoolFilter.unused)), [gone, photo]);
    expect(ids(chosenFrom(all, words: 'FIL mp4')), [film]);
    expect(ids(chosenFrom(all, order: PoolOrder.size)).first, film);
    expect(ids(chosenFrom(all, order: PoolOrder.used)).first, film);
    expect(ids(chosenFrom(all, order: PoolOrder.name)), [film, gone, photo]);
  });

  test('a file stays in the pool when its clips go or are undone', () {
    final film = add('film.mp4', 'video');
    c.addFromPool([media(film)]);
    c.edit('clip_delete', {'clipId': c.mainTrack.clips.single.id});
    expect(item(film).isUnused, isTrue);
    while (c.editor.canUndo) {
      c.undo();
    }
    expect(item(film).isUnused, isTrue);
  });

  test('several files are added together, and undone together', () {
    final film = add('film.mp4', 'video');
    final photo = add('photo.jpg', 'image');
    final sound = add('sound.m4a', 'audio');
    final before = c.project;
    expect(c.addFromPool([media(film), media(sound), media(photo)]), isTrue);
    expect([for (final x in c.mainTrack.clips) x.mediaId], [film, photo]);
    final sounds = c.timeline.tracks.where((t) => t.kind == TrackKind.audio);
    expect(sounds.expand((t) => t.clips).single.mediaId, sound);
    c.undo();
    expect(c.project, same(before));

    c.addFromPool([media(film)]);
    expect(c.addFromPool([media(film), media(photo)], onTop: true), isTrue);
    final top = c.timeline.tracks.lastWhere(
      (t) => t.kind == TrackKind.video && t.id != c.mainTrack.id,
    );
    expect(top.clips.map((x) => x.mediaId), [film, photo]);
    expect(top.clips.first.start, 0);
    expect(top.clips.last.start, 2 * ticksPerSecond);
  });

  test('a removed file is deleted only when nothing needs it', () async {
    final film = add('film.mp4', 'video');
    final other = add('other.mp4', 'video');
    final path = media(film).path;
    File('$path.peaks').writeAsStringSync('x');
    c.addFromPool([media(film)]);
    expect(await c.removeFromPool([media(film)]), isFalse, reason: 'in use');
    c.edit('clip_delete', {'clipId': c.mainTrack.clips.single.id});
    expect(await c.removeFromPool([media(film)]), isTrue);
    await c.suspend();

    final id = c.project.id;
    // An undo step still has it.
    await store.deleteRemoved(id);
    expect(File(path).existsSync(), isTrue);

    // So has the project after an undo.
    c.undo();
    await c.suspend();
    File('${store.folder(id).path}/history.json').deleteSync();
    await store.deleteRemoved(id);
    expect(File(path).existsSync(), isTrue);

    await c.removeFromPool([media(film)]);
    await c.suspend();
    File('${store.folder(id).path}/history.json').deleteSync();
    await store.deleteRemoved(id);
    expect(File(path).existsSync(), isFalse);
    expect(File('$path.peaks').existsSync(), isFalse);
    expect(File(media(other).path).existsSync(), isTrue);
  });

  test('nothing outside of the project is ever deleted', () async {
    final id = c.project.id;
    await c.flush();
    final outside = File('${dir.path}/mine.mp4')..writeAsStringSync('x');
    final media = '${store.folder(id).path}/media';
    Directory(media).createSync(recursive: true);
    await store.noteRemoved(id, [outside.path, '$media/../../../mine.mp4']);
    await store.deleteRemoved(id);
    expect(outside.existsSync(), isTrue);
    // Without the project's file nobody knows what is needed.
    final film = File('$media/film.mp4')..writeAsStringSync('x');
    await store.noteRemoved(id, [film.path]);
    final project = File('${store.folder(id).path}/project.json');
    project.renameSync('${project.path}.away');
    await store.deleteRemoved(id);
    expect(film.existsSync(), isTrue);
  });

  testWidgets('the page filters, adds and shows details', (t) async {
    inWidgets = true;
    t.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final film = add('film.mp4', 'video');
    add('photo.jpg', 'image');
    add('sound.m4a', 'audio');
    c.addFromPool([media(film)]);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => MediaPoolPage(controller: c),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    final chips = find.descendant(
      of: find.byType(ChoiceRow),
      matching: find.byType(Scrollable),
    );
    expect(find.textContaining('3 files'), findsOneWidget);
    expect(find.textContaining('2 unused'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Unused 2'), 80, scrollable: chips);
    await t.pumpAndSettle();
    await t.tap(find.text('Unused 2'));
    await t.pumpAndSettle();
    expect(find.text('film.mp4'), findsNothing);
    await t.scrollUntilVisible(find.text('All 3'), -80, scrollable: chips);
    await t.pumpAndSettle();
    await t.tap(find.text('All 3'));
    await t.pumpAndSettle();

    await t.tap(find.text('film.mp4'));
    await t.pumpAndSettle();
    expect(find.text('29.97 frames per second'), findsOneWidget);
    expect(find.text('1080 × 1920'), findsOneWidget);
    expect(find.textContaining('1 clip,'), findsOneWidget);
    expect(find.text('Remove from the pool'), findsNothing, reason: 'in use');
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();

    await t.longPress(find.text('photo.jpg'));
    await t.pumpAndSettle();
    await t.tap(find.text('film.mp4'));
    await t.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await t.tap(find.text('Add at the end'));
    await t.pump();
    expect(c.mainTrack.clips, hasLength(3));
    await t.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
  });
}
