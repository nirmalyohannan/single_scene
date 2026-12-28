import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A slider that goes back to [normal] when it is double-tapped.
class ResetSlider extends StatefulWidget {
  const ResetSlider({
    super.key,
    required this.label,
    required this.value,
    this.min = 0,
    this.max = 1,
    required this.normal,
    this.onStart,
    required this.onChanged,
    this.onEnd,
  });
  final String label;
  final double value;
  final double min;
  final double max;

  /// Null if no value is more usual than others.
  final double? normal;

  /// Called before a change, so that all of it can become one undo step.
  final VoidCallback? onStart;

  /// Null if it cannot be used.
  final ValueChanged<double>? onChanged;
  final VoidCallback? onEnd;

  @override
  State<ResetSlider> createState() => ResetSliderState();
}

class ResetSliderState extends State<ResetSlider> {
  /// Whether a finger moves the slider, or did just now. Slow taps move it
  /// before it is known that they are two. What follows then belongs to the
  /// same change, so that one undo takes back all of it.
  var _moving = false;
  Timer? _ended;

  void _start() {
    _ended?.cancel();
    if (!_moving) widget.onStart?.call();
    _moving = true;
  }

  void _end() {
    widget.onEnd?.call();
    _ended?.cancel();
    _ended = Timer(kDoubleTapTimeout, () => _moving = false);
  }

  @override
  void dispose() {
    _ended?.cancel();
    super.dispose();
  }

  void reset() {
    final normal = widget.normal;
    final onChanged = widget.onChanged;
    if (normal == null || onChanged == null) return;
    _start();
    onChanged(normal);
    _end();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTap: widget.normal == null || widget.onChanged == null
        ? null
        : reset,
    child: Slider(
      label: widget.label,
      value: widget.value.clamp(widget.min, widget.max),
      min: widget.min,
      max: widget.max,
      onChangeStart: (_) => _start(),
      onChanged: widget.onChanged,
      onChangeEnd: (_) => _end(),
    ),
  );
}

/// A labelled slider with its value. A double tap anywhere on it resets it.
class SettingSlider extends StatefulWidget {
  const SettingSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.normal,
    required this.format,
    this.onStart,
    required this.onChanged,
    this.trailing,
  });

  final String label;
  final double value;
  final double min;
  final double max;

  /// See [ResetSlider.normal].
  final double? normal;
  final String Function(double) format;

  /// Called before a drag, so that all of it can become one undo step.
  final VoidCallback? onStart;
  final ValueChanged<double> onChanged;
  final Widget? trailing;

  @override
  State<SettingSlider> createState() => _SettingSliderState();
}

class _SettingSliderState extends State<SettingSlider> {
  final _slider = GlobalKey<ResetSliderState>();

  Widget _resets(Widget child) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onDoubleTap: widget.normal == null
        ? null
        : () => _slider.currentState?.reset(),
    child: child,
  );

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        SizedBox(width: 84, child: _resets(Text(widget.label))),
        Expanded(
          child: ResetSlider(
            key: _slider,
            label: widget.label,
            value: widget.value,
            min: widget.min,
            max: widget.max,
            normal: widget.normal,
            onStart: widget.onStart,
            onChanged: widget.onChanged,
          ),
        ),
        SizedBox(
          width: 52,
          child: _resets(
            Text(widget.format(widget.value), textAlign: TextAlign.end),
          ),
        ),
        SizedBox(width: 44, child: widget.trailing),
      ],
    ),
  );
}
