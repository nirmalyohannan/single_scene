import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/name_dialog.dart';
import 'editor_controller.dart';
import '../widgets/notice.dart';

/// Reads "1920 x 1080". Both sides become even, from 64 to 4096. Null if there
/// are not two numbers in that range.
(int, int)? parseSize(String text) {
  final sides = [
    for (final m in RegExp(r'\d+').allMatches(text)) int.parse(m[0]!) ~/ 2 * 2,
  ];
  return sides.length == 2 && sides.every((s) => s >= 64 && s <= 4096)
      ? (sides[0], sides[1])
      : null;
}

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

  Future<void> _askSize(BuildContext context) async {
    final timeline = controller.timeline;
    final text = await showNameDialog(
      context,
      title: 'Width × height in pixels',
      initial: '${timeline.width} × ${timeline.height}',
    );
    if (text == null) return;
    final size = parseSize(text);
    if (size == null) {
      return controller.report(
        'Write a size like 1920 × 800',
        NoticeKind.warning,
      );
    }
    controller.edit('timeline_set_format', {
      'width': size.$1,
      'height': size.$2,
    });
  }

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
        child: SingleChildScrollView(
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
                  ActionChip(
                    label: Text(
                      _shapes.values.any(
                            (s) =>
                                timeline.width * s.$2 == timeline.height * s.$1,
                          )
                          ? 'Other…'
                          : '${timeline.width} × ${timeline.height}',
                    ),
                    onPressed: () => _askSize(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text('All pictures on the main track', style: title),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    label: const Text('Fit inside'),
                    onPressed: () => controller.fitAll(cover: false),
                  ),
                  ActionChip(
                    label: const Text('Fill the frame'),
                    onPressed: () => controller.fitAll(cover: true),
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
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('HDR'),
                subtitle: const Text(
                  'Keeps the brightest light of HDR and log footage for HDR '
                  'screens. The preview shows it in normal colours',
                ),
                value: timeline.hdr,
                onChanged: (v) =>
                    controller.edit('timeline_set_format', {'hdr': v}),
              ),
            ],
          ),
        ),
      );
    },
  );
}
