import 'dart:math';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import 'editor_controller.dart';
import '../widgets/setting_slider.dart';

/// Sets the speed at five places along a clip, evenly spread over its footage.
class SpeedSheet extends StatefulWidget {
  const SpeedSheet({
    super.key,
    required this.controller,
    required this.clip,
    required this.ripple,
  });
  final EditorController controller;
  final Clip clip;
  final bool ripple;

  @override
  State<SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends State<SpeedSheet> {
  static const _presets = {
    'Ramp up': [0.5, 0.75, 1.0, 2.0, 4.0],
    'Ramp down': [4.0, 2.0, 1.0, 0.75, 0.5],
    'Slow middle': [2.0, 1.0, 0.3, 1.0, 2.0],
    'Fast middle': [0.5, 1.0, 4.0, 1.0, 0.5],
    'Even': [1.0, 1.0, 1.0, 1.0, 1.0],
  };

  /// Everything tried here is one undo step.
  final _group = randomId();
  late final List<double> _speeds;

  @override
  void initState() {
    super.initState();
    final clip = widget.clip;
    _speeds = [
      for (var i = 0; i < 5; i++)
        clip.speedCurve.isEmpty
            ? clip.speedPercent / 100
            : speedAt(
                clip.speedCurve,
                clip.sourceIn + clip.sourceDuration * i / 4,
              ),
    ];
  }

  void _apply() => widget.controller.editAgain('clip_set_speed_curve', {
    'clipId': widget.clip.id,
    'points': [
      for (final (i, speed) in _speeds.indexed) [i * 25, speed * 100],
    ],
    'ripple': widget.ripple,
  }, _group);

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final MapEntry(:key, :value) in _presets.entries)
                ActionChip(
                  label: Text(key),
                  onPressed: () {
                    setState(() => _speeds.setAll(0, value));
                    _apply();
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final (i, speed) in _speeds.indexed)
                Column(
                  children: [
                    Text('${speed.toStringAsFixed(speed < 1 ? 2 : 1)}×'),
                    SizedBox(
                      height: 160,
                      child: RotatedBox(
                        quarterTurns: 3,
                        // Doubling the speed is always the same distance.
                        child: ResetSlider(
                          label: 'Speed at ${i * 25}%',
                          value: log(speed) / ln10,
                          min: -1,
                          max: 1,
                          normal: 0,
                          onChanged: (v) => setState(
                            () => _speeds[i] = pow(10, v).toDouble(),
                          ),
                          onEnd: _apply,
                        ),
                      ),
                    ),
                    Text('${i * 25}%'),
                  ],
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
