import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:scene_core/scene_core.dart';

import 'editor_controller.dart';

/// Tracks that slide under a playhead fixed in the middle.
class TimelineView extends StatefulWidget {
  const TimelineView({super.key, required this.controller});
  final EditorController controller;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView>
    with SingleTickerProviderStateMixin {
  static const _minZoom = 4.0;
  static const _maxZoom = 600.0;

  late final AnimationController _fling = AnimationController.unbounded(
    vsync: this,
  )..addListener(() => _c.seek(_fling.value.round()));

  /// Pixels per second.
  double _zoom = 60;
  double _startZoom = 60;

  EditorController get _c => widget.controller;
  double get _ticksPerPixel => ticksPerSecond / _zoom;

  @override
  void dispose() {
    _fling.dispose();
    super.dispose();
  }

  void _onScale(ScaleUpdateDetails d) {
    if (d.pointerCount > 1) {
      setState(
        () =>
            _zoom = (_startZoom * d.horizontalScale).clamp(_minZoom, _maxZoom),
      );
    } else {
      _c.seek(
        _c.position.value - (d.focalPointDelta.dx * _ticksPerPixel).round(),
      );
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final speed = d.velocity.pixelsPerSecond.dx;
    if (d.pointerCount > 0 || speed.abs() < 100) return;
    _fling.animateWith(
      FrictionSimulation(
        0.05,
        _c.position.value.toDouble(),
        -speed * _ticksPerPixel,
        tolerance: Tolerance(
          velocity: 20 * _ticksPerPixel,
          distance: _ticksPerPixel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final middle = constraints.maxWidth / 2;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _c.select(null),
        onScaleStart: (_) {
          _fling.stop();
          _startZoom = _zoom;
        },
        onScaleUpdate: _onScale,
        onScaleEnd: _onScaleEnd,
        child: ListenableBuilder(
          listenable: Listenable.merge([_c, _c.position]),
          builder: (context, _) {
            final timeline = _c.timeline;
            double x(int ticks) =>
                middle + (ticks - _c.position.value) / _ticksPerPixel;
            return Stack(
              children: [
                Column(
                  children: [
                    SizedBox(
                      height: 24,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _Ruler(
                          position: _c.position.value,
                          zoom: _zoom,
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            // Upper layers are listed first, as in the picture.
                            for (final track in [
                              ...timeline.tracks.reversed.where(
                                (t) => t.kind == TrackKind.video,
                              ),
                              ...timeline.tracks.where(
                                (t) => t.kind == TrackKind.audio,
                              ),
                            ])
                              _TrackRow(
                                controller: _c,
                                track: track,
                                x: x,
                                ticksPerPixel: _ticksPerPixel,
                                width: constraints.maxWidth,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                Positioned(
                  left: middle - 1,
                  top: 18,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(width: 2, color: Colors.white),
                  ),
                ),
              ],
            );
          },
        ),
      );
    },
  );
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    required this.controller,
    required this.track,
    required this.x,
    required this.ticksPerPixel,
    required this.width,
  });

  final EditorController controller;
  final Track track;
  final double Function(int ticks) x;
  final double ticksPerPixel;
  final double width;

  @override
  Widget build(BuildContext context) => Container(
    height: track.kind == TrackKind.video ? 56 : 36,
    margin: const EdgeInsets.symmetric(vertical: 2),
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: Stack(
      children: [
        for (final clip in track.clips)
          if (x(clip.end) > -40 && x(clip.start) < width + 40)
            _ClipBox(
              key: ValueKey(clip.id),
              controller: controller,
              track: track,
              clip: clip,
              left: x(clip.start),
              ticksPerPixel: ticksPerPixel,
              viewWidth: width,
            ),
      ],
    ),
  );
}

class _ClipBox extends StatefulWidget {
  const _ClipBox({
    super.key,
    required this.controller,
    required this.track,
    required this.clip,
    required this.left,
    required this.ticksPerPixel,
    required this.viewWidth,
  });

  final EditorController controller;
  final Track track;
  final Clip clip;
  final double left;
  final double ticksPerPixel;
  final double viewWidth;

  @override
  State<_ClipBox> createState() => _ClipBoxState();
}

class _ClipBoxState extends State<_ClipBox> {
  /// How far each edge, or the whole clip, has been dragged, in pixels.
  double _start = 0;
  double _end = 0;
  double _move = 0;
  var _moving = false;

  EditorController get _c => widget.controller;
  Clip get _clip => widget.clip;

  int _frame(int ticks, double pixels) => max(
    0,
    _c.timeline.frameRate.nearestFrame(
      max(0, ticks + (pixels * widget.ticksPerPixel).round()),
    ),
  );

  void _finishTrim() {
    final start = _frame(_clip.start, _start);
    final end = _frame(_clip.end, _end);
    final args = {
      'clipId': _clip.id,
      if (_start != 0) 'startFrame': start,
      if (_end != 0) 'endFrame': end,
      'ripple': _c.ripples(widget.track),
    };
    if (_start != 0 || _end != 0) _c.edit('clip_trim', args);
    setState(() => _start = _end = 0);
  }

  void _finishMove() {
    if (_c.ripples(widget.track)) {
      final middle =
          _clip.start +
          _clip.duration ~/ 2 +
          (_move * widget.ticksPerPixel).round();
      final index = widget.track.clips
          .where((c) => c != _clip && c.start + c.duration ~/ 2 < middle)
          .length;
      if (index != widget.track.clips.indexOf(_clip)) {
        _c.edit('clip_reorder', {'clipId': _clip.id, 'index': index});
      }
    } else {
      _c.edit('clip_move', {
        'clipId': _clip.id,
        'startFrame': _frame(_clip.start, _move),
      });
    }
    setState(() {
      _move = 0;
      _moving = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selected = _c.selected?.$2 == _clip;
    final colors = Theme.of(context).colorScheme;
    final media = _c.project.mediaById(_clip.mediaId);
    final width = max(
      2.0,
      _clip.duration / widget.ticksPerPixel - _start + _end,
    );
    return Positioned(
      left: widget.left + _start + _move,
      top: 0,
      bottom: 0,
      width: width,
      child: Opacity(
        opacity: _moving ? 0.7 : 1,
        child: Semantics(
          label: 'Clip ${media.name}',
          selected: selected,
          child: GestureDetector(
            onTap: () => _c.select(_clip.id),
            onLongPressStart: (_) {
              _c.select(_clip.id);
              setState(() => _moving = true);
            },
            onLongPressMoveUpdate: (d) =>
                setState(() => _move = d.offsetFromOrigin.dx),
            onLongPressEnd: (_) => _finishMove(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ColoredBox(
                    color: media.kind == MediaKind.audio
                        ? const Color(0xFF7A3E9D)
                        : colors.surfaceContainerHighest,
                    child: media.kind == MediaKind.audio
                        ? Padding(
                            padding: const EdgeInsets.all(6),
                            child: Text(
                              media.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          )
                        : _Filmstrip(
                            controller: _c,
                            clip: _clip,
                            media: media,
                            width: width,
                            hidden: max(0, -widget.left),
                            viewWidth: widget.viewWidth,
                            ticksPerPixel: widget.ticksPerPixel,
                          ),
                  ),
                ),
                if (selected) ...[
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: colors.primary, width: 2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                  _handle(
                    Alignment.centerLeft,
                    'Trim start',
                    (dx) => _start = min(_start + dx, width + _start - 4),
                  ),
                  _handle(
                    Alignment.centerRight,
                    'Trim end',
                    (dx) => _end = max(_end + dx, _end - width + 4),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _handle(Alignment side, String label, void Function(double) drag) =>
      Align(
        alignment: side,
        child: Semantics(
          label: label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: (d) => setState(() => drag(d.delta.dx)),
            onHorizontalDragEnd: (_) => _finishTrim(),
            child: SizedBox(
              width: 22,
              height: double.infinity,
              child: Align(
                alignment: side,
                child: Container(
                  width: 12,
                  height: double.infinity,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  alignment: Alignment.center,
                  child: Container(width: 2, height: 18, color: Colors.black),
                ),
              ),
            ),
          ),
        ),
      );
}

class _Filmstrip extends StatelessWidget {
  const _Filmstrip({
    required this.controller,
    required this.clip,
    required this.media,
    required this.width,
    required this.hidden,
    required this.viewWidth,
    required this.ticksPerPixel,
  });

  static const _tile = 48.0;

  final EditorController controller;
  final Clip clip;
  final MediaItem media;
  final double width;

  /// Pixels of the clip that are left of the screen.
  final double hidden;
  final double viewWidth;
  final double ticksPerPixel;

  @override
  Widget build(BuildContext context) {
    if (media.kind == MediaKind.image) {
      return Image.file(
        File(media.path),
        fit: BoxFit.cover,
        cacheHeight: 160,
        alignment: Alignment.centerLeft,
      );
    }
    final first = (hidden / _tile).floor();
    final last = min(
      (width / _tile).ceil(),
      ((hidden + viewWidth) / _tile).ceil(),
    );
    return Stack(
      children: [
        for (var i = first; i < last; i++)
          Positioned(
            left: i * _tile,
            top: 0,
            bottom: 0,
            width: _tile,
            child: _Thumbnail(
              load: controller.thumbnail(
                media,
                clip.sourceIn +
                    (i * _tile * ticksPerPixel * clip.speedPercent / 100)
                        .round(),
              ),
            ),
          ),
      ],
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.load});
  final Future<Uint8List?> load;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: load,
    builder: (context, snapshot) {
      final bytes = snapshot.data;
      return bytes == null
          ? const SizedBox.shrink()
          : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
    },
  );
}

class _Ruler extends CustomPainter {
  const _Ruler({
    required this.position,
    required this.zoom,
    required this.color,
  });

  final int position;
  final double zoom;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const steps = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600];
    final step = steps.firstWhere((s) => s * zoom >= 60, orElse: () => 1800);
    final now = position / ticksPerSecond;
    final half = size.width / 2 / zoom;
    final paint = Paint()..color = color;
    var second = max(0, ((now - half) / step).floor() * step);
    for (; second <= now + half + step; second += step) {
      final x = size.width / 2 + (second - now) * zoom;
      canvas.drawLine(Offset(x, 16), Offset(x, 22), paint);
      TextPainter(
          text: TextSpan(
            text: '${second ~/ 60}:${'${second % 60}'.padLeft(2, '0')}',
            style: TextStyle(color: color, fontSize: 10),
          ),
          textDirection: TextDirection.ltr,
        )
        ..layout()
        ..paint(canvas, Offset(x + 3, 4));
    }
  }

  @override
  bool shouldRepaint(_Ruler old) =>
      old.position != position || old.zoom != zoom || old.color != color;
}
