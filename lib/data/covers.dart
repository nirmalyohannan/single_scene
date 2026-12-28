import 'dart:io';
import 'dart:math';

import 'package:scene_core/scene_core.dart';

import '../engine/media_engine.dart';
import 'project_store.dart';

/// A finished frame of each project, for the list of projects.
class Covers {
  Covers(this._store, this._engine);
  final ProjectStore _store;
  final MediaEngine _engine;
  final _failed = <String>{};

  static const _start = 'cover-';

  /// The newest picture there is, even if the project has changed since.
  Future<File?> existing(ProjectSummary p) async {
    final folder = _store.folder(p.id);
    if (!folder.existsSync()) return null;
    await for (final f in folder.list()) {
      if (f is File &&
          f.uri.pathSegments.last.startsWith(_start) &&
          f.path.endsWith('.jpg')) {
        return f;
      }
    }
    return null;
  }

  /// The picture of the project as it is now. Its name says of when it is, so
  /// that a new one is never mistaken for the old one.
  Future<File?> of(ProjectSummary p) async {
    final path =
        '${_store.folder(p.id).path}/'
        '$_start${p.modified.millisecondsSinceEpoch}.jpg';
    final old = await existing(p);
    if (old?.path == path || _failed.contains(path)) return old;
    try {
      final project = await _store.load(p.id);
      final timeline = project.timelines
          .where((t) => t.duration > 0)
          .firstOrNull;
      if (timeline == null) {
        await old?.delete();
        return null;
      }
      // Many videos start black.
      final at = min(ticksPerSecond, timeline.duration ~/ 2);
      final [picture] = await _engine.stills(project, timeline, [
        timeline.frameRate.floorFrame(at),
      ], longest: 640);
      final next = File('$path.new');
      await next.writeAsBytes(picture);
      final file = await next.rename(path);
      if (old != null && old.path != path) await old.delete();
      return file;
    } on Object {
      _failed.add(path); // Such as a missing file. An icon is shown.
      return old;
    }
  }
}
