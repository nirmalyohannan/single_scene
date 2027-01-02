import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Easing;
import 'package:scene_core/scene_core.dart';

import '../theme.dart';
import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';
import 'waveform_painter.dart';

/// The volume of a clip as a line over its sound, with a node wherever it
/// bends. Nodes are the clip's volume keyframes.
class VolumeGraph extends StatefulWidget {
  const VolumeGraph({
    super.key,
    required this.controller,
    required this.clip,
    required this.media,
  });
  final EditorController controller;
  final Clip clip;
  final MediaItem media;

  @override
  State<VolumeGraph> createState() => _VolumeGraphState();
}

/// What a finger that is down does.
enum _Drag { node, line, playhead, view }

class _VolumeGraphState extends State<VolumeGraph> {
  static const _height = 150.0;

  /// Room above and below, so that nodes at the ends can be touched.
  static const _edge = 10.0;
  static const _reach = 26.0;

  /// The footage time of the chosen node.
  int? _chosen;
  var _group = randomId();

  /// How many times larger than all of the clip, and the time at the left edge
  /// from 0 to 1.
  var _zoom = 1.0;
  var _left = 0.0;

  _Drag? _drag;
  var _pinchZoom = 1.0;
  var _pinchAt = 0.0;

  /// The value of the line's two ends and the finger's height when a drag of
  /// the line began.
  var _before = <Keyframe>[];
  var _from = Offset.zero;

  /// Whether the finger left the place where it came down.
  var _moved = false;

  EditorController get _c => widget.controller;

  /// As it is now. Several moves of a finger can come before the next build.
  Clip get _clip => switch (_c.selected?.$2) {
    final now? when now.id == widget.clip.id => now,
    _ => widget.clip,
  };
  Animated get _volume => _clip.prop(ClipProp.volume);
  FrameRate get _rate => _c.timeline.frameRate;

  /// The nodes that are not trimmed off.
  List<Keyframe> get _nodes => [
    for (final k in _volume.keys)
      if (_clip.ticksAt(k.at) case final at
          when at >= _clip.start && at <= _clip.end)
        k,
  ];

  /// The volume at the top.
  double get _most =>
      _volume.keys.any((k) => k.value > 2) || _volume.fixed > 2 ? 4 : 2;

  double _y(double volume) =>
      _edge + (_height - 2 * _edge) * (1 - volume / _most);
  double _volumeAt(double y) =>
      ((1 - (y - _edge) / (_height - 2 * _edge)) * _most).clamp(
        0,
        ClipProp.volume.max,
      );

  double _x(int ticks, double width) =>
      ((ticks - _clip.start) / _clip.duration - _left) * _zoom * width;
  int _ticksAt(double x, double width) =>
      (_clip.start + (x / width / _zoom + _left) * _clip.duration)
          .round()
          .clamp(_clip.start, _clip.end);

  Keyframe? _nodeAt(Offset p, double width) {
    Keyframe? best;
    var least = _reach;
    for (final k in _nodes) {
      final far =
          (Offset(_x(_clip.ticksAt(k.at), width), _y(k.value)) - p).distance;
      if (far < least) (best, least) = (k, far);
    }
    return best;
  }

  bool _isOnLine(Offset p, double width) =>
      (_y(_clip.valueAt(ClipProp.volume, _ticksAt(p.dx, width))) - p.dy).abs() <
      _reach * 0.7;

  void _tap(Offset p, double width) {
    _group = randomId();
    if (_nodeAt(p, width) case final node?) {
      setState(() => _chosen = node.at);
      return;
    }
    final at = _ticksAt(p.dx, width);
    final frame = _rate.nearestFrame(at);
    _c.setVolumeNode(
      _clip,
      frame: frame,
      value: _clip.valueAt(ClipProp.volume, at),
      group: _group,
    );
    _choose(frame);
  }

  /// Chooses the node at [frame], as the clip has it now.
  void _choose(int frame) {
    final clip = _c.selected?.$2;
    if (clip == null) return;
    final node = keyframeAt(clip, ClipProp.volume, _rate.toTicks(frame), _rate);
    setState(() => _chosen = node?.at);
  }

  void _delete(Keyframe node) {
    _c.removeVolumeNode(_clip, _rate.nearestFrame(_clip.ticksAt(node.at)));
    setState(() => _chosen = null);
  }

  void _start(ScaleStartDetails d, double width) {
    _group = randomId();
    _from = d.localFocalPoint;
    _moved = false;
    _pinchZoom = _zoom;
    _pinchAt = _left + d.localFocalPoint.dx / width / _zoom;
    if (d.pointerCount > 1) {
      _drag = _Drag.view;
      return;
    }
    if (_nodeAt(_from, width) case final node?) {
      _drag = _Drag.node;
      setState(() => _chosen = node.at);
    } else if (_isOnLine(_from, width)) {
      _drag = _Drag.line;
      final at = _clip.sourceAt(_ticksAt(_from.dx, width));
      // Trimmed off ones cannot be changed.
      final keys = _nodes;
      _before = [
        ?keys.where((k) => k.at <= at).lastOrNull,
        ?keys.where((k) => k.at > at).firstOrNull,
      ];
      if (!_volume.moves) {
        _before = [Keyframe(-1, _volume.fixed, Easing.linear)];
      }
    } else {
      _drag = _Drag.playhead;
    }
  }

  void _move(ScaleUpdateDetails d, double width) {
    final p = d.localFocalPoint;
    if ((p - _from).distance > 6 || d.pointerCount > 1) _moved = true;
    if (!_moved) return;
    // A second finger can come later.
    if (d.pointerCount > 1 && _drag != _Drag.view) {
      _drag = _Drag.view;
      _pinchZoom = _zoom / d.horizontalScale;
      _pinchAt = _left + p.dx / width / _zoom;
    }
    switch (_drag) {
      case _Drag.view:
        setState(() {
          // So that single frames can be told apart.
          final most = max(1.0, _clip.duration / _rate.toTicks(1) / 15);
          _zoom = (_pinchZoom * d.horizontalScale).clamp(1, most);
          _left = (_pinchAt - p.dx / width / _zoom).clamp(0, 1 - 1 / _zoom);
        });
      case _Drag.node:
        _moveNode(p, width);
      case _Drag.line:
        final change = _volumeAt(p.dy) - _volumeAt(_from.dy);
        _c.setVolumeNodes(_clip, [
          for (final k in _before)
            (
              frame: k.at < 0 ? null : _rate.nearestFrame(_clip.ticksAt(k.at)),
              value: _snapped(k.value + change),
            ),
        ], group: _group);
      case _Drag.playhead:
        _c.seek(_ticksAt(p.dx, width));
      case null:
        break;
    }
  }

  void _moveNode(Offset p, double width) {
    final keys = _volume.keys;
    final i = keys.indexWhere((k) => k.at == _chosen);
    if (i < 0) return;
    int frameOf(Keyframe k) => _rate.nearestFrame(_clip.ticksAt(k.at));
    // Nodes stay in their order, and inside of the clip.
    final first = max(
      _rate.nearestFrame(_clip.start),
      i == 0 ? 0 : frameOf(keys[i - 1]) + 1,
    );
    final last = min(
      _rate.nearestFrame(_clip.end),
      i == keys.length - 1 ? 1 << 40 : frameOf(keys[i + 1]) - 1,
    );
    if (first > last) return;
    final frame = _rate.nearestFrame(_ticksAt(p.dx, width)).clamp(first, last);
    _c.setVolumeNode(
      _clip,
      from: frameOf(keys[i]),
      frame: frame,
      value: _snapped(_volumeAt(p.dy)),
      group: _group,
    );
    _choose(frame);
  }

  void _end(double width) {
    final tapped = !_moved && _drag != _Drag.view;
    _drag = null;
    if (tapped) _tap(_from, width);
  }

  /// Holds on to the original volume.
  double _snapped(double v) =>
      (v - 1).abs() < 0.03 * _most ? 1 : v.clamp(0, ClipProp.volume.max);

  @override
  Widget build(BuildContext context) {
    final node = _nodes.where((k) => k.at == _chosen).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        LayoutBuilder(
          builder: (context, room) {
            final width = room.maxWidth;
            return Semantics(
              label: 'Volume over time, ${_nodes.length} nodes',
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  _AtOnce: GestureRecognizerFactoryWithHandlers<_AtOnce>(
                    _AtOnce.new,
                    (g) => g
                      ..onStart = ((d) => _start(d, width))
                      ..onUpdate = ((d) => _move(d, width))
                      ..onEnd = ((_) => _end(width)),
                  ),
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: ColoredBox(
                    color: SceneColors.box,
                    child: ValueListenableBuilder(
                      valueListenable: _c.position,
                      builder: (context, now, _) => CustomPaint(
                        size: Size(width, _height),
                        painter: _Sound(
                          peaks: _c.waveform(widget.media),
                          clip: _clip,
                          media: widget.media,
                          zoom: _zoom,
                          left: _left,
                        ),
                        foregroundPainter: _Line(
                          clip: _clip,
                          nodes: [
                            for (final k in _nodes)
                              (
                                Offset(
                                  _x(_clip.ticksAt(k.at), width),
                                  _y(k.value),
                                ),
                                k.at == _chosen,
                              ),
                          ],
                          ticksAt: (x) => _ticksAt(x, width),
                          y: _y,
                          most: _most,
                          playhead: _x(now, width),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        if (node != null) ...[
          SettingSlider(
            label: 'Node at ${_time(_clip.ticksAt(node.at) - _clip.start)}',
            value: node.value,
            min: 0,
            max: ClipProp.volume.max,
            normal: 1,
            format: (v) => '${(v * 100).round()}%',
            onStart: () => _group = randomId(),
            onChanged: (v) => _c.setVolumeNode(
              _clip,
              frame: _rate.nearestFrame(_clip.ticksAt(node.at)),
              value: v,
              group: _group,
            ),
            trailing: IconButton(
              tooltip: 'Remove node',
              iconSize: 18,
              icon: const Icon(SceneIcons.delete),
              onPressed: () => _delete(node),
            ),
          ),
          ChoiceRow(label: 'From here', [
            for (final e in Easing.values)
              ChoiceChip(
                label: Text(easingName(e)),
                selected: node.easing == e,
                onSelected: (_) => _c.setVolumeNode(
                  _clip,
                  frame: _rate.nearestFrame(_clip.ticksAt(node.at)),
                  value: node.value,
                  easing: e,
                ),
              ),
          ]),
        ] else
          Text(
            _nodes.isEmpty
                ? 'Tap the line to add nodes, then drag them. Drag the line '
                      'itself to make everything louder or quieter.'
                : 'Tap to add a node, drag nodes or the line between them. '
                      'Pinch to see more detail.',
            style: const TextStyle(color: SceneColors.muted, fontSize: 12),
          ),
        if (_volume.moves)
          ActionChip(
            avatar: const Icon(SceneIcons.undo, size: 18),
            label: const Text('Remove all nodes'),
            onPressed: () {
              _c.fixProp(ClipProp.volume, 1);
              setState(() => _chosen = null);
            },
          ),
      ],
    );
  }

  static String _time(int ticks) =>
      '${(ticks / ticksPerSecond).toStringAsFixed(2)} s';
}

/// Takes every touch for itself, or moving a node up would scroll the panel.
class _AtOnce extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// What the user calls the way from one keyframe to the next.
String easingName(Easing e) => switch (e) {
  Easing.linear => 'Even',
  Easing.hold => 'Hold',
  Easing.easeInOut => 'Smooth',
  Easing.easeIn => 'Speed up',
  Easing.easeOut => 'Slow down',
};

/// The sound behind the line, as loud as it will be.
class _Sound extends CustomPainter {
  _Sound({
    required this.peaks,
    required this.clip,
    required this.media,
    required this.zoom,
    required this.left,
  });
  final Uint8List? peaks;
  final Clip clip;
  final MediaItem media;
  final double zoom;
  final double left;

  @override
  void paint(Canvas canvas, Size size) {
    final all = size.width * zoom;
    final from = left * all;
    canvas.save();
    canvas.translate(-from, 0);
    WaveformPainter(
      peaks: peaks,
      clip: clip,
      media: media,
      start: clip.start,
      ticksPerPixel: clip.duration / all,
      from: from,
      to: from + size.width,
      color: Colors.white24,
    ).paint(canvas, Size(all, size.height));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Sound old) =>
      peaks != old.peaks ||
      clip != old.clip ||
      zoom != old.zoom ||
      left != old.left;
}

class _Line extends CustomPainter {
  _Line({
    required this.clip,
    required this.nodes,
    required this.ticksAt,
    required this.y,
    required this.most,
    required this.playhead,
  });
  final Clip clip;
  final List<(Offset, bool)> nodes;
  final int Function(double x) ticksAt;
  final double Function(double volume) y;
  final double most;
  final double playhead;

  @override
  void paint(Canvas canvas, Size size) {
    final faint = Paint()..color = Colors.white12;
    for (var v = 0.0; v <= most; v += most / 4) {
      canvas.drawLine(Offset(0, y(v)), Offset(size.width, y(v)), faint);
      final label = TextPainter(
        text: TextSpan(
          text: '${(v * 100).round()}%',
          style: const TextStyle(color: SceneColors.muted, fontSize: 9),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(4, max(0, y(v) - label.height)));
      label.dispose();
    }
    final path = Path();
    for (var x = 0.0; x <= size.width; x += 2) {
      final p = Offset(x, y(clip.valueAt(ClipProp.volume, ticksAt(x))));
      x == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xFFFFCC00),
    );
    for (final (at, chosen) in nodes) {
      canvas
        ..drawCircle(
          at,
          chosen ? 9 : 7,
          Paint()..color = chosen ? Colors.white : const Color(0xFFFFCC00),
        )
        ..drawCircle(
          at,
          chosen ? 5 : 3,
          Paint()..color = SceneColors.background,
        );
    }
    if (playhead >= 0 && playhead <= size.width) {
      canvas.drawLine(
        Offset(playhead, 0),
        Offset(playhead, size.height),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_Line old) => true;
}
