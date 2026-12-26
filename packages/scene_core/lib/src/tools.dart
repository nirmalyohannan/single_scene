import 'animation.dart';
import 'commands.dart';
import 'editor.dart';
import 'model.dart';
import 'time.dart';

/// The tools an AI can use on an open project.
class ToolHost {
  ToolHost(this.editor, {this.readOnlyTimelines = const {}});

  final Editor editor;

  /// Timelines whose changes are refused. They can still be copied from.
  final Set<String> readOnlyTimelines;

  /// Adding files needs access to the phone's storage, so only the app does it.
  static const _appOnly = {
    'media_add',
    'lut_add',
    'font_add',
    'media_set_beats',
  };

  static final List<Map<String, Object?>> tools = [
    _tool(
      'get_project',
      'Read the media pool, timelines, tracks and clips. Positions are in '
          'frames of each timeline. Clip properties not listed have their '
          'normal value. Call this before editing.',
      {},
    ),
    for (final spec in commandSpecs.values)
      if (!_appOnly.contains(spec.name))
        {
          'name': spec.name,
          'description': spec.description,
          'inputSchema': spec.jsonSchema,
        },
    _tool(
      'edit_batch',
      'Run several edit commands together. If one fails, none are applied.',
      {
        'commands': {
          'type': 'array',
          'minItems': 1,
          'items': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'name': {'type': 'string', 'description': 'Edit tool name'},
              'args': {'type': 'object', 'description': 'Its arguments'},
            },
            'required': ['name', 'args'],
          },
        },
        'expectedRevision': {
          'type': 'integer',
          'description': 'Fail if the project changed since this revision',
        },
      },
      required: ['commands'],
    ),
    _tool(
      viewFrames,
      'Look at finished frames of a timeline, with all edits applied. Fewer '
      'frames give larger pictures. The user may not have allowed this.',
      {
        'timelineId': {'type': 'string'},
        'frames': {
          'type': 'array',
          'minItems': 1,
          'maxItems': maxFrames,
          'items': {'type': 'integer', 'minimum': 0},
          'description': 'Frame numbers on the timeline',
        },
      },
      required: ['timelineId', 'frames'],
    ),
    _tool('undo_my_edits', 'Undo the edits made since the last prompt', {}),
  ];

  /// Needs the media engine, so the app runs this tool itself.
  static const viewFrames = 'view_frames';
  static const maxFrames = 12;

  /// Reads the arguments of [viewFrames].
  (Timeline, List<int>) framesToView(Map<String, Object?> args) {
    final frames = args['frames'];
    if (frames is! List ||
        frames.isEmpty ||
        frames.length > maxFrames ||
        frames.any((f) => f is! int)) {
      throw const EditException('"frames" needs 1 to $maxFrames whole numbers');
    }
    final timeline = editor.project.timelines
        .where((t) => t.id == args['timelineId'])
        .firstOrNull;
    if (timeline == null) {
      throw EditException('No timeline "${args['timelineId']}"');
    }
    final end = timeline.frameRate.nearestFrame(timeline.duration);
    for (final f in frames.cast<int>()) {
      if (f < 0 || f >= end) {
        throw EditException('Frame $f is outside the timeline of $end frames');
      }
    }
    return (timeline, frames.cast<int>());
  }

  /// Runs a tool. [turnId] groups edits for undo; [callId] makes retries safe.
  /// Throws [EditException] with a message the AI can act on.
  Map<String, Object?> call(
    String name,
    Map<String, Object?> args, {
    required String turnId,
    required String callId,
  }) {
    switch (name) {
      case 'get_project':
        return describe();
      case 'undo_my_edits':
        return {
          'undone': editor.undoGroup(turnId),
          'revision': editor.revision,
        };
    }
    final List<CommandCall> calls;
    if (name == 'edit_batch') {
      final commands = args['commands'];
      if (commands is! List) throw const EditException('Missing "commands"');
      calls = [for (final c in commands) _readCall(c)];
    } else {
      calls = [CommandCall(name, args)];
    }
    for (final call in calls) {
      if (_appOnly.contains(call.name)) {
        throw EditException('Unknown command "${call.name}"');
      }
      final changed = switch (call.name) {
        'timeline_clone' => null,
        'clip_copy' => call.args['toTimelineId'] ?? call.args['timelineId'],
        _ => call.args['timelineId'],
      };
      if (readOnlyTimelines.contains(changed)) {
        throw EditException(
          'Timeline "$changed" is read-only. Edit the copy made for you, or '
          'clone it.',
        );
      }
    }
    final expected = args['expectedRevision'];
    final result = editor.apply(
      calls,
      expectedRevision: name == 'edit_batch' && expected is int
          ? expected
          : null,
      requestId: callId,
      group: turnId,
      label: 'AI edit',
    );
    return {'revision': result.revision, 'createdIds': result.createdIds};
  }

  static CommandCall _readCall(Object? json) {
    if (json case {'name': final String name, 'args': final Map args}) {
      return CommandCall(name, args.cast<String, Object?>());
    }
    throw const EditException('Each command needs "name" and "args"');
  }

  /// The project in frames, without file paths.
  Map<String, Object?> describe() {
    final p = editor.project;
    return {
      'revision': editor.revision,
      'name': p.name,
      if (p.fonts.isNotEmpty)
        'fonts': [
          for (final f in p.fonts) {'id': f.id, 'name': f.name},
        ],
      if (p.luts.isNotEmpty)
        'luts': [
          for (final l in p.luts) {'id': l.id, 'name': l.name},
        ],
      'media': [
        for (final m in p.media)
          {
            'id': m.id,
            'kind': m.kind.name,
            'name': m.name,
            'seconds': m.duration / ticksPerSecond,
            'width': m.width,
            'height': m.height,
            'hasAudio': m.hasAudio,
            if (m.isHdr) 'hdr': true,
            if (m.log != null) 'log': m.log!.name,
          },
      ],
      'timelines': [for (final t in p.timelines) _describeTimeline(p, t)],
    };
  }

  static Map<String, Object?> _describeTimeline(Project project, Timeline t) {
    int frames(int ticks) => t.frameRate.nearestFrame(ticks);
    return {
      'id': t.id,
      'name': t.name,
      'width': t.width,
      'height': t.height,
      'frameRate': t.frameRate.toJson(),
      if (t.hdr) 'hdr': true,
      'durationFrames': frames(t.duration),
      if (t.markers.isNotEmpty)
        'markers': [
          for (final m in t.markers)
            {
              'id': m.id,
              'atFrame': frames(m.at),
              'name': m.name,
              'color': m.color.name,
            },
        ],
      'tracks': [
        for (final track in t.tracks)
          {
            'id': track.id,
            'kind': track.kind.name,
            'muted': track.muted,
            'locked': track.locked,
            'hidden': track.hidden,
            'clips': [
              for (final c in track.clips)
                {
                  'id': c.id,
                  'mediaId': c.mediaId,
                  'startFrame': frames(c.start),
                  'endFrame': frames(c.end),
                  'sourceInFrame': frames(c.sourceIn),
                  if (c.freezeAt != null)
                    'frozen': true
                  else if (c.speedCurve.isEmpty)
                    'speedPercent': c.speedPercent
                  else
                    'speedPoints': [
                      for (final p in c.speedCurve)
                        {
                          'atFrame': frames(c.ticksAt(p.at)),
                          'percent': (p.speed * 100).round(),
                        },
                    ],
                  if (c.reversed) 'reversed': true,
                  if (c.pitchFollowsSpeed) 'pitchFollowsSpeed': true,
                  for (final MapEntry(key: p, :value) in c.props.entries)
                    p.name: value.moves
                        ? [
                            for (final k in value.keys)
                              {
                                'atFrame': frames(c.ticksAt(k.at)),
                                'value': k.value,
                                'easing': k.easing.name,
                              },
                          ]
                        : value.fixed,
                  if (c.beats(project.mediaById(c.mediaId)) case final beats
                      when beats.isNotEmpty)
                    'beatFrames': [for (final b in beats) frames(b)],
                  if (!c.crop.isNone) 'crop': c.crop.toJson(),
                  if (c.flipX) 'flipX': true,
                  if (c.flipY) 'flipY': true,
                  if (c.blend != Blend.normal) 'blend': c.blend.name,
                  if (c.text != null) 'text': c.text!.toJson(),
                  // All points of a drawing by hand would only take up room.
                  if (c.drawing case final drawing?)
                    'drawing': [
                      for (final s in drawing.strokes)
                        {
                          'tool': s.tool.name,
                          'color': s.color,
                          'width': s.width,
                          if (s.isFilled) 'filled': true,
                        },
                    ],
                  if (c.mask case final mask?)
                    'mask': {
                      'shape': mask.shape.name,
                      'inverted': mask.inverted,
                    },
                  if (c.key != null) 'key': c.key!.toJson(),
                  if (!c.grade.isNone) 'grade': c.grade.toJson(),
                  if (c.transition case final x?)
                    'transition': {
                      'kind': x.kind.name,
                      'durationFrames': frames(x.duration),
                    },
                  if (c.fadeIn != 0) 'fadeInFrames': frames(c.fadeIn),
                  if (c.fadeOut != 0) 'fadeOutFrames': frames(c.fadeOut),
                },
            ],
          },
      ],
    };
  }

  static Map<String, Object?> _tool(
    String name,
    String description,
    Map<String, Object?> properties, {
    List<String> required = const [],
  }) => {
    'name': name,
    'description': description,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': properties,
      'required': required,
    },
  };
}
