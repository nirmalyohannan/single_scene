import 'dart:math';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../grading/scopes.dart';
import 'editor_controller.dart';
import 'placement.dart';

/// The picture, with the selected clip movable by touch.
class PreviewView extends StatefulWidget {
  const PreviewView({super.key, required this.controller});
  final EditorController controller;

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
    if (selected == null) return null;
    final (track, clip) = selected;
    final at = _c.position.value;
    final visible = at >= clip.start && at <= clip.end && !track.hidden;
    return track.kind == TrackKind.video &&
            visible &&
            !track.locked &&
            clip.mediaId != 'adjustment'
        ? clip
        : null;
  }

  void _start(ScaleStartDetails d) {
    final clip = _target;
    _group = clip == null ? null : randomId();
    if (clip == null) return;
    _fromPoint = d.localFocalPoint;
    _from = {
      for (final p in ClipProp.values) p: clip.valueAt(p, _c.position.value),
    };
  }

  void _update(ScaleUpdateDetails d, Size view) {
    final group = _group;
    if (group == null || _target == null) return;
    final moved = d.localFocalPoint - _fromPoint;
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

  @override
  Widget build(BuildContext context) {
    final timeline = _c.timeline;
    final texture = _c.textureId;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Center(
        child: AspectRatio(
          aspectRatio: timeline.width / timeline.height,
          child: timeline.duration == 0
              ? ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: TextButton.icon(
                      onPressed: _c.importMedia,
                      icon: const Icon(Icons.add),
                      label: const Text('Add media'),
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: _start,
                    onScaleUpdate: (d) => _update(d, box.biggest),
                    onScaleEnd: (d) {
                      if (d.pointerCount == 0) _group = null;
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: Colors.black),
                        if (texture != null) Texture(textureId: texture),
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
                          valueListenable: _c.position,
                          builder: (context, ticks, _) {
                            final clip = _target;
                            if (clip == null || _c.playing) {
                              return const SizedBox.shrink();
                            }
                            final textSize = switch (clip.text) {
                              final text? => _c.textSize(text),
                              null => null,
                            };
                            if (clip.text != null && textSize == null) {
                              return const SizedBox.shrink();
                            }
                            return CustomPaint(
                              painter: _Outline(
                                Placement.of(
                                  clip,
                                  _c.project.mediaById(clip.mediaId),
                                  timeline,
                                  ticks,
                                  textSize: textSize,
                                ).corners(box.biggest),
                                Theme.of(context).colorScheme.primary,
                              ),
                            );
                          },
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

class _Outline extends CustomPainter {
  _Outline(this.corners, this.color);
  final List<Offset> corners;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()..addPolygon(corners, true),
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5,
  );

  @override
  bool shouldRepaint(_Outline old) => true;
}
