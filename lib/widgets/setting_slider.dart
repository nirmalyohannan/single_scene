import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// A slider that a finger moves from where it is, also when it touches another
/// place, so that scrolling over it changes nothing. A double tap brings it
/// back to [normal].
class ResetSlider extends StatefulWidget {
  const ResetSlider({
    super.key,
    required this.label,
    required this.value,
    this.min = 0,
    this.max = 1,
    required this.normal,
    this.format,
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

  /// How screen readers say the value. Null for percent.
  final String Function(double)? format;

  /// Called before a change, so that all of it can become one undo step.
  final VoidCallback? onStart;

  /// Null if it cannot be used.
  final ValueChanged<double>? onChanged;

  /// Called after a change.
  final VoidCallback? onEnd;

  @override
  State<ResetSlider> createState() => _ResetSliderState();
}

class _ResetSliderState extends State<ResetSlider> {
  /// Whether the finger has changed the value yet.
  var _changed = false;

  double get _value => widget.value.clamp(widget.min, widget.max);

  void _change(double value) {
    if (!_changed) {
      // A finger that only rests on it is not a change.
      if ((value - _value).abs() < (widget.max - widget.min) * 1e-6) return;
      _changed = true;
      widget.onStart?.call();
    }
    _feel(_value, value);
    widget.onChanged!(value);
  }

  /// Small ticks along the way, and a stronger one at the usual value and at
  /// the ends.
  void _feel(double from, double to) {
    if (from == to) return;
    final normal = widget.normal;
    if (to == widget.min ||
        to == widget.max ||
        normal != null &&
            (from - normal) * (to - normal) <= 0 &&
            from != normal) {
      unawaited(HapticFeedback.mediumImpact());
      return;
    }
    int step(double v) =>
        ((v - widget.min) / (widget.max - widget.min) * 20).floor();
    if (step(from) != step(to)) unawaited(HapticFeedback.selectionClick());
  }

  void _end() {
    if (_changed) widget.onEnd?.call();
    _changed = false;
  }

  void _reset() {
    unawaited(HapticFeedback.mediumImpact());
    widget.onStart?.call();
    widget.onChanged!(widget.normal!);
    widget.onEnd?.call();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTap: widget.normal == null || widget.onChanged == null
        ? null
        : _reset,
    child: Slider(
      label: widget.label,
      value: _value,
      min: widget.min,
      max: widget.max,
      allowedInteraction: SliderInteraction.slideOnly,
      semanticFormatterCallback: widget.format,
      onChanged: widget.onChanged == null ? null : _change,
      onChangeEnd: (_) => _end(),
    ),
  );
}

/// A widget that [packed] puts next to others of its kind.
abstract interface class SliderBox implements Widget {}

/// A slider as a box that fills up, with its name and value inside.
class SettingSlider extends StatelessWidget implements SliderBox {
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
    this.onEnd,
    this.trailing,
  });

  final String label;
  final double value;
  final double min;
  final double max;

  /// See [ResetSlider.normal].
  final double? normal;
  final String Function(double) format;

  /// See [ResetSlider.onStart].
  final VoidCallback? onStart;
  final ValueChanged<double>? onChanged;
  final VoidCallback? onEnd;

  /// A button at the end of the box.
  final Widget? trailing;

  static const height = 40.0;
  static const _button = 36.0;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 13,
      color: onChanged == null ? Theme.of(context).disabledColor : Colors.white,
    );
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          SliderTheme(
            data: SliderThemeData(
              trackHeight: height,
              trackShape: _BoxTrack(
                // From the middle where values go both ways.
                (0.0.clamp(min, max) - min) / (max - min),
              ),
              thumbShape: SliderComponentShape.noThumb,
              overlayShape: SliderComponentShape.noOverlay,
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: ResetSlider(
              label: label,
              value: value,
              min: min,
              max: max,
              normal: normal,
              format: format,
              onStart: onStart,
              onChanged: onChanged,
              onEnd: onEnd,
            ),
          ),
          IgnorePointer(
            child: ExcludeSemantics(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 10,
                  right: trailing == null ? 10 : _button,
                ),
                child: Row(
                  spacing: 6,
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                    Text(format(value), maxLines: 1, style: style),
                  ],
                ),
              ),
            ),
          ),
          if (trailing case final trailing?)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: _button,
              child: trailing,
            ),
        ],
      ),
    );
  }
}

/// Fills the whole box, with a bright line where the value is.
class _BoxTrack extends SliderTrackShape {
  const _BoxTrack(this.origin);

  /// Where the filled part starts, from 0 to 1.
  final double origin;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) => offset & parentBox.size;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final box = offset & parentBox.size;
    final start =
        box.left +
        box.width * (textDirection == TextDirection.ltr ? origin : 1 - origin);
    final line = thumbCenter.dx.clamp(box.left + 1.5, box.right - 1.5);
    context.canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(box, const Radius.circular(10)))
      ..drawRect(box, Paint()..color = SceneColors.box)
      ..drawRect(
        Rect.fromLTRB(start, box.top, thumbCenter.dx, box.bottom),
        Paint()..color = SceneColors.boxFilled,
      )
      ..drawRect(
        Rect.fromCenter(
          center: Offset(line, box.center.dy),
          width: 3,
          height: box.height,
        ),
        Paint()..color = isEnabled ? Colors.white : SceneColors.muted,
      )
      ..restore();
  }
}

/// [children] with sliders that follow each other side by side, as many as
/// there is room for. A single one takes the whole width.
List<Widget> packed(List<Widget> children) {
  final result = <Widget>[];
  var run = <Widget>[];
  void close() {
    if (run.isNotEmpty) result.add(_Boxes(run));
    run = [];
  }

  for (final child in children) {
    if (child is SliderBox) {
      run.add(child);
    } else {
      close();
      result.add(child);
    }
  }
  close();
  return result;
}

class _Boxes extends StatelessWidget {
  const _Boxes(this.boxes);
  final List<Widget> boxes;
  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: _gap / 2),
    child: LayoutBuilder(
      builder: (context, room) {
        // Larger letters need wider boxes.
        final least = 160 * MediaQuery.textScalerOf(context).scale(13) / 13;
        final columns = boxes.length == 1
            ? 1
            : ((room.maxWidth + _gap) / (least + _gap)).floor().clamp(1, 3);
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (final box in boxes)
              SizedBox(
                key: box.key,
                width: ((room.maxWidth - _gap * (columns - 1)) / columns)
                    .floorToDouble(),
                child: box,
              ),
          ],
        );
      },
    ),
  );
}
