import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/data/project_store.dart';

void main() {
  late Directory dir;
  late ProjectStore store;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('store_test');
    store = ProjectStore(Directory('${dir.path}/projects'));
  });
  tearDown(() => dir.delete(recursive: true));

  test('creates, lists, saves and deletes', () async {
    expect(await store.list(), isEmpty);
    final project = await store.create('One');
    await store.save(project.copyWith(name: 'Renamed'));
    expect((await store.list()).single.name, 'Renamed');
    await store.delete(project.id);
    expect(await store.list(), isEmpty);
  });

  test('a damaged project is skipped but not deleted', () async {
    await store.create('Good');
    final bad = File('${dir.path}/projects/bad/project.json');
    await bad.create(recursive: true);
    await bad.writeAsString('{"schemaVersion":');
    expect((await store.list()).single.name, 'Good');
    expect(bad.existsSync(), isTrue);
  });

  test('imported media is identical and cannot leave the folder', () async {
    final project = await store.create('One');
    final source = File('${dir.path}/pick')..writeAsBytesSync([1, 2, 3]);
    final path = await store.importFile(project.id, source, '../../x.m/p4');
    expect(File(path).readAsBytesSync(), [1, 2, 3]);
    expect(File(path).parent.path, '${dir.path}/projects/${project.id}/media');
  });

  test('a duplicate keeps working after the original is deleted', () async {
    var project = await store.create('One');
    final source = File('${dir.path}/pick')..writeAsBytesSync([1, 2, 3]);
    final path = await store.importFile(project.id, source, 'a.mp4');
    project = project.copyWith(
      media: [
        MediaItem(
          id: 'm',
          kind: MediaKind.video,
          path: path,
          name: 'a',
          duration: 9,
        ),
      ],
    );
    await store.save(project);
    await store.duplicate(project.id);
    await store.delete(project.id);
    final copy = await store.load((await store.list()).single.id);
    expect(copy.name, 'One copy');
    expect(File(copy.media.single.path).readAsBytesSync(), [1, 2, 3]);
  });
}
