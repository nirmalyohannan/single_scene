import 'dart:io';

import 'package:flutter/material.dart';

import '../audio/find_sound_page.dart' show clockTime;
import '../data/project_store.dart';
import '../engine/work.dart';
import '../theme.dart';
import '../widgets/scene_icons.dart';
import '../widgets/working_border.dart';

/// A project in the list, with a picture of it and what is going on in it.
class ProjectTile extends StatelessWidget {
  const ProjectTile({
    super.key,
    required this.item,
    required this.view,
    required this.cover,
    required this.aiWorks,
    required this.work,
    required this.result,
    required this.onOpen,
    required this.menu,
  });
  final ProjectSummary item;
  final ProjectView view;
  final File? cover;
  final bool aiWorks;

  /// What the engine is doing in it, if anything.
  final WorkItem? work;

  /// How that ended, if the user has not opened the project since.
  final String? result;
  final VoidCallback onOpen;
  final Widget menu;

  Widget _picture() => ColoredBox(
    color: SceneColors.track,
    child: cover == null
        ? const Center(child: Icon(SceneIcons.movie, color: SceneColors.muted))
        : Image.file(
            cover!,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            cacheWidth: 640,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
  );

  Widget _title() => Text(
    item.name,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontWeight: FontWeight.w600),
  );

  /// When it was changed, or what is going on.
  Widget _about(BuildContext context) {
    final now = work;
    final part = now?.part;
    return Text(
      now != null
          ? [now.title, if (part != null) '${(part * 100).floor()}%'].join(' ')
          : result ??
                [
                  MaterialLocalizations.of(context)
                      .formatShortDate(item.modified),
                  if (view == ProjectView.list && item.duration > 0)
                    clockTime(item.duration),
                ].join(' · '),
      maxLines: now == null && result != null ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        color: now == null && result == null ? SceneColors.muted : Colors.white,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 3,
        children: [
          _title(),
          _about(context),
          if (work case final now?)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: LinearProgressIndicator(value: now.part),
            ),
          if (aiWorks && view == ProjectView.list) const WorkingBadge(),
        ],
      ),
    );
    return WorkingBorder(
      working: aiWorks || work != null,
      radius: 12,
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: view == ProjectView.list
              ? SizedBox(
                  height: 76,
                  child: Row(
                    children: [
                      AspectRatio(aspectRatio: 1, child: _picture()),
                      const SizedBox(width: 12),
                      words,
                      menu,
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _picture(),
                          if (aiWorks)
                            const Align(
                              alignment: Alignment.topLeft,
                              child: Padding(
                                padding: EdgeInsets.all(8),
                                child: WorkingBadge(),
                              ),
                            ),
                          if (item.duration > 0)
                            Align(
                              alignment: Alignment.bottomRight,
                              child: Container(
                                margin: const EdgeInsets.all(8),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  clockTime(item.duration),
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 66,
                      child: Row(
                        children: [const SizedBox(width: 12), words, menu],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
