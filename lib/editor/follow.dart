import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:scene_core/scene_core.dart';

import '../engine/media_engine.dart';
import 'placement.dart';

/// How something that is followed gets hidden.
enum Hiding { blur, pixels }

/// Turns what was found in the footage into the movement of clips and areas.
/// All of it ends up as ordinary keyframes.
class Follower {
  Follower(this.engine, this.project, this.timeline);
  final MediaEngine engine;
  final Project project;
  final Timeline timeline;

  Size get _view => Size(timeline.width.toDouble(), timeline.height.toDouble());
  FrameRate get _rate => timeline.frameRate;

  /// The video or photo that is seen below [over] at [at], if any.
  static (Track, Clip)? below(
    Project project,
    Timeline timeline,
    Clip over,
    int at,
  ) {
    (Track, Clip)? found;
    for (final track in timeline.tracks) {
      if (track.clips.any((c) => c.id == over.id)) return found;
      if (track.kind != TrackKind.video || track.hidden) continue;
      for (final clip in track.clips) {
        if (at < clip.start || at >= clip.end) continue;
        final kind = project.mediaById(clip.mediaId).kind;
        if (kind == MediaKind.video || kind == MediaKind.image) {
          found = (track, clip);
        }
      }
    }
    return null;
  }

  /// All frames of the timeline from [from] up to [to].
  List<int> _frames(int from, int to) {
    final first = _rate.nearestFrame(from);
    return [for (var f = first; _rate.toTicks(f) < to || f == first; f++) f];
  }

  Placement _placed(Clip clip, int at) =>
      Placement.of(clip, project.mediaById(clip.mediaId), timeline, at);

  /// A place of the whole picture as a part of what is drawn of [clip].
  static Offset _part(Clip clip, Offset at) {
    final x = (at.dx - clip.crop.left) / clip.crop.width;
    final y = (at.dy - clip.crop.top) / clip.crop.height;
    return Offset(clip.flipX ? 1 - x : x, clip.flipY ? 1 - y : y);
  }

  /// A place in the drawn part as a place in the frame, in pixels.
  Offset _inFrame(Placement placed, Offset part) {
    final x = (part.dx - 0.5) * placed.size.width * _view.width;
    final y = (part.dy - 0.5) * placed.size.height * _view.height;
    final angle = placed.degrees * pi / 180;
    return Offset(
      placed.centre.dx * _view.width + x * cos(angle) - y * sin(angle),
      placed.centre.dy * _view.height + x * sin(angle) + y * cos(angle),
    );
  }

  Future<List<ObjectPlace?>> _places(
    Clip clip,
    Finding object,
    List<int> frames,
  ) async {
    if (object.mediaId != clip.mediaId) {
      throw const EditException('That object is in other footage');
    }
    final media = project.mediaById(clip.mediaId);
    final places = await engine.objectPlaces(object, [
      for (final f in frames) clip.mediaAt(_rate.toTicks(f), media),
    ], steady: steadyOf(project, clip));
    if (places.every((p) => p == null)) {
      throw EditException('${object.name} is not seen in this clip');
    }
    return places;
  }

  /// The part of the timeline where both clips are.
  List<int> _shared(Clip a, Clip b) {
    final from = max(a.start, b.start);
    final to = min(a.end, b.end);
    if (from >= to) {
      throw const EditException('The clips are not there at the same time');
    }
    return _frames(from, to);
  }

  CommandCall _path(
    Clip clip,
    ClipProp prop,
    List<int> frames,
    List<double> values,
    double tolerance, {
    String? areaId,
  }) => CommandCall('keyframe_path', {
    'timelineId': timeline.id,
    'clipId': clip.id,
    'areaId': ?areaId,
    'property': prop.name,
    'points': [
      for (final (f, v) in thinned([
        for (final (i, f) in frames.indexed)
          (f, values[i].clamp(prop.min, prop.max)),
      ], tolerance))
        [f, v],
    ],
  });

  /// Lets [over] go with [object] in the clip [under]. At the moment [at]
  /// both stay where they are now. With [sized] it also grows and shrinks.
  Future<List<CommandCall>> attachToObject(
    Clip over,
    Clip under,
    Finding object, {
    required int at,
    bool sized = false,
  }) async {
    final frames = _shared(over, under);
    final places = await _places(under, object, frames);
    final x = <double?>[], y = <double?>[], size = <double?>[];
    for (final (i, f) in frames.indexed) {
      final placed = _placed(under, _rate.toTicks(f));
      final p = places[i];
      final middle = p == null
          ? null
          : _inFrame(placed, _part(under, p.middle));
      x.add(middle?.dx);
      y.add(middle?.dy);
      size.add(
        p == null || p.box.isEmpty
            ? null
            : log(
                sqrt(p.box.width * p.box.height) *
                    placed.size.width *
                    _view.width,
              ),
      );
    }
    return _attached(
      over,
      frames,
      at,
      calmed(x, _perSecond * 0.06),
      calmed(y, _perSecond * 0.06),
      sized && size.any((s) => s != null)
          ? calmed(size, _perSecond * 0.25)
          : null,
      null,
    );
  }

  /// Lets [over] stay at its place in the scene that [camera] shows in the clip
  /// [under], as if it was there when it was filmed.
  Future<List<CommandCall>> attachToScene(
    Clip over,
    Clip under,
    Finding camera, {
    required int at,
  }) async {
    final frames = _shared(over, under);
    final media = project.mediaById(under.mediaId);
    final now = _nearest(frames, at);
    final then = _rate.toTicks(now);
    final start = _placed(under, then);
    final here = Offset(
      (0.5 + over.valueAt(ClipProp.x, then)) * _view.width,
      (0.5 + over.valueAt(ClipProp.y, then)) * _view.height,
    );
    final part = start.part(here, _view);
    final onPicture = Offset(
      under.crop.left +
          (under.flipX ? 1 - part.dx : part.dx) * under.crop.width,
      under.crop.top +
          (under.flipY ? 1 - part.dy : part.dy) * under.crop.height,
    );
    final places = await engine.scenePlaces(
      camera,
      under.mediaAt(then, media),
      onPicture,
      [for (final f in frames) under.mediaAt(_rate.toTicks(f), media)],
      steady: steadyOf(project, under),
    );
    if (places.every((p) => p == null)) {
      throw const EditException('It is not known how the camera moved here');
    }
    final x = <double?>[], y = <double?>[];
    final size = <double?>[], turn = <double?>[];
    var last = 0.0;
    for (final (i, f) in frames.indexed) {
      final p = places[i];
      final placed = _placed(under, _rate.toTicks(f));
      final middle = p == null ? null : _inFrame(placed, _part(under, p.at));
      x.add(middle?.dx);
      y.add(middle?.dy);
      size.add(p == null ? null : log(p.size * placed.size.width));
      if (p == null) {
        turn.add(null);
        continue;
      }
      final turned =
          (under.flipX != under.flipY ? -p.degrees : p.degrees) +
          placed.degrees;
      // Always the short way round.
      last = turned + ((last - turned) / 360).round() * 360;
      turn.add(last);
    }
    return _attached(
      over,
      frames,
      at,
      calmed(x, 0),
      calmed(y, 0),
      calmed(size, 0),
      calmed(turn, 0),
    );
  }

  double get _perSecond => _rate.num / _rate.den;

  static int _nearestIndex(List<int> frames, int frame) =>
      (frame - frames.first).clamp(0, frames.length - 1);
  int _nearest(List<int> frames, int at) =>
      frames[_nearestIndex(frames, _rate.nearestFrame(at))];

  /// [x] and [y] are pixels, [size] a logarithm.
  List<CommandCall> _attached(
    Clip over,
    List<int> frames,
    int at,
    List<double> x,
    List<double> y,
    List<double>? size,
    List<double>? turn,
  ) {
    final now = _nearestIndex(frames, _rate.nearestFrame(at));
    final then = _rate.toTicks(frames[now]);
    double old(ClipProp p) => over.valueAt(p, then);
    final from = Offset(
      (0.5 + old(ClipProp.x)) * _view.width - x[now],
      (0.5 + old(ClipProp.y)) * _view.height - y[now],
    );
    // What is beside something turns and grows around it.
    Offset beside(int i) {
      final grown = size == null ? 1.0 : exp(size[i] - size[now]);
      final angle = turn == null ? 0.0 : (turn[i] - turn[now]) * pi / 180;
      return Offset(
        (from.dx * cos(angle) - from.dy * sin(angle)) * grown,
        (from.dx * sin(angle) + from.dy * cos(angle)) * grown,
      );
    }

    final each = [for (var i = 0; i < frames.length; i++) i];
    return [
      _path(over, ClipProp.x, frames, [
        for (final i in each) (x[i] + beside(i).dx) / _view.width - 0.5,
      ], 0.0007),
      _path(over, ClipProp.y, frames, [
        for (final i in each) (y[i] + beside(i).dy) / _view.height - 0.5,
      ], 0.0007),
      if (size != null)
        _path(over, ClipProp.scale, frames, [
          for (final i in each) old(ClipProp.scale) * exp(size[i] - size[now]),
        ], 0.004 * old(ClipProp.scale)),
      if (turn != null)
        _path(over, ClipProp.rotation, frames, [
          for (final i in each) old(ClipProp.rotation) + turn[i] - turn[now],
        ], 0.08),
    ];
  }

  /// Moves [clip] so that [object] stays in the middle of the frame, as far as
  /// the picture reaches. [closeness] is how much larger the picture gets than
  /// it needs to be to fill the frame.
  Future<List<CommandCall>> keepInMiddle(
    Clip clip,
    Finding object, {
    double closeness = 1.3,
  }) async {
    final frames = _frames(clip.start, clip.end);
    final places = await _places(clip, object, frames);
    final straight = clip
        .withProp(ClipProp.rotation, const Animated(0))
        .withProp(ClipProp.x, const Animated(0))
        .withProp(ClipProp.y, const Animated(0));
    final scale =
        (coverScale(straight, project.mediaById(clip.mediaId), timeline) *
                closeness)
            .clamp(ClipProp.scale.min, ClipProp.scale.max);
    final size = _placed(
      straight.withProp(ClipProp.scale, Animated(scale)),
      clip.start,
    ).size;
    List<double> way(double Function(Offset) of, double length) {
      final room = max(0.0, (length - 1) / 2);
      return calmed([
        for (final p in places)
          p == null
              ? null
              : ((0.5 - of(_part(clip, p.middle))) * length).clamp(-room, room),
      ], _perSecond * 0.4);
    }

    return [
      CommandCall('clip_set', {
        'timelineId': timeline.id,
        'clipId': clip.id,
        ClipProp.scale.name: scale,
        ClipProp.rotation.name: 0,
      }),
      _path(clip, ClipProp.x, frames, way((p) => p.dx, size.width), 0.001),
      _path(clip, ClipProp.y, frames, way((p) => p.dy, size.height), 0.001),
    ];
  }

  /// The area that covers [object]. Its movement comes from [coverPath].
  CommandCall cover(Clip clip, {required bool round, required Hiding hiding}) =>
      CommandCall('area_set', {
        'timelineId': timeline.id,
        'clipId': clip.id,
        'shape': (round ? MaskShape.circle : MaskShape.rectangle).name,
        ClipProp.maskFeather.name: 0.02,
        switch (hiding) {
          Hiding.blur => ClipProp.fxBlur,
          Hiding.pixels => ClipProp.fxPixels,
        }.name: 0.8,
      });

  /// Keeps the area [areaId] over [object], a little larger than it is. While
  /// the object is not seen, the area stays where it was.
  Future<List<CommandCall>> coverPath(
    Clip clip,
    String areaId,
    Finding object,
  ) async {
    final frames = _frames(clip.start, clip.end);
    final places = await _places(clip, object, frames);
    final size = _placed(clip, clip.start).size;
    final across = size.width * _view.width;
    final down = size.height * _view.height;
    final side = min(across, down);
    final boxes = [
      for (final p in places)
        if (p == null)
          null
        else
          Rect.fromPoints(
            _part(clip, p.box.topLeft),
            _part(clip, p.box.bottomRight),
          ),
    ];
    // Also over where it was and will be a frame away, so that nothing of it
    // ever shows at an edge.
    final covered = [
      for (final (i, box) in boxes.indexed)
        box == null
            ? null
            : [
                for (final k in [i - 1, i + 1])
                  if (k >= 0 && k < boxes.length) ?boxes[k],
              ].fold(box, (a, b) => a.expandToInclude(b)),
    ];
    List<double> values(double Function(Rect) of) =>
        calmed([for (final box in covered) box == null ? null : of(box)], 0);
    return [
      for (final (prop, all) in [
        (ClipProp.maskX, values((b) => b.center.dx - 0.5)),
        (ClipProp.maskY, values((b) => b.center.dy - 0.5)),
        (ClipProp.maskWidth, values((b) => b.width * across / side * _margin)),
        (ClipProp.maskHeight, values((b) => b.height * down / side * _margin)),
      ])
        _path(clip, prop, frames, all, 0.002, areaId: areaId),
    ];
  }

  static const _margin = 1.3;
}

/// Fills the gaps in [values] and takes out shaking faster than [spread], in
/// numbers of values.
List<double> calmed(List<double?> values, double spread) {
  final known = [
    for (var i = 0; i < values.length; i++)
      if (values[i] != null) i,
  ];
  final full = List.filled(values.length, 0.0);
  var next = 0;
  for (var i = 0; i < values.length; i++) {
    while (next < known.length - 1 && known[next] < i) {
      next++;
    }
    // Lost, it stays where it was last.
    final from = known[next] <= i || next == 0 ? known[next] : known[next - 1];
    full[i] = values[from]!;
  }
  if (spread < 0.3) return full;
  final reach = (spread * 2.6).ceil();
  final weights = [
    for (var k = 0; k <= reach; k++) exp(-0.5 * k * k / (spread * spread)),
  ];
  return [
    for (var i = 0; i < full.length; i++)
      () {
        // The same on both sides, or the ends would be pulled to the middle.
        final far = [reach, i, full.length - 1 - i].reduce(min);
        var sum = full[i];
        var total = 1.0;
        for (var k = 1; k <= far; k++) {
          sum += weights[k] * (full[i - k] + full[i + k]);
          total += 2 * weights[k];
        }
        return sum / total;
      }(),
  ];
}

/// Leaves out the [points] that a straight line between others comes within
/// [tolerance] of.
List<(int, double)> thinned(List<(int, double)> points, double tolerance) {
  if (points.length < 2) return points;
  final keep = List.filled(points.length, false);
  keep[0] = true;
  keep[points.length - 1] = true;
  final open = [(0, points.length - 1)];
  while (open.isNotEmpty) {
    final (a, b) = open.removeLast();
    final (x0, y0) = points[a];
    final (x1, y1) = points[b];
    var worst = tolerance;
    int? at;
    for (var i = a + 1; i < b; i++) {
      final (x, y) = points[i];
      final off = (y - y0 - (y1 - y0) * (x - x0) / (x1 - x0)).abs();
      if (off > worst) {
        worst = off;
        at = i;
      }
    }
    if (at == null) continue;
    keep[at] = true;
    open
      ..add((a, at))
      ..add((at, b));
  }
  final kept = [
    for (final (i, p) in points.indexed)
      if (keep[i]) p,
  ];
  // What does not move needs no movement.
  return kept.length == 2 && (kept[0].$2 - kept[1].$2).abs() <= tolerance
      ? [kept[0], (kept[1].$1, kept[0].$2)]
      : kept;
}
