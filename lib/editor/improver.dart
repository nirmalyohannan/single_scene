import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../engine/media_engine.dart';
import '../smart/model_dialogs.dart';
import '../smart/smart_models.dart';
import '../widgets/progress_dialog.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'object_picker.dart';

/// The model that [kind] needs for [media], if any.
SmartModel? modelFor(Improvement kind, MediaItem media) => switch (kind) {
  Improvement.erase => SmartModel.eraser,
  Improvement.enlarge => SmartModel.enlarger,
  Improvement.denoise =>
    media.kind == MediaKind.image ? SmartModel.denoiser : null,
};

/// How many times wider and higher [media] can become.
List<int> scalesFor(MediaItem media) {
  final longer = max(media.width, media.height);
  if (longer == 0) return const [];
  final isPhoto = media.kind == MediaKind.image;
  return [
    for (final scale in isPhoto ? const [2, 4] : const [2])
      if (longer * scale <= (isPhoto ? 4096 : 3840)) scale,
  ];
}

/// About how long enlarging takes on a fast phone. The model sees squares of
/// 128 pixels that overlap.
Duration enlargingTime(FootagePart part, Timeline timeline) {
  int squares(int size) => size <= 128 ? 1 : ((size - 128) / 112).ceil() + 1;
  final frames = part.media.kind == MediaKind.image
      ? 1
      : max(1, timeline.frameRate.floorFrame(part.to - part.from));
  return Duration(
    milliseconds:
        squares(part.media.width) *
        squares(part.media.height) *
        frames *
        _msPerSquare,
  );
}

const _msPerSquare = 46;

/// Makes a better copy of what [clip] shows. Returns the edits that put it
/// into the clip, and the id of the copy. The original stays in the project.
Future<(List<CommandCall>, String)> improve(
  EditorController c,
  Timeline timeline,
  Track track,
  Clip clip,
  Improvement kind, {
  required String group,
  Finding? object,
  int scale = 1,
}) async {
  final part = footageOf(c.project, track, clip);
  final media = part.media;
  final model = modelFor(kind, media);
  unawaited(c.engine.pause());
  final target = await c.newFile(
    media.kind == MediaKind.image ? '.png' : '.mp4',
  );
  final offset = await c.engine.remake(
    kind,
    part,
    target,
    model: model == null ? null : c.models.path(model),
    object: object,
    scale: scale,
  );
  final facts = await c.engine.probe(target);
  if (facts == null) throw const FormatException('The new file is damaged');
  final log = media.log;
  final id = c.editor
      .apply([
        CommandCall('media_add', {
          'kind': facts.kind.name,
          'path': target,
          'name': switch (kind) {
            Improvement.erase => '${media.name} without ${object!.name}',
            Improvement.denoise => '${media.name}, less noise',
            Improvement.enlarge => '${media.name}, $scale× larger',
          },
          // Its last frame can seem shorter than in the original.
          if (facts.kind != MediaKind.image)
            'durationTicks': max(facts.duration, part.to - offset),
          'width': facts.width,
          'height': facts.height,
          'hasAudio': facts.hasAudio,
          if (facts.isHdr) 'isHdr': true,
        }),
      ], group: group)
      .createdIds
      .single;
  if (log != null) {
    c.editor.apply([
      CommandCall('media_set_log', {'mediaId': id, 'log': log.name}),
    ], group: group);
  }
  final edits = [
    CommandCall('clip_use_media', {
      'timelineId': timeline.id,
      'clipId': clip.id,
      'mediaId': id,
      if (facts.kind != MediaKind.image) 'offsetTicks': offset,
    }),
  ];
  // Without the object, something else is near in its place.
  if (kind == Improvement.erase &&
      clip.depthId != null &&
      c.models.has(SmartModel.depth)) {
    final made = c.project.mediaById(id);
    final depth = await c.objects.depthOf(
      FootagePart(made, 0, made.duration),
      group: group,
    );
    edits.add(
      CommandCall('clip_set_depth', {
        'timelineId': timeline.id,
        'clipId': clip.id,
        'depthId': depth,
      }),
    );
  }
  return (edits, id);
}

/// [improve] for the chosen clip, with a dialog. Returns whether it worked.
Future<bool> improveSelected(
  BuildContext context,
  EditorController c,
  Improvement kind,
  String title, {
  String? group,
  Finding? object,
  int scale = 1,
}) async {
  final (track, clip) = c.selected ?? (null, null);
  if (track == null || clip == null) return false;
  final timeline = c.timeline;
  final step = group ?? randomId();
  final made = await withProgress(
    context,
    c.engine,
    title,
    () => improve(
      c,
      timeline,
      track,
      clip,
      kind,
      group: step,
      object: object,
      scale: scale,
    ),
    say: c.report,
  );
  return made != null && c.run(made.$1, group: step) != null;
}

/// The ways to make a clip's footage better.
enum ImproveTool {
  noise('Less noise'),
  size('Enlarge');

  const ImproveTool(this.title);
  final String title;

  /// Why it cannot do anything for the selected clip, or null if it can.
  String? problem(EditorController c) {
    final (track, clip) = c.selected ?? (null, null);
    if (track == null || clip == null) return 'Select a clip first';
    final media = footageOf(c.project, track, clip).media;
    return switch (this) {
      size when scalesFor(media).isEmpty =>
        'This is large enough already: ${media.width} × ${media.height}',
      _ => null,
    };
  }

  /// What to choose from.
  List<_Way> _ways(MediaItem media, FootagePart part, Timeline timeline) {
    final isPhoto = media.kind == MediaKind.image;
    return switch (this) {
      noise => [
        _Way(
          'Take out the noise',
          isPhoto
              ? 'For grainy photos taken in the dark'
              : 'For grainy videos filmed in the dark. Follows what moves, so '
                    'that it stays sharp',
          Improvement.denoise,
          'Taking out noise',
        ),
      ],
      size => [
        for (final scale in scalesFor(media))
          _Way(
            '$scale× the size',
            '${media.width} × ${media.height} becomes '
                '${media.width * scale} × ${media.height * scale}, with '
                'clearer edges. Takes '
                '${timeInWords(enlargingTime(part, timeline))}, longer on '
                'slower phones',
            Improvement.enlarge,
            'Enlarging',
            scale: scale,
          ),
      ],
    };
  }
}

class _Way {
  const _Way(
    this.label,
    this.about,
    this.kind,
    this.progress, {
    this.scale = 1,
  });
  final String label;
  final String about;
  final Improvement kind;

  /// The title while it is being done.
  final String progress;
  final int scale;
}

String timeInWords(Duration d) => d.inSeconds < 60
    ? 'less than a minute'
    : d.inMinutes < 2
    ? 'a minute or two'
    : '${d.inMinutes} minutes';

/// Offers to make a clip's footage better in one way.
class ImproveSheet extends StatelessWidget {
  const ImproveSheet({
    super.key,
    required this.controller,
    required this.page,
    required this.tool,
  });
  final EditorController controller;
  final ImproveTool tool;

  /// The page below, which stays when this closes.
  final BuildContext page;

  Future<void> _start(BuildContext context, MediaItem media, _Way way) async {
    final c = controller;
    Navigator.pop(context);
    final model = modelFor(way.kind, media);
    if (model != null && !await needModel(page, c.models, model)) return;
    if (!page.mounted) return;
    if (await improveSelected(
      page,
      c,
      way.kind,
      way.progress,
      scale: way.scale,
    )) {
      c.report('Done. Undo brings the original back');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final (track, clip) = c.selected ?? (null, null);
    if (track == null || clip == null) return const SizedBox.shrink();
    final part = footageOf(c.project, track, clip);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(tool.title),
            subtitle: const Text(
              'Makes a better copy of what this clip shows. The original '
              'stays as it is.',
            ),
          ),
          for (final way in tool._ways(part.media, part, c.timeline))
            ListTile(
              title: Text(way.label),
              subtitle: Text(way.about),
              trailing: const Icon(SceneIcons.moreInside, size: 16),
              onTap: () => _start(context, part.media, way),
            ),
        ],
      ),
    );
  }
}
