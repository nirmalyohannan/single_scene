import 'package:flutter/material.dart';

import '../widgets/scene_icons.dart';
import 'editor_controller.dart';

/// Removes the background behind people, and explains what to do next.
class CutOutSheet extends StatelessWidget {
  const CutOutSheet({super.key, required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final selected = controller.selected;
      if (selected == null) return const SizedBox.shrink();
      final (track, clip) = selected;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Cut out people'),
                subtitle: const Text(
                  'Keeps the people in this clip and removes everything behind '
                  'them. It happens on this phone.',
                ),
                value: clip.onlyPeople,
                onChanged: (on) => controller.edit('clip_only_people', {
                  'clipId': clip.id,
                  'on': on,
                }),
              ),
              if (clip.onlyPeople) ...[
                const SizedBox(height: 8),
                Text(
                  controller.ripples(track)
                      ? 'The background is black, because nothing is below '
                            'this clip. Put it above the main track, then add '
                            'the new background with "Media".'
                      : 'What is on the tracks below shows behind them. Text '
                            'on a track in between stands behind the people.',
                ),
                if (controller.ripples(track)) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: controller.moveToOverlay,
                    icon: const Icon(SceneIcons.overlay),
                    label: const Text('Put it above the main track'),
                  ),
                ],
              ],
            ],
          ),
        ),
      );
    },
  );
}
