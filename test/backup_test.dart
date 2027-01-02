import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/ai/attachment.dart';
import 'package:single_scene/ai/chat.dart';
import 'package:single_scene/audio/audio_source.dart';
import 'package:single_scene/data/backup.dart';
import 'package:single_scene/data/project_store.dart';
import 'package:single_scene/editor/text_styles.dart';

void main() {
  late Directory dir;
  late ProjectStore old;
  late ProjectStore other;
  late BackupStore backups;
  late Project project;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('backup_test');
    old = ProjectStore(Directory('${dir.path}/old/projects'));
    other = ProjectStore(Directory('${dir.path}/new/projects'));
    await other.root.create(recursive: true);
    backups = BackupStore(other);
    final made = await old.create('Trip/1');
    final source = File('${dir.path}/pick')..writeAsBytesSync([1, 2, 3]);
    final path = await old.importFile(made.id, source, 'a.mp4');
    project = made.copyWith(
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
    await old.save(project);
    await old.saveHistory(project.id, Editor(project).historyToJson());
    final chats = ChatStore(old.root);
    final note = File('${dir.path}/note.txt')..writeAsStringSync('hello');
    final chat = chats.create();
    chat.attachments.add(
      Attachment(
        id: 'n',
        name: 'note.txt',
        path: await chats.keepAttachment(project.id, chat.id, note, 'note.txt'),
        kind: AttachmentKind.text,
        size: 5,
      ),
    );
    chat.memories[('mac', 'claude')] = AiMemory(
      's',
      seen: 1,
      used: DateTime(2026),
    );
    chat.messages.add(
      ChatMessage(fromUser: true, turnId: 't', text: 'Hi', done: true),
    );
    await chats.save(project.id, chat);
  });
  tearDown(() => dir.delete(recursive: true));

  /// Does what the engine does with a backup of [project].
  void unpack({String Function(String text)? change}) {
    final summary = ProjectSummary(project.id, project.name, DateTime(2026));
    final folder = Directory(old.folder(project.id).path);
    for (final file in folder.listSync(recursive: true).whereType<File>()) {
      final target = File(
        '${backups.unpacked.path}/0/${file.path.substring(folder.path.length + 1)}',
      )..createSync(recursive: true);
      if (change != null && file.path.endsWith('project.json')) {
        target.writeAsStringSync(change(file.readAsStringSync()));
      } else {
        file.copySync(target.path);
      }
    }
    File('${backups.unpacked.path}/${BackupStore.infoName}')
        .writeAsStringSync(BackupStore(old).info([summary]));
  }

  test('a restored project works in another place, with its chats', () async {
    unpack();
    expect(await backups.takeIn(), ['Trip/1']);
    await old.delete(project.id);
    final back = await other.load(project.id);
    expect(File(back.media.single.path).readAsBytesSync(), [1, 2, 3]);
    expect(back.media.single.path, startsWith(other.root.path));
    final chat = (await ChatStore(other.root).list(back.id)).single;
    expect(await chat.attachments.single.readText(), 'hello');
    expect(chat.memories, hasLength(1));
    // Undo goes on too.
    final history = await other.loadHistory(back.id);
    expect(Editor(back).restoreHistory(history!), isTrue);
    expect(backups.unpacked.existsSync(), isFalse);
  });

  test('saved styles come back, and own ones stay', () async {
    SavedTextStyle style(String name, String color) =>
        SavedTextStyle(name, TextContent('Aa', color: color));
    await other.saveTextStyles([style('A', '#111111')]);
    unpack();
    await old.saveTextStyles([style('A', '#222222'), style('B', '#333333')]);
    old.textStylesFile.copySync('${backups.unpacked.path}/textstyles.json');
    await backups.takeIn();
    final all = await other.loadTextStyles();
    expect([for (final s in all) s.look.color], ['#111111', '#333333']);
  });

  test('playlists come back, and equal ones are joined', () async {
    FoundSound sound(String id) =>
        FoundSound(id: id, title: id, duration: 1, address: 'https://y/$id');
    await other.playlists.add('Travel', [sound('a')]);
    unpack();
    await old.playlists.add('travel', [sound('b'), sound('a')]);
    await old.playlists.add('Calm', [sound('c')]);
    old.playlistsFile.copySync('${backups.unpacked.path}/playlists.json');
    await backups.takeIn();
    final all = await ProjectStore(other.root).loadPlaylists();
    expect(all.map((p) => p.name), ['Travel', 'Calm']);
    expect(all.first.sounds.map((s) => s.id), ['a', 'b']);
  });

  test('restoring twice makes a copy and replaces nothing', () async {
    unpack();
    await backups.takeIn();
    unpack();
    expect(await backups.takeIn(), ['Trip/1 (restored)']);
    final all = await other.list();
    expect(all, hasLength(2));
    final copy = all.firstWhere((p) => p.id != project.id);
    final media = (await other.load(copy.id)).media.single;
    expect(media.path, contains(copy.id));
    expect(File(media.path).existsSync(), isTrue);
    expect(
      (await ChatStore(other.root).list(copy.id)).single.memories,
      isEmpty,
    );
  });

  test('a backup cannot reach files outside of it', () async {
    final path = project.media.single.path;
    for (final bad in [
      '/data/secret',
      '${old.folder(project.id).path}/../../pairing',
    ]) {
      unpack(change: (text) => text.replaceAll(path, bad));
      await expectLater(backups.takeIn(), throwsFormatException);
    }
    unpack(
      change: (text) =>
          jsonEncode({...jsonDecode(text) as Map, 'id': '../../evil'}),
    );
    await backups.takeIn();
    expect((await other.list()).single.id, isNot(contains('.')));
  });

  test('damaged or newer backups change nothing', () async {
    unpack(change: (text) => text.substring(0, 40));
    await expectLater(backups.takeIn(), throwsFormatException);
    unpack();
    File('${backups.unpacked.path}/${BackupStore.infoName}')
        .writeAsStringSync('{"version": 99, "folders": []}');
    await expectLater(backups.takeIn(), throwsFormatException);
    expect(await other.list(), isEmpty);
    expect(backups.unpacked.existsSync(), isFalse);
  });

  test('the file is named after the project and the day', () {
    ProjectSummary named(String name) => ProjectSummary('p', name, DateTime(1));
    final day = DateTime(2026, 12, 7);
    expect(backups.fileName([named('Trip/1')], day), 'Trip 1 2026-12-07.zip');
    expect(
      backups.fileName([named('a'), named('b')], day),
      'Single Scene 2026-12-07.zip',
    );
  });
}
