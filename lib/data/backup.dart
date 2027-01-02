import 'dart:convert';
import 'dart:io';

import 'package:scene_core/scene_core.dart';

import '../audio/playlists.dart';
import '../ai/chat.dart';
import '../editor/text_styles.dart';
import '../grading/looks.dart';
import 'project_store.dart';

/// Puts projects into a backup and takes them out again. The engine copies the
/// files; this knows what is in them.
class BackupStore {
  BackupStore(this._store);
  final ProjectStore _store;

  static const infoName = 'single-scene-backup.json';
  static const _version = 1;

  /// Where a backup is unpacked: next to the projects, so that they can be
  /// moved, but not among them.
  Directory get unpacked => Directory('${_store.root.path}_restoring');

  /// Deletes what is left if the app was ended while it restored.
  Future<void> clear() async {
    if (unpacked.existsSync()) await unpacked.delete(recursive: true);
  }

  /// What a backup says about itself. Files contain full paths, so the old
  /// folders are needed to replace them.
  String info(List<ProjectSummary> projects) => jsonEncode({
    'version': _version,
    'folders': [for (final p in projects) _store.folder(p.id).path],
  });

  List<String> folders(List<ProjectSummary> projects) => [
    for (final p in projects) _store.folder(p.id).path,
  ];

  String fileName(List<ProjectSummary> projects, DateTime now) {
    final day = now.toIso8601String().substring(0, 10);
    final name = projects.length == 1
        ? projects.single.name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
        : 'Single Scene';
    return '${name.trim()} $day.zip';
  }

  /// Adds the projects in [unpacked] to the others, and returns their names.
  /// Throws a [FormatException] if the backup is damaged. Existing projects are
  /// never replaced: then the restored one is a copy.
  Future<List<String>> takeIn() async {
    try {
      final info = jsonDecode(
        await File('${unpacked.path}/$infoName').readAsString(),
      ) as Map;
      if ((info['version'] as int) > _version) {
        throw const FormatException(
          'It was made with a newer version of the app',
        );
      }
      final ready = <(Directory, Project)>[];
      for (final (i, old) in (info['folders'] as List).cast<String>().indexed) {
        final folder = Directory('${unpacked.path}/$i');
        ready.add((folder, await _prepare(folder, old)));
      }
      if (ready.isEmpty) throw const FormatException('It has no projects');
      for (final (folder, project) in ready) {
        await folder.rename(_store.folder(project.id).path);
      }
      await _takeStyles();
      return [for (final (_, project) in ready) project.name];
    } on FormatException {
      rethrow;
    } on FileSystemException {
      rethrow;
    } on Object {
      throw const FormatException('The backup is damaged');
    } finally {
      await clear();
    }
  }

  Future<Project> _prepare(Directory folder, String old) async {
    final file = File('${folder.path}/project.json');
    var json = (jsonDecode(await file.readAsString()) as Map)
        .cast<String, Object?>();
    final oldId = json['id']! as String;
    // The id becomes the name of a folder.
    final keepsId =
        RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(oldId) &&
        !_store.folder(oldId).existsSync();
    final id = keepsId ? oldId : randomId();
    final target = _store.folder(id).path;

    /// Paths start with the folder of the project, and never leave it.
    Object? moved(Object? value) => switch (value) {
      final String s when s.startsWith('$old/') =>
        '$target/${s.substring(old.length + 1)}',
      final List l => [for (final v in l) moved(v)],
      final Map m => {
        for (final e in m.entries) e.key as String: moved(e.value),
      },
      _ => value,
    };
    void check(Iterable<String> paths) {
      for (final path in paths) {
        if (!path.startsWith('$target/') || path.contains('/../')) {
          throw const FormatException('The backup names files outside of it');
        }
      }
    }

    json = moved(json)! as Map<String, Object?>;
    json['id'] = id;
    if (!keepsId) json['name'] = '${json['name']} (restored)';
    final project = Project.fromJson(json);
    check([
      for (final m in project.media) m.path,
      for (final l in project.luts) l.path,
      for (final f in project.fonts) f.path,
      for (final f in project.findings) f.path,
    ]);
    for (final m in project.media) {
      final name = m.path.split('/').last;
      if (!File('${folder.path}/media/$name').existsSync()) {
        throw FormatException('"${m.name}" is missing in it');
      }
    }
    await file.writeAsString(jsonEncode(json), flush: true);

    // Undo steps and chats are worth less than the project: damaged ones are
    // left behind. The steps of a copy would belong to another project.
    final history = File('${folder.path}/history.json');
    if (history.existsSync()) {
      try {
        if (!keepsId) throw const FormatException();
        final steps = moved(jsonDecode(await history.readAsString()))!;
        _checkPaths(steps, check);
        await history.writeAsString(jsonEncode(steps));
      } on Object {
        await history.delete();
      }
    }
    final chats = Directory('${folder.path}/chats');
    if (chats.existsSync()) {
      for (final chat in chats.listSync().whereType<File>()) {
        try {
          final json =
              moved(jsonDecode(await chat.readAsString()))!
                  as Map<String, Object?>;
          // Two chats must not go on with the same memory of an AI.
          if (!keepsId) json['memories'] = const <Object?>[];
          check([for (final a in Chat.fromJson(json).attachments) a.path]);
          _checkPaths(json, check);
          await chat.writeAsString(jsonEncode(json));
        } on Object {
          await chat.delete();
        }
      }
    }
    return project;
  }

  /// Checks everything that is called a path, wherever it is.
  static void _checkPaths(
    Object? value,
    void Function(Iterable<String>) check,
  ) {
    if (value is List) {
      for (final v in value) {
        _checkPaths(v, check);
      }
    } else if (value is Map) {
      for (final MapEntry(:key, :value) in value.entries) {
        // Drawings and built-in media have none.
        if (key == 'path' && value is String && value.isNotEmpty) {
          check([value]);
        } else {
          _checkPaths(value, check);
        }
      }
    }
  }

  /// What belongs to all projects. Own ones stay if they have the same name.
  Future<void> _takeStyles() async {
    await _add(
      'looks.json',
      Look.fromJson,
      (l) => l.name,
      _store.loadLooks,
      _store.saveLooks,
    );
    await _add(
      'textstyles.json',
      SavedTextStyle.fromJson,
      (s) => s.name,
      _store.loadTextStyles,
      _store.saveTextStyles,
    );
    final lists = File('${unpacked.path}/playlists.json');
    if (!lists.existsSync()) return;
    try {
      await _store.playlists.merge([
        for (final j in jsonDecode(await lists.readAsString()) as List)
          Playlist.fromJson((j as Map).cast<String, Object?>()),
      ]);
    } on Object {
      // The projects are what matters.
    }
  }

  Future<void> _add<T>(
    String name,
    T Function(Map<String, Object?>) read,
    String Function(T) nameOf,
    Future<List<T>> Function() load,
    Future<void> Function(List<T>) save,
  ) async {
    final file = File('${unpacked.path}/$name');
    if (!file.existsSync()) return;
    try {
      final own = await load();
      final names = own.map(nameOf).toSet();
      final added = [
        for (final j in jsonDecode(await file.readAsString()) as List)
          if (read((j as Map).cast<String, Object?>()) case final item
              when !names.contains(nameOf(item)))
            item,
      ];
      if (added.isNotEmpty) await save([...own, ...added]);
    } on Object {
      // The projects are what matters.
    }
  }
}
