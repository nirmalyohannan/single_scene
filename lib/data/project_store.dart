import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:scene_core/scene_core.dart';

import '../audio/playlists.dart';
import '../editor/text_styles.dart';
import '../grading/looks.dart';
import 'exports.dart';

class ProjectSummary {
  const ProjectSummary(this.id, this.name, this.modified, {this.duration = 0});
  final String id;
  final String name;
  final DateTime modified;

  /// Of its first timeline that has something in it, in ticks.
  final int duration;
}

/// How the projects are shown.
enum ProjectView { grid, list, large }

/// Keeps each project in its own folder, next to its original media.
class ProjectStore {
  ProjectStore(this.root);

  final Directory root;

  final _saved = StreamController<String>.broadcast();

  /// The id of each project that was just saved.
  Stream<String> get saved => _saved.stream;

  Directory folder(String id) => Directory('${root.path}/$id');
  File _file(String id) => File('${folder(id).path}/project.json');

  /// Newest first. Folders that cannot be read are left alone and skipped.
  Future<List<ProjectSummary>> list() async {
    if (!root.existsSync()) return [];
    final found = <ProjectSummary>[];
    await for (final entry in root.list()) {
      if (entry is! Directory) continue;
      final id = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      try {
        final project = await load(id);
        found.add(
          ProjectSummary(
            id,
            project.name,
            await _file(id).lastModified(),
            duration:
                project.timelines
                    .where((t) => t.duration > 0)
                    .firstOrNull
                    ?.duration ??
                0,
          ),
        );
      } on Exception {
        continue;
      }
    }
    return found..sort((a, b) => b.modified.compareTo(a.modified));
  }

  Future<Project> create(String name) async {
    final project = Project(
      id: randomId(),
      name: name,
      timelines: [
        Timeline(
          id: randomId(),
          name: 'Timeline 1',
          width: 1080,
          height: 1920,
          frameRate: const FrameRate(30),
          tracks: [
            Track(id: randomId(), kind: TrackKind.video),
            Track(id: randomId(), kind: TrackKind.audio),
          ],
        ),
      ],
    );
    await save(project);
    return project;
  }

  Future<Project> load(String id) async {
    final json = jsonDecode(await _file(id).readAsString()) as Map;
    return Project.fromJson(json.cast<String, Object?>());
  }

  /// Replaces the file in one step, so a crash never leaves half a project.
  Future<void> save(Project project) async {
    await folder(project.id).create(recursive: true);
    final next = File('${_file(project.id).path}.new');
    await next.writeAsString(jsonEncode(project.toJson()), flush: true);
    await next.rename(_file(project.id).path);
    _saved.add(project.id);
  }

  File _exports(String id) => File('${folder(id).path}/exports.json');

  /// What was exported from a project, newest first. Use [Exports].
  Future<List<PastExport>> loadExports(String id) async {
    try {
      return await _loadAll(_exports(id), PastExport.fromJson);
    } on FileSystemException {
      rethrow;
    } on Object {
      return []; // Damaged. The videos are in the gallery anyway.
    }
  }

  Future<void> saveExports(String id, List<PastExport> all) async {
    // The project may have been deleted during the export.
    if (!folder(id).existsSync()) return;
    await _saveAll(_exports(id), [for (final e in all) e.toJson()]);
  }

  File _removed(String id) => File('${folder(id).path}/removed.json');

  /// Remembers files that the user took out of a project, to delete them once
  /// nothing needs them.
  Future<void> noteRemoved(String id, List<String> paths) async {
    final before = await _removedPaths(id);
    await _saveAll(_removed(id), {...before, ...paths}.toList());
  }

  Future<List<String>> _removedPaths(String id) async {
    try {
      return (jsonDecode(await _removed(id).readAsString()) as List).cast();
    } on Object {
      return const [];
    }
  }

  /// Deletes files that the user took out of the project, except those that
  /// it or one of its undo steps still names. Nothing else is ever deleted.
  /// Call it when the project was opened.
  Future<void> deleteRemoved(String id) async {
    final paths = await _removedPaths(id);
    if (paths.isEmpty) return;
    try {
      final history = _history(id);
      final texts = [
        await _file(id).readAsString(),
        if (history.existsSync()) await history.readAsString(),
      ];
      final own = ['${folder(id).path}/media/', '${proxies(id).path}/'];
      final kept = <String>[];
      for (final path in paths) {
        if (!own.any(path.startsWith) || path.contains('/../')) continue;
        final name = path.split('/').last;
        // A small copy is named after the id of its media.
        final word = path.startsWith(own.last) ? name.split('.').first : name;
        if (texts.any((t) => t.contains(word))) {
          kept.add(path);
          continue;
        }
        for (final ending in const ['', '.peaks', '.noise']) {
          final file = File('$path$ending');
          if (file.existsSync()) await file.delete();
        }
      }
      if (kept.isEmpty) {
        await _removed(id).delete();
      } else if (kept.length < paths.length) {
        await _saveAll(_removed(id), kept);
      }
    } on FileSystemException {
      // The next time.
    }
  }

  File _history(String id) => File('${folder(id).path}/history.json');

  Future<void> saveHistory(String id, Map<String, Object?> history) async {
    final next = File('${_history(id).path}.new');
    await next.writeAsString(jsonEncode(history), flush: true);
    await next.rename(_history(id).path);
  }

  /// Null if there is none or it is damaged. Undo is not worth an error.
  Future<Map<String, Object?>?> loadHistory(String id) async {
    try {
      final json = jsonDecode(await _history(id).readAsString()) as Map;
      return json.cast<String, Object?>();
    } on Object {
      return null;
    }
  }

  /// Copies a project and its media, so either can be deleted safely.
  Future<void> duplicate(String id) async {
    final source = await load(id);
    final newId = randomId();
    final media = Directory('${folder(newId).path}/media');
    try {
      await media.create(recursive: true);
      final paths = <String, String>{};
      for (final path in [
        for (final item in source.media) item.path,
        for (final item in [...source.luts, ...source.fonts]) item.path,
        // Copies of a clip's footage share what was found in it.
        ...{for (final item in source.findings) item.path},
      ]) {
        final target = '${media.path}/${path.split('/').last}';
        await File(path).copy(target);
        paths[path] = target;
      }
      final json = source.toJson();
      json['id'] = newId;
      json['name'] = '${source.name} copy';
      for (final item in [
        ...json['media']! as List,
        ...(json['luts'] ?? const []) as List,
        ...(json['fonts'] ?? const []) as List,
        ...(json['findings'] ?? const []) as List,
      ].cast<Map<String, Object?>>()) {
        item['path'] = paths[item['path']];
      }
      await save(Project.fromJson(json));
    } on Object {
      await folder(newId).delete(recursive: true);
      rethrow;
    }
  }

  /// Downloaded models belong to all projects, and are not part of backups.
  Directory get modelsFolder => Directory('${root.parent.path}/models');

  // Projects are folders, so a file next to them is never taken for one.
  File get looksFile => File('${root.path}/looks.json');

  /// The grades that the user saved, for use in every project.
  Future<List<Look>> loadLooks() => _loadAll(looksFile, Look.fromJson);

  Future<void> saveLooks(List<Look> looks) =>
      _saveAll(looksFile, [for (final l in looks) l.toJson()]);

  File get textStylesFile => File('${root.path}/textstyles.json');

  /// The text styles that the user saved, for use in every project.
  Future<List<SavedTextStyle>> loadTextStyles() =>
      _loadAll(textStylesFile, SavedTextStyle.fromJson);

  Future<void> saveTextStyles(List<SavedTextStyle> styles) =>
      _saveAll(textStylesFile, [for (final s in styles) s.toJson()]);

  File get playlistsFile => File('${root.path}/playlists.json');

  /// Sounds that the user wants to find again, for use in every project.
  late final playlists = Playlists(this);

  /// For [playlists] only, which knows what was changed.
  Future<List<Playlist>> loadPlaylists() =>
      _loadAll(playlistsFile, Playlist.fromJson);

  Future<void> savePlaylists(List<Playlist> all) =>
      _saveAll(playlistsFile, [for (final p in all) p.toJson()]);

  Future<List<T>> _loadAll<T>(
    File file,
    T Function(Map<String, Object?>) read,
  ) async {
    if (!file.existsSync()) return [];
    final json = jsonDecode(await file.readAsString()) as List;
    return [for (final j in json) read((j as Map).cast<String, Object?>())];
  }

  Future<void> _saveAll(File file, List<Object> items) async {
    await root.create(recursive: true);
    final next = File('${file.path}.new');
    await next.writeAsString(jsonEncode(items), flush: true);
    await next.rename(file.path);
  }

  File get _tools => File('${root.path}/tools.json');

  /// The order of the toolbar that the user chose, or nothing.
  Future<List<String>> loadToolOrder() async => _tools.existsSync()
      ? (jsonDecode(await _tools.readAsString()) as List).cast()
      : const [];

  Future<void> saveToolOrder(List<String> order) async {
    await root.create(recursive: true);
    await _tools.writeAsString(jsonEncode(order), flush: true);
  }

  File get _proxyChoice => File('${root.path}/proxies.json');

  /// Whether the preview shows small copies of large videos.
  Future<bool> loadProxyChoice() async =>
      _proxyChoice.existsSync() &&
      jsonDecode(await _proxyChoice.readAsString()) == true;

  Future<void> saveProxyChoice(bool on) async {
    await root.create(recursive: true);
    await _proxyChoice.writeAsString(jsonEncode(on), flush: true);
  }

  File get _view => File('${root.path}/view.json');

  Future<ProjectView> loadView() async {
    try {
      return ProjectView.values.byName(await _view.readAsString());
    } on Object {
      return ProjectView.grid;
    }
  }

  Future<void> saveView(ProjectView view) async {
    await root.create(recursive: true);
    await _view.writeAsString(view.name, flush: true);
  }

  /// The small copies of a project's videos.
  Directory proxies(String id) => Directory('${folder(id).path}/proxies');

  /// Where the small copy of a video belongs. It exists once it is complete.
  File proxyFile(String projectId, String mediaId) =>
      File('${proxies(projectId).path}/$mediaId.mp4');

  Future<void> deleteProxies(String projectId) async {
    final copies = proxies(projectId);
    if (copies.existsSync()) await copies.delete(recursive: true);
  }

  Future<void> delete(String id) => folder(id).delete(recursive: true);

  /// A path for a new file of the project, where nothing is yet.
  Future<String> newFile(String projectId, String ending) async {
    final media = Directory('${folder(projectId).path}/media');
    await media.create(recursive: true);
    return '${media.path}/${randomId()}$ending';
  }

  /// Copies picked media into the project without changing it, because the
  /// picker's own file is temporary.
  Future<String> importFile(
    String projectId,
    File source,
    String name, {
    bool keepSource = false,
  }) async {
    final media = Directory('${folder(projectId).path}/media');
    await media.create(recursive: true);
    final dot = name.lastIndexOf('.');
    final extension = dot < 0
        ? ''
        : name.substring(dot).replaceAll(RegExp('[^A-Za-z0-9.]'), '');
    final target = File('${media.path}/${randomId()}$extension');
    if (keepSource) {
      await source.copy(target.path);
      return target.path;
    }
    try {
      await source.rename(target.path);
    } on FileSystemException {
      await source.copy(target.path); // On another storage volume.
    }
    return target.path;
  }
}
