import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import 'editor_controller.dart';

/// Changes the shape and frame rate of the open timeline.
class FormatSheet extends StatelessWidget {
  const FormatSheet({super.key, required this.controller});
  final EditorController controller;

  static const _shapes = {
    '9:16': (1080, 1920),
    '3:4': (1080, 1440),
    '4:5': (1080, 1350),
    '1:1': (1080, 1080),
    '16:9': (1920, 1080),
  };

  static String _rateLabel(FrameRate rate) => rate.den == 1
      ? '${rate.num}'
      : (rate.num / rate.den).toStringAsFixed(rate.num == 24000 ? 3 : 2);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final timeline = controller.timeline;
      final title = Theme.of(context).textTheme.titleMedium;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Shape', style: title),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final MapEntry(:key, value: (w, h)) in _shapes.entries)
                    ChoiceChip(
                      label: Text(key),
                      selected: timeline.width * h == timeline.height * w,
                      onSelected: (_) => controller.edit(
                        'timeline_set_format',
                        {'width': w, 'height': h},
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Frames per second', style: title),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final rate in FrameRate.supported)
                    ChoiceChip(
                      label: Text(_rateLabel(rate)),
                      selected: timeline.frameRate == rate,
                      onSelected: (_) => controller.edit(
                        'timeline_set_format',
                        {'frameRate': rate.toJson()},
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
