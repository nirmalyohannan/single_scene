import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../smart/model_dialogs.dart';
import '../smart/smart_models.dart';
import 'editor_controller.dart';
import 'mask_controls.dart';
import 'work_on.dart';
import '../widgets/notice.dart';
import '../widgets/setting_slider.dart';

/// The edits that blur what is far away, once it is known how near things are.
List<CommandCall> blurBehind(
  String timelineId,
  String clipId,
  String depthId,
) => [
  CommandCall('clip_set_depth', {
    'timelineId': timelineId,
    'clipId': clipId,
    'depthId': depthId,
  }),
  CommandCall('clip_set', {
    'timelineId': timelineId,
    'clipId': clipId,
    ClipProp.focusBlur.name: 0.5,
  }),
];

/// Blurs what is nearer or further away than what is in focus.
class DepthTools extends StatelessWidget {
  const DepthTools({super.key, required this.controller});
  final EditorController controller;

  Future<void> _find(BuildContext context) async {
    final c = controller;
    if (c.models.problem case final problem?) {
      return c.report(problem, NoticeKind.warning);
    }
    if (!await needModel(context, c.models, SmartModel.depth)) return;
    final (track, clip) = c.selected ?? (null, null);
    if (track == null || clip == null || !context.mounted) return;
    final group = randomId();
    final timelineId = c.timeline.id;
    final id = await workOn(
      c,
      'Finding what is near',
      () => c.objects.findDepth(c.project, track, clip, group: group),
    );
    if (id != null) c.run(blurBehind(timelineId, clip.id, id), group: group);
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final clip = c.selected?.$2;
    if (clip == null) return const SizedBox.shrink();
    final found = c.project.findings
        .where((f) => f.id == clip.depthId)
        .firstOrNull;
    if (found == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Text(
            c.models.problem ??
                'Keeps one distance sharp and blurs the rest, like a large '
                    'camera lens. First this phone looks at how near '
                    'everything is.',
          ),
          FilledButton(
            onPressed: c.models.possible ? () => _find(context) : null,
            child: const Text('Blur the background'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: packed([
        const Text('Tap what should be sharp on the picture above.'),
        PropSlider(
          key: const ValueKey(ClipProp.focusBlur),
          controller: c,
          prop: ClipProp.focusBlur,
          label: 'Blur',
        ),
        PropSlider(
          key: const ValueKey(ClipProp.focusAt),
          controller: c,
          prop: ClipProp.focusAt,
          label: 'Focus',
          format: (v) => switch (v) {
            > 0.8 => 'Near',
            < 0.2 => 'Far',
            _ => PropSlider.percent(v),
          },
        ),
        Wrap(
          spacing: 8,
          children: [
            ActionChip(
              label: const Text('Remove the blur'),
              onPressed: () => c.edit('clip_set_depth', {'clipId': clip.id}),
            ),
            if (c.models.possible &&
                !found.covers(clip, c.project.mediaById(clip.mediaId)))
              ActionChip(
                label: const Text('Look at the new part of the clip too'),
                onPressed: () => _find(context),
              ),
          ],
        ),
      ]),
    );
  }
}
