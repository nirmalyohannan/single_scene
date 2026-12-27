import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../grading/scopes.dart';
import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'object_picker.dart';
import 'placement.dart';
import 'proxies.dart';

/// The picture, with the selected clip movable by touch.
class PreviewView extends StatefulWidget {
  const PreviewView({
    super.key,
    required this.controller,
    required this.large,
    required this.onLarge,
    required this.onDrag,
    required this.onDragEnd,
  });
  final EditorController controller;

  /// Whether the picture fills the screen. It is only watched then.
  final bool large;
  final VoidCallback onLarge;

  /// Up and down over a picture without a selected clip.
  final ValueChanged<double> onDrag;

  /// Gets the speed in pixels per second.
  final ValueChanged<double> onDragEnd;

  @override
  State<PreviewView> createState() => _PreviewViewState();
}

class _PreviewViewState extends State<PreviewView> {
  /// The gesture's undo group, and the values it started from.
  String? _group;
  late Map<ClipProp, double> _from;
  late Offset _fromPoint;

  EditorController get _c => widget.controller;

  /// The selected clip, if it is a picture at the playhead that can be edited.
  Clip? get _target {
    final selected = _c.selected;
    if (selected == null || _c.shown != _c.timeline || widget.large) {
      return null;
    }
    final (track, clip) = selected;
    final at = _c.position.value;
    final visible = at >= clip.start && at <= clip.end && !track.hidden;
    return track.kind == TrackKind.video &&
            visible &&
            !track.locked &&
            (clip.mediaId != 'adjustment' || _movesMask(clip))
        ? clip
        : null;
  }

  bool _movesMask(Clip clip) =>
      _c.choosingArea ||
      _c.touch.value == PreviewTouch.mask && clip.mask != null ||
      _c.touch.value == PreviewTouch.maskDraw;

  Placement? _placement(Clip clip) {
    final ownSize = switch (clip) {
      Clip(:final text?) => _c.textSize(text),
      Clip(:final drawing?) => _c.drawingSize(drawing),
      _ => null,
    };
    if (clip.text != null && ownSize == null) return null;
    return Placement.of(
      clip,
      _c.project.mediaById(clip.mediaId),
      _c.timeline,
      _c.position.value,
      ownSize: ownSize,
    );
  }

  /// The finger that draws.
  int? _finger;

  void _lift(PointerEvent d) {
    if (d.pointer != _finger) return;
    _finger = null;
    _c.endStroke();
  }

  /// A point as parts of the frame.
  static Offset _part(Offset at, Size view) =>
      Offset(at.dx / view.width, at.dy / view.height);

  void _pick(TapUpDetails d, Size view) {
    final clip = _target;
    if (clip == null) return;
    final point = _placement(clip)?.inside(d.localPosition, view);
    if (point == null) return;
    unawaited(switch (_c.touch.value) {
      PreviewTouch.object => _c.objects.touch(point),
      PreviewTouch.focus => _c.focusOn(point),
      _ => _c.pickKeyColor(point),
    });
  }

  void _start(ScaleStartDetails d) {
    final clip = _target;
    _group = clip == null ? null : randomId();
    if (clip == null) return;
    _fromPoint = d.localFocalPoint;
    _from = {
      for (final p in ClipProp.values)
        p: _c.edited!.valueAt(p, _c.position.value),
    };
  }

  void _update(ScaleUpdateDetails d, Size view) {
    final group = _group;
    if (group == null) return widget.onDrag(d.focalPointDelta.dy);
    final clip = _target;
    if (clip == null) return;
    final moved = d.localFocalPoint - _fromPoint;
    if (const {
      PreviewTouch.maskDraw,
      PreviewTouch.object,
      PreviewTouch.focus,
    }.contains(_c.touch.value)) {
      return;
    }
    if (_movesMask(clip)) return _updateMask(clip, d, moved, view, group);
    final degrees = _from[ClipProp.rotation]! + d.rotation * 180 / pi;
    final quarter = (degrees / 90).round() * 90.0;
    _c.setProps({
      ClipProp.x: stick(_from[ClipProp.x]! + moved.dx / view.width, 0, 0.015),
      ClipProp.y: stick(_from[ClipProp.y]! + moved.dy / view.height, 0, 0.015),
      if (d.pointerCount > 1) ...{
        ClipProp.scale: (_from[ClipProp.scale]! * d.scale).clamp(
          ClipProp.scale.min,
          ClipProp.scale.max,
        ),
        ClipProp.rotation: stick(degrees, quarter, 4),
      },
    }, group: group);
  }

  void _updateMask(
    Clip clip,
    ScaleUpdateDetails d,
    Offset moved,
    Size view,
    String group,
  ) {
    final picture = _placement(clip);
    final area = _c.area;
    if (picture == null || _c.choosingArea && area == null) return;
    if (_c.edited?.mask?.shape.isFound ?? false) return;
    final by = picture.turnBack(moved);
    double at(ClipProp p, double value) => value.clamp(p.min, p.max);
    final degrees = _from[ClipProp.maskRotation]! + d.rotation * 180 / pi;
    final x =
        _from[ClipProp.maskX]! + by.dx / (picture.size.width * view.width);
    final y =
        _from[ClipProp.maskY]! + by.dy / (picture.size.height * view.height);
    _c.setProps({
      ClipProp.maskX: at(ClipProp.maskX, stick(x, 0, 0.015)),
      ClipProp.maskY: at(ClipProp.maskY, stick(y, 0, 0.015)),
      if (d.pointerCount > 1) ...{
        for (final p in const [ClipProp.maskWidth, ClipProp.maskHeight])
          p: at(p, _from[p]! * d.scale),
        ClipProp.maskRotation: stick(degrees, (degrees / 90).round() * 90.0, 4),
      },
    }, group: group);
  }

  /// Follows the finger around what a mask should keep.
  Widget _maskPad(Clip clip, Placement placed, Size view) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (d) {
      if (_finger != null) return;
      _finger = d.pointer;
      _c.extendMaskLine(_part(d.localPosition, view));
    },
    onPointerMove: (d) {
      if (d.pointer != _finger) return;
      _c.extendMaskLine(_part(d.localPosition, view));
    },
    onPointerUp: (d) {
      if (d.pointer != _finger) return;
      _finger = null;
      _c.endMaskLine(clip, placed);
    },
    onPointerCancel: (d) {
      if (d.pointer != _finger) return;
      _finger = null;
      _c.maskLine.value = const [];
    },
    child: ValueListenableBuilder(
      valueListenable: _c.maskLine,
      builder: (_, line, _) => CustomPaint(
        painter: _Outline(
          Path()..addPolygon([
            for (final p in line) Offset(p.dx * view.width, p.dy * view.height),
          ], false),
        ),
        size: Size.infinite,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final timeline = _c.shown;
    final texture = _c.textureId;
    return Center(
      child: AspectRatio(
        aspectRatio: timeline.width / timeline.height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: timeline.duration == 0
              ? ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: TextButton.icon(
                      onPressed: _c.importMedia,
                      icon: const Icon(SceneIcons.add),
                      label: const Text('Add media'),
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    onTapUp: (d) {
                      if (const {
                        PreviewTouch.keyColor,
                        PreviewTouch.object,
                        PreviewTouch.focus,
                      }.contains(_c.touch.value)) {
                        _pick(d, box.biggest);
                      } else if (_c.touch.value == PreviewTouch.rangeColor) {
                        unawaited(
                          _c.pickRange(_part(d.localPosition, box.biggest)),
                        );
                      }
                    },
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: _start,
                    onScaleUpdate: (d) => _update(d, box.biggest),
                    onScaleEnd: (d) {
                      if (d.pointerCount > 0) return;
                      if (_group == null) {
                        widget.onDragEnd(d.velocity.pixelsPerSecond.dy);
                      }
                      _group = null;
                      // The edge of an area shows only while it moves.
                      if (_c.choosingArea) setState(() {});
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: Colors.black),
                        if (texture != null) Texture(textureId: texture),
                        if (_c.guides)
                          const IgnorePointer(
                            child: CustomPaint(painter: _Guides()),
                          ),
                        ValueListenableBuilder(
                          valueListenable: _c.scope,
                          builder: (context, scope, _) => scope == null
                              ? const SizedBox.shrink()
                              : Align(
                                  alignment: Alignment.topLeft,
                                  child: SizedBox(
                                    width: min(200, box.maxWidth * 0.6),
                                    child: ScopeView(
                                      scope: scope,
                                      read: _c.scopePixels,
                                    ),
                                  ),
                                ),
                        ),
                        ValueListenableBuilder(
                          valueListenable: _c.sketch,
                          builder: (context, strokes, _) => strokes == null
                              ? const SizedBox.shrink()
                              // Every touch counts from its first point, which
                              // gestures would leave out.
                              : Listener(
                                  behavior: HitTestBehavior.opaque,
                                  onPointerDown: (d) {
                                    if (_finger != null) return;
                                    _finger = d.pointer;
                                    _c.beginStroke(
                                      _part(d.localPosition, box.biggest),
                                    );
                                  },
                                  onPointerMove: (d) {
                                    if (d.pointer != _finger) return;
                                    _c.continueStroke(
                                      _part(d.localPosition, box.biggest),
                                    );
                                  },
                                  onPointerUp: _lift,
                                  onPointerCancel: _lift,
                                  child: CustomPaint(
                                    painter: SketchPainter(strokes),
                                    size: Size.infinite,
                                  ),
                                ),
                        ),
                        ListenableBuilder(
                          listenable: Listenable.merge([_c.position, _c.touch]),
                          builder: (context, _) {
                            final clip = _target;
                            if (clip == null || _c.playing) {
                              return const SizedBox.shrink();
                            }
                            final placed = _placement(clip);
                            if (placed == null) return const SizedBox.shrink();
                            if (_c.touch.value == PreviewTouch.maskDraw) {
                              return _maskPad(clip, placed, box.biggest);
                            }
                            if (_c.touch.value == PreviewTouch.object) {
                              return CustomPaint(
                                painter: ObjectPainter(
                                  _c.objects,
                                  clip,
                                  _c.position.value,
                                  placed,
                                ),
                              );
                            }
                            if (_c.choosingArea &&
                                (_c.area == null ||
                                    !_c.areaEdge && _group == null)) {
                              return const SizedBox.shrink();
                            }
                            return CustomPaint(
                              painter: _Outline(
                                _movesMask(clip)
                                    ? placed.maskEdge(
                                        _c.edited!,
                                        _c.position.value,
                                        box.biggest,
                                      )
                                    : (Path()..addPolygon(
                                        placed.corners(box.biggest),
                                        true,
                                      )),
                              ),
                            );
                          },
                        ),
                        Align(
                          alignment: Alignment.topRight,
                          child: ValueListenableBuilder(
                            valueListenable: _c.position,
                            builder: (_, at, _) => _ProxyLabel(
                              proxies: _c.proxies,
                              shown: showsProxy(
                                _c.project,
                                timeline,
                                at,
                                _c.proxies.shown,
                              ),
                            ),
                          ),
                        ),
                        if (_c.range != null)
                          Align(
                            alignment: Alignment.bottomLeft,
                            child: _Label(
                              _c.playing
                                  ? 'Playing this clip only'
                                  : 'Editing this clip',
                            ),
                          ),
                        if (!widget.large && _c.sketch.value == null)
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: IconButton(
                              tooltip: 'Large picture',
                              onPressed: widget.onLarge,
                              icon: const Icon(
                                SceneIcons.down,
                                shadows: [Shadow(blurRadius: 6)],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Shows strokes while they are being drawn. Their points are parts of the
/// frame.
class SketchPainter extends CustomPainter {
  const SketchPainter(this.strokes);
  final List<Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final aspect = size.width / size.height;
    for (final stroke in strokes) {
      final placed = stroke.copyWith(
        points: [for (final (x, y) in stroke.points) (x * aspect, y)],
      );
      final path = Path();
      for (final line in placed.lines) {
        path.addPolygon([
          for (final (x, y) in line) Offset(x, y) * size.height,
        ], stroke.isFilled);
      }
      final paint = Paint()
        ..color = parseColor(stroke.color)
        ..strokeWidth = stroke.width * size.height
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      if (stroke.isFilled) canvas.drawPath(path, paint);
      canvas.drawPath(path, paint..style = PaintingStyle.stroke);
    }
  }

  @override
  bool shouldRepaint(SketchPainter old) => old.strokes != strokes;
}

class _Outline extends CustomPainter {
  _Outline(this.edge);
  final Path edge;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    // Dark sides keep it visible on white.
    for (final (color, width) in const [
      (Colors.black54, 3.5),
      (Colors.white, 1.5),
    ]) {
      canvas.drawPath(
        edge,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
      );
    }
  }

  @override
  bool shouldRepaint(_Outline old) => true;
}

/// Thirds, the middle, and the part that no app covers with its buttons.
class _Guides extends CustomPainter {
  const _Guides();

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1;
    for (final part in const [1 / 3, 2 / 3]) {
      final x = size.width * part;
      final y = size.height * part;
      canvas
        ..drawLine(Offset(x, 0), Offset(x, size.height), line)
        ..drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    final middle = size.center(Offset.zero);
    canvas
      ..drawLine(middle.translate(-8, 0), middle.translate(8, 0), line)
      ..drawLine(middle.translate(0, -8), middle.translate(0, 8), line)
      ..drawRect(
        Rect.fromCenter(
          center: middle,
          width: size.width * 0.9,
          height: size.height * 0.9,
        ),
        Paint()
          ..color = Colors.white38
          ..style = PaintingStyle.stroke,
      );
  }

  @override
  bool shouldRepaint(_Guides old) => false;
}

/// Says that the picture is a small copy, or that copies are being made.
class _ProxyLabel extends StatelessWidget {
  const _ProxyLabel({required this.proxies, required this.shown});
  final Proxies proxies;
  final bool shown;

  @override
  Widget build(BuildContext context) {
    final words = [
      if (shown) 'Proxy',
      if (proxies.making)
        'Making ${proxies.left > 1 ? '${proxies.left} copies' : 'a copy'} '
            '${(proxies.part * 100).round()}%',
    ];
    if (words.isEmpty) return const SizedBox.shrink();
    return _Label(words.join(' · '));
  }
}

/// A few small words over the picture.
class _Label extends StatelessWidget {
  const _Label(this.words);
  final String words;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      margin: const EdgeInsets.all(8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        words,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    ),
  );
}
