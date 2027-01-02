import 'dart:math';

import 'package:scene_core/scene_core.dart';

import 'placement.dart';

/// Edits that the editor's buttons and the AI make in the same way.

/// Captions for spoken [words] in [language].
List<SpokenCaption> spokenCaptions(
  List<(int, String)> words,
  Timeline timeline,
  String language,
) => captionsFromWords(
  words,
  timeline.duration,
  spaced: !const {
    'zh',
    'cmn',
    'yue',
    'ja',
    'th',
  }.contains(language.split('-').first),
);

/// Adds [captions] as text, still without a track. With [words], when each of
/// them is said, they light up one after another.
List<CommandCall> captionCalls(
  Timeline timeline,
  List<Caption> captions, {
  List<List<int>>? words,
}) {
  final rate = timeline.frameRate;
  return [
    for (final (i, c) in captions.indexed)
      if (rate.nearestFrame(c.start) case final start)
        if (rate.nearestFrame(c.end) - start case final length when length > 0)
          CommandCall('text_add', {
            'timelineId': timeline.id,
            'startFrame': start,
            'durationFrames': length,
            'text': c.text,
            'size': 0.035,
            if (words != null) ...{
              'highlight': '#FFCC00',
              if (words[i].isNotEmpty)
                'wordFrames': [
                  for (final at in words[i])
                    max(0, rate.nearestFrame(at) - start),
                ],
            },
          }),
  ];
}

CommandCall onTrack(CommandCall call, String trackId) =>
    CommandCall(call.name, {...call.args, 'trackId': trackId});

/// Puts captions near the bottom.
List<CommandCall> captionPlaces(Timeline timeline, List<String> clipIds) => [
  for (final id in clipIds)
    CommandCall('clip_set', {
      'timelineId': timeline.id,
      'clipId': id,
      'y': 0.32,
    }),
];

/// Puts a filter on [clip]. It changes how chosen colours appear, not which
/// ones they are.
List<CommandCall> lookCalls(
  Grade look,
  String timelineId,
  Clip clip, {
  String? areaId,
}) {
  final old = areaId == null
      ? clip.grade
      : clip.areas.firstWhere((a) => a.id == areaId).grade;
  return gradeCalls(
    look.range == null ? look.withRange(old.range) : look,
    timelineId,
    clip.id,
    areaId: areaId,
  );
}

/// Makes the pictures of [clips] cover the frame or fit inside it. Those with
/// keyframes for this stay.
List<CommandCall> fitCalls(
  Project project,
  Timeline timeline,
  Iterable<Clip> clips, {
  required bool cover,
}) => [
  for (final clip in clips)
    if (project.mediaById(clip.mediaId) case final media
        when media.width > 0 &&
            ![
              ClipProp.scale,
              ClipProp.x,
              ClipProp.y,
            ].any((p) => clip.prop(p).moves))
      CommandCall('clip_set', {
        'timelineId': timeline.id,
        'clipId': clip.id,
        'scale': cover ? coverScale(clip, media, timeline) : 1,
        'x': 0,
        'y': 0,
      }),
];

/// The name of an exported file, without what files cannot have in it.
String exportName(Project project, Timeline timeline) =>
    '${project.name} - ${timeline.name}'.replaceAll(
      RegExp(r'[\\/:*?"<>|]'),
      '_',
    );
