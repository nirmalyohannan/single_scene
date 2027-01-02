import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:single_scene/audio/audio_source.dart';
import 'package:single_scene/audio/playlists.dart';
import 'package:single_scene/data/project_store.dart';

FoundSound sound(String id) => FoundSound(
  id: id,
  title: 'Song $id',
  author: id == 'a' ? 'Someone' : null,
  duration: 5,
  address: 'https://youtube/$id',
);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('playlists'));
  tearDown(() => dir.deleteSync(recursive: true));

  List<String> shape(List<Playlist> all) => [
    for (final p in all) '${p.name}: ${p.sounds.map((s) => s.id).join(',')}',
  ];

  test('they are kept for every project, whatever changes at once', () async {
    final lists = ProjectStore(dir).playlists;
    await Future.wait([
      lists.add('Travel', [sound('a')]),
      lists.add('Calm'),
      lists.add('travel ', [sound('b'), sound('a')]),
      lists.add('Calm', [sound('c')]),
    ]);
    await lists.remove('Travel', sound('a'));
    await lists.rename('Calm', 'Quiet');
    expect(shape(lists.all!), ['Travel: b', 'Quiet: c']);

    final again = ProjectStore(dir).playlists;
    expect(shape(await again.load()), ['Travel: b', 'Quiet: c']);
    final kept = again.all!.first.sounds.single;
    expect(kept.title, 'Song b');
    expect(kept.address, 'https://youtube/b');
    await again.delete('travel');
    expect(shape(await ProjectStore(dir).playlists.load()), ['Quiet: c']);
  });

  test('names are checked', () async {
    final lists = ProjectStore(dir).playlists;
    await lists.add('Travel');
    expect(lists.problemWith('  '), isNotNull);
    expect(lists.problemWith('x' * 61), isNotNull);
    expect(lists.problemWith('TRAVEL'), isNotNull);
    expect(lists.problemWith('TRAVEL', but: 'Travel'), isNull);
    expect(lists.problemWith('Calm'), isNull);
  });

  test('a damaged file is not replaced', () async {
    final store = ProjectStore(dir);
    store.playlistsFile.writeAsStringSync('[{"name": "Tra');
    await expectLater(store.playlists.add('New'), throwsFormatException);
    expect(store.playlistsFile.readAsStringSync(), '[{"name": "Tra');
  });
}
