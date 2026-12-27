import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../smart/model_dialogs.dart';
import '../smart/smart_models.dart';
import '../widgets/progress_dialog.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'improver.dart';

/// Removes the background behind people, and explains what to do next.
class CutOutSheet extends StatelessWidget {
  const CutOutSheet({super.key, required this.controller, required this.page});
  final EditorController controller;

  /// The page below, which stays when this closes.
  final BuildContext page;

  void _quick(Clip clip) =>
      controller.edit('clip_only_people', {'clipId': clip.id, 'on': true});

  Future<void> _fine(BuildContext context, Track track, Clip clip) async {
    final c = controller;
    Navigator.pop(context);
    if (!await needModel(page, c.models, SmartModel.cutter)) return;
    if (!page.mounted) return;
    final timeline = c.timeline.id;
    final group = randomId();
    final id = await withProgress(
      page,
      c.engine,
      'Cutting out people',
      () => c.objects.findEdges(c.project, track, clip, group: group),
      say: c.report,
    );
    if (id == null) return;
    c.run([
      CommandCall('clip_only_people', {
        'timelineId': timeline,
        'clipId': clip.id,
        'on': true,
        'peopleId': id,
      }),
    ], group: group);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      final selected = c.selected;
      if (selected == null) return const SizedBox.shrink();
      final (track, clip) = selected;
      final edges = c.project.findings
          .where((f) => f.id == clip.peopleId)
          .firstOrNull;
      final isWhole =
          edges?.covers(clip, c.project.mediaById(clip.mediaId)) ?? true;
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            SwitchListTile(
              title: const Text('Cut out people'),
              subtitle: const Text(
                'Keeps the people in this clip and removes everything behind '
                'them. It happens on this phone.',
              ),
              value: clip.onlyPeople,
              onChanged: (on) =>
                  c.edit('clip_only_people', {'clipId': clip.id, 'on': on}),
            ),
            ChoiceTile(
              label: 'Quick',
              about:
                  'Found while playing, so there is nothing to wait for. Good '
                  'for most clips. Edges can be rough',
              models: c.models,
              isOn: clip.onlyPeople && edges == null,
              onTap: () => _quick(clip),
            ),
            ChoiceTile(
              label: 'Fine edges',
              about: isWhole
                  ? 'Looks at every picture first. Hair, ears and fingers get '
                        'clean, soft edges'
                  : 'The clip is longer now, and its new part is cut out the '
                        'quick way. Tap to look at all of it',
              model: SmartModel.cutter,
              models: c.models,
              isOn: clip.onlyPeople && edges != null,
              onTap: () => _fine(context, track, clip),
            ),
            if (clip.onlyPeople)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [
                    Text(
                      c.ripples(track)
                          ? 'The background is black, because nothing is below '
                                'this clip. Put it above the main track, then '
                                'add the new background with "Media".'
                          : 'What is on the tracks below shows behind them. '
                                'Text on a track in between stands behind the '
                                'people.',
                    ),
                    if (c.ripples(track))
                      FilledButton.icon(
                        onPressed: c.moveToOverlay,
                        icon: const Icon(SceneIcons.overlay),
                        label: const Text('Put it above the main track'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}
