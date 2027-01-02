import 'dart:math';

import 'animation.dart';
import 'area.dart';
import 'drawing.dart';
import 'fonts.dart';
import 'grade.dart';
import 'look_part.dart';
import 'mask.dart';
import 'model.dart';
import 'retime.dart';
import 'text.dart';
import 'time.dart';

/// A request to run one command, as sent by the UI or an AI tool.
class CommandCall {
  const CommandCall(this.name, [this.args = const {}]);
  final String name;
  final Map<String, Object?> args;
}

enum ParamType {
  string,
  integer,
  number,
  boolean,

  /// A list of [number, number].
  pairs,
  numbers,

  /// A list of [Stroke]s in parts of the frame.
  strokes,
}

class Param {
  const Param(this.type, this.description, {this.required = true, this.oneOf});
  final ParamType type;
  final String description;
  final bool required;
  final List<String>? oneOf;
}

typedef _Run = Project Function(Project p, _Args a, String Function() newId);

/// A command's description. The AI tool list is generated from these.
class CommandSpec {
  const CommandSpec._(this.name, this.description, this.params, this._run);
  final String name;
  final String description;
  final Map<String, Param> params;
  final _Run _run;

  Map<String, Object?> get jsonSchema => {
    'type': 'object',
    'additionalProperties': false,
    'properties': {
      for (final MapEntry(:key, :value) in params.entries)
        key: {
          if (value.type == ParamType.pairs) ...{
            'type': 'array',
            'items': {
              'type': 'array',
              'minItems': 2,
              'maxItems': 2,
              'items': {'type': 'number'},
            },
          } else if (value.type == ParamType.numbers) ...{
            'type': 'array',
            'items': {'type': 'number'},
          } else if (value.type == ParamType.strokes) ...{
            'type': 'array',
            'minItems': 1,
            'items': Stroke.jsonSchema,
          } else
            'type': value.type.name,
          'description': value.description,
          if (value.oneOf != null) 'enum': value.oneOf,
        },
    },
    'required': [
      for (final e in params.entries)
        if (e.value.required) e.key,
    ],
  };
}

final _random = Random.secure();

String randomId() =>
    [for (var i = 0; i < 12; i++) _random.nextInt(36).toRadixString(36)].join();

Project runCommand(Project project, CommandCall call, String Function() newId) {
  final spec = commandSpecs[call.name];
  if (spec == null) throw EditException('Unknown command "${call.name}"');
  final args = _Args(spec, call.args);
  final result = spec._run(project, args, newId);
  if (!spec.params.containsKey('linked') || !args.flag('linked')) return result;
  final id =
      (spec.params.containsKey('toTimelineId')
          ? args.opt<String>('toTimelineId')
          : null) ??
      args.str('timelineId');
  return result.copyWith(
    timelines: [
      for (final t in result.timelines)
        t.id == id ? _followMain(project.timelineById(id), t) : t,
    ],
  );
}

class _Args {
  _Args(this._spec, this._values) {
    for (final key in _values.keys) {
      if (!_spec.params.containsKey(key)) {
        throw EditException('${_spec.name}: unknown argument "$key"');
      }
    }
    for (final MapEntry(:key, value: param) in _spec.params.entries) {
      final value = _values[key];
      if (value == null) {
        if (param.required) {
          throw EditException('${_spec.name}: missing "$key"');
        }
        continue;
      }
      final ok = switch (param.type) {
        ParamType.string => value is String,
        ParamType.integer => value is int,
        ParamType.number => value is num && value.isFinite,
        ParamType.boolean => value is bool,
        ParamType.pairs =>
          value is List &&
              value.every(
                (v) =>
                    v is List &&
                    v.length == 2 &&
                    v.every((n) => n is num && n.isFinite),
              ),
        ParamType.strokes => value is List && value.every((s) => s is Map),
        ParamType.numbers =>
          value is List && value.every((n) => n is num && n.isFinite),
      };
      if (!ok || (param.oneOf != null && !param.oneOf!.contains(value))) {
        throw EditException('${_spec.name}: invalid "$key"');
      }
    }
  }

  final CommandSpec _spec;
  final Map<String, Object?> _values;

  String str(String key) => _values[key] as String;
  int integer(String key) => _values[key] as int;
  T? opt<T>(String key) => _values[key] as T?;
  bool flag(String key) => _values[key] as bool? ?? false;

  String name(String key) {
    final text = str(key).trim();
    if (text.isEmpty) throw EditException('${_spec.name}: "$key" is empty');
    return text;
  }

  FrameRate? frameRate(String key) {
    final text = opt<String>(key);
    if (text == null) return null;
    try {
      return FrameRate.parse(text);
    } on FormatException {
      throw EditException(
        'Unsupported frame rate "$text". Use one of '
        '${FrameRate.supported.join(', ')}',
      );
    }
  }
}

const _timelineId = Param(ParamType.string, 'Timeline id');
const _trackId = Param(ParamType.string, 'Track id');
const _clipId = Param(ParamType.string, 'Clip id');
final _markedClip = _optional(
  ParamType.string,
  'For a marker of this clip, which stays on its moment of the footage when '
  'the clip is moved or trimmed. Leave out for one of the timeline',
);
final _areaId = _optional(
  ParamType.string,
  "Change only this area of the clip, from area_set, instead of all of it",
);
final _objectId = _optional(
  ParamType.string,
  'Only for object: the id that object_find gave',
);
const _ripple = Param(
  ParamType.boolean,
  'Shift later clips on the same track to keep their spacing',
  required: false,
);

final _property = Param(
  ParamType.string,
  'Property to animate',
  oneOf: [for (final p in ClipProp.values) p.name],
);

const _linked = Param(
  ParamType.boolean,
  'Keep clips on other tracks above the same moment of the main (first '
  'video) track. Locked tracks stay',
  required: false,
);

Param _optional(ParamType type, String description, {List<String>? oneOf}) =>
    Param(type, description, required: false, oneOf: oneOf);

/// Every way a project can be changed. Positions and lengths are in frames
/// of the timeline being edited.
final Map<String, CommandSpec> commandSpecs = {
  for (final spec in _specs) spec.name: spec,
};

final _specs = <CommandSpec>[
  CommandSpec._('project_rename', 'Rename the project', {
    'name': const Param(ParamType.string, 'New name'),
  }, (p, a, _) => p.copyWith(name: a.name('name'))),

  CommandSpec._('media_add', 'Add a file to the media pool', {
    'kind': Param(
      ParamType.string,
      'Media type',
      oneOf: [
        for (final k in MediaKind.values)
          if (k.isFile) k.name,
      ],
    ),
    'path': const Param(ParamType.string, 'Path of the original file'),
    'name': const Param(ParamType.string, 'Display name'),
    'durationTicks': _optional(
      ParamType.integer,
      'Length in ticks ($ticksPerSecond per second). Omit for images',
    ),
    'width': _optional(ParamType.integer, 'Width in pixels'),
    'height': _optional(ParamType.integer, 'Height in pixels'),
    'hasAudio': _optional(ParamType.boolean, 'Whether it contains sound'),
    'isHdr': _optional(ParamType.boolean, 'Whether it is HDR video'),
    'sourceUrl': _optional(ParamType.string, 'Web page it came from'),
    'sourceAuthor': _optional(ParamType.string, 'Original author or channel'),
  }, _mediaAdd),

  CommandSpec._(
    'lut_add',
    'Add a .cube colour table to the project',
    {
      'path': const Param(ParamType.string, 'Path on the phone'),
      'name': const Param(ParamType.string, 'Display name'),
    },
    (p, a, newId) {
      return p.copyWith(
        luts: [
          ...p.luts,
          ResourceItem(id: newId(), name: a.name('name'), path: a.name('path')),
        ],
      );
    },
  ),

  CommandSpec._(
    'media_set_log',
    'Say how a camera recorded a flat, grey-looking file, so that all its '
        'clips get normal colours. Not for normal or HDR video',
    {
      'mediaId': const Param(ParamType.string, 'Media id'),
      'log': _optional(
        ParamType.string,
        'Leave out for normal video',
        oneOf: [for (final l in CameraLog.values) l.name],
      ),
    },
    (p, a, _) {
      final media = p.mediaById(a.str('mediaId'));
      if (!media.kind.isFile || media.kind == MediaKind.audio) {
        throw const EditException('It has no picture from a camera');
      }
      final log = a.opt<String>('log');
      final next = media.withLog(
        log == null ? null : CameraLog.values.byName(log),
      );
      return p.copyWith(
        media: [for (final m in p.media) m.id == media.id ? next : m],
      );
    },
  ),

  CommandSpec._(
    'media_set_beats',
    "Remember where the music's beats are",
    {
      'mediaId': const Param(ParamType.string, 'Media id'),
      'seconds': const Param(ParamType.numbers, 'Moments of the media'),
    },
    (p, a, _) {
      final media = p.mediaById(a.str('mediaId'));
      if (!media.hasAudio || !media.kind.isFile) {
        throw const EditException('It has no sound of its own');
      }
      final beats = {
        for (final s in a.opt<List<Object?>>('seconds')!)
          if (((s! as num) * ticksPerSecond).round() case final at
              when at >= 0 && at < media.duration)
            at,
      }.toList()..sort();
      return p.copyWith(
        media: [for (final m in p.media) m == media ? m.withBeats(beats) : m],
      );
    },
  ),

  CommandSpec._(
    'font_add',
    'Add a font file to the project',
    {
      'path': const Param(ParamType.string, 'Path on the phone'),
      'name': const Param(ParamType.string, 'Display name'),
    },
    (p, a, newId) => p.copyWith(
      fonts: [
        ...p.fonts,
        ResourceItem(id: newId(), name: a.name('name'), path: a.name('path')),
      ],
    ),
  ),

  CommandSpec._(
    'finding_add',
    'Remember where something is in a file, or how near everything is',
    {
      'kind': Param(
        ParamType.string,
        'What was found',
        oneOf: [for (final k in FindingKind.values) k.name],
      ),
      'mediaId': const Param(ParamType.string, 'Media id'),
      'path': const Param(ParamType.string, 'Path on the phone'),
      'name': const Param(ParamType.string, 'Display name'),
      'fromTicks': const Param(ParamType.integer, 'Start of the known part'),
      'toTicks': const Param(ParamType.integer, 'End of the known part'),
    },
    (p, a, newId) => p.copyWith(
      findings: [
        ...p.findings,
        Finding(
          id: newId(),
          kind: FindingKind.values.byName(a.str('kind')),
          mediaId: a.str('mediaId'),
          name: a.name('name'),
          path: a.name('path'),
          from: a.integer('fromTicks'),
          to: a.integer('toTicks'),
        ),
      ],
    ),
  ),

  CommandSpec._(
    'clip_use_media',
    'Show an improved version of the same footage in a clip. Its place, '
        'length and looks stay',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'mediaId': const Param(ParamType.string, 'The improved file'),
      'offsetTicks': _optional(
        ParamType.integer,
        'The moment of the old file at which the new one starts. Default 0',
      ),
    },
    _clipUseMedia,
  ),

  CommandSpec._(
    'clip_split_audio',
    'Play the parts of a sound, such as speech and music, as clips of their '
        'own instead of the sound of a clip',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'speechId': const Param(ParamType.string, 'The sound with the speech'),
      'musicId': const Param(ParamType.string, 'The sound with the music'),
      'effectsId': const Param(ParamType.string, 'The sound with the rest'),
      'offsetTicks': _optional(
        ParamType.integer,
        'The moment of the old file at which the parts start. Default 0',
      ),
    },
    _clipSplitAudio,
  ),

  CommandSpec._('media_remove', 'Remove unused media. Keeps the file', {
    'mediaId': const Param(ParamType.string, 'Media id'),
  }, _mediaRemove),

  CommandSpec._(
    'timeline_create',
    'Create an empty timeline with one video and one audio track',
    {
      'name': const Param(ParamType.string, 'Timeline name'),
      'width': const Param(ParamType.integer, 'Width in pixels, even'),
      'height': const Param(ParamType.integer, 'Height in pixels, even'),
      'frameRate': const Param(ParamType.string, 'Such as 30/1 or 30000/1001'),
    },
    (p, a, newId) => p.copyWith(
      timelines: [
        ...p.timelines,
        Timeline(
          id: newId(),
          name: a.name('name'),
          width: a.integer('width'),
          height: a.integer('height'),
          frameRate: a.frameRate('frameRate')!,
          tracks: [
            Track(id: newId(), kind: TrackKind.video),
            Track(id: newId(), kind: TrackKind.audio),
          ],
        ),
      ],
    ),
  ),

  CommandSpec._(
    'timeline_clone',
    'Copy a timeline. The copy shares media but can be edited separately',
    {
      'timelineId': _timelineId,
      'name': _optional(ParamType.string, 'Name of the copy'),
    },
    _timelineClone,
  ),

  CommandSpec._('timeline_rename', 'Rename a timeline', {
    'timelineId': _timelineId,
    'name': const Param(ParamType.string, 'New name'),
  }, (p, a, _) => _onTimeline(p, a, (t) => t.copyWith(name: a.name('name')))),

  CommandSpec._(
    'timeline_delete',
    'Delete a timeline',
    {'timelineId': _timelineId},
    (p, a, _) {
      final target = p.timelineById(a.str('timelineId'));
      for (final t in p.timelines) {
        if (t != target && p.contains(t.id, target.id)) {
          throw EditException('"${target.name}" is used in "${t.name}"');
        }
      }
      return p.copyWith(
        timelines: [
          for (final t in p.timelines)
            if (t != target) t,
        ],
      );
    },
  ),

  CommandSpec._(
    'timeline_reorder',
    'Move a timeline to another tab position',
    {
      'timelineId': _timelineId,
      'index': const Param(ParamType.integer, 'New position, from 0'),
    },
    (p, a, _) {
      final target = p.timelineById(a.str('timelineId'));
      final rest = [...p.timelines]..remove(target);
      return p.copyWith(
        timelines: rest
          ..insert(a.integer('index').clamp(0, rest.length), target),
      );
    },
  ),

  CommandSpec._('timeline_set_format', 'Change size, frame rate or HDR', {
    'timelineId': _timelineId,
    'width': _optional(ParamType.integer, 'Width in pixels, even'),
    'height': _optional(ParamType.integer, 'Height in pixels, even'),
    'frameRate': _optional(ParamType.string, 'Such as 30/1 or 30000/1001'),
    'hdr': _optional(
      ParamType.boolean,
      'Made for HDR screens. Normal video then becomes less bright than HDR',
    ),
  }, _timelineSetFormat),

  CommandSpec._(
    'track_add',
    'Add a track on top of the existing ones',
    {
      'timelineId': _timelineId,
      'kind': Param(
        ParamType.string,
        'Track type',
        oneOf: [for (final k in TrackKind.values) k.name],
      ),
    },
    (p, a, newId) => _onTimeline(
      p,
      a,
      (t) => t.copyWith(
        tracks: [
          ...t.tracks,
          Track(id: newId(), kind: TrackKind.values.byName(a.str('kind'))),
        ],
      ),
    ),
  ),

  CommandSpec._(
    'track_delete',
    'Delete a track and its clips',
    {'timelineId': _timelineId, 'trackId': _trackId},
    (p, a, _) => _onTimeline(p, a, (t) {
      final track = _unlocked(_track(t, a.str('trackId')));
      return t.copyWith(tracks: [...t.tracks]..remove(track));
    }),
  ),

  CommandSpec._(
    'track_move',
    'Put a track above or below others of its kind. The main track stays',
    {
      'timelineId': _timelineId,
      'trackId': _trackId,
      'index': const Param(
        ParamType.integer,
        'New place among the tracks of its kind, from 0. Video tracks count '
        'from the main track, which is 0, up to the top layer',
      ),
    },
    _trackMove,
  ),

  CommandSpec._(
    'track_set',
    'Mute, lock or hide a track',
    {
      'timelineId': _timelineId,
      'trackId': _trackId,
      'muted': _optional(ParamType.boolean, 'Silence the track'),
      'locked': _optional(ParamType.boolean, 'Prevent edits to the track'),
      'hidden': _optional(ParamType.boolean, 'Hide the track\'s picture'),
    },
    (p, a, _) => _onTimeline(
      p,
      a,
      (t) => _replaceTrack(
        t,
        _track(t, a.str('trackId')).copyWith(
          muted: a.opt('muted'),
          locked: a.opt('locked'),
          hidden: a.opt('hidden'),
        ),
      ),
    ),
  ),

  CommandSpec._('clip_add', 'Place media on a track', {
    'timelineId': _timelineId,
    'trackId': _trackId,
    'mediaId': const Param(
      ParamType.string,
      'Media id, or the id of another timeline to show it like a video',
    ),
    'startFrame': _optional(ParamType.integer, 'Position. Default: track end'),
    'durationFrames': _optional(
      ParamType.integer,
      'Length. Default: rest of the media, or 3 seconds for an image',
    ),
    'sourceInFrame': _optional(
      ParamType.integer,
      'Where to start in the media',
    ),
  }, _clipAdd),

  CommandSpec._('clip_split', 'Cut a clip in two', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'atFrame': const Param(ParamType.integer, 'Timeline position of the cut'),
  }, _clipSplit),

  CommandSpec._('clip_cut_out', 'Remove parts from inside a clip', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'parts': const Param(
      ParamType.pairs,
      'The parts to remove, as [start frame, end frame] on the timeline',
    ),
    'ripple': _optional(
      ParamType.boolean,
      'Close the gaps, also for later clips on the same track',
    ),
    'linked': _linked,
  }, _clipCutOut),

  CommandSpec._('clip_trim', 'Move the start or end of a clip', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'startFrame': _optional(ParamType.integer, 'New timeline start'),
    'endFrame': _optional(ParamType.integer, 'New timeline end'),
    'ripple': _ripple,
    'linked': _linked,
  }, _clipTrim),

  CommandSpec._(
    'clip_slip',
    'Show another part of the media in place',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'sourceInFrame': const Param(ParamType.integer, 'New start in the media'),
    },
    (p, a, _) => _onClip(
      p,
      a,
      (t, track, clip) => [
        clip.copyWith(
          sourceIn: t.frameRate.toTicks(a.integer('sourceInFrame')),
        ),
      ],
    ),
  ),

  CommandSpec._(
    'clip_roll',
    'Move the cut between a clip and the one before it. Nothing else moves',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'frames': const Param(ParamType.integer, 'Negative is earlier'),
    },
    (p, a, _) => _betweenNeighbours(p, a, slide: false),
  ),

  CommandSpec._(
    'clip_slide',
    'Move a clip between its neighbours, which get longer and shorter',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'frames': const Param(ParamType.integer, 'Negative is earlier'),
    },
    (p, a, _) => _betweenNeighbours(p, a, slide: true),
  ),

  CommandSpec._('text_add', 'Show words above the picture', {
    'timelineId': _timelineId,
    'startFrame': const Param(ParamType.integer, 'Timeline position'),
    'durationFrames': _optional(ParamType.integer, 'Default 3 seconds'),
    'trackId': _optional(
      ParamType.string,
      'Default: the top video track with room, or a new one',
    ),
    'text': const Param(ParamType.string, 'Can have several lines'),
    ..._textStyle,
  }, _textAdd),

  CommandSpec._(
    'text_set',
    'Change words or their style. Place them with clip_set',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'text': _optional(ParamType.string, 'New words'),
      ..._textStyle,
    },
    _textSet,
  ),

  CommandSpec._('drawing_add', 'Draw lines or shapes above the picture', {
    'timelineId': _timelineId,
    'startFrame': const Param(ParamType.integer, 'Timeline position'),
    'durationFrames': _optional(ParamType.integer, 'Default 3 seconds'),
    'strokes': const Param(ParamType.strokes, 'What to draw, in order'),
  }, _drawingAdd),

  CommandSpec._('drawing_set', 'Change the look of a whole drawing', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'color': _optional(ParamType.string, '#RRGGBB'),
    'width': _optional(
      ParamType.number,
      "Thickness in parts of the frame's height",
    ),
  }, _drawingSet),

  CommandSpec._(
    'adjustment_add',
    'Add a colour layer: its grade and effects change everything below it',
    {
      'timelineId': _timelineId,
      'startFrame': const Param(ParamType.integer, 'Timeline position'),
      'durationFrames': _optional(ParamType.integer, 'Default 3 seconds'),
    },
    (p, a, newId) => _addAbove(p, a, newId, (id, start, length) {
      return Clip(
        id: id,
        mediaId: 'adjustment',
        start: start,
        duration: length,
      );
    }),
  ),

  CommandSpec._('grade_set', "Change a clip's basic colour controls", {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'areaId': _areaId,
    for (final p in GradeProp.values)
      p.name: _optional(
        ParamType.number,
        '${p.description}. ${p.min} to ${p.max}, 0 is unchanged',
      ),
    'strength': _optional(
      ParamType.number,
      'How much of the whole grade shows, 0 to 1',
    ),
  }, _gradeSet),

  CommandSpec._('grade_set_hsl', 'Change only the colours near one hue', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'areaId': _areaId,
    'band': Param(
      ParamType.string,
      'Which colours',
      oneOf: [for (final b in HueBand.values) b.name],
    ),
    'hue': _optional(
      ParamType.number,
      '-1 to 1: towards the previous or next band',
    ),
    'saturation': _optional(ParamType.number, '-1 to 1'),
    'luminance': _optional(ParamType.number, '-1 to 1'),
  }, _gradeSetHsl),

  CommandSpec._('grade_set_wheel', 'Set a colour wheel', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'areaId': _areaId,
    'wheel': Param(
      ParamType.string,
      [for (final w in Wheel.values) '${w.name}: ${w.description}'].join('; '),
      oneOf: [for (final w in Wheel.values) w.name],
    ),
    for (final channel in ['red', 'green', 'blue'])
      channel: const Param(ParamType.number, '-1 to 1, 0 is unchanged'),
  }, _gradeSetWheel),

  CommandSpec._('grade_set_curve', 'Set a tone curve', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'areaId': _areaId,
    'channel': Param(
      ParamType.string,
      'Master changes all three',
      oneOf: [for (final c in CurveChannel.values) c.name],
    ),
    'points': const Param(
      ParamType.pairs,
      'Two or more of [input, output] from 0 to 1, or none to remove it',
    ),
  }, _gradeSetCurve),

  CommandSpec._('grade_set_lut', "Use one of the project's colour tables", {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'areaId': _areaId,
    'lutId': _optional(ParamType.string, 'Leave out to remove it'),
    'strength': _optional(ParamType.number, '0 to 1. Default 1'),
    'first': _optional(
      ParamType.boolean,
      'Before all other changes, for log footage. Default false: after them',
    ),
  }, _gradeSetLut),

  CommandSpec._(
    'grade_set_range',
    "Limit a clip's grade to some colours, such as skin or sky. For a second "
        'grade over the first, use this on an area of the clip',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'areaId': _areaId,
      'hue': _optional(
        ParamType.number,
        'Middle, 0 to 360: 0 red, 25 skin, 120 green, 210 sky',
      ),
      'hueWidth': _optional(
        ParamType.number,
        'Degrees to each side, 1 to 180. 180, the default, is every hue',
      ),
      'saturationFrom': _optional(
        ParamType.number,
        'Leaves out weaker colours, 0 to 1. Default 0',
      ),
      'lightFrom': _optional(ParamType.number, '0 to 1. Default 0'),
      'lightTo': _optional(ParamType.number, '0 to 1. Default 1'),
      'softness': _optional(
        ParamType.number,
        'How gradually it ends, 0 to 1. Default 0.3',
      ),
      'invert': _optional(ParamType.boolean, 'Everything but these colours'),
      'remove': _optional(ParamType.boolean, 'Grade all colours again'),
    },
    (p, a, _) => _onGrade(
      p,
      a,
      (grade) => grade.withRange(
        a.opt<bool>('remove') ?? false
            ? null
            : ColorRange.fromJson({
                for (final key in const ColorRange().toJson().keys)
                  key: a.opt<Object>(key),
              }, grade.range ?? const ColorRange()),
      ),
    ),
  ),

  CommandSpec._('grade_copy', "Give other clips this clip's whole grade", {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'toClipId': _optional(
      ParamType.string,
      'Leave out for every picture clip of the timeline',
    ),
  }, _gradeCopy),

  CommandSpec._(
    'clip_paste_look',
    'Give a clip the adjustments of another one, also from another timeline. '
        'Choose which, or leave all out for everything. They replace what the '
        'clip had. What does not fit it is left out, such as colours on a '
        'sound, or an object that is only in the other footage',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'fromClipId': const Param(ParamType.string, 'The clip to be like'),
      'fromTimelineId': _optional(ParamType.string, 'Default: same timeline'),
      for (final part in LookPart.values)
        part.name: _optional(ParamType.boolean, part.about),
    },
    _clipPasteLook,
  ),

  CommandSpec._('grade_reset', 'Remove all colour changes from a clip', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'areaId': _areaId,
  }, (p, a, _) => _onGrade(p, a, (_) => Grade.none)),

  CommandSpec._('marker_set', 'Add a marker, or change one', {
    'timelineId': _timelineId,
    'clipId': _markedClip,
    'markerId': _optional(ParamType.string, 'Leave out for a new marker'),
    'atFrame': _optional(ParamType.integer, 'Timeline position'),
    'name': _optional(ParamType.string, 'Text shown with it'),
    'color': Param(
      ParamType.string,
      'Default yellow',
      required: false,
      oneOf: [for (final c in MarkerColor.values) c.name],
    ),
  }, _markerSet),

  CommandSpec._('marker_delete', 'Delete a marker', {
    'timelineId': _timelineId,
    'clipId': _markedClip,
    'markerId': const Param(ParamType.string, 'Which marker'),
  }, _markerDelete),

  CommandSpec._('clip_move', 'Move a clip in time or to another track', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'startFrame': const Param(ParamType.integer, 'New position'),
    'trackId': _optional(ParamType.string, 'Destination track'),
    'newTrack': _optional(
      ParamType.boolean,
      'Put it on a new track of the same kind instead, on top of the others',
    ),
    'insert': _optional(
      ParamType.boolean,
      'Shift clips from that position on to make room, as on the main track',
    ),
    'ripple': _optional(
      ParamType.boolean,
      'Close the gap that it leaves on its old track',
    ),
    'linked': _linked,
  }, _clipMove),

  CommandSpec._(
    'clip_reorder',
    'Move a clip to another place in its track and close all gaps',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'index': const Param(ParamType.integer, 'New position, from 0'),
      'linked': _linked,
    },
    _clipReorder,
  ),

  CommandSpec._(
    'clip_duplicate',
    'Copy a clip right after itself and shift later clips',
    {'timelineId': _timelineId, 'clipId': _clipId, 'linked': _linked},
    _clipDuplicate,
  ),

  CommandSpec._(
    'clip_copy',
    'Copy a clip to any track, also in another timeline',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'toTimelineId': _optional(ParamType.string, 'Default: same timeline'),
      'toTrackId': const Param(ParamType.string, 'Destination track'),
      'startFrame': const Param(ParamType.integer, 'Position of the copy'),
      'insert': _optional(
        ParamType.boolean,
        'Shift clips from that position on to make room',
      ),
      'linked': _linked,
    },
    _clipCopy,
  ),

  CommandSpec._('clip_delete', 'Delete a clip', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'ripple': _ripple,
    'linked': _linked,
  }, (p, a, _) => _onClip(p, a, (t, track, clip) => const [])),

  CommandSpec._('clip_set_speed', 'Change speed and adjust the length', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'percent': const Param(ParamType.integer, '100 is normal, 50 is half'),
    'ripple': _ripple,
    'linked': _linked,
  }, _clipSetSpeed),

  CommandSpec._(
    'clip_set_speed_curve',
    'Vary the speed within a clip. It keeps its footage and changes length',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'points': const Param(
        ParamType.pairs,
        'Two or more of [position, speed]: position from 0 to 100 percent of '
        'the clip\'s footage, speed in percent. It changes evenly in between',
      ),
      'ripple': _ripple,
      'linked': _linked,
    },
    _clipSpeedCurve,
  ),

  CommandSpec._('clip_reverse', 'Play a clip backwards, or forwards again', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'reversed': const Param(ParamType.boolean, 'True for backwards'),
  }, _clipReverse),

  CommandSpec._(
    'clip_freeze',
    'Hold the picture at a moment, then go on. Later clips shift',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'atFrame': const Param(ParamType.integer, 'Timeline position'),
      'durationFrames': _optional(
        ParamType.integer,
        'How long to hold. Default 2 seconds',
      ),
      'linked': _linked,
    },
    _clipFreeze,
  ),

  CommandSpec._(
    'clip_extract_audio',
    "Put a video clip's sound on an audio track and silence the video clip",
    {'timelineId': _timelineId, 'clipId': _clipId},
    _clipExtractAudio,
  ),

  CommandSpec._('clip_set', 'Change how a clip looks or sounds', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    for (final p in ClipProp.values)
      p.name: _optional(
        ParamType.number,
        '${p.description}. ${p.min} to ${p.max}. Replaces its keyframes',
      ),
    for (final side in ['Left', 'Top', 'Right', 'Bottom'])
      'crop$side': _optional(
        ParamType.number,
        'Part cut off this side, 0 to 1. The rest is fitted to the frame',
      ),
    'flipX': _optional(ParamType.boolean, 'Mirror left and right'),
    'flipY': _optional(ParamType.boolean, 'Mirror top and bottom'),
    'blend': _optional(
      ParamType.string,
      'How it mixes with the layers below',
      oneOf: [for (final b in Blend.values) b.name],
    ),
    'pitchFollowsSpeed': _optional(
      ParamType.boolean,
      'Fast sounds high and slow sounds low. Normally voices stay natural',
    ),
    'smooth': _optional(
      ParamType.boolean,
      'Smooth slow motion: makes pictures between those of the footage where '
      'it is played slower than it was recorded. Only for videos',
    ),
    'fadeInFrames': _optional(ParamType.integer, 'Fade-in of the sound'),
    'fadeOutFrames': _optional(ParamType.integer, 'Fade-out of the sound'),
  }, _clipSet),

  CommandSpec._(
    'mask_set',
    'Show only a part of a clip. On a colour layer, only that part is graded. '
        'Place it with the mask properties of clip_set or keyframe_set',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'shape': Param(
        ParamType.string,
        'line shows what is above it, band what is between two lines, free '
        'what is inside of points, object something from object_find',
        oneOf: [
          'none',
          for (final s in MaskShape.values)
            if (s != MaskShape.people) s.name,
        ],
      ),
      'points': _optional(
        ParamType.pairs,
        'Only for free: the corners [x, y] of the shape, in order, as parts '
        "of the clip's own picture from its top left. Sets the place and "
        'size of the mask too',
      ),
      'inverted': _optional(
        ParamType.boolean,
        'Show the outside instead. Default as before',
      ),
      'objectId': _objectId,
    },
    _maskSet,
  ),

  CommandSpec._(
    'area_set',
    'Choose a part of a clip for colours and effects of its own, on top of '
        "the clip's, or change that choice. The rest of the picture stays. "
        'Then grade it with the grade commands and its areaId. It moves with '
        'the clip, and keyframe_set can make it follow something. A new area '
        'has a slightly soft edge',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'areaId': _optional(ParamType.string, 'Leave out for a new area'),
      'shape': _optional(
        ParamType.string,
        'Needed for a new area. people finds them in every frame; line is all '
        'above it, band what is between two lines, free what is inside of '
        'points, object something from object_find',
        oneOf: [for (final s in MaskShape.values) s.name],
      ),
      'points': _optional(
        ParamType.pairs,
        'Only for free: the corners [x, y] of the shape, in order, as parts '
        "of the clip's own picture from its top left. Sets the place and "
        'size too',
      ),
      'inverted': _optional(
        ParamType.boolean,
        'All but this part, such as the background behind people. Default as '
        'before',
      ),
      'objectId': _objectId,
      for (final p in ClipProp.values)
        if (Area.has(p))
          p.name: _optional(
            ParamType.number,
            '${p.description}. ${p.min} to ${p.max}. Replaces its keyframes',
          ),
    },
    _areaSet,
  ),

  CommandSpec._(
    'area_delete',
    'Remove an area and its changes',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'areaId': const Param(ParamType.string, 'Area id'),
    },
    (p, a, _) => _onClip(p, a, (t, track, clip) {
      final area = _area(clip, a.str('areaId'));
      return [
        clip.copyWith(areas: [...clip.areas]..remove(area)),
      ];
    }),
  ),

  CommandSpec._(
    'key_set',
    'Make one colour of a clip see-through, such as a green screen',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'color': _optional(
        ParamType.string,
        '#RRGGBB of the screen as recorded, or none. Default #00B140',
      ),
      'strength': _optional(
        ParamType.number,
        'How different a colour may be and still disappear, 0 to 1. '
        'Default 0.5',
      ),
      'edge': _optional(
        ParamType.number,
        'How gradually close colours disappear, 0 to 1. Default 0.3',
      ),
      'spill': _optional(
        ParamType.number,
        "How much of the screen's reflection is removed, 0 to 1. Default 0.5",
      ),
    },
    _keySet,
  ),

  CommandSpec._(
    'clip_only_people',
    'Cut the people out of a clip: everything else becomes see-through, so '
        'that the tracks below show, for example another place or words behind '
        'a person',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'on': const Param(ParamType.boolean, 'False shows everything again'),
      'peopleId': _optional(
        ParamType.string,
        'Finer edges, from people_find. Leave out for the quick way',
      ),
    },
    (p, a, _) => _onClip(
      p,
      a,
      (t, track, clip) => [
        clip.copyWith(
          onlyPeople: a.flag('on'),
          peopleId: () => a.flag('on') ? a.opt<String>('peopleId') : null,
        ),
      ],
    ),
  ),

  CommandSpec._(
    'clip_set_depth',
    'Say how near everything in a clip is, so that focusBlur and focusAt of '
        'clip_set and keyframe_set can blur the rest. find_depth does it too',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'depthId': _optional(ParamType.string, 'Leave out for a sharp picture'),
    },
    (p, a, _) => _onClip(
      p,
      a,
      (t, track, clip) => [
        clip.copyWith(depthId: () => a.opt<String>('depthId')),
      ],
    ),
  ),

  CommandSpec._(
    'clip_steady',
    'Change how calm the camera of a clip is, once clip_stabilise found how '
        'it moved',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'cameraId': _optional(
        ParamType.string,
        'How the camera moved. Default: what the clip uses already',
      ),
      'strength': _optional(
        ParamType.number,
        '0 takes out only fast shaking, 1 makes every movement slow. '
        'Default 0.5',
      ),
      'still': _optional(
        ParamType.boolean,
        'As from a tripod. Only for a camera that stayed in one place',
      ),
      'off': _optional(ParamType.boolean, 'Show the clip as filmed again'),
    },
    (p, a, _) => _onClip(p, a, (t, track, clip) {
      if (a.flag('off')) return [clip.copyWith(steady: () => null)];
      final old = clip.steady;
      final camera = a.opt<String>('cameraId') ?? old?.cameraId;
      if (camera == null) {
        throw const EditException(
          'It is not known how the camera of this clip moved. Use '
          'clip_stabilise first',
        );
      }
      return [
        clip.copyWith(
          steady: () => Steady(
            camera,
            strength:
                a.opt<num>('strength')?.toDouble() ?? old?.strength ?? 0.5,
            still: a.opt<bool>('still') ?? old?.still ?? false,
          ),
        ),
      ];
    }),
  ),

  CommandSpec._(
    'transition_set',
    'Set how a clip takes over from the one before it. Timing stays the same',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'kind': Param(
        ParamType.string,
        'black and white fade out and in; none removes it. dissolve, slide and '
        'wipe suit nearly everything. whip, zoomIn, zoomOut, spin, flash and '
        'glitch are loud: use few, about 0.4 seconds long, on a beat. slide, '
        'whip and wipe go to the left unless the name says otherwise',
        oneOf: ['none', for (final k in TransitionKind.values) k.name],
      ),
      'durationFrames': _optional(
        ParamType.integer,
        'Whole length, half on each side of the cut. Default half a second',
      ),
    },
    _transitionSet,
  ),

  CommandSpec._(
    'clip_set_edges',
    'Set how a clip appears from nothing and how it leaves, within its own '
        'time. For the first and last clip, for clips with a gap beside them '
        'and for clips on upper tracks. Between two clips that touch, use '
        'transition_set, which replaces this there. Words have their own '
        'motionIn and motionOut',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      for (final (key, what) in [
        ('intro', 'How it appears'),
        ('outro', 'How it leaves'),
      ]) ...{
        key: _optional(
          ParamType.string,
          '$what. none removes it. dissolve fades',
          oneOf: ['none', for (final k in TransitionKind.edges) k.name],
        ),
        '${key}Frames': _optional(
          ParamType.integer,
          'How long that takes. Default as before, or half a second',
        ),
      },
    },
    _clipSetEdges,
  ),

  CommandSpec._(
    'keyframe_set',
    'Give a property a value at one moment. It moves between keyframes',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'areaId': _areaId,
      'property': _property,
      'atFrame': const Param(ParamType.integer, 'Timeline position'),
      'value': const Param(ParamType.number, 'Value, as in clip_set'),
      'easing': _optional(
        ParamType.string,
        'Movement to the next keyframe. Default linear',
        oneOf: [for (final e in Easing.values) e.name],
      ),
    },
    _keyframeSet,
  ),

  CommandSpec._(
    'keyframe_path',
    'Give a property many values at once. Replaces its keyframes from the '
        'first to the last of these moments. It moves evenly between them',
    {
      'timelineId': _timelineId,
      'clipId': _clipId,
      'areaId': _areaId,
      'property': _property,
      'points': const Param(
        ParamType.pairs,
        '[timeline frame, value] of each keyframe',
      ),
    },
    _keyframePath,
  ),

  CommandSpec._('keyframe_delete', 'Delete the keyframe at a moment', {
    'timelineId': _timelineId,
    'clipId': _clipId,
    'areaId': _areaId,
    'property': _property,
    'atFrame': const Param(ParamType.integer, 'Timeline position'),
  }, _keyframeDelete),
];

Project _mediaAdd(Project p, _Args a, String Function() newId) {
  final kind = MediaKind.values.byName(a.str('kind'));
  final duration = a.opt<int>('durationTicks') ?? 0;
  if (kind != MediaKind.image && duration <= 0) {
    throw const EditException('Video and audio need a length');
  }
  return p.copyWith(
    media: [
      ...p.media,
      MediaItem(
        id: newId(),
        kind: kind,
        path: a.name('path'),
        name: a.name('name'),
        duration: kind == MediaKind.image ? 0 : duration,
        width: a.opt('width') ?? 0,
        height: a.opt('height') ?? 0,
        hasAudio: kind == MediaKind.audio || a.flag('hasAudio'),
        isHdr: a.flag('isHdr'),
        sourceUrl: a.opt('sourceUrl'),
        sourceAuthor: a.opt('sourceAuthor'),
      ),
    ],
  );
}

Project _mediaRemove(Project p, _Args a, String Function() _) {
  final media = p.mediaById(a.str('mediaId'));
  if (!media.kind.isFile) throw const EditException('This is not a file');
  for (final timeline in p.timelines) {
    for (final track in timeline.tracks) {
      if (track.clips.any((c) => c.mediaId == media.id)) {
        throw EditException(
          '"${media.name}" is used in timeline "${timeline.name}"',
        );
      }
    }
  }
  return p.copyWith(
    media: [...p.media]..remove(media),
    findings: [
      for (final f in p.findings)
        if (f.mediaId != media.id) f,
    ],
  );
}

Project _timelineClone(Project p, _Args a, String Function() newId) {
  final source = p.timelineById(a.str('timelineId'));
  final copy = source.copyWith(
    id: newId(),
    name: a.opt<String>('name') == null
        ? '${source.name} copy'
        : a.name('name'),
    tracks: [
      for (final track in source.tracks)
        track.copyWith(
          id: newId(),
          clips: [for (final c in track.clips) c.copyWith(id: newId())],
        ),
    ],
    markers: [for (final m in source.markers) m.copyWith(id: newId())],
  );
  final index = p.timelines.indexOf(source) + 1;
  return p.copyWith(timelines: [...p.timelines]..insert(index, copy));
}

Project _timelineSetFormat(Project p, _Args a, String Function() _) =>
    _onTimeline(p, a, (t) {
      final rate = a.frameRate('frameRate') ?? t.frameRate;
      final resized = t.copyWith(
        width: a.opt('width'),
        height: a.opt('height'),
        frameRate: rate,
        hdr: a.opt('hdr'),
      );
      if (rate == t.frameRate) return resized;
      return resized.copyWith(
        tracks: [
          for (final track in t.tracks)
            track.copyWith(
              clips: [
                for (final c in track.clips)
                  _snapToGrid(c, rate, p.mediaById(c.mediaId)),
              ],
            ),
        ],
      );
    });

/// Moves clip edges to the nearest frame of [rate] without using more source
/// material than exists.
Clip _snapToGrid(Clip clip, FrameRate rate, MediaItem media) {
  final first = rate.nearestFrame(clip.start);
  var last = rate.nearestFrame(clip.end);
  if (last <= first) {
    throw EditException('Clip "${clip.id}" is too short for $rate');
  }
  Clip at(int end) => clip.copyWith(
    start: rate.toTicks(first),
    duration: rate.toTicks(end - first),
  );
  if (!clip.isStill(media) && media.kind != MediaKind.timeline) {
    while (last > first + 1 && at(last).sourceOut > media.duration) {
      last--;
    }
  }
  return at(last);
}

Project _clipAdd(Project p, _Args a, String Function() newId) =>
    _onTimeline(p, a, (t) {
      final track = _unlocked(_track(t, a.str('trackId')));
      final media = p.mediaById(a.str('mediaId'));
      final rate = t.frameRate;
      final sourceIn = rate.toTicks(a.opt<int>('sourceInFrame') ?? 0);
      final frames =
          a.opt<int>('durationFrames') ??
          (!media.kind.plays
              ? rate.nearestFrame(3 * ticksPerSecond)
              : rate.floorFrame(media.duration - sourceIn));
      if (media.kind == MediaKind.timeline && media.duration == 0) {
        throw EditException('"${media.name}" is empty');
      }
      final start = a.opt<int>('startFrame');
      final clip = Clip(
        id: newId(),
        mediaId: media.id,
        start: start == null ? track.end : rate.toTicks(start),
        duration: rate.toTicks(frames),
        sourceIn: sourceIn,
      );
      return _replaceTrack(t, track.copyWith(clips: [...track.clips, clip]));
    });

Project _clipSplit(Project p, _Args a, String Function() newId) =>
    _onClip(p, a, (t, track, clip) {
      final at = t.frameRate.toTicks(a.integer('atFrame'));
      if (at <= clip.start || at >= clip.end) {
        throw const EditException('The cut must be inside the clip');
      }
      return [
        _piece(clip, clip.start, at),
        _piece(clip, at, clip.end, id: newId()),
      ];
    });

/// The part of [clip] between two moments, in place.
Clip _piece(Clip clip, int from, int to, {String? id}) {
  final first = from == clip.start;
  final last = to == clip.end;
  var text = clip.text;
  if (text != null && text.highlight != null && text.wordStarts.isEmpty) {
    // Each part goes on with the words where the whole would be.
    text = text.withWordStarts(
      text.evenStarts(clip.sourceIn, clip.sourceDuration),
    );
  }
  return clip.copyWith(
    id: id,
    start: from,
    duration: to - from,
    sourceIn: clip.sourceAt(from),
    fadeIn: first ? null : 0,
    fadeOut: last ? null : 0,
    // The words must not leave and appear again at a cut.
    text: text?.withMotion(
      motionIn: first ? null : TextMotion.none,
      motionOut: last ? null : TextMotion.none,
    ),
    transition: first ? null : () => null,
    intro: first ? null : () => null,
    outro: last ? null : () => null,
  );
}

Project _clipCutOut(Project p, _Args a, String Function() newId) =>
    _onClip(p, a, (t, track, clip) {
      final parts = [
        for (final part in a.opt<List<Object?>>('parts')!.cast<List>())
          (
            t.frameRate.toTicks((part[0] as num).round()),
            t.frameRate.toTicks((part[1] as num).round()),
          ),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      final kept = <(int, int)>[];
      var from = clip.start;
      for (final (start, end) in parts) {
        if (start > from) kept.add((from, min(start, clip.end)));
        from = max(from, end);
        if (from >= clip.end) break;
      }
      if (from < clip.end) kept.add((from, clip.end));
      if (kept.isEmpty) throw const EditException('Nothing would be left');
      var at = clip.start;
      return [
        for (final (i, (start, end)) in kept.indexed)
          if (_piece(clip, start, end, id: i == 0 ? null : newId())
              case final piece)
            if (a.flag('ripple'))
              piece.copyWith(start: (at += end - start) - (end - start))
            else
              piece,
      ];
    });

Project _clipTrim(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      final start = a.opt<int>('startFrame');
      final end = a.opt<int>('endFrame');
      if (start == null && end == null) {
        throw const EditException('Give a new start, a new end, or both');
      }
      final newStart = start == null ? clip.start : t.frameRate.toTicks(start);
      final newEnd = end == null ? clip.end : t.frameRate.toTicks(end);
      return [
        clip.copyWith(
          // A rippled start trim keeps the clip in place and closes the gap.
          start: a.flag('ripple') ? clip.start : newStart,
          duration: newEnd - newStart,
          sourceIn: clip.sourceAt(newStart),
        ),
      ];
    });

Project _clipMove(Project p, _Args a, String Function() newId) => _onTimeline(
  p,
  a,
  (t) {
    final (from, clip) = _findClip(t, a.str('clipId'));
    _unlocked(from);
    final without = _replaceTrack(
      t,
      from.copyWith(
        clips: [
          for (final c in from.clips)
            if (c != clip)
              a.flag('ripple') && c.start >= clip.end
                  ? c.copyWith(start: c.start - clip.duration)
                  : c,
        ],
      ),
    );
    final start = t.frameRate.toTicks(a.integer('startFrame'));
    if (a.flag('newTrack')) {
      if (a.opt<String>('trackId') != null) {
        throw const EditException('Give a track or ask for a new one');
      }
      return without.copyWith(
        tracks: [
          ...without.tracks,
          Track(
            id: newId(),
            kind: from.kind,
            clips: [clip.copyWith(start: start, transition: () => null)],
          ),
        ],
      );
    }
    final to = _unlocked(_track(without, a.opt<String>('trackId') ?? from.id));
    final shift = a.flag('insert') ? clip.duration : 0;
    return _replaceTrack(
      without,
      to.copyWith(
        clips: [
          for (final c in to.clips)
            c.start >= start ? c.copyWith(start: c.start + shift) : c,
          clip.copyWith(
            start: start,
            // It belonged to the clip before it on the old track.
            transition: to.id == from.id ? null : () => null,
          ),
        ],
      ),
    );
  },
);

Project _trackMove(Project p, _Args a, String Function() _) =>
    _onTimeline(p, a, (t) {
      final track = _track(t, a.str('trackId'));
      final same = [
        for (final x in t.tracks)
          if (x.kind == track.kind) x,
      ];
      final index = a.integer('index').clamp(0, same.length - 1);
      final layers = track.kind == TrackKind.video;
      if (layers && (index == 0) != (track == same.first)) {
        throw const EditException('The main track is always the lowest layer');
      }
      if (layers && index == 0) return t;
      same
        ..remove(track)
        ..insert(index, track);
      final order = same.iterator;
      return t.copyWith(
        tracks: [
          for (final x in t.tracks)
            x.kind == track.kind ? (order..moveNext()).current : x,
        ],
      );
    });

Project _clipReorder(Project p, _Args a, String Function() _) =>
    _onTimeline(p, a, (t) {
      final (track, clip) = _findClip(t, a.str('clipId'));
      _unlocked(track);
      final order = [...track.clips]..remove(clip);
      order.insert(a.integer('index').clamp(0, order.length), clip);
      var start = 0;
      return _replaceTrack(
        t,
        track.copyWith(
          clips: [
            for (final c in order)
              c.copyWith(start: (start += c.duration) - c.duration),
          ],
        ),
      );
    });

Project _clipDuplicate(Project p, _Args a, String Function() newId) =>
    _onTimeline(p, a, (t) {
      final (track, clip) = _findClip(t, a.str('clipId'));
      _unlocked(track);
      return _replaceTrack(
        t,
        track.copyWith(
          clips: [
            for (final c in track.clips)
              if (c.start >= clip.end)
                c.copyWith(start: c.start + clip.duration)
              else
                c,
            clip.copyWith(id: newId(), start: clip.end, transition: () => null),
          ],
        ),
      );
    });

Project _clipCopy(Project p, _Args a, String Function() newId) {
  final (_, source) = _findClip(
    p.timelineById(a.str('timelineId')),
    a.str('clipId'),
  );
  final target = p.timelineById(
    a.opt<String>('toTimelineId') ?? a.str('timelineId'),
  );
  final track = _unlocked(_track(target, a.str('toTrackId')));
  final rate = target.frameRate;
  final start = rate.toTicks(a.integer('startFrame'));
  // The other timeline can have another frame rate.
  final copy = _snapToGrid(
    source.copyWith(id: newId(), start: start, transition: () => null),
    rate,
    p.mediaById(source.mediaId),
  );
  final shift = a.flag('insert') ? copy.duration : 0;
  final changed = _replaceTrack(
    target,
    track.copyWith(
      clips: [
        for (final c in track.clips)
          c.start >= start ? c.copyWith(start: c.start + shift) : c,
        copy,
      ],
    ),
  );
  return p.copyWith(
    timelines: [for (final t in p.timelines) t == target ? changed : t],
  );
}

Project _clipSetSpeed(Project p, _Args a, String Function() _) => _onClip(
  p,
  a,
  (t, track, clip) {
    final percent = a.integer('percent');
    if (percent < 10 || percent > 10000) {
      throw const EditException('Speed must be between 10 and 10000 percent');
    }
    _needsMotion(p, clip);
    final frames = t.frameRate.floorFrame(clip.sourceDuration * 100 ~/ percent);
    return [
      clip.copyWith(
        speedPercent: percent,
        speedCurve: const [],
        duration: t.frameRate.toTicks(max(1, frames)),
      ),
    ];
  },
);

void _needsMotion(Project p, Clip clip) {
  if (clip.isStill(p.mediaById(clip.mediaId))) {
    throw const EditException('A still picture has no speed or direction');
  }
}

Project _clipSpeedCurve(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      _needsMotion(p, clip);
      final points = [...a.opt<List>('points')!.cast<List>()]
        ..sort((x, y) => (x[0] as num).compareTo(y[0] as num));
      if (points.length < 2) {
        throw const EditException('A speed curve needs at least two points');
      }
      if ((points.first[0] as num) < 0 || (points.last[0] as num) > 100) {
        throw const EditException('Positions must be between 0 and 100');
      }
      final length = clip.sourceDuration;
      final curve = [
        for (final point in points)
          SpeedPoint(
            clip.sourceIn + (length * (point[0] as num) / 100).round(),
            (point[1] as num) / 100,
          ),
      ];
      if (curve.any((x) => !(x.speed >= 0.1 && x.speed <= 100))) {
        throw const EditException('Speed must be between 10 and 10000 percent');
      }
      // The same footage, so the clip gets longer or shorter.
      final time = playTime(curve, clip.sourceIn, clip.sourceOut).floor();
      return [
        clip.copyWith(
          speedCurve: curve,
          duration: t.frameRate.toTicks(max(1, t.frameRate.floorFrame(time))),
        ),
      ];
    });

Project _clipReverse(Project p, _Args a, String Function() _) => _onClip(p, a, (
  t,
  track,
  clip,
) {
  _needsMotion(p, clip);
  if (clip.reversed == a.flag('reversed')) return [clip];
  final end = p.mediaById(clip.mediaId).duration;
  Easing swapped(Easing e) => switch (e) {
    Easing.easeIn => Easing.easeOut,
    Easing.easeOut => Easing.easeIn,
    _ => e,
  };
  Map<ClipProp, Animated> mirrored(Map<ClipProp, Animated> props) => {
    for (final MapEntry(:key, :value) in props.entries)
      key: value.moves
          ? Animated.keyed([
              for (final (i, k) in value.keys.indexed)
                Keyframe(
                  end - k.at,
                  k.value,
                  // An easing belongs to the gap, not to the keyframe.
                  i == 0 ? Easing.linear : swapped(value.keys[i - 1].easing),
                ),
            ])
          : value,
  };
  return [
    clip.copyWith(
      reversed: !clip.reversed,
      sourceIn: end - clip.sourceOut,
      speedCurve: [
        for (final s in clip.speedCurve.reversed)
          SpeedPoint(end - s.at, s.speed),
      ],
      props: mirrored(clip.props),
      areas: [for (final x in clip.areas) x.withProps(mirrored(x.props))],
      markers: [
        for (final m in clip.markers)
          // The frame that starts at a marker ends there when played backwards.
          m.copyWith(
            at:
                end -
                clip.sourceAt(clip.ticksAt(m.at) + t.frameRate.ticksPerFrame),
          ),
      ],
    ),
  ];
});

Project _clipFreeze(Project p, _Args a, String Function() newId) => _onTimeline(
  p,
  a,
  (t) {
    final (track, clip) = _findClip(t, a.str('clipId'));
    _unlocked(track);
    _needsMotion(p, clip);
    final at = t.frameRate.toTicks(a.integer('atFrame'));
    if (at < clip.start || at >= clip.end) {
      throw const EditException('That moment is outside the clip');
    }
    final length = t.frameRate.toTicks(
      a.opt<int>('durationFrames') ??
          t.frameRate.nearestFrame(2 * ticksPerSecond),
    );
    // Backwards, a frame is shown from its end: take the one just before.
    final moment = clip.mediaAt(at, p.mediaById(clip.mediaId));
    final still = Clip(
      id: newId(),
      mediaId: clip.mediaId,
      start: at,
      duration: length,
      freezeAt: clip.reversed ? max(0, moment - ticksPerSecond ~/ 500) : moment,
      props: {
        for (final prop in clip.props.keys)
          if (prop != ClipProp.volume) prop: Animated(clip.valueAt(prop, at)),
      },
      crop: clip.crop,
      flipX: clip.flipX,
      flipY: clip.flipY,
      blend: clip.blend,
      grade: clip.grade,
      mask: clip.mask,
      key: clip.key,
      onlyPeople: clip.onlyPeople,
      peopleId: clip.peopleId,
      depthId: clip.depthId,
      steady: clip.steady,
      areas: [
        for (final x in clip.areas)
          x.withProps({
            for (final MapEntry(:key, :value) in x.props.entries)
              key: Animated(value.valueAt(clip.sourceAt(at))),
          }),
      ],
      // Frozen on its first frame, the clip starts with the still.
      transition: at == clip.start ? clip.transition : null,
      intro: at == clip.start ? clip.intro : null,
    );
    return _replaceTrack(
      t,
      track.copyWith(
        clips: [
          for (final c in track.clips)
            if (c.id == clip.id) ...[
              if (at > clip.start)
                clip.copyWith(
                  duration: at - clip.start,
                  fadeOut: 0,
                  outro: () => null,
                ),
              still,
              clip.copyWith(
                id: at > clip.start ? newId() : null,
                start: at + length,
                duration: clip.end - at,
                sourceIn: clip.sourceAt(at),
                fadeIn: at > clip.start ? 0 : null,
                transition: () => null,
                intro: () => null,
              ),
            ] else if (c.start >= clip.end)
              c.copyWith(start: c.start + length)
            else
              c,
        ],
      ),
    );
  },
);

/// Changes a clip and the ones touching it, which stay where they end.
Project _betweenNeighbours(Project p, _Args a, {required bool slide}) =>
    _onTimeline(p, a, (t) {
      final (track, clip) = _findClip(t, a.str('clipId'));
      _unlocked(track);
      final by = t.frameRate.toTicks(a.integer('frames'));
      Clip? touching(bool Function(Clip) test) =>
          track.clips.where(test).firstOrNull;
      final before = touching((c) => c.end == clip.start);
      final after = touching((c) => c.start == clip.end);
      if (before == null || slide && after == null) {
        throw EditException(
          slide
              ? 'Sliding needs a clip right before and right after'
              : 'Rolling needs a clip right before this one',
        );
      }
      Clip startLater(Clip c) => c.copyWith(
        start: c.start + by,
        duration: c.duration - by,
        sourceIn: c.sourceAt(c.start + by),
      );
      return _replaceTrack(
        t,
        track.copyWith(
          clips: [
            for (final c in track.clips)
              if (c == before)
                c.copyWith(duration: c.duration + by)
              else if (c == clip)
                slide ? c.copyWith(start: c.start + by) : startLater(c)
              else if (slide && c == after)
                startLater(c)
              else
                c,
          ],
        ),
      );
    });

Project _markerSet(Project p, _Args a, String Function() newId) {
  final id = a.opt<String>('markerId');
  final frame = a.opt<int>('atFrame');
  final color = a.opt<String>('color');
  if (id == null && frame == null) {
    throw const EditException('A new marker needs a position');
  }
  List<Marker> set(List<Marker> markers, int? at) => [
    for (final m in markers)
      if (m.id != id) m,
    (id == null ? Marker(id: newId(), at: 0) : _marker(markers, id)).copyWith(
      at: at,
      name: a.opt<String>('name'),
      color: color == null ? null : MarkerColor.values.byName(color),
    ),
  ];

  if (a.opt<String>('clipId') == null) {
    return _onTimeline(
      p,
      a,
      (t) => t.copyWith(
        markers: set(
          t.markers,
          frame == null ? null : t.frameRate.toTicks(frame),
        ),
      ),
    );
  }
  return _onClip(p, a, (t, track, clip) {
    final at = frame == null ? null : t.frameRate.toTicks(frame);
    if (at != null && (at < clip.start || at >= clip.end)) {
      throw const EditException('That moment is outside the clip');
    }
    return [
      clip.copyWith(
        markers: set(clip.markers, at == null ? null : clip.sourceAt(at)),
      ),
    ];
  });
}

Project _markerDelete(Project p, _Args a, String Function() _) {
  final id = a.str('markerId');
  List<Marker> without(List<Marker> markers) =>
      [...markers]..remove(_marker(markers, id));
  return a.opt<String>('clipId') == null
      ? _onTimeline(p, a, (t) => t.copyWith(markers: without(t.markers)))
      : _onClip(
          p,
          a,
          (t, track, clip) => [clip.copyWith(markers: without(clip.markers))],
        );
}

Marker _marker(List<Marker> markers, String id) => markers.firstWhere(
  (m) => m.id == id,
  orElse: () => throw EditException('No marker with id "$id"'),
);

Project _clipExtractAudio(Project p, _Args a, String Function() newId) =>
    _onTimeline(p, a, (t) {
      final (track, clip) = _findClip(t, a.str('clipId'));
      _unlocked(track);
      final media = p.mediaById(clip.mediaId);
      if (track.kind != TrackKind.video ||
          !media.hasAudio ||
          clip.freezeAt != null) {
        throw const EditException('This clip has no sound to extract');
      }
      return _withSound(
        _silenced(t, track, clip),
        _soundOf(clip, newId()),
        newId,
      );
    });

/// Only what can be heard of [clip].
Clip _soundOf(Clip clip, String id) => clip.copyWith(
  id: id,
  props: {
    for (final e in clip.props.entries)
      if (e.key.isSound) e.key: e.value,
  },
  crop: const Crop(),
  flipX: false,
  flipY: false,
  blend: Blend.normal,
  grade: Grade.none,
  mask: () => null,
  key: () => null,
  onlyPeople: false,
  peopleId: () => null,
  smooth: false,
  depthId: () => null,
  steady: () => null,
  areas: const [],
  markers: const [],
  transition: () => null,
  intro: () => null,
  outro: () => null,
);

Timeline _silenced(Timeline t, Track track, Clip clip) => _replaceTrack(
  t,
  track.copyWith(
    clips: [
      for (final c in track.clips)
        c.id == clip.id
            ? c.copyWith(
                props: {
                  for (final e in c.props.entries)
                    if (!e.key.isSound) e.key: e.value,
                  ClipProp.volume: const Animated(0),
                },
                fadeIn: 0,
                fadeOut: 0,
              )
            : c,
    ],
  ),
);

/// Puts [sound] on an audio track with room, or on a new one.
Timeline _withSound(Timeline t, Clip sound, String Function() newId) {
  final free = freeAudioTrack(t, sound.start, sound.end);
  return free != null
      ? _replaceTrack(t, free.copyWith(clips: [...free.clips, sound]))
      : t.copyWith(
          tracks: [
            ...t.tracks,
            Track(id: newId(), kind: TrackKind.audio, clips: [sound]),
          ],
        );
}

Project _clipSplitAudio(Project p, _Args a, String Function() newId) =>
    _onTimeline(p, a, (t) {
      final (track, clip) = _findClip(t, a.str('clipId'));
      _unlocked(track);
      final before = p.mediaById(clip.mediaId);
      if (!before.hasAudio || clip.freezeAt != null) {
        throw const EditException('This clip has no sound to split');
      }
      final offset = a.opt<int>('offsetTicks') ?? 0;
      // An audio clip is replaced, and a video clip only becomes silent.
      var next = track.kind == TrackKind.audio
          ? _replaceTrack(
              t,
              track.copyWith(
                clips: [
                  for (final c in track.clips)
                    if (c.id != clip.id) c,
                ],
              ),
            )
          : _silenced(t, track, clip);
      for (final part in const ['speechId', 'musicId', 'effectsId']) {
        final media = p.mediaById(a.str(part));
        if (media.kind != MediaKind.audio) {
          throw const EditException('The parts have to be sounds');
        }
        final sound = _soundOf(clip, newId()).copyWith(
          // The first part keeps the markers of the clip that goes away.
          markers: track.kind == TrackKind.audio && part == 'speechId'
              ? clip.markers
              : null,
        );
        next = _withSound(next, _shifted(sound, before, media, offset), newId);
      }
      return next;
    });

/// [clip] with the same moments from [next], which starts at [offset] of
/// [before].
Clip _shifted(Clip clip, MediaItem before, MediaItem next, int offset) {
  // Backwards, the footage clock counts from the end.
  final by = clip.isStill(before)
      ? 0
      : clip.reversed
      ? before.duration - next.duration - offset
      : offset;
  return clip.copyWith(
    mediaId: next.id,
    sourceIn: clip.sourceIn - by,
    freezeAt: clip.freezeAt == null ? null : max(0, clip.freezeAt! - offset),
    speedCurve: [
      for (final s in clip.speedCurve) SpeedPoint(s.at - by, s.speed),
    ],
    props: _movedKeys(clip.props, by),
    areas: [
      for (final x in clip.areas)
        Area(
          id: x.id,
          mask: x.mask,
          props: _movedKeys(x.props, by),
          grade: x.grade,
        ),
    ],
    markers: [for (final m in clip.markers) m.copyWith(at: m.at - by)],
  );
}

Map<ClipProp, Animated> _movedKeys(Map<ClipProp, Animated> props, int by) => {
  for (final MapEntry(:key, :value) in props.entries)
    key: value.moves
        ? Animated.keyed([
            for (final k in value.keys) Keyframe(k.at - by, k.value, k.easing),
          ])
        : value,
};

/// The first audio track that can take a clip from [start] to [end].
Track? freeAudioTrack(Timeline t, int start, int end) => t.tracks
    .where(
      (x) => x.kind == TrackKind.audio && !x.locked && x.isFree(start, end),
    )
    .firstOrNull;

Project _clipSet(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      double? number(String key) => a.opt<num>(key)?.toDouble();
      int? ticks(String key) {
        final frames = a.opt<int>(key);
        return frames == null ? null : t.frameRate.toTicks(frames);
      }

      var next = clip.copyWith(
        crop: Crop(
          left: number('cropLeft') ?? clip.crop.left,
          top: number('cropTop') ?? clip.crop.top,
          right: number('cropRight') ?? clip.crop.right,
          bottom: number('cropBottom') ?? clip.crop.bottom,
        ),
        flipX: a.opt('flipX'),
        flipY: a.opt('flipY'),
        blend: switch (a.opt<String>('blend')) {
          null => null,
          final name => Blend.values.byName(name),
        },
        pitchFollowsSpeed: a.opt('pitchFollowsSpeed'),
        smooth: a.opt('smooth'),
        fadeIn: ticks('fadeInFrames'),
        fadeOut: ticks('fadeOutFrames'),
      );
      for (final p in ClipProp.values) {
        final value = number(p.name);
        if (value != null) next = next.withProp(p, Animated(value));
      }
      return [next];
    });

/// The commands that turn any grade of a clip, or of an area, into [grade].
List<CommandCall> gradeCalls(
  Grade grade,
  String timelineId,
  String clipId, {
  String? areaId,
}) {
  CommandCall call(String name, [Map<String, Object?> args = const {}]) =>
      CommandCall(name, {
        'timelineId': timelineId,
        'clipId': clipId,
        'areaId': ?areaId,
        ...args,
      });
  return [
    call('grade_reset'),
    call('grade_set', {
      for (final MapEntry(:key, :value) in grade.props.entries) key.name: value,
      'strength': grade.strength,
    }),
    if (grade.lut case final lut?)
      call('grade_set_lut', {
        'lutId': lut.lutId,
        'strength': lut.strength,
        'first': lut.first,
      }),
    for (final MapEntry(:key, :value) in grade.hsl.entries)
      call('grade_set_hsl', {
        'band': key.name,
        'hue': value.hue,
        'saturation': value.saturation,
        'luminance': value.luminance,
      }),
    for (final MapEntry(:key, :value) in grade.wheels.entries)
      call('grade_set_wheel', {
        'wheel': key.name,
        'red': value.red,
        'green': value.green,
        'blue': value.blue,
      }),
    for (final MapEntry(:key, :value) in grade.curves.entries)
      call('grade_set_curve', {
        'channel': key.name,
        'points': [
          for (final (x, y) in value) [x, y],
        ],
      }),
    if (grade.range case final range?) call('grade_set_range', range.toJson()),
  ];
}

final _textStyle = {
  'font': _optional(
    ParamType.string,
    'Default sans',
    oneOf: [for (final f in TextFont.values) f.name],
  ),
  'fontId': _optional(
    ParamType.string,
    "Instead of font: one of the project's own fonts, or of these, which "
    'fit a mood or have letters of the script behind them: '
    '${[
      for (final g in FontGroup.values) '${g.name}: ${[for (final f in packFonts)
          if (f.group == g) f.id].join(' ')}',
    ].join('; ')}',
  ),
  'size': _optional(
    ParamType.number,
    "Line height as a part of the frame's height. Default 0.06",
  ),
  'color': _optional(ParamType.string, '#RRGGBB or #AARRGGBB. Default white'),
  'bold': _optional(ParamType.boolean, 'Default true'),
  'italic': _optional(ParamType.boolean, 'Default false'),
  'align': _optional(
    ParamType.string,
    'Of several lines. Default center',
    oneOf: [for (final s in TextSide.values) s.name],
  ),
  'outline': _optional(ParamType.number, 'Thickness, 0 to 1. Default 0'),
  'outlineColor': _optional(ParamType.string, 'Default black'),
  'shadow': _optional(ParamType.boolean, 'Default true'),
  'shadowColor': _optional(
    ParamType.string,
    '#AARRGGBB, where AA is how dense it is. Default #B0000000',
  ),
  for (final (key, what) in [
    ('shadowDistance', '0 to 1 line heights. Default 0.04'),
    ('shadowAngle', 'Where it falls, in degrees: 0 right, 90 down (default)'),
    ('shadowBlur', '0 sharp to 1. Default 0.12. For a glow 0.4, distance 0'),
    ('shadowSpread', 'How much thicker than the letters, 0 to 1. Default 0'),
    ('shadowSize', 'Compared to the words, 0.5 to 2. Default 1'),
    ('letterSpacing', '-0.2 to 1 line heights between letters. Default 0'),
    ('lineSpacing', 'Distance of lines, 0.5 to 3. Default 1'),
  ])
    key: _optional(ParamType.number, what),
  'background': _optional(
    ParamType.string,
    'Colour of a box behind the words, or none',
  ),
  'boxRoom': _optional(
    ParamType.number,
    'Space from the words to the edges of the box, 0 to 1 line heights. '
    'Default 0.35',
  ),
  'boxRound': _optional(
    ParamType.number,
    'Radius of its corners, 0 to 1 line heights. Default 0.21',
  ),
  for (final (key, what) in [
    ('motionIn', 'How the words appear'),
    ('motionOut', 'How they leave'),
  ])
    key: _optional(
      ParamType.string,
      '$what. Default none',
      oneOf: [for (final m in TextMotion.values) m.name],
    ),
  'motionLength': _optional(
    ParamType.number,
    'Seconds that appearing takes, and leaving if it has no length of its '
    'own. 0.1 to 5, default 0.4. Give lines, words and letters more, such as 1',
  ),
  'motionOutLength': _optional(
    ParamType.number,
    'Seconds that leaving takes, if not as long as appearing',
  ),
  'highlight': _optional(
    ParamType.string,
    'Colour of the word that is being said, or none. For captions',
  ),
  'wordFrames': _optional(
    ParamType.numbers,
    'When each word is said, in frames from the start of the clip. By default '
    'the words share its time',
  ),
};

/// [from] is where the clip starts on its footage clock.
TextContent _styled(TextContent old, _Args a, FrameRate rate, int from) {
  final json = {
    ...old.toJson(),
    for (final key in ['text', ..._textStyle.keys])
      if (key != 'wordFrames') key: ?a.opt<Object>(key),
  };
  if (json['background'] == 'none') json['background'] = null;
  if (json['highlight'] == 'none') json.remove('highlight');
  if (a.opt<List<Object?>>('wordFrames') case final frames?) {
    json['wordStarts'] = [
      for (final f in frames.cast<num>()) from + rate.toTicks(f.round()),
    ];
  } else if (json['text'] != old.text) {
    json.remove('wordStarts');
  }
  // Choosing a built-in font replaces an own one.
  if (a.opt<String>('font') != null && a.opt<String>('fontId') == null) {
    json.remove('fontId');
  }
  return TextContent.fromJson(json);
}

Project _textAdd(Project p, _Args a, String Function() newId) =>
    _addAbove(p, a, newId, (id, start, length) {
      return Clip(
        id: id,
        mediaId: 'text',
        start: start,
        duration: length,
        text: _styled(
          TextContent(a.str('text')),
          a,
          p.timelineById(a.str('timelineId')).frameRate,
          0,
        ),
      );
    }, trackId: a.opt<String>('trackId'));

Project _textSet(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      final old = clip.text;
      if (old == null) throw const EditException('This clip has no text');
      return [clip.copyWith(text: _styled(old, a, t.frameRate, clip.sourceIn))];
    });

Project _drawingAdd(Project p, _Args a, String Function() newId) {
  final timeline = p.timelineById(a.str('timelineId'));
  final aspect = timeline.width / timeline.height;
  final List<Stroke> strokes;
  try {
    strokes = [
      for (final s in a.opt<List<Object?>>('strokes')!)
        if (Stroke.fromJson(s! as Map) case final stroke)
          stroke.copyWith(
            points: [
              for (final (x, y) in stroke.points) ((x - 0.5) * aspect, y - 0.5),
            ],
          ),
    ];
  } on FormatException catch (e) {
    throw EditException(e.message);
  }
  if (Drawing(strokes).problem case final problem?) {
    throw EditException('Cannot draw this: $problem');
  }
  final (drawing, (x, y)) = Drawing(strokes).centred();
  return _addAbove(p, a, newId, (id, start, length) {
    return Clip(
          id: id,
          mediaId: 'drawing',
          start: start,
          duration: length,
          drawing: drawing,
        )
        .withProp(ClipProp.x, Animated(x / aspect))
        .withProp(ClipProp.y, Animated(y));
  });
}

Project _drawingSet(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      final old = clip.drawing;
      if (old == null) throw const EditException('This clip has no drawing');
      return [
        clip.copyWith(
          drawing: Drawing([
            for (final s in old.strokes)
              s.copyWith(
                color: a.opt<String>('color'),
                width: a.opt<num>('width')?.toDouble(),
              ),
          ]),
        ),
      ];
    });

/// Puts a clip on the top layer, or on a new one if there is no room.
Project _addAbove(
  Project p,
  _Args a,
  String Function() newId,
  Clip Function(String id, int start, int length) make, {
  String? trackId,
}) => _onTimeline(p, a, (t) {
  final clip = make(
    newId(),
    t.frameRate.toTicks(a.integer('startFrame')),
    t.frameRate.toTicks(
      a.opt<int>('durationFrames') ??
          t.frameRate.nearestFrame(3 * ticksPerSecond),
    ),
  );
  final track = trackId == null
      ? topTrackWithRoom(t, clip.start, clip.end)
      : _unlocked(_track(t, trackId));
  if (track != null) {
    return _replaceTrack(t, track.copyWith(clips: [...track.clips, clip]));
  }
  return t.copyWith(
    tracks: [
      ...t.tracks,
      Track(id: newId(), kind: TrackKind.video, clips: [clip]),
    ],
  );
});

/// The top layer, if it can take a clip there. The main track never counts:
/// what goes above the picture must not become part of it.
Track? topTrackWithRoom(Timeline t, int start, int end) {
  final layers = t.tracks.where((x) => x.kind == TrackKind.video);
  if (layers.length < 2) return null;
  final top = layers.last;
  return !top.locked && top.isFree(start, end) ? top : null;
}

Project _onGrade(Project p, _Args a, Grade Function(Grade) change) =>
    _onClip(p, a, (t, track, clip) {
      if (track.kind != TrackKind.video) {
        throw const EditException('Sound has no colours');
      }
      return [_orArea(clip, a, (c) => c.copyWith(grade: change(c.grade)))];
    });

Project _gradeSet(Project p, _Args a, String Function() _) =>
    _onGrade(p, a, (grade) {
      for (final prop in GradeProp.values) {
        final value = a.opt<num>(prop.name);
        if (value != null) grade = grade.withProp(prop, value.toDouble());
      }
      final strength = a.opt<num>('strength');
      return strength == null ? grade : grade.withStrength(strength.toDouble());
    });

Project _gradeSetHsl(Project p, _Args a, String Function() _) =>
    _onGrade(p, a, (grade) {
      final band = HueBand.values.byName(a.str('band'));
      final old = grade.hsl[band] ?? const Hsl();
      double value(String key, double old) =>
          a.opt<num>(key)?.toDouble() ?? old;
      return grade.withHsl(
        band,
        Hsl(
          value('hue', old.hue),
          value('saturation', old.saturation),
          value('luminance', old.luminance),
        ),
      );
    });

Project _gradeSetWheel(Project p, _Args a, String Function() _) {
  double value(String key) => a.opt<num>(key)!.toDouble();
  return _onGrade(
    p,
    a,
    (grade) => grade.withWheel(
      Wheel.values.byName(a.str('wheel')),
      Rgb(value('red'), value('green'), value('blue')),
    ),
  );
}

Project _gradeSetCurve(Project p, _Args a, String Function() _) => _onGrade(
  p,
  a,
  (grade) => grade.withCurve(CurveChannel.values.byName(a.str('channel')), [
    for (final point in a.opt<List>('points')!.cast<List>())
      ((point[0] as num).toDouble(), (point[1] as num).toDouble()),
  ]),
);

Project _gradeSetLut(Project p, _Args a, String Function() _) {
  final id = a.opt<String>('lutId');
  return _onGrade(
    p,
    a,
    (grade) => grade.withLut(
      id == null
          ? null
          : LutUse(
              id,
              strength: a.opt<num>('strength')?.toDouble() ?? 1,
              first: a.flag('first'),
            ),
    ),
  );
}

Project _gradeCopy(Project p, _Args a, String Function() _) =>
    _onTimeline(p, a, (t) {
      final (_, source) = _findClip(t, a.str('clipId'));
      final to = a.opt<String>('toClipId');
      if (to != null) {
        final (track, _) = _findClip(t, to);
        _unlocked(track);
        if (track.kind != TrackKind.video) {
          throw const EditException('Sound has no colours');
        }
      }
      return t.copyWith(
        tracks: [
          for (final track in t.tracks)
            if (track.locked || track.kind != TrackKind.video)
              track
            else
              track.copyWith(
                clips: [
                  for (final c in track.clips)
                    to == null || c.id == to
                        ? c.copyWith(grade: source.grade)
                        : c,
                ],
              ),
        ],
      );
    });

Project _clipPasteLook(Project p, _Args a, String Function() newId) {
  final (_, from) = _findClip(
    p.timelineById(a.opt<String>('fromTimelineId') ?? a.str('timelineId')),
    a.str('fromClipId'),
  );
  final chosen = {
    for (final part in LookPart.values)
      if (a.flag(part.name)) part,
  };
  final parts = chosen.isEmpty ? LookPart.values.toSet() : chosen;
  return _onClip(p, a, (t, track, clip) {
    final media = p.mediaById(clip.mediaId);
    final shows = track.kind == TrackKind.video;

    /// Whether the clip has what the shape [mask] is about.
    bool fits(Mask mask) => switch (mask.shape) {
      MaskShape.object => p.findings.any(
        (f) =>
            f.id == mask.objectId &&
            f.mediaId == clip.mediaId &&
            f.covers(clip, media),
      ),
      MaskShape.free => clip.text == null && clip.drawing == null,
      _ => true,
    };

    var next = clip;
    void useProps(bool Function(ClipProp) which) => next = next.copyWith(
      props: {
        for (final e in next.props.entries)
          if (!which(e.key)) e.key: e.value,
        for (final e in from.props.entries)
          if (which(e.key)) e.key: _retimed(e.value, from, clip),
      },
    );

    if (parts.contains(LookPart.sound) && (media.hasAudio || !shows)) {
      useProps(
        (prop) =>
            prop.isSound &&
            (prop != ClipProp.sndClean || media.kind != MediaKind.timeline),
      );
      next = next.copyWith(
        fadeIn: min(from.fadeIn, clip.duration),
        fadeOut: min(from.fadeOut, clip.duration),
        pitchFollowsSpeed: from.pitchFollowsSpeed,
      );
    }
    if (!shows) return [next];
    if (parts.contains(LookPart.colour)) {
      next = next.copyWith(grade: from.grade);
    }
    if (parts.contains(LookPart.effects)) useProps((prop) => prop.isEffect);
    if (parts.contains(LookPart.position)) {
      useProps(
        (prop) =>
            prop.isTilt ||
            const {
              ClipProp.x,
              ClipProp.y,
              ClipProp.scale,
              ClipProp.rotation,
            }.contains(prop),
      );
    }
    if (parts.contains(LookPart.edges) && media.kind != MediaKind.adjustment) {
      next = next.copyWith(intro: () => from.intro, outro: () => from.outro);
    }
    if (parts.contains(LookPart.crop)) {
      useProps((prop) => prop == ClipProp.corners);
      next = next.copyWith(
        crop: from.crop,
        flipX: from.flipX,
        flipY: from.flipY,
      );
    }
    if (parts.contains(LookPart.opacity)) {
      useProps((prop) => prop == ClipProp.opacity);
      next = next.copyWith(blend: from.blend);
    }
    if (parts.contains(LookPart.cutOut) && !clip.isBuiltIn) {
      next = next.copyWith(
        key: media.kind.isFile ? () => from.key : null,
        onlyPeople: from.onlyPeople,
        // The exact edges belong to their footage. The quick way always works.
        peopleId: () => from.mediaId == clip.mediaId ? from.peopleId : null,
      );
    }
    if (parts.contains(LookPart.mask) &&
        (from.mask == null || fits(from.mask!)) &&
        !(next.onlyPeople && from.mask?.shape == MaskShape.object)) {
      useProps((prop) => prop.isMask);
      next = next.copyWith(mask: () => from.mask);
    }
    if (parts.contains(LookPart.selections) && !clip.isBuiltIn) {
      next = next.copyWith(
        areas: [
          for (final area in from.areas)
            if (fits(area.mask))
              Area(
                id: newId(),
                mask: area.mask,
                grade: area.grade,
                props: {
                  for (final e in area.props.entries)
                    e.key: _retimed(e.value, from, clip),
                },
              ),
        ],
      );
    }
    return [next];
  });
}

/// The keyframes of [value], which belong to [from], as long after the start
/// of [to] as they were after that of [from].
Animated _retimed(Animated value, Clip from, Clip to) {
  if (!value.moves) return value;
  final faster =
      (to.sourceDuration / to.duration) / (from.sourceDuration / from.duration);
  final keys = <int, Keyframe>{};
  for (final k in value.keys) {
    final at = to.sourceIn + ((k.at - from.sourceIn) * faster).round();
    keys[at] = Keyframe(at, k.value, k.easing);
  }
  return Animated.keyed([...keys.values]);
}

Project _maskSet(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      if (track.kind != TrackKind.video) {
        throw const EditException('Sound has no picture to mask');
      }
      if (a.str('shape') == 'none') return [clip.copyWith(mask: () => null)];
      return [_withShape(p, t, clip, a)];
    });

/// [clip] with the mask that [a] describes. What it leaves out stays.
Clip _withShape(Project p, Timeline t, Clip clip, _Args a) {
  final old = clip.mask;
  final shape = a.opt<String>('shape') ?? old?.shape.name;
  if (shape == null) throw const EditException('A new area needs a shape');
  final points = a.opt<List<Object?>>('points')?.cast<List>();
  if (points != null && shape != MaskShape.free.name) {
    throw const EditException('Only the shape "free" has points');
  }
  final objectId = a.opt<String>('objectId');
  if (objectId != null && shape != MaskShape.object.name) {
    throw const EditException('Only the shape "object" has an objectId');
  }
  final inverted = a.opt<bool>('inverted') ?? old?.inverted ?? false;
  if (points != null) return _drawMask(p, t, clip, points, inverted);
  final kind = MaskShape.values.byName(shape);
  final before = old?.points ?? const [];
  if (kind == MaskShape.free && before.isEmpty) {
    throw const EditException('A free mask needs points');
  }
  final mask = Mask(
    kind,
    inverted: inverted,
    objectId: kind == MaskShape.object ? objectId ?? old?.objectId : null,
    points: kind == MaskShape.free ? before : const [],
  );
  return clip.copyWith(mask: () => mask);
}

Area _area(Clip clip, String id) => clip.areas.firstWhere(
  (area) => area.id == id,
  orElse: () => throw EditException('No area with id "$id" in this clip'),
);

/// Changes a clip, or only the area of it that [a] names.
Clip _orArea(Clip clip, _Args a, Clip Function(Clip) change) {
  final id = a.opt<String>('areaId');
  if (id == null) return change(clip);
  return clip.withArea(id, change(clip.lookingLike(_area(clip, id))));
}

Project _areaSet(Project p, _Args a, String Function() newId) =>
    _onClip(p, a, (t, track, clip) {
      if (track.kind != TrackKind.video) {
        throw const EditException('Sound has no picture');
      }
      final id = a.opt<String>('areaId');
      var changed = _withShape(
        p,
        t,
        id == null
            ? clip.copyWith(
                props: const {ClipProp.maskFeather: Animated(0.1)},
                mask: () => null,
                grade: Grade.none,
              )
            : clip.lookingLike(_area(clip, id)),
        a,
      );
      for (final prop in ClipProp.values) {
        if (!Area.has(prop)) continue;
        final value = a.opt<num>(prop.name)?.toDouble();
        if (value != null) changed = changed.withProp(prop, Animated(value));
      }
      return [clip.withArea(id ?? newId(), changed)];
    });

/// A mask in the shape of [points], which are parts of the drawn picture.
Clip _drawMask(
  Project p,
  Timeline t,
  Clip clip,
  List<List> points,
  bool inverted,
) {
  if (points.length < 3) {
    throw const EditException('A drawn mask needs at least 3 points');
  }
  if (clip.text != null || clip.drawing != null) {
    throw const EditException('Words and drawings cannot have a drawn mask');
  }
  final media = p.mediaById(clip.mediaId);
  final aspect =
      (media.width > 0 && media.height > 0
          ? media.width / media.height
          : t.width / t.height) *
      clip.crop.width /
      clip.crop.height;
  // The picture's sides, if the shorter one is 1.
  final (across, down) = (max(1.0, aspect), max(1.0, 1 / aspect));
  final xs = [for (final q in points) ((q[0] as num) - 0.5) * across];
  final ys = [for (final q in points) ((q[1] as num) - 0.5) * down];
  final (left, right) = (xs.reduce(min), xs.reduce(max));
  final (top, bottom) = (ys.reduce(min), ys.reduce(max));
  final (x, y) = ((left + right) / 2, (top + bottom) / 2);
  var changed = clip.copyWith(
    mask: () => Mask(
      MaskShape.free,
      inverted: inverted,
      points: [for (var i = 0; i < xs.length; i++) (xs[i] - x, ys[i] - y)],
    ),
  );
  for (final (prop, value) in [
    (ClipProp.maskX, x / across),
    (ClipProp.maskY, y / down),
    (ClipProp.maskWidth, right - left),
    (ClipProp.maskHeight, bottom - top),
    (ClipProp.maskRotation, 0.0),
  ]) {
    changed = changed.withProp(prop, Animated(value));
  }
  return changed;
}

Project _clipUseMedia(Project p, _Args a, String Function() newId) {
  final offset = a.opt<int>('offsetTicks') ?? 0;
  final next = p.mediaById(a.str('mediaId'));
  final copies = <String, Finding>{};

  /// What was found in the old file is in the same place in the new one.
  String? same(String? id) {
    final old = p.findings.where((f) => f.id == id).firstOrNull;
    if (old == null) return null;
    return copies
        .putIfAbsent(
          old.id,
          () => Finding(
            id: newId(),
            kind: old.kind,
            mediaId: next.id,
            name: old.name,
            path: old.path,
            from: old.from - offset,
            to: old.to - offset,
            offset: old.offset + offset,
          ),
        )
        .id;
  }

  final changed = _onClip(p, a, (t, track, clip) {
    final before = p.mediaById(clip.mediaId);
    if (before.kind != next.kind || !next.kind.isFile) {
      throw const EditException('It is another kind of file');
    }
    final shown = _shifted(clip, before, next, offset);
    Mask mask(Mask m) => m.objectId == null
        ? m
        : Mask(m.shape, inverted: m.inverted, objectId: same(m.objectId));
    return [
      shown.copyWith(
        mask: () => clip.mask == null ? null : mask(clip.mask!),
        depthId: () => same(clip.depthId),
        peopleId: () => same(clip.peopleId),
        steady: () => switch (clip.steady) {
          null => null,
          final s => Steady(
            same(s.cameraId)!,
            strength: s.strength,
            still: s.still,
          ),
        },
        areas: [
          for (final x in shown.areas)
            Area(id: x.id, mask: mask(x.mask), props: x.props, grade: x.grade),
        ],
      ),
    ];
  });
  return changed.copyWith(findings: [...p.findings, ...copies.values]);
}

Project _keySet(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      final color = a.opt<String>('color');
      if (color == 'none') return [clip.copyWith(key: () => null)];
      final old = clip.key ?? const ChromaKey('#00B140');
      double value(String key, double old) =>
          a.opt<num>(key)?.toDouble() ?? old;
      final key = ChromaKey(
        color ?? old.color,
        strength: value('strength', old.strength),
        edge: value('edge', old.edge),
        spill: value('spill', old.spill),
      );
      return [clip.copyWith(key: () => key)];
    });

Project _transitionSet(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      final kind = a.str('kind');
      if (kind == 'none') return [clip.copyWith(transition: () => null)];
      final index = track.clips.indexOf(clip);
      if (index == 0 || track.clips[index - 1].end != clip.start) {
        throw const EditException('A transition needs a clip right before it');
      }
      final frames =
          a.opt<int>('durationFrames') ??
          t.frameRate.nearestFrame(ticksPerSecond ~/ 2);
      return [
        clip.copyWith(
          transition: () => Transition(
            TransitionKind.values.byName(kind),
            t.frameRate.toTicks(frames),
          ),
        ),
      ];
    });

Project _clipSetEdges(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      Transition? edge(String key, Transition? old) {
        final kind = a.opt<String>(key);
        final frames = a.opt<int>('${key}Frames');
        if (kind == 'none' || kind == null && old == null) {
          if (kind == null && frames != null) {
            throw EditException('There is no $key yet. Choose its kind too');
          }
          return null;
        }
        return Transition(
          kind == null ? old!.kind : TransitionKind.values.byName(kind),
          frames == null
              ? old?.duration ??
                    t.frameRate.toTicks(
                      t.frameRate.nearestFrame(ticksPerSecond ~/ 2),
                    )
              : t.frameRate.toTicks(frames),
        );
      }

      final intro = edge('intro', clip.intro);
      final outro = edge('outro', clip.outro);
      return [clip.copyWith(intro: () => intro, outro: () => outro)];
    });

/// The keyframe of [clip] on the frame at [at], if there is one.
Keyframe? keyframeAt(Clip clip, ClipProp prop, int at, FrameRate rate) {
  final source = clip.sourceAt(at);
  final half = clip.sourceAt(at + rate.ticksPerFrame ~/ 2) - source;
  return clip
      .prop(prop)
      .keys
      .where((k) => (k.at - source).abs() <= half)
      .firstOrNull;
}

Project _keyframeSet(Project p, _Args a, String Function() _) =>
    _onKeyframes(p, a, (t, clip, prop, at) {
      final old = keyframeAt(clip, prop, at, t.frameRate);
      final easing = a.opt<String>('easing');
      return Animated.keyed([
        for (final k in clip.prop(prop).keys)
          if (k != old) k,
        Keyframe(
          old?.at ?? clip.sourceAt(at),
          a.opt<num>('value')!.toDouble(),
          easing == null
              ? old?.easing ?? Easing.linear
              : Easing.values.byName(easing),
        ),
      ]);
    });

/// Replaces how a property moves between the first and last of the points.
/// They come from following something, so there can be many.
Project _keyframePath(Project p, _Args a, String Function() _) =>
    _onClip(p, a, (t, track, clip) {
      final prop = ClipProp.values.byName(a.str('property'));
      if (a.opt<String>('areaId') != null && !Area.has(prop)) {
        throw EditException('An area has no ${prop.name} of its own');
      }
      final keys = <int, Keyframe>{};
      for (final point in a.opt<List<Object?>>('points')!) {
        if (point case [final num frame, final num value]) {
          final at = clip.sourceAt(_insideClip(t, clip, frame.round()));
          keys[at] = Keyframe(at, value.toDouble(), Easing.linear);
        } else {
          throw const EditException('Each point is [frame, value]');
        }
      }
      if (keys.isEmpty) throw const EditException('There are no points');
      final from = keys.keys.reduce(min);
      final to = keys.keys.reduce(max);
      return [
        _orArea(clip, a, (c) {
          final all = [
            for (final k in c.prop(prop).keys)
              if (k.at < from || k.at > to) k,
            ...keys.values,
          ];
          // What stays the same needs no keyframes.
          final value = all.first.value;
          return c.withProp(
            prop,
            all.every((k) => k.value == value)
                ? Animated(value)
                : Animated.keyed(all),
          );
        }),
      ];
    });

Project _keyframeDelete(Project p, _Args a, String Function() _) =>
    _onKeyframes(p, a, (t, clip, prop, at) {
      final old = keyframeAt(clip, prop, at, t.frameRate);
      if (old == null) throw const EditException('No keyframe there');
      final rest = [
        for (final k in clip.prop(prop).keys)
          if (k != old) k,
      ];
      // The last keyframe leaves its value behind.
      return rest.isEmpty ? Animated(old.value) : Animated.keyed(rest);
    });

/// Changes how the property that [a] names moves, on a clip or an area of it.
Project _onKeyframes(
  Project p,
  _Args a,
  Animated Function(Timeline, Clip, ClipProp, int at) change,
) => _onClip(p, a, (t, track, clip) {
  final prop = ClipProp.values.byName(a.str('property'));
  if (a.opt<String>('areaId') != null && !Area.has(prop)) {
    throw EditException('An area has no ${prop.name} of its own');
  }
  final at = _insideClip(t, clip, a.integer('atFrame'));
  return [_orArea(clip, a, (c) => c.withProp(prop, change(t, c, prop, at)))];
});

int _insideClip(Timeline t, Clip clip, int frame) {
  final at = t.frameRate.toTicks(frame);
  if (at < clip.start || at > clip.end) {
    throw const EditException('That moment is outside the clip');
  }
  return at;
}

Project _onTimeline(Project p, _Args a, Timeline Function(Timeline) change) {
  final target = p.timelineById(a.str('timelineId'));
  final changed = change(target);
  return p.copyWith(
    timelines: [for (final t in p.timelines) t == target ? changed : t],
  );
}

/// Replaces one clip with the clips returned by [change]. With the "ripple"
/// argument, later clips shift by the change in length.
Project _onClip(
  Project p,
  _Args a,
  List<Clip> Function(Timeline, Track, Clip) change,
) => _onTimeline(p, a, (t) {
  final (track, clip) = _findClip(t, a.str('clipId'));
  _unlocked(track);
  final replacement = change(t, track, clip);
  final newEnd = replacement.isEmpty ? clip.start : replacement.last.end;
  final shift = a.flag('ripple') ? newEnd - clip.end : 0;
  return _replaceTrack(
    t,
    track.copyWith(
      clips: [
        for (final c in track.clips)
          if (c == clip)
            ...replacement
          else if (c.start >= clip.end)
            c.copyWith(start: c.start + shift)
          else
            c,
      ],
    ),
  );
});

Track _track(Timeline t, String id) => t.tracks.firstWhere(
  (track) => track.id == id,
  orElse: () => throw EditException('No track with id "$id"'),
);

(Track, Clip) _findClip(Timeline t, String id) {
  for (final track in t.tracks) {
    for (final clip in track.clips) {
      if (clip.id == id) return (track, clip);
    }
  }
  throw EditException('No clip with id "$id"');
}

Track _unlocked(Track track) =>
    track.locked ? throw const EditException('The track is locked') : track;

Timeline _replaceTrack(Timeline t, Track changed) => t.copyWith(
  tracks: [for (final x in t.tracks) x.id == changed.id ? changed : x],
);

/// Moves clips on the other tracks of [after] so each stays over the moment
/// of the main track it started on in [before].
Timeline _followMain(Timeline before, Timeline after) {
  Track? main(Timeline t) =>
      t.tracks.where((x) => x.kind == TrackKind.video).firstOrNull;
  final old = main(before);
  final now = main(after);
  if (old == null || now == null || old.id != now.id) return after;
  // Without a main track there is nothing to follow.
  if (now.clips.isEmpty || identical(old.clips, now.clips)) return after;
  final rate = after.frameRate;
  final oldIds = {for (final c in old.clips) c.id};

  int follow(int at) {
    if (at >= old.end) return at + now.end - old.end;
    for (final (i, clip) in old.clips.indexed) {
      if (at < clip.start || at >= clip.end) continue;
      final kept = now.clips.where((c) => c.id == clip.id).firstOrNull;
      if (kept == null) {
        // The clip was deleted: go to where the next one starts now.
        final next = old.clips.elementAtOrNull(i + 1);
        final moved = now.clips.where((c) => c.id == next?.id).firstOrNull;
        return min(at, moved?.start ?? now.end);
      }
      final source = clip.sourceAt(at);
      if (source >= kept.sourceOut) {
        // Parts may have been cut out: go to this moment in a later piece, or
        // to the first piece after it.
        for (final piece in now.clips) {
          if (piece.start < kept.end || oldIds.contains(piece.id)) continue;
          if (piece.mediaId != clip.mediaId) continue;
          if (source < piece.sourceOut) {
            return max(piece.start, piece.ticksAt(source));
          }
        }
      }
      final offset = kept.ticksAt(source) - kept.start;
      return kept.start + offset.clamp(0, kept.duration - rate.ticksPerFrame);
    }
    return at; // Over a gap.
  }

  return after.copyWith(
    markers: [
      for (final m in after.markers)
        m.copyWith(at: rate.toTicks(rate.nearestFrame(max(0, follow(m.at))))),
    ],
    tracks: [
      for (final track in after.tracks)
        if (track.id == now.id || track.locked)
          track
        else
          track.copyWith(
            clips: _withoutOverlap([
              for (final c in track.clips)
                c.copyWith(
                  start: rate.toTicks(rate.nearestFrame(follow(c.start))),
                ),
            ]),
          ),
    ],
  );
}

/// Pushes clips later where they would overlap the one before.
List<Clip> _withoutOverlap(List<Clip> clips) {
  var end = 0;
  return [
    for (final c in [...clips]..sort((a, b) => a.start.compareTo(b.start)))
      () {
        final placed = c.start < end ? c.copyWith(start: end) : c;
        end = placed.end;
        return placed;
      }(),
  ];
}
