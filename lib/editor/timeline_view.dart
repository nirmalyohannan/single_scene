import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../theme.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'marker_dialog.dart';
import 'timeline_math.dart';
import 'transition_sheet.dart';
import 'waveform_painter.dart';

/// Tracks that slide under a playhead fixed in the middle.
class TimelineView extends StatefulWidget {
  const TimelineView({super.key, required this.controller, this.strip = false});
  final EditorController controller;

  /// Shows the main track alone, only to move through it.
  final bool strip;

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

  double _startZoom = 60;

  EditorController get _c => widget.controller;
  double get _zoom => _c.zoom.value;
  double get _ticksPerPixel => ticksPerSecond / _zoom;

  @override
  void dispose() {
    _fling.dispose();
    super.dispose();
  }

  void _onScale(ScaleUpdateDetails d) {
    if (d.pointerCount > 1) {
      _c.zoom.value = (_startZoom * d.horizontalScale).clamp(
        _minZoom,
        _maxZoom,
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
        onTap: widget.strip ? null : () => _c.select(null),
        onScaleStart: (_) {
          _fling.stop();
          _startZoom = _zoom;
        },
        onScaleUpdate: _onScale,
        onScaleEnd: _onScaleEnd,
        child: ListenableBuilder(
          listenable: Listenable.merge([_c, _c.position, _c.zoom]),
          builder: (context, _) {
            final timeline = _c.timeline;
            double x(int ticks) =>
                middle + (ticks - _c.position.value) / _ticksPerPixel;
            final playhead = Positioned(
              left: middle - 1,
              top: widget.strip ? 0 : 18,
              bottom: 0,
              child: IgnorePointer(
                child: Container(width: 2, color: Colors.white),
              ),
            );
            if (widget.strip) {
              return Stack(
                children: [
                  IgnorePointer(
                    child: _TrackRow(
                      controller: _c,
                      track: _c.mainTrack,
                      x: x,
                      ticksPerPixel: _ticksPerPixel,
                      width: constraints.maxWidth,
                      plain: true,
                    ),
                  ),
                  playhead,
                ],
              );
            }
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
                for (final marker in timeline.markers)
                  if (x(marker.at) > -20 && x(marker.at) < middle * 2 + 20)
                    Positioned(
                      left: x(marker.at) - 14,
                      top: 0,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => showMarkerDialog(context, _c, marker),
                        child: SizedBox(
                          width: 28,
                          height: 24,
                          child: Icon(
                            SceneIcons.marker,
                            size: 18,
                            color: markerColor(marker.color),
                            semanticLabel: 'Marker ${marker.name}',
                          ),
                        ),
                      ),
                    ),
                playhead,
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
    this.plain = false,
  });

  /// Without buttons.
  final bool plain;
  final EditorController controller;
  final Track track;
  final double Function(int ticks) x;
  final double ticksPerPixel;
  final double width;

  bool _isSelected(Clip clip) => controller.selected?.$2.id == clip.id;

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
        if (track.kind == TrackKind.video && !track.locked && !plain)
          for (var i = 1; i < track.clips.length; i++)
            if (track.clips[i - 1].end == track.clips[i].start &&
                // It would cover the handles for trimming.
                !_isSelected(track.clips[i - 1]) &&
                !_isSelected(track.clips[i]) &&
                x(track.clips[i].start) > 0 &&
                x(track.clips[i].start) < width)
              Positioned(
                left: x(track.clips[i].start) - 14,
                top: 14,
                child: _CutButton(controller: controller, clip: track.clips[i]),
              ),
        if (!plain)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: _TrackMenu(controller: controller, track: track),
          ),
      ],
    ),
  );
}

/// Shows and changes the transition at a cut.
class _CutButton extends StatelessWidget {
  const _CutButton({required this.controller, required this.clip});
  final EditorController controller;
  final Clip clip;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Transition',
    child: GestureDetector(
      onTap: () => showModalBottomSheet<void>(
        context: context,
        builder: (_) => TransitionSheet(controller: controller, clip: clip),
      ),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(
          clip.transition == null ? SceneIcons.add : SceneIcons.transition,
          size: 16,
          color: clip.transition == null
              ? null
              : Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );
}

class _TrackMenu extends StatelessWidget {
  const _TrackMenu({required this.controller, required this.track});
  final EditorController controller;
  final Track track;

  @override
  Widget build(BuildContext context) {
    final video = track.kind == TrackKind.video;
    void set(String key, bool value) =>
        controller.edit('track_set', {'trackId': track.id, key: value});
    return PopupMenuButton<VoidCallback>(
      tooltip: video ? 'Video track' : 'Audio track',
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: () => set('muted', !track.muted),
          checked: track.muted,
          child: const Text('Mute'),
        ),
        if (video)
          CheckedPopupMenuItem(
            value: () => set('hidden', !track.hidden),
            checked: track.hidden,
            child: const Text('Hide'),
          ),
        CheckedPopupMenuItem(
          value: () => set('locked', !track.locked),
          checked: track.locked,
          child: const Text('Lock'),
        ),
        if (!controller.ripples(track) && !track.locked)
          PopupMenuItem(
            value: () => controller.edit('track_delete', {'trackId': track.id}),
            child: const Text('Delete track'),
          ),
      ],
      child: Container(
        width: 28,
        color: Colors.black54,
        alignment: Alignment.center,
        child: Icon(
          track.locked
              ? SceneIcons.lock
              : track.hidden
              ? SceneIcons.hidden
              : track.muted
              ? SceneIcons.mute
              : video
              ? SceneIcons.movie
              : SceneIcons.music,
          size: 16,
        ),
      ),
    );
  }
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

  int _ticks(double pixels) => (pixels * widget.ticksPerPixel).round();

  int _toFrame(int ticks) =>
      (ticks / _c.timeline.frameRate.ticksPerFrame).round();

  int _snap(int ticks) => _c.snap(ticks, _clip.id, _ticks(10));

  (int, int) get _limits => trimLimits(
    widget.track,
    _clip,
    _c.project.mediaById(_clip.mediaId),
    _c.timeline.frameRate,
    ripple: _c.ripples(widget.track),
  );

  int get _frameLength => _c.timeline.frameRate.ticksPerFrame;

  int get _newStart => _start == 0
      ? _clip.start
      : _snap(_clip.start + _ticks(_start))
            .clamp(_limits.$1, _clip.end - _frameLength);

  int get _newEnd => _end == 0
      ? _clip.end
      : _snap(_clip.end + _ticks(_end))
            .clamp(_clip.start + _frameLength, _limits.$2);

  /// Where the clip is while it is being moved.
  int get _movedStart {
    if (_c.marked?.contains(_clip.id) ?? false) {
      return _clip.start + _c.markedShift;
    }
    final raw = _clip.start + _ticks(_move);
    if (!_moving || _c.ripples(widget.track)) return raw;
    final byStart = _snap(raw);
    if (byStart != raw) return max(0, byStart);
    return max(0, _snap(raw + _clip.duration) - _clip.duration);
  }

  void _finishTrim() {
    final start = _toFrame(_newStart);
    final end = _toFrame(_newEnd);
    final startMoved = start != _toFrame(_clip.start);
    final endMoved = end != _toFrame(_clip.end);
    if (startMoved || endMoved) {
      _c.edit('clip_trim', {
        'clipId': _clip.id,
        if (startMoved) 'startFrame': start,
        if (endMoved) 'endFrame': end,
        'ripple': _c.ripples(widget.track),
      });
    }
    setState(() => _start = _end = 0);
  }

  void _dragMarked(double pixels) {
    final raw = _clip.start + _ticks(pixels);
    final byStart = _snap(raw);
    _c.dragMarked(
      byStart != raw
          ? byStart - _clip.start
          : _snap(raw + _clip.duration) - _clip.end,
    );
  }

  void _finishMove() {
    if (_c.marked != null) {
      _c.dropMarked();
      return setState(() => _moving = false);
    }
    if (_c.ripples(widget.track)) {
      final index = dropIndex(widget.track.clips, _clip, _ticks(_move));
      if (index != widget.track.clips.indexOf(_clip)) {
        _c.edit('clip_reorder', {'clipId': _clip.id, 'index': index});
      }
    } else if (_toFrame(_movedStart) != _toFrame(_clip.start)) {
      _c.edit('clip_move', {
        'clipId': _clip.id,
        'startFrame': _toFrame(_movedStart),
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
    final width = max(2.0, (_newEnd - _newStart) / widget.ticksPerPixel);
    final offset = _newStart - _clip.start + _movedStart - _clip.start;
    return Positioned(
      left: widget.left + offset / widget.ticksPerPixel,
      top: 0,
      bottom: 0,
      width: width,
      child: Opacity(
        opacity: _moving ? 0.7 : 1,
        child: Semantics(
          label: 'Clip ${media.name}',
          selected: selected,
          child: GestureDetector(
            onTap: () => _c.marked == null
                ? _c.select(_clip.id)
                : _c.toggleMarked(_clip.id),
            onLongPressStart: (_) {
              if (widget.track.locked) return;
              if (_c.marked case final marked?) {
                if (!marked.contains(_clip.id)) return;
                if (!_c.canMoveMarked) {
                  return _c.report(
                    'Clips on the main track or a locked track cannot be '
                    'moved together',
                  );
                }
              }
              unawaited(HapticFeedback.mediumImpact());
              if (_c.marked == null) _c.select(_clip.id);
              setState(() => _moving = true);
            },
            onLongPressMoveUpdate: (d) {
              if (!_moving) return;
              if (_c.marked != null) return _dragMarked(d.offsetFromOrigin.dx);
              setState(() => _move = d.offsetFromOrigin.dx);
            },
            onLongPressEnd: (_) {
              if (_moving) _finishMove();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ColoredBox(
                    color: widget.track.kind == TrackKind.audio
                        ? SceneColors.sound
                        : colors.surfaceContainerHighest,
                    child: widget.track.kind == TrackKind.audio
                        ? CustomPaint(
                            painter: WaveformPainter(
                              peaks: _c.waveform(media),
                              clip: _clip,
                              media: media,
                              start: _newStart,
                              ticksPerPixel: widget.ticksPerPixel,
                              from: max(0, -widget.left),
                              to: widget.viewWidth - widget.left,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Text(
                                media.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                          )
                        : _Filmstrip(
                            controller: _c,
                            clip: _clip,
                            start: _newStart,
                            media: media,
                            width: width,
                            hidden: max(0, -widget.left),
                            viewWidth: widget.viewWidth,
                            ticksPerPixel: widget.ticksPerPixel,
                          ),
                  ),
                ),
                if (_clip.beats(media) case final beats when beats.isNotEmpty)
                  IgnorePointer(
                    child: CustomPaint(
                      painter: _Beats([
                        for (final b in beats)
                          if (b >= _newStart && b < _newEnd)
                            (b - _newStart) / widget.ticksPerPixel,
                      ]),
                    ),
                  ),
                if (selected)
                  for (final at in {
                    for (final value in _clip.props.values)
                      for (final k in value.keys) _clip.ticksAt(k.at),
                  })
                    if (at >= _newStart && at <= _newEnd)
                      Positioned(
                        left: (at - _newStart) / widget.ticksPerPixel - 6,
                        bottom: 2,
                        child: const IgnorePointer(
                          child: Icon(SceneIcons.keyframe, size: 12),
                        ),
                      ),
                if (_c.marked?.contains(_clip.id) ?? false)
                  IgnorePointer(
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        border: Border.all(color: colors.primary, width: 2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(SceneIcons.check, size: 20),
                    ),
                  ),
                if (selected && !widget.track.locked) ...[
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
                    (dx) => _start += dx,
                  ),
                  _handle(
                    Alignment.centerRight,
                    'Trim end',
                    (dx) => _end += dx,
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

class _Beats extends CustomPainter {
  const _Beats(this.at);

  /// Pixels from the start of the clip.
  final List<double> at;

  @override
  void paint(Canvas canvas, Size size) {
    // Zoomed out, only some fit.
    final apart = at.length < 2 ? 100.0 : (at.last - at.first) / at.length;
    final step = max(1, (7 / max(apart, 0.01)).ceil());
    final dot = Paint()..color = const Color(0xFFFFD54F);
    final edge = Paint()..color = Colors.black87;
    for (var i = 0; i < at.length; i += step) {
      final center = Offset(at[i], size.height - 5);
      canvas
        ..drawCircle(center, 3, edge)
        ..drawCircle(center, 2.2, dot);
    }
  }

  @override
  bool shouldRepaint(_Beats old) => !listEquals(at, old.at);
}

class _Filmstrip extends StatelessWidget {
  const _Filmstrip({
    required this.controller,
    required this.clip,
    required this.start,
    required this.media,
    required this.width,
    required this.hidden,
    required this.viewWidth,
    required this.ticksPerPixel,
  });

  static const _tile = 48.0;

  final EditorController controller;
  final Clip clip;

  /// Where the clip starts on the timeline, also during a trim.
  final int start;
  final MediaItem media;
  final double width;

  /// Pixels of the clip that are left of the screen.
  final double hidden;
  final double viewWidth;
  final double ticksPerPixel;

  @override
  Widget build(BuildContext context) {
    if (!media.kind.isFile) {
      final words = clip.text?.text.replaceAll('\n', ' ');
      return ColoredBox(
        color: media.kind == MediaKind.timeline
            ? SceneColors.nested
            : words == null
            ? SceneColors.drawing
            : SceneColors.text,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            words ?? media.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
      );
    }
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
                clip
                    .mediaAt(start + (i * _tile * ticksPerPixel).round(), media)
                    .clamp(0, media.duration),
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
