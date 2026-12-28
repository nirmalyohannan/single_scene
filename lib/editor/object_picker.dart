import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../data/project_store.dart';
import '../engine/media_engine.dart';
import '../smart/smart_models.dart';
import 'editor_controller.dart';
import 'placement.dart';
import '../widgets/notice.dart';

/// The part of a file that a clip shows, with what its transitions need.
FootagePart footageOf(Project project, Track track, Clip clip) {
  final media = project.mediaById(clip.mediaId);
  final i = track.clips.indexOf(clip);
  final before = track.transitionHalf(i);
  final after = i + 1 < track.clips.length ? track.transitionHalf(i + 1) : 0;
  final a = clip.mediaAt(clip.start - before, media);
  final b = clip.mediaAt(clip.end + after, media);
  return FootagePart(
    media,
    min(a, b).clamp(0, media.duration),
    max(a, b).clamp(0, media.duration),
  );
}

/// Selects an object by touching it, before it is followed.
class ObjectPicker extends ChangeNotifier {
  ObjectPicker(this._c, this._engine, this._store, this.models);
  final EditorController _c;
  final MediaEngine _engine;
  final ProjectStore _store;
  final SmartModels models;

  /// Places on the upright picture, and whether they are on the object.
  final touches = <(Offset, bool)>[];
  static const _most = 8;

  /// Whether the next touch adds to the object, or takes away from it.
  bool get adds => _adds;
  var _adds = true;
  set adds(bool on) {
    _adds = on;
    notifyListeners();
  }

  /// What the touches select, white with the likelihood as opacity.
  ui.Image? get picture => _picture;
  ui.Image? _picture;
  bool get busy => _busy;
  var _busy = false;
  var _asked = 0;
  var _disposed = false;

  /// The clip and the position of the playhead that the touches are about.
  (String, int)? _about;
  bool isAbout(Clip clip, int position) => _about == (clip.id, position);

  /// The same moment in the clip's file.
  var _moment = 0;

  /// Selects with a touch at [point], a place in the drawn part of the clip.
  Future<void> touch(Offset point) async {
    final (track, clip) = _c.touched ?? (null, null);
    if (track == null || clip == null || !models.has(SmartModel.tracker)) {
      return;
    }
    final now = (clip.id, _c.position.value);
    if (_about != now) {
      reset();
      _about = now;
      _moment = momentOf(_c.project, clip, now.$2);
    }
    if (touches.length == _most) {
      _c.report(
        'Up to $_most touches. Start again to select something else',
        NoticeKind.warning,
      );
      return;
    }
    touches.add((onPicture(clip, point), _adds || touches.isEmpty));
    _busy = true;
    final asked = ++_asked;
    notifyListeners();
    try {
      final likely = await _engine.touchObject(
        models.path(SmartModel.tracker),
        footageOf(_c.project, track, clip),
        _moment,
        touches,
      );
      final side = sqrt(likely.length).round();
      final white = Uint8List(likely.length * 4);
      for (var i = 0; i < likely.length; i++) {
        // Colours are stored multiplied by their opacity.
        white.fillRange(i * 4, i * 4 + 4, likely[i]);
      }
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        white,
        side,
        side,
        ui.PixelFormat.rgba8888,
        done.complete,
      );
      final picture = await done.future;
      if (_disposed || asked != _asked) return picture.dispose();
      _picture?.dispose();
      _picture = picture;
    } on PlatformException catch (e) {
      if (asked != _asked) return;
      reset();
      _c.report(
        'The object could not be found: ${e.message}',
        NoticeKind.error,
      );
    }
    if (_disposed || asked != _asked) return;
    _busy = false;
    notifyListeners();
  }

  /// The moment in the file of [clip] at [position] of its timeline.
  static int momentOf(Project project, Clip clip, int position) => clip.mediaAt(
    position.clamp(clip.start, clip.end),
    project.mediaById(clip.mediaId),
  );

  /// A place in the drawn part of [clip] as a place in its whole picture.
  static Offset onPicture(Clip clip, Offset at) => Offset(
    clip.crop.left + (clip.flipX ? 1 - at.dx : at.dx) * clip.crop.width,
    clip.crop.top + (clip.flipY ? 1 - at.dy : at.dy) * clip.crop.height,
  );

  void reset() {
    _asked++;
    _busy = false;
    _about = null;
    _adds = true;
    touches.clear();
    _picture?.dispose();
    _picture = null;
    if (!_disposed) notifyListeners();
  }

  /// Follows what was selected through the whole clip, and returns its id.
  Future<String?> follow({required String group}) async {
    final (track, clip) = _c.touched ?? (null, null);
    if (track == null || clip == null || touches.isEmpty) return null;
    if (clip.id != _about?.$1) return null;
    final id = await followAt(_c.project, track, clip, _moment, [
      ...touches,
    ], group: group);
    reset();
    return id;
  }

  /// Follows the object at [touches] of the moment [at] of the media.
  Future<String> followAt(
    Project project,
    Track track,
    Clip clip,
    int at,
    List<(Offset, bool)> touches, {
    required String group,
    String? name,
  }) => _find(
    FindingKind.object,
    footageOf(project, track, clip),
    name,
    group,
    (part, target) => _engine.followObject(
      models.path(SmartModel.tracker),
      part,
      at,
      touches,
      target,
    ),
  );

  /// Finds how near everything in a clip is, unless it is known already.
  Future<String> findDepth(
    Project project,
    Track track,
    Clip clip, {
    required String group,
  }) async {
    final part = footageOf(project, track, clip);
    if (known(clip, FindingKind.depth).firstOrNull case final old?) {
      return old.id;
    }
    return depthOf(part, group: group);
  }

  /// Finds how near everything in [part] is.
  Future<String> depthOf(FootagePart part, {required String group}) => _find(
    FindingKind.depth,
    part,
    'Depth',
    group,
    (part, target) =>
        _engine.findDepth(models.path(SmartModel.depth), part, target),
  );

  /// Finds exactly where the people in a clip are, unless it is known already.
  Future<String> findEdges(
    Project project,
    Track track,
    Clip clip, {
    required String group,
  }) async {
    final part = footageOf(project, track, clip);
    if (known(clip, FindingKind.people).firstOrNull case final old?) {
      return old.id;
    }
    return _find(
      FindingKind.people,
      part,
      'People',
      group,
      (part, target) =>
          _engine.findEdges(models.path(SmartModel.cutter), part, target),
    );
  }

  /// Finds how the camera of a clip moved, unless it is known already.
  Future<String> findCamera(
    Project project,
    Track track,
    Clip clip, {
    required String group,
  }) async {
    if (known(clip, FindingKind.camera).firstOrNull case final old?) {
      return old.id;
    }
    return _find(
      FindingKind.camera,
      footageOf(project, track, clip),
      'Camera',
      group,
      _engine.findCamera,
    );
  }

  /// What is known about the whole [clip].
  Iterable<Finding> known(Clip clip, FindingKind kind) =>
      _c.project.findings.where(
        (f) =>
            f.kind == kind &&
            f.mediaId == clip.mediaId &&
            f.covers(clip, _c.project.mediaById(clip.mediaId)),
      );

  /// The parts of people that can be selected.
  static const body = ['Hair', 'Skin', 'Clothes'];

  /// Finds all of [body] at once, unless they are known, and returns their ids.
  Future<Map<String, String>> findBody(
    Project project,
    Track track,
    Clip clip, {
    required String group,
  }) async {
    final old = {for (final f in known(clip, FindingKind.body)) f.name: f.id};
    if (body.every(old.containsKey)) return old;
    unawaited(_engine.pause());
    final part = footageOf(project, track, clip);
    final targets = [
      for (final _ in body) await _store.newFile(_c.project.id, '.found'),
    ];
    await _engine.findBody(models.path(SmartModel.body), part, targets);
    final ids = _c.editor.apply([
      for (final (i, name) in body.indexed)
        _finding(FindingKind.body, part, name, targets[i]),
    ], group: group).createdIds;
    return {for (final (i, name) in body.indexed) name: ids[i]};
  }

  static CommandCall _finding(
    FindingKind kind,
    FootagePart part,
    String name,
    String path,
  ) => CommandCall('finding_add', {
    'kind': kind.name,
    'mediaId': part.media.id,
    'path': path,
    'name': name,
    'fromTicks': part.from,
    'toTicks': part.to,
  });

  Future<String> _find(
    FindingKind kind,
    FootagePart part,
    String? name,
    String group,
    Future<void> Function(FootagePart part, String target) work,
  ) async {
    unawaited(_engine.pause());
    final target = await _store.newFile(_c.project.id, '.found');
    await work(part, target);
    final same = _c.project.findings.where((f) => f.kind == kind).length;
    // Someone may have edited meanwhile, so the project is the one of now.
    return _c.editor
        .apply([
          _finding(kind, part, name ?? 'Object ${same + 1}', target),
        ], group: group)
        .createdIds
        .single;
  }

  /// Frees the memory of the model.
  void close() {
    reset();
    if (models.has(SmartModel.tracker)) {
      unawaited(_engine.closeFinder().onError<PlatformException>((_, _) {}));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    close();
    super.dispose();
  }
}

/// Shows on the preview what the touches select.
class ObjectPainter extends CustomPainter {
  ObjectPainter(this.picker, this.clip, this.position, this.placed)
    : super(repaint: picker);
  final ObjectPicker picker;
  final Clip clip;
  final int position;
  final Placement placed;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..translate(placed.centre.dx * size.width, placed.centre.dy * size.height)
      ..rotate(placed.degrees * pi / 180)
      ..scale(clip.flipX ? -1 : 1, clip.flipY ? -1 : 1);
    final box = Rect.fromCenter(
      center: Offset.zero,
      width: placed.size.width * size.width,
      height: placed.size.height * size.height,
    );
    final crop = clip.crop;
    if (!picker.isAbout(clip, position)) return;
    if (picker.picture case final picture?) {
      final (w, h) = (picture.width.toDouble(), picture.height.toDouble());
      canvas.drawImageRect(
        picture,
        Rect.fromLTWH(
          crop.left * w,
          crop.top * h,
          crop.width * w,
          crop.height * h,
        ),
        box,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..colorFilter = const ColorFilter.mode(
            Color(0x99FF3B30),
            BlendMode.srcIn,
          ),
      );
    }
    for (final (at, isObject) in picker.touches) {
      final middle = Offset(
        box.left + (at.dx - crop.left) / crop.width * box.width,
        box.top + (at.dy - crop.top) / crop.height * box.height,
      );
      canvas
        ..drawCircle(middle, 7, Paint()..color = Colors.white)
        ..drawCircle(
          middle,
          5,
          Paint()..color = isObject ? Colors.red : Colors.black,
        );
    }
  }

  @override
  bool shouldRepaint(ObjectPainter old) => true;
}
