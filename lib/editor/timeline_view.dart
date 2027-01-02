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
import '../widgets/notice.dart';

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

  static const _minSize = 0.7;
  static const _maxSize = 2.0;

  double _startZoom = 60;
  double _startSize = 1;

  /// The fingers on the timeline. Two of them pinch across for the time, or
  /// up and down for the height of the tracks, whichever they do first.
  final _fingers = <int, Offset>{};
  Offset _startSpan = Offset.zero;
  Axis? _pinch;

  Offset get _span {
    final [a, b, ...] = _fingers.values.toList();
    return Offset((a.dx - b.dx).abs(), (a.dy - b.dy).abs());
  }

  void _fingerDown(PointerDownEvent e) {
    _fingers[e.pointer] = e.position;
    if (_fingers.length != 2) return;
    _startSpan = _span;
    _startSize = _c.trackSize.value;
    // The list of tracks must not scroll with one of the fingers.
    setState(() => _pinch = null);
  }

  void _fingerUp(PointerEvent e) {
    if (_fingers.remove(e.pointer) != null && _fingers.length == 1) {
      setState(() {});
    }
  }

  void _resizeTracks(double focus) {
    final before = _c.trackSize.value;
    // Fingers that started side by side would jump between extremes.
    final size = (_startSize * max(24, _span.dy) / max(24, _startSpan.dy))
        .clamp(_minSize, _maxSize);
    if (size == before) return;
    _c.trackSize.value = size;
    if (!_scroll.hasClients) return;
    // What is between the fingers stays there.
    final to = (_scroll.offset + focus) * size / before - focus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(to.clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  EditorController get _c => widget.controller;
  double get _zoom => _c.zoom.value;
  double get _ticksPerPixel => ticksPerSecond / _zoom;

  final _scroll = ScrollController();
  final _rows = GlobalKey();

  /// The clip that is being dragged with a long press, if any.
  _Drag? _drag;
  Timer? _dragTimer;

  @override
  void dispose() {
    _dragTimer?.cancel();
    _scroll.dispose();
    _fling.dispose();
    super.dispose();
  }

  /// What is listed, from the top: a button for a new layer, the layers as in
  /// the picture, the sounds, and a button for a new audio track.
  List<(Track?, TrackKind)> get _listed => [
    (null, TrackKind.video),
    for (final kind in TrackKind.values)
      for (final t
          in kind == TrackKind.video
              ? _c.timeline.tracks.reversed
              : _c.timeline.tracks)
        if (t.kind == kind) (t, kind),
    (null, TrackKind.audio),
  ];

  RenderBox get _box => context.findRenderObject()! as RenderBox;

  void _dragStart(Track track, Clip clip, Offset at) {
    _fling.stop();
    if (_c.playing) _c.togglePlay();
    setState(
      () => _drag = _Drag(
        track,
        clip,
        at,
        _c.position.value,
        _box.globalToLocal(at),
      ),
    );
    _dragTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      _scrollAtEdges();
    });
  }

  void _dragMove(Offset at) {
    final drag = _drag;
    if (drag == null) return;
    final before = drag.landing;
    final now = _landing(drag..at = at);
    setState(() {
      drag
        ..landing = now
        ..here = _box.globalToLocal(at);
    });
    if (before.track?.id != now.track?.id || before.index != now.index) {
      unawaited(HapticFeedback.selectionClick());
    }
  }

  void _dragEnd({bool drop = true}) {
    final drag = _drag;
    if (drag == null) return;
    _dragTimer?.cancel();
    final (:track, :start, :index) = drag.landing;
    setState(() => _drag = null);
    if (!drop) return;
    final rate = _c.timeline.frameRate;
    if (track?.id != drag.track.id) {
      _c.moveClip(drag.clip, drag.track, track, start);
    } else if (index != null) {
      if (index != drag.track.clips.indexOf(drag.clip)) {
        _c.edit('clip_reorder', {'clipId': drag.clip.id, 'index': index});
      }
    } else if (rate.nearestFrame(start) != rate.nearestFrame(drag.clip.start)) {
      _c.edit('clip_move', {
        'clipId': drag.clip.id,
        'startFrame': rate.nearestFrame(start),
      });
    }
  }

  /// Goes on through the timeline while a clip is held at its edge.
  void _scrollAtEdges() {
    final drag = _drag;
    final rows = _rows.currentContext?.findRenderObject() as RenderBox?;
    if (drag == null || rows == null) return;
    // The AI or an undo can have taken the clip away.
    if (!_c.timeline.tracks.any((t) => t.clips.contains(drag.clip))) {
      return _dragEnd(drop: false);
    }
    // From 0 to 1 towards the edge.
    double push(double at, double length, double zone) =>
        at > length - zone && at > length / 2
        ? min(1.0, (at - length + zone) / zone)
        : at < zone
        ? -min(1.0, (zone - at) / zone)
        : 0;
    final across = push(drag.here.dx, _box.size.width, 44);
    final down = push(rows.globalToLocal(drag.at).dy, rows.size.height, 28);
    final held = (drag.at - drag.from).distance > 12;
    if (across != 0 && held) {
      final to = _c.position.value + (across * 9 * _ticksPerPixel).round();
      if (to.clamp(0, _c.timeline.duration) != _c.position.value) {
        _c.seek(to);
        _dragMove(drag.at);
      }
    }
    if (down != 0 && held && _scroll.hasClients) {
      final to = (_scroll.offset + down * 5).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (to != _scroll.offset) {
        _scroll.jumpTo(to);
        _dragMove(drag.at);
      }
    }
  }

  /// How far the dragged clip is from its place, in ticks.
  int _shift(_Drag drag) =>
      ((drag.at.dx - drag.from.dx) * _ticksPerPixel).round() +
      _c.position.value -
      drag.position;

  /// Where a dragged clip would go now.
  _Landing _landing(_Drag drag) {
    final _Drag(:clip, track: own) = drag;
    var target = own as Track?;
    final box = _rows.currentContext?.findRenderObject() as RenderBox?;
    // A finger that moves along its track is never quite steady.
    if (box != null && (drag.left || (drag.at.dy - drag.from.dy).abs() > 16)) {
      drag.left = true;
      final rows = _listed;
      final (track, kind) =
          rows[rowAt([
            for (final (track, kind) in rows)
              _TrackRow.heightOf(track, kind, _c.trackSize.value),
          ], box.globalToLocal(drag.at).dy + _scroll.offset)];
      if (kind == own.kind && !(track?.locked ?? false)) target = track;
    }
    final shift = _shift(drag);
    if (target != null && _c.ripples(target)) {
      if (target.id == own.id) {
        final index = dropIndex(own.clips, clip, shift);
        return (track: target, start: clip.start, index: index);
      }
      // Between two clips, on the side where the finger is.
      final fromMiddle = _box.globalToLocal(drag.at).dx - _box.size.width / 2;
      final finger = _c.position.value + (fromMiddle * _ticksPerPixel).round();
      final index = target.clips
          .where((c) => c.start + c.duration ~/ 2 < finger)
          .length;
      return (
        track: target,
        start: index == 0 ? 0 : target.clips[index - 1].end,
        index: index,
      );
    }
    final reach = (10 * _ticksPerPixel).round();
    final raw = clip.start + shift;
    final byStart = _c.snap(raw, clip.id, reach);
    final snapped = byStart != raw
        ? byStart
        : _c.snap(raw + clip.duration, clip.id, reach) - clip.duration;
    return (
      track: target,
      start: nearestFree(
        [
          for (final c in target?.clips ?? const <Clip>[])
            if (c.id != clip.id) c,
        ],
        max(0, snapped),
        clip.duration,
      ),
      index: null,
    );
  }

  /// The dragged clip under the finger.
  Widget _dragged(_Drag drag, double left, double viewWidth) {
    final height =
        _TrackRow.heightOf(drag.track, drag.track.kind, _c.trackSize.value) - 4;
    return Positioned(
      left: left + _shift(drag) / _ticksPerPixel,
      top: drag.here.dy - height * 0.7,
      width: max(2, drag.clip.duration / _ticksPerPixel),
      height: height,
      child: IgnorePointer(
        child: Opacity(
          opacity: 0.8,
          child: _ClipPicture(
            controller: _c,
            kind: drag.track.kind,
            clip: drag.clip,
            start: drag.clip.start,
            left: left + _shift(drag) / _ticksPerPixel,
            width: max(2, drag.clip.duration / _ticksPerPixel),
            viewWidth: viewWidth,
            ticksPerPixel: _ticksPerPixel,
          ),
        ),
      ),
    );
  }

  void _onScale(ScaleUpdateDetails d) {
    if (d.pointerCount > 1 && !widget.strip && _fingers.length > 1) {
      final change = _span - _startSpan;
      _pinch ??= change.dy.abs() > change.dx.abs()
          ? Axis.vertical
          : Axis.horizontal;
    }
    if (d.pointerCount > 1 && _pinch == Axis.vertical) {
      // Below the ruler.
      if (_fingers.length > 1) _resizeTracks(d.localFocalPoint.dy - 24);
    } else if (d.pointerCount > 1) {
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
      return Listener(
        onPointerDown: _fingerDown,
        onPointerMove: (e) => _fingers[e.pointer] = e.position,
        onPointerUp: _fingerUp,
        onPointerCancel: _fingerUp,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.strip ? null : () => _c.select(null),
          onScaleStart: (_) {
            _fling.stop();
            _startZoom = _zoom;
          },
          onScaleUpdate: _onScale,
          onScaleEnd: _onScaleEnd,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              _c,
              _c.position,
              _c.zoom,
              _c.trackSize,
            ]),
            builder: (context, _) {
              final timeline = _c.timeline;
              final drag = _drag;
              final landing = drag?.landing;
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
                          key: _rows,
                          controller: _scroll,
                          physics: _fingers.length > 1
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          child: Column(
                            children: [
                              for (final (track, kind) in _listed)
                                if (track == null)
                                  _NewTrack(
                                    kind: kind,
                                    onTap: () => _c.addTrack(kind),
                                    landing:
                                        drag?.track.kind == kind &&
                                            landing!.track == null
                                        ? (
                                            x(landing.start),
                                            drag!.clip.duration /
                                                _ticksPerPixel,
                                          )
                                        : null,
                                  )
                                else
                                  _TrackRow(
                                    key: ValueKey(track.id),
                                    controller: _c,
                                    track: track,
                                    x: x,
                                    ticksPerPixel: _ticksPerPixel,
                                    width: constraints.maxWidth,
                                    drag: this,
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
                  if (drag != null)
                    _dragged(drag, x(drag.clip.start), constraints.maxWidth),
                ],
              );
            },
          ),
        ),
      );
    },
  );
}

/// Where a dragged clip would go: no track means a new one. On the main track
/// it goes to the place [index].
typedef _Landing = ({Track? track, int start, int? index});

class _Drag {
  _Drag(this.track, this.clip, this.from, this.position, this.here)
    : at = from,
      landing = (track: track, start: clip.start, index: null);
  final Track track;
  final Clip clip;

  /// Where the finger was at first, and where it is now, on the screen.
  final Offset from;
  Offset at;

  /// Of the playhead at first.
  final int position;

  /// Whether the finger has left the clip's track once.
  var left = false;

  /// The finger inside the timeline.
  Offset here;
  _Landing landing;
}

/// Adds an empty track. A clip can also be dropped here.
class _NewTrack extends StatelessWidget {
  const _NewTrack({required this.kind, required this.onTap, this.landing});
  final TrackKind kind;
  final VoidCallback onTap;

  /// The left edge and the width of a clip that would be dropped here.
  final (double, double)? landing;

  static const height = 29.0;

  @override
  Widget build(BuildContext context) {
    final name = kind == TrackKind.video ? 'Video track' : 'Audio track';
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        children: [
          Center(
            child: TextButton.icon(
              onPressed: onTap,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: landing == null
                    ? SceneColors.muted
                    : Colors.white,
                textStyle: Theme.of(context).textTheme.labelMedium,
              ),
              icon: const Icon(SceneIcons.add, size: 16),
              label: Text(landing == null ? name : 'New ${name.toLowerCase()}'),
            ),
          ),
          if (landing case (final left, final width)?)
            _LandingBox(left: left, width: width),
        ],
      ),
    );
  }
}

class _LandingBox extends StatelessWidget {
  const _LandingBox({required this.left, required this.width});
  final double left;
  final double width;

  @override
  Widget build(BuildContext context) => Positioned(
    left: left,
    width: max(4, width),
    top: 0,
    bottom: 0,
    child: IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white24,
          border: Border.all(color: Colors.white, width: 2),
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    ),
  );
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    super.key,
    required this.controller,
    required this.track,
    required this.x,
    required this.ticksPerPixel,
    required this.width,
    this.drag,
  });

  /// Without it, there is nothing to change here.
  final _TimelineViewState? drag;
  bool get plain => drag == null;

  /// With the space around it. No [track] is the button for a new one, which
  /// does not grow with the [size] of the others.
  static double heightOf(Track? track, TrackKind kind, double size) =>
      track == null
      ? _NewTrack.height
      : (kind == TrackKind.video ? 54 : 36) * size;

  double get _height =>
      heightOf(track, track.kind, plain ? 1 : controller.trackSize.value) - 4;
  final EditorController controller;
  final Track track;
  final double Function(int ticks) x;
  final double ticksPerPixel;
  final double width;

  bool _isSelected(Clip clip) => controller.selected?.$2.id == clip.id;

  /// The line where a clip would come in between, or null if it stays.
  int? _cut(_Drag drag, int index) {
    if (drag.track.id == track.id && index == track.clips.indexOf(drag.clip)) {
      return null;
    }
    final others = [
      for (final c in track.clips)
        if (c.id != drag.clip.id) c,
    ];
    return index < others.length
        ? others[index].start
        : others.lastOrNull?.end ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final dragged = drag?._drag;
    final landing = dragged?.landing;
    final here = landing != null && landing.track?.id == track.id;
    final chosen = !plain && controller.chosenTrack?.id == track.id;
    // Not where the dragged clip can go.
    final closed =
        dragged != null &&
        dragged.track.id != track.id &&
        (dragged.track.kind != track.kind || track.locked);
    return Container(
      height: _height,
      margin: const EdgeInsets.symmetric(vertical: 2),
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      foregroundDecoration: BoxDecoration(
        color: closed ? Colors.black54 : null,
        border: chosen || here && dragged!.track.id != track.id
            ? Border.all(color: Colors.white70)
            : null,
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: plain ? null : () => controller.chooseTrack(track),
        child: Stack(
          children: [
            if (!plain && track.clips.isEmpty && !here)
              Positioned.fill(
                left: 40,
                right: 8,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    controller.ripples(track)
                        ? 'Main track: new media goes here'
                        : chosen
                        ? 'New clips go here, at the playhead'
                        : 'Empty: drag a clip here, or tap to add to it',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: SceneColors.muted),
                  ),
                ),
              ),
            for (final clip in track.clips)
              if (clip.id == dragged?.clip.id ||
                  x(clip.end) > -40 && x(clip.start) < width + 40)
                _ClipBox(
                  key: ValueKey(clip.id),
                  controller: controller,
                  track: track,
                  clip: clip,
                  left: x(clip.start),
                  ticksPerPixel: ticksPerPixel,
                  viewWidth: width,
                  drag: drag,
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
                    top: (_height - 28) / 2,
                    child: _CutButton(
                      controller: controller,
                      clip: track.clips[i],
                    ),
                  ),
            if (here)
              if (landing.index case final index?)
                if (_cut(dragged!, index) case final at?)
                  Positioned(
                    left: x(at) - 2,
                    width: 4,
                    top: 0,
                    bottom: 0,
                    child: const IgnorePointer(
                      child: ColoredBox(color: Colors.white),
                    ),
                  )
                else
                  const SizedBox.shrink()
              else
                _LandingBox(
                  left: x(landing.start),
                  width: dragged!.clip.duration / ticksPerPixel,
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
      ),
    );
  }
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
    final (place, last) = controller.placeOf(track);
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
        for (final (label, by) in [
          ('Move up', video ? 1 : -1),
          ('Move down', video ? -1 : 1),
        ])
          if (place + by >= (video ? 1 : 0) && place + by <= last)
            if (!video || place > 0)
              PopupMenuItem(
                value: () => controller.moveTrack(track, by),
                child: Text(label),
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
    required this.drag,
  });

  final _TimelineViewState? drag;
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

  /// Together with the other marked clips.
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

  /// Where the clip is while the marked ones are being moved.
  int get _movedStart =>
      _clip.start +
      (_c.marked?.contains(_clip.id) ?? false ? _c.markedShift : 0);

  ({int intro, int outro}) get _edges {
    final i = widget.track.clips.indexWhere((c) => c.id == _clip.id);
    return i < 0 ? (intro: 0, outro: 0) : widget.track.edgesOf(i);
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
    _c.dropMarked();
    setState(() => _moving = false);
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
        opacity: _moving
            ? 0.7
            : widget.drag?._drag?.clip.id == _clip.id
            ? 0.3
            : 1,
        child: Semantics(
          label: 'Clip ${media.name}',
          selected: selected,
          child: GestureDetector(
            onTap: () => _c.marked == null
                ? _c.select(_clip.id)
                : _c.toggleMarked(_clip.id),
            onLongPressStart: (d) {
              if (widget.track.locked) {
                return _c.report('The track is locked', NoticeKind.warning);
              }
              if (_c.marked case final marked?) {
                if (!marked.contains(_clip.id)) return;
                if (!_c.canMoveMarked) {
                  return _c.report(
                    'Clips on the main track or a locked track cannot be '
                    'moved together',
                    NoticeKind.warning,
                  );
                }
              }
              unawaited(HapticFeedback.mediumImpact());
              if (_c.marked == null) {
                _c.select(_clip.id);
                widget.drag?._dragStart(widget.track, _clip, d.globalPosition);
              } else {
                setState(() => _moving = true);
              }
            },
            onLongPressMoveUpdate: (d) => _moving
                ? _dragMarked(d.offsetFromOrigin.dx)
                : widget.drag?._dragMove(d.globalPosition),
            onLongPressEnd: (_) =>
                _moving ? _finishMove() : widget.drag?._dragEnd(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _ClipPicture(
                  controller: _c,
                  kind: widget.track.kind,
                  clip: _clip,
                  start: _newStart,
                  left: widget.left,
                  width: width,
                  viewWidth: widget.viewWidth,
                  ticksPerPixel: widget.ticksPerPixel,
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
                if (_edges case final edges
                    when edges.intro > 0 || edges.outro > 0)
                  IgnorePointer(
                    child: CustomPaint(
                      painter: _EdgeMarks(
                        edges.intro / widget.ticksPerPixel,
                        edges.outro / widget.ticksPerPixel,
                      ),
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
                for (final (marker, at) in _clip.shownMarkers)
                  if (at >= _newStart && at < _newEnd)
                    Positioned(
                      // Whole, and above the handles, also at the clip's ends.
                      left: ((at - _newStart) / widget.ticksPerPixel - 12)
                          .clamp(0, max(0, width - 24)),
                      top: 0,
                      child: IgnorePointer(
                        // Taps choose whole clips now.
                        ignoring: _c.marked != null,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => showMarkerDialog(
                            context,
                            _c,
                            marker,
                            clip: _clip,
                          ),
                          child: SizedBox(
                            width: 24,
                            height: 22,
                            child: Icon(
                              SceneIcons.marker,
                              size: 14,
                              color: markerColor(marker.color),
                              // Stays visible on bright pictures.
                              shadows: const [
                                Shadow(blurRadius: 3),
                                Shadow(blurRadius: 1),
                              ],
                              semanticLabel: 'Clip marker ${marker.name}',
                            ),
                          ),
                        ),
                      ),
                    ),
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

/// The pictures or the sound of a clip.
class _ClipPicture extends StatelessWidget {
  const _ClipPicture({
    required this.controller,
    required this.kind,
    required this.clip,
    required this.start,
    required this.left,
    required this.width,
    required this.viewWidth,
    required this.ticksPerPixel,
  });
  final EditorController controller;
  final TrackKind kind;
  final Clip clip;

  /// Where the clip starts on the timeline, also during a trim.
  final int start;

  /// Of the clip on the screen.
  final double left;
  final double width;
  final double viewWidth;
  final double ticksPerPixel;

  @override
  Widget build(BuildContext context) {
    final media = controller.project.mediaById(clip.mediaId);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: ColoredBox(
        color: kind == TrackKind.audio
            ? SceneColors.sound
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        child: kind == TrackKind.audio
            ? CustomPaint(
                painter: WaveformPainter(
                  peaks: controller.waveform(media),
                  clip: clip,
                  media: media,
                  start: start,
                  ticksPerPixel: ticksPerPixel,
                  from: max(0, -left),
                  to: viewWidth - left,
                  line: true,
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
                controller: controller,
                clip: clip,
                start: start,
                media: media,
                width: width,
                hidden: max(0, -left),
                viewWidth: viewWidth,
                ticksPerPixel: ticksPerPixel,
              ),
      ),
    );
  }
}

/// Dark corners where a clip appears and leaves, as long as that takes.
class _EdgeMarks extends CustomPainter {
  const _EdgeMarks(this.intro, this.outro);
  final double intro;
  final double outro;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = Paint()..color = Colors.black54;
    final line = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.5;
    final Size(width: w, height: h) = size;
    for (final (from, to) in [(0.0, intro), (w, w - outro)]) {
      if (from == to) continue;
      canvas
        ..drawPath(
          Path()..addPolygon([
            Offset(from, 0),
            Offset(to, 0),
            Offset(from, h),
          ], true),
          dark,
        )
        ..drawLine(Offset(from, h), Offset(to, 0), line);
    }
  }

  @override
  bool shouldRepaint(_EdgeMarks old) =>
      old.intro != intro || old.outro != outro;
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
