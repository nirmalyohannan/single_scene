import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/sample_card.dart';
import '../widgets/setting_slider.dart';
import 'editor_controller.dart';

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
          ListenableBuilder(
            listenable: widget.controller.samples,
            builder: (_, _) => SampleCards([
              for (final MapEntry(:key, :value) in _labels.entries)
                SampleCard(
                  value,
                  film: widget.controller.samples.transition(key),
                  selected: _kind == key,
                  onTap: () {
                    setState(() => _kind = key);
                    _apply();
                  },
                ),
            ]),
          ),
          const SizedBox(height: 16),
          SettingSlider(
            label: 'Length',
            value: _seconds,
            min: 0.1,
            max: 3,
            normal: 0.5,
            onChanged: _kind == null
                ? null
                : (v) => setState(() => _seconds = v),
            format: (v) => '${v.toStringAsFixed(1)} s',
            onEnd: _apply,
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
