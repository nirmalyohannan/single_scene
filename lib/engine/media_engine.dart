import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../grading/scopes.dart';

class MediaFacts {
  const MediaFacts({
    required this.kind,
    required this.duration,
    required this.width,
    required this.height,
    required this.hasAudio,
  });

  final MediaKind kind;
  final int duration;
  final int width;
  final int height;
  final bool hasAudio;
}

class EncoderFacts {
  const EncoderFacts(this.format, this.bitRate);
  final String format;
  final int bitRate;
}

/// The native engine that decodes, previews and exports.
class MediaEngine {
  MediaEngine() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('single_scene/engine');

  final _positions = StreamController<(int, bool)>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _progress = StreamController<double>.broadcast();
  final _speech = StreamController<double>.broadcast();

  /// Position in ticks, and whether it is playing.
  Stream<(int, bool)> get positions => _positions.stream;
  Stream<String> get previewErrors => _errors.stream;
  Stream<double> get exportProgress => _progress.stream;
  Stream<double> get speechProgress => _speech.stream;

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'position':
        final map = call.arguments as Map;
        _positions.add((
          microsToTicks(map['timeUs'] as int),
          map['playing'] as bool,
        ));
      case 'previewError':
        _errors.add(call.arguments as String);
      case 'exportProgress':
        _progress.add(call.arguments as double);
      case 'speechProgress':
        _speech.add(call.arguments as double);
    }
  }

  /// Returns null if the file is not usable media.
  Future<MediaFacts?> probe(String path) async {
    final map = await _channel.invokeMapMethod<String, Object?>('probe', {
      'path': path,
    });
    if (map == null) return null;
    return MediaFacts(
      kind: MediaKind.values.byName(map['kind'] as String),
      duration: microsToTicks(map['durationUs'] as int),
      width: map['width'] as int,
      height: map['height'] as int,
      hasAudio: map['hasAudio'] as bool,
    );
  }

  Future<Uint8List?> thumbnail(String path, int ticks, int height) =>
      _channel.invokeMethod('thumbnail', {
        'path': path,
        'timeUs': ticksToMicros(ticks),
        'height': height,
      });

  /// The loudest sample, 0 to 255, in each hundredth of a second.
  Future<Uint8List?> waveform(String path) =>
      _channel.invokeMethod('waveform', {'path': path});

  /// How strongly new sounds start in each hundredth of a second.
  Future<List<double>> onsets(String path) async =>
      await _channel.invokeMethod<Float32List>('onsets', {'path': path}) ??
      Float32List(0);

  /// How loud a part of a file seems, in LUFS. Null if it is silent.
  Future<double?> loudness(String path, int from, int until) =>
      _channel.invokeMethod('loudness', {
        'path': path,
        'fromUs': ticksToMicros(from),
        'untilUs': ticksToMicros(until),
      });

  /// Listens for steady noise, so that the preview need not wait for it.
  Future<void> findNoise(String path) =>
      _channel.invokeMethod('findNoise', {'path': path});

  /// Plays a file on its own, instead of the one played before.
  Future<void> listen(String path) =>
      _channel.invokeMethod('listen', {'path': path});
  Future<void> stopListening() => _channel.invokeMethod('stopListening');

  /// Returns false if the user does not allow the microphone.
  Future<bool> startVoice() async =>
      await _channel.invokeMethod<bool>('startVoice') ?? false;

  /// Returns a temporary file, or null if nothing was recorded.
  Future<String?> stopVoice() => _channel.invokeMethod('stopVoice');

  /// Returns the texture that shows the preview.
  Future<int> openPreview(int width, int height) async => (await _channel
      .invokeMethod<int>('openPreview', {'width': width, 'height': height}))!;

  Future<void> closePreview() => _channel.invokeMethod('closePreview');

  /// Shows [scene] at [ticks], or goes on playing it.
  Future<void> setScene(Map<String, Object?> scene, int ticks) =>
      _channel.invokeMethod('setScene', {
        'scene': scene,
        'timeUs': ticksToMicros(ticks),
      });
  Future<void> seek(int ticks) =>
      _channel.invokeMethod('seek', {'timeUs': ticksToMicros(ticks)});

  /// The width and height of drawn text, as parts of the frame.
  Future<(double, double)> measureText(
    TextContent text,
    Project project,
    double aspect,
  ) async {
    final size = (await _channel.invokeListMethod<double>('measureText', {
      'text': textOf(text, project),
      'aspect': aspect,
    }))!;
    return (size[0], size[1]);
  }

  /// A small copy of one frame of a file, as it was recorded.
  Future<ScopePixels?> framePixels(String path, int ticks) async => _pixels(
    await _channel.invokeMapMethod<String, Object?>('framePixels', {
      'path': path,
      'timeUs': ticksToMicros(ticks),
    }),
  );

  static ScopePixels? _pixels(Map<String, Object?>? map) => map == null
      ? null
      : ScopePixels(
          map['width']! as int,
          map['height']! as int,
          map['bytes']! as Uint8List,
        );

  /// Throws a [PlatformException] that explains why a .cube file is unusable.
  Future<void> checkLut(String path) =>
      _channel.invokeMethod('checkLut', {'path': path});

  /// Throws a [PlatformException] if the file is not a font.
  Future<void> checkFont(String path) =>
      _channel.invokeMethod('checkFont', {'path': path});

  /// A small copy of the frame in the preview, or null if there is none.
  Future<ScopePixels?> scopePixels() async =>
      _pixels(await _channel.invokeMapMethod<String, Object?>('scopePixels'));

  Future<void> play() => _channel.invokeMethod('play');
  Future<void> pause() => _channel.invokeMethod('pause');

  /// The format this device would export in, or null if it cannot.
  Future<EncoderFacts?> encoderFor(
    int width,
    int height,
    FrameRate rate,
  ) async {
    final map = await _channel.invokeMapMethod<String, Object?>('encoderFor', {
      'width': width,
      'height': height,
      'framesPerSecond': rate.num / rate.den,
    });
    if (map == null) return null;
    return EncoderFacts(
      map['mime'] == 'video/hevc' ? 'HEVC' : 'H.264',
      map['bitRate'] as int,
    );
  }

  /// Saves a video to the gallery. Throws [PlatformException] with the code
  /// "cancelled" after [cancelExport].
  Future<void> export(Map<String, Object?> scene, String name) =>
      _channel.invokeMethod('export', {'scene': scene, 'name': name});

  /// Languages of the phone's own speech model. Empty if it has none.
  Future<List<String>> speechLanguages() async =>
      await _channel.invokeListMethod<String>('speechLanguages') ?? const [];

  /// The words in the scene's sound, each with its start in ticks. Throws
  /// [PlatformException] with the code "cancelled" after [cancelSpeech].
  Future<List<(int, String)>> speech(
    Map<String, Object?> scene,
    String language,
  ) async => [
    for (final word in (await _channel.invokeListMethod<Map<Object?, Object?>>(
      'startSpeech',
      {'scene': scene, 'language': language},
    ))!)
      (microsToTicks(word['timeUs']! as int), word['text']! as String),
  ];
  Future<void> cancelSpeech() => _channel.invokeMethod('cancelSpeech');

  /// Saves a text file in Downloads.
  Future<void> saveText(String text, String fileName) =>
      _channel.invokeMethod('saveText', {'text': text, 'name': fileName});
  Future<void> cancelExport() => _channel.invokeMethod('cancelExport');
}

int ticksToMicros(int ticks) => ticks * 10 ~/ 7056;

/// Rounds up, so converting back gives the same microsecond.
int microsToTicks(int micros) => (micros * 7056 + 9) ~/ 10;

/// Describes a timeline for the engine, optionally in another size.
Map<String, Object?> sceneOf(
  Project project,
  Timeline timeline, {
  int? width,
  int? height,
  bool graded = true,
}) {
  Map<String, Object?> clip(Clip c, MediaItem media) {
    final start = ticksToMicros(c.start);
    return {
      'id': c.id,
      'path': media.path,
      'startUs': start,
      'durationUs': ticksToMicros(c.end) - start,
      'sourceInUs': ticksToMicros(c.sourceIn),
      'speed': c.speedPercent / 100,
      'speedCurve': [
        for (final p in c.speedCurve) [ticksToMicros(p.at), p.speed],
      ],
      'reversed': c.reversed,
      'keepPitch': !c.pitchFollowsSpeed,
      'mediaDurationUs': ticksToMicros(media.duration),
      if (c.freezeAt case final at?) 'freezeUs': ticksToMicros(at),
      'props': {
        for (final MapEntry(:key, :value) in c.props.entries)
          key.name: value.moves
              ? [
                  for (final k in value.keys)
                    [ticksToMicros(k.at), k.value, k.easing.name],
                ]
              : value.fixed,
      },
      'crop': c.crop.toJson(),
      'flipX': c.flipX,
      'flipY': c.flipY,
      'blend': c.blend.name,
      'fadeInUs': ticksToMicros(c.fadeIn),
      'fadeOutUs': ticksToMicros(c.fadeOut),
      'isImage': media.kind == MediaKind.image,
      if (media.kind == MediaKind.adjustment) 'isAdjustment': true,
      if (c.text case final text?) 'text': textOf(text, project),
      if (c.drawing case final drawing?) 'drawing': drawingOf(drawing),
      if (c.mask != null) 'mask': c.mask!.toJson(),
      if (c.key case final key?)
        'key': [...key.rgb, key.strength, key.edge, key.spill],
      if (graded && !c.grade.isNone && c.grade.strength > 0)
        'grade': gradeOf(c.grade, project),
    };
  }

  /// Sound overlaps for as long as the picture of a transition does.
  Map<String, Object?> sound(Track track, int i, MediaItem media) {
    final c = track.clips[i];
    final before = track.transitionHalf(i);
    final after = i + 1 < track.clips.length ? track.transitionHalf(i + 1) : 0;
    return clip(
      c.copyWith(
        start: c.start - before,
        duration: c.duration + before + after,
        sourceIn: c.sourceAt(c.start - before),
        fadeIn: before > 0 ? before * 2 : null,
        fadeOut: after > 0 ? after * 2 : null,
      ),
      media,
    );
  }

  return {
    'width': width ?? timeline.width,
    'height': height ?? timeline.height,
    'frameRateNum': timeline.frameRate.num,
    'frameRateDen': timeline.frameRate.den,
    'videoTracks': [
      for (final track in timeline.tracks)
        if (track.kind == TrackKind.video && !track.hidden)
          [
            for (final (i, c) in track.clips.indexed)
              {
                ...clip(c, project.mediaById(c.mediaId)),
                if (track.transitionHalf(i) case final half when half > 0) ...{
                  'transition': c.transition!.kind.name,
                  'transitionHalfUs': ticksToMicros(half),
                },
              },
          ],
    ],
    'audioClips': [
      for (final track in timeline.tracks)
        if (!track.muted)
          for (final (i, c) in track.clips.indexed)
            if (project.mediaById(c.mediaId) case final media
                when media.hasAudio && c.freezeAt == null && !_silent(c))
              sound(track, i, media),
    ],
  };
}

/// Text for the engine, which knows fonts by their Android names.
Map<String, Object?> textOf(TextContent text, Project project) => {
  ...text.toJson(),
  'family': text.font.family,
  if (text.fontId case final id?)
    'fontPath': project.fonts.firstWhere((f) => f.id == id).path,
};

/// The lines of a drawing, which the engine only has to connect.
Map<String, Object?> drawingOf(Drawing drawing) => {
  'reachX': drawing.reach.$1,
  'reachY': drawing.reach.$2,
  'strokes': [
    for (final s in drawing.strokes)
      {
        'color': s.color,
        'width': s.width,
        'filled': s.isFilled,
        'lines': [
          for (final line in s.lines)
            Float64List.fromList([
              for (final (x, y) in line) ...[x, y],
            ]),
        ],
      },
  ],
};

/// The numbers that the engine's shader needs.
Map<String, Object?> gradeOf(Grade g, Project project) {
  final warmth = g[GradeProp.temperature];
  final tint = g[GradeProp.tint];
  // Light of each colour, without changing the brightness of grey.
  final balance = [
    pow(2, 0.5 * warmth + 0.15 * tint),
    pow(2, -0.3 * tint),
    pow(2, -0.5 * warmth + 0.15 * tint),
  ];
  final grey = 0.2126 * balance[0] + 0.7152 * balance[1] + 0.0722 * balance[2];
  final light = pow(2, g[GradeProp.exposure]) / grey;

  List<double> wheel(Wheel w, double Function(double) convert) => [
    for (final v in (g.wheels[w] ?? const Rgb()).values) convert(v),
  ];

  double curve(CurveChannel channel, double x) {
    final points = g.curves[channel];
    return points == null ? x : curveAt(points, x);
  }

  return {
    'light': [for (final b in balance) (b * light).toDouble()],
    for (final p in const [
      GradeProp.brightness,
      GradeProp.contrast,
      GradeProp.highlights,
      GradeProp.shadows,
      GradeProp.whites,
      GradeProp.blacks,
      GradeProp.saturation,
      GradeProp.vibrance,
      GradeProp.fade,
      GradeProp.sharpen,
      GradeProp.denoise,
      GradeProp.vignette,
    ])
      p.name: g[p],
    'lift': wheel(Wheel.lift, (v) => v * 0.25),
    'gamma': wheel(Wheel.gamma, (v) => pow(2, -v).toDouble()),
    'gain': wheel(Wheel.gain, (v) => pow(2, v).toDouble()),
    'offset': wheel(Wheel.offset, (v) => v * 0.25),
    if (g.hsl.isNotEmpty)
      'hsl': [
        for (final band in HueBand.values)
          if (g.hsl[band] ?? const Hsl() case final v) ...[
            v.hue,
            v.saturation,
            v.luminance,
          ],
      ],
    // Red, green, blue for each of 256 input levels.
    if (g.curves.isNotEmpty)
      'curves': [
        for (var i = 0; i < 256; i++)
          for (final channel in const [
            CurveChannel.red,
            CurveChannel.green,
            CurveChannel.blue,
          ])
            curve(channel, curve(CurveChannel.master, i / 255)),
      ],
    if (g.lut case final use?) ...{
      'lutPath': project.luts.firstWhere((l) => l.id == use.lutId).path,
      'lutStrength': use.strength,
      'lutFirst': use.first,
    },
    'strength': g.strength,
  };
}

bool _silent(Clip c) {
  final volume = c.prop(ClipProp.volume);
  return !volume.moves && volume.fixed == 0;
}

/// Scales so the shorter side is [shortSide], keeping both sides even.
(int, int) scaledSize(Timeline timeline, int shortSide) {
  final scale =
      shortSide /
      (timeline.width < timeline.height ? timeline.width : timeline.height);
  int even(int side) => (side * scale / 2).round() * 2;
  return (even(timeline.width), even(timeline.height));
}
