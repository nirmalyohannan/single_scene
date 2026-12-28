import 'package:flutter/material.dart';

import '../data/space.dart';
import '../theme.dart';

/// The kinds of things that take room, with a colour for each.
List<(String, int, Color)> partsOf(Space s) => [
  ('Projects', s.inProjects, SceneColors.text),
  ('Smart tools', s.models, SceneColors.sound),
  ('The app itself', s.app, const Color(0xFF4F93BD)),
  ('Temporary files', s.temporary, const Color(0xFFFF8A3D)),
  ('Other', s.other, SceneColors.muted),
];

/// How the room that the app takes is divided.
class SpaceBar extends StatelessWidget {
  const SpaceBar({super.key, required this.space});
  final Space space;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    // The same is written next to it.
    child: ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 14,
        child: Row(
          spacing: 2,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (_, bytes, color) in partsOf(space))
              // Less than half a percent would not be visible.
              if (bytes * 200 > space.all)
                Expanded(
                  flex: (bytes * 1000 / space.all).ceil(),
                  child: ColoredBox(color: color),
                ),
          ],
        ),
      ),
    ),
  );
}
