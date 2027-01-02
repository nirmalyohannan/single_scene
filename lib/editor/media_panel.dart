import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:scene_bridge/client.dart';

import '../audio/find_sound_page.dart';
import '../audio/youtube.dart';
import '../photos/find_photo_page.dart';
import '../photos/web_photos.dart';
import '../theme.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'media_pool_page.dart';
import 'sounds_sheet.dart';
import 'tool_search.dart';

/// The ways to bring something into the project. [pairing] is the computer
/// that is paired now, if any.
List<ToolItem> mediaWays(
  BuildContext context,
  EditorController c,
  Pairing? Function() pairing,
) => [
  ToolItem(
    SceneIcons.gallery,
    c.importing ? 'Adding…' : 'Gallery',
    c.importing ? null : c.importMedia,
    id: 'Gallery',
  ),
  ToolItem(
    SceneIcons.pool,
    'Media pool',
    () => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => MediaPoolPage(controller: c)),
    ),
  ),
  ToolItem(
    SceneIcons.camera,
    'Camera',
    c.importing
        ? null
        : () => showModalBottomSheet<void>(
            context: context,
            builder: (sheet) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (icon, label, video) in const [
                    (SceneIcons.video, 'Record a video', true),
                    (SceneIcons.camera, 'Take a photo', false),
                  ])
                    ListTile(
                      leading: Icon(icon),
                      title: Text(label),
                      onTap: () {
                        Navigator.pop(sheet);
                        c.openCamera(video: video);
                      },
                    ),
                ],
              ),
            ),
          ),
  ),
  ToolItem(SceneIcons.files, 'Files', c.importing ? null : c.importFiles),
  c.recording
      ? ToolItem(SceneIcons.stopRecording, 'Stop', c.stopVoice, id: 'Voice')
      : ToolItem(SceneIcons.microphone, 'Voice', c.startVoice),
  ToolItem(
    SceneIcons.sounds,
    'Sounds',
    () => showModalBottomSheet<void>(
      context: context,
      builder: (_) => SoundsSheet(controller: c),
    ),
  ),
  for (final (icon, label, video) in const [
    (SceneIcons.youtube, 'YouTube video', true),
    (SceneIcons.youtubeSound, 'YouTube sound', false),
  ])
    ToolItem(
      icon,
      label,
      () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => FindSoundPage(
            controller: c,
            source: youTubeWith(pairing()),
            video: video,
          ),
        ),
      ),
    ),
  ToolItem(
    SceneIcons.internet,
    'Web photos',
    () => Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FindPhotoPage(
          controller: c,
          source: WebPhotos(
            () async =>
                Directory('${(await getTemporaryDirectory()).path}/photos'),
          ),
        ),
      ),
    ),
  ),
  if (c.nestable.isNotEmpty)
    ToolItem(
      SceneIcons.nested,
      'Timeline',
      () => showModalBottomSheet<void>(
        context: context,
        builder: (sheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text('Show another timeline in this one'),
                subtitle: Text('Later changes to it appear here too'),
              ),
              for (final t in c.nestable)
                ListTile(
                  leading: const Icon(SceneIcons.timeline),
                  title: Text(t.name),
                  onTap: () {
                    Navigator.pop(sheet);
                    c.nest(t);
                  },
                ),
            ],
          ),
        ),
      ),
    ),
];

/// [mediaWays] in a grid.
class MediaPanel extends StatelessWidget {
  const MediaPanel({super.key, required this.ways, required this.onUsed});
  final List<ToolItem> ways;

  /// Called before one is used, to show the timeline that it adds to.
  final VoidCallback onUsed;

  @override
  Widget build(BuildContext context) => GridView(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 112,
      mainAxisExtent: 84,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
    ),
    children: [
      for (final way in ways)
        TextButton(
          onPressed: way.onTap == null
              ? null
              : () {
                  onUsed();
                  way.onTap!();
                },
          style: TextButton.styleFrom(
            backgroundColor: SceneColors.box,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8,
            children: [
              Icon(way.icon, size: 26),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  way.label,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
