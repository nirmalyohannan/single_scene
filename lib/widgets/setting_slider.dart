import 'package:flutter/material.dart';

/// A labelled slider with its value. Double-tapping the label resets it.
class SettingSlider extends StatelessWidget {
  const SettingSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
    required this.onStart,
    required this.onChanged,
    this.onReset,
    this.trailing,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String Function(double) format;

  /// Called before a drag, so that all of it can become one undo step.
  final VoidCallback onStart;
  final ValueChanged<double> onChanged;
  final VoidCallback? onReset;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        SizedBox(
          width: 84,
          child: GestureDetector(onDoubleTap: onReset, child: Text(label)),
        ),
        Expanded(
          child: Slider(
            label: label,
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChangeStart: (_) => onStart(),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(format(value), textAlign: TextAlign.end),
        ),
        SizedBox(width: 44, child: trailing),
      ],
    ),
  );
}
