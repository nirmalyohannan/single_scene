import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import 'editor_controller.dart';
import '../widgets/setting_slider.dart';

/// Chooses how [clip] takes over from the clip before it.
class TransitionSheet extends StatefulWidget {
  const TransitionSheet({
    super.key,
    required this.controller,
    required this.clip,
  });
  final EditorController controller;
  final Clip clip;

  @override
  State<TransitionSheet> createState() => _TransitionSheetState();
}

class _TransitionSheetState extends State<TransitionSheet> {
  static const _labels = {
    null: 'None',
    TransitionKind.dissolve: 'Dissolve',
    TransitionKind.black: 'Through black',
    TransitionKind.slide: 'Slide',
    TransitionKind.wipe: 'Wipe',
  };

  /// Trying several here is one undo step.
  final _group = randomId();
  late TransitionKind? _kind = widget.clip.transition?.kind;
  late double _seconds =
      (widget.clip.transition?.duration ?? ticksPerSecond ~/ 2) /
      ticksPerSecond;

  void _apply() {
    final c = widget.controller;
    c.edit('transition_set', {
      'clipId': widget.clip.id,
      'kind': _kind?.name ?? 'none',
      'durationFrames': c.timeline.frameRate.nearestFrame(
        (_seconds * ticksPerSecond).round(),
      ),
    }, group: _group);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final MapEntry(:key, :value) in _labels.entries)
                ChoiceChip(
                  label: Text(value),
                  selected: _kind == key,
                  onSelected: (_) {
                    setState(() => _kind = key);
                    _apply();
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ResetSlider(
                  label: 'Length',
                  value: _seconds,
                  min: 0.1,
                  max: 3,
                  normal: 0.5,
                  onChanged: _kind == null
                      ? null
                      : (v) => setState(() => _seconds = v),
                  onEnd: _apply,
                ),
              ),
              Text('${_seconds.toStringAsFixed(1)} s'),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text('Move the cut'),
              for (final frames in [-10, -1, 1, 10])
                TextButton(
                  onPressed: () => widget.controller.edit('clip_roll', {
                    'clipId': widget.clip.id,
                    'frames': frames,
                  }, group: _group),
                  child: Text(frames > 0 ? '+$frames' : '$frames'),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
