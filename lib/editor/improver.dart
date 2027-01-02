import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../engine/media_engine.dart';
import '../smart/model_dialogs.dart';
import '../smart/smart_models.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';
import 'object_picker.dart';
import 'work_on.dart';
import '../widgets/notice.dart';

/// The model that [kind] needs for [media], if any.
SmartModel? modelFor(Improvement kind, MediaItem media) => switch (kind) {
  Improvement.erase => SmartModel.eraser,
  Improvement.enlarge => SmartModel.enlarger,
  Improvement.denoise =>
    media.kind == MediaKind.image ? SmartModel.denoiser : null,
  Improvement.brighten => SmartModel.brightener,
  Improvement.clear => SmartModel.clearer,
  Improvement.smooth => SmartModel.between,
  Improvement.speech => SmartModel.speech,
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

/// The slowest that [clip] is played, 1 for the usual speed.
double slowest(Clip clip) => clip.speedCurve.isEmpty
    ? clip.speedPercent / 100
    : clip.speedCurve.map((p) => p.speed).reduce(min);

/// About how long [kind] takes on a fast phone, measured with 1080p.
Duration improvingTime(
  Improvement kind,
  FootagePart part,
  Timeline timeline,
  Clip clip,
) {
  final seconds = part.media.kind == MediaKind.image
      ? 0.0
      : (part.to - part.from) / ticksPerSecond;
  final fps = timeline.frameRate.num / timeline.frameRate.den;
  return Duration(
    milliseconds: switch (kind) {
      Improvement.brighten => seconds * fps * 70,
      Improvement.clear => seconds * fps * 290,
      // One for each picture that is shown, but at least one between two.
      Improvement.smooth => seconds * fps * max(1, 1 / slowest(clip)) * 330,
      Improvement.speech => 2000 + seconds * 900,
      Improvement.enlarge => enlargingTime(
        part,
        timeline,
      ).inMilliseconds.toDouble(),
      Improvement.erase || Improvement.denoise => seconds * fps * 60,
    }.round(),
  );
}

/// The same for [splitSound]. Its three models start slowly.
Duration splittingTime(FootagePart part) =>
    Duration(seconds: 55 + ((part.to - part.from) / ticksPerSecond).round());

/// Puts the speech, music and other sounds of [clip] on tracks of their own.
Future<List<CommandCall>> splitSound(
  EditorController c,
  Timeline timeline,
  Track track,
  Clip clip, {
  required String group,
}) async {
  final part = footageOf(c.project, track, clip);
  unawaited(c.engine.pause());
  final targets = [for (var i = 0; i < 3; i++) await c.newFile('.m4a')];
  await c.engine.splitSound(c.models.path(SmartModel.splitter), part, targets);
  final ids = c.editor.apply([
    for (final (i, name) in const ['speech', 'music', 'other sounds'].indexed)
      CommandCall('media_add', {
        'kind': MediaKind.audio.name,
        'path': targets[i],
        'name': '${part.media.name}, $name',
        'durationTicks': part.to - part.from,
        'hasAudio': true,
      }),
  ], group: group).createdIds;
  return [
    CommandCall('clip_split_audio', {
      'timelineId': timeline.id,
      'clipId': clip.id,
      'speechId': ids[0],
      'musicId': ids[1],
      'effectsId': ids[2],
      'offsetTicks': part.from,
    }),
  ];
}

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
  double strength = 1,
}) async {
  final part = footageOf(c.project, track, clip);
  final media = part.media;
  final model = modelFor(kind, media);
  unawaited(c.engine.pause());
  final target = await c.newFile(switch (media.kind) {
    MediaKind.image => '.png',
    MediaKind.audio => '.m4a',
    _ => '.mp4',
  });
  final rate = timeline.frameRate;
  final offset = await c.engine.remake(
    kind,
    part,
    target,
    model: model == null ? null : c.models.path(model),
    object: object,
    scale: scale,
    strength: strength,
    fps: kind == Improvement.smooth
        ? rate.num / rate.den / slowest(clip)
        : null,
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
            Improvement.brighten => '${media.name}, brighter',
            Improvement.clear => '${media.name}, clearer',
            Improvement.smooth => '${media.name}, more pictures',
            Improvement.speech => '${media.name}, clear speech',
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
  double strength = 1,
}) async {
  final (track, clip) = c.selected ?? (null, null);
  if (track == null || clip == null) return false;
  final timeline = c.timeline;
  final step = group ?? randomId();
  final made = await workOn(
    c,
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
      strength: strength,
    ),
  );
  return made != null && c.run(made.$1, group: step) != null;
}

/// The ways to make a clip's footage better.
enum ImproveTool {
  noise('Less noise'),
  size('Enlarge'),
  light('Brighten'),
  haze('Clear haze'),
  slow('Smooth slow motion'),
  speech('Clean speech'),
  split('Split sounds');

  const ImproveTool(this.title);
  final String title;

  bool get isSound => this == speech || this == split;

  /// Why it cannot do anything for the selected clip, or null if it can.
  String? problem(EditorController c) {
    final (track, clip) = c.selected ?? (null, null);
    if (track == null || clip == null) return 'Select a clip first';
    return problemWith(c.project.mediaById(clip.mediaId), clip);
  }

  /// The same for a [clip] of [media].
  String? problemWith(MediaItem media, Clip clip) {
    if (isSound) {
      return !media.hasAudio || !media.kind.isFile || clip.freezeAt != null
          ? 'This clip has no sound'
          : null;
    }
    return switch (this) {
      size when scalesFor(media).isEmpty =>
        'This is large enough already: ${media.width} × ${media.height}',
      slow when clip.freezeAt != null => 'This clip stands still',
      slow when slowest(clip) >= 1 => 'Make this clip slower first, with Speed',
      _ => null,
    };
  }

  /// What to choose from.
  List<_Way> _ways(
    EditorController c,
    Clip clip,
    FootagePart part,
    Timeline timeline,
  ) {
    final media = part.media;
    final isPhoto = media.kind == MediaKind.image;
    String takes(Improvement kind) =>
        'Takes ${timeInWords(improvingTime(kind, part, timeline, clip))}, '
        'longer on slower phones';
    List<_Way> twoStrengths(Improvement kind, String much, String little) => [
      for (final (label, about, strength) in [
        ('Fully', much, 1.0),
        ('Half as much', little, 0.5),
      ])
        _Way(
          label,
          isPhoto ? about : '$about ${takes(kind)}',
          kind: kind,
          progress: title,
          strength: strength,
        ),
    ];
    return switch (this) {
      noise => [
        _Way(
          'Take out the noise',
          isPhoto
              ? 'For grainy photos taken in the dark'
              : 'For grainy videos filmed in the dark. Follows what moves, so '
                    'that it stays sharp',
          kind: Improvement.denoise,
          progress: 'Taking out noise',
        ),
      ],
      size => [
        for (final scale in scalesFor(media))
          _Way(
            '$scale× the size',
            '${media.width} × ${media.height} becomes '
                '${media.width * scale} × ${media.height * scale}, with '
                'clearer edges. ${takes(Improvement.enlarge)}',
            kind: Improvement.enlarge,
            progress: 'Enlarging',
            scale: scale,
          ),
      ],
      light => twoStrengths(
        Improvement.brighten,
        'For footage that is much too dark.',
        'For a little more light. It looks more natural.',
      ),
      haze => twoStrengths(
        Improvement.clear,
        'For fog, smoke and dull views into the distance.',
        'For a light haze. The mood of the picture stays.',
      ),
      slow => [
        _Way(
          'Quick',
          'Made while playing, so there is nothing to wait for, and it '
              'follows when you change the speed. Fast or complicated '
              'movements can look torn',
          isOn: clip.smooth,
          quick: () =>
              c.edit('clip_set', {'clipId': clip.id, 'smooth': !clip.smooth}),
        ),
        _Way(
          'Best',
          'Understands movement, so people and fast things stay whole. '
              '${takes(Improvement.smooth)}. Do it after choosing the speed',
          kind: Improvement.smooth,
          progress: 'Making slow motion smooth',
        ),
      ],
      speech => [
        _Way(
          'Quick',
          'Takes out steady noise, such as wind or hiss, while playing. You '
              'can set how much under "Adjust", Sound',
          isOn: clip.props.containsKey(ClipProp.sndClean),
          quick: () => clip.props.containsKey(ClipProp.sndClean)
              ? c.edit('clip_set', {
                  'clipId': clip.id,
                  ClipProp.sndClean.name: 0,
                })
              : unawaited(c.cleanSound()),
        ),
        _Way(
          'Only voices',
          'Knows what speech sounds like and takes out everything else: '
              'traffic, a crowd, music. The picture is not changed. '
              '${takes(Improvement.speech)}',
          kind: Improvement.speech,
          progress: 'Cleaning the speech',
        ),
      ],
      split => [
        _Way(
          'Speech, music and other sounds',
          'Puts each on a track of its own, to change its volume or remove it. '
              'Together they are the original again. Takes '
              '${timeInWords(splittingTime(part))}, longer on slower phones',
          progress: 'Splitting the sound',
        ),
      ],
    };
  }
}

/// A way to do something: at once with [quick], or as a new copy.
class _Way {
  const _Way(
    this.label,
    this.about, {
    this.kind,
    this.progress = '',
    this.scale = 1,
    this.strength = 1,
    this.quick,
    this.isOn = false,
  });
  final String label;
  final String about;

  /// Null for splitting the sound.
  final Improvement? kind;

  /// The title while it is being done.
  final String progress;
  final int scale;
  final double strength;
  final VoidCallback? quick;
  final bool isOn;

  SmartModel? model(MediaItem media) => quick != null
      ? null
      : kind == null
      ? SmartModel.splitter
      : modelFor(kind!, media);
}

String timeInWords(Duration d) => d.inSeconds < 60
    ? 'less than a minute'
    : d.inMinutes < 2
    ? 'a minute or two'
    : 'about ${d.inMinutes} minutes';

/// Offers to make a clip's footage better in one way.
class ImproveTools extends StatelessWidget {
  const ImproveTools({
    super.key,
    required this.controller,
    this.page,
    required this.tool,
  });
  final EditorController controller;
  final ImproveTool tool;

  /// The page below, if this is a sheet, which closes when something starts.
  final BuildContext? page;

  Future<void> _start(BuildContext context, MediaItem media, _Way way) async {
    final c = controller;
    if (way.quick case final quick?) return quick();
    final page = this.page ?? context;
    if (this.page != null) Navigator.pop(context);
    final model = way.model(media);
    if (model != null && !await needModel(page, c.models, model)) return;
    if (!page.mounted) return;
    if (way.kind case final kind?) {
      if (await improveSelected(
        page,
        c,
        kind,
        way.progress,
        scale: way.scale,
        strength: way.strength,
      )) {
        c.report('Done. Undo brings the original back', NoticeKind.success);
      }
      return;
    }
    final (track, clip) = c.selected ?? (null, null);
    if (track == null || clip == null) return;
    final group = randomId();
    final timeline = c.timeline;
    final edits = await workOn(
      c,
      way.progress,
      () => splitSound(c, timeline, track, clip, group: group),
    );
    if (edits != null && c.run(edits, group: group) != null) {
      c.report(
        'Done. Each part is on an audio track. Undo joins them again',
        NoticeKind.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      final (track, clip) = c.selected ?? (null, null);
      if (track == null || clip == null) return const SizedBox.shrink();
      final part = footageOf(c.project, track, clip);
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          if (page != null)
            ListTile(
              title: Text(tool.title),
              subtitle: const Text('The original stays as it is.'),
            )
          else
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text('The original stays as it is.'),
            ),
          for (final way in tool._ways(c, clip, part, c.timeline))
            ChoiceTile(
              label: way.label,
              about: way.about,
              model: way.model(part.media),
              models: c.models,
              isOn: way.quick == null ? null : way.isOn,
              onTap: () => _start(context, part.media, way),
            ),
        ],
      );
    },
  );
}

/// One way to do something, with what speaks for it. Where the phone cannot
/// run its [model], it says so.
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.label,
    required this.about,
    required this.models,
    required this.onTap,
    this.model,
    this.isOn,
  });
  final String label;
  final String about;
  final SmartModel? model;
  final SmartModels models;

  /// Null if it is done once instead of being on or off.
  final bool? isOn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final model = this.model;
    final problem = model == null ? null : models.problem;
    return ListTile(
      enabled: problem == null,
      title: Text(label),
      subtitle: Text(
        problem ??
            [
              about,
              if (model != null && !models.has(model))
                'Downloads ${model.size}, once',
            ].join('. '),
      ),
      trailing: switch (isOn) {
        null => const Icon(SceneIcons.moreInside, size: 16),
        true => const Icon(SceneIcons.checkCircle),
        false => const Icon(SceneIcons.ring),
      },
      onTap: onTap,
    );
  }
}
