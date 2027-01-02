import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import 'media_engine.dart';

/// Pictures that show what filters, effects, transitions and the like do, on
/// photos that come with the app. They are made by the engine once and kept while the app runs.
class Samples extends ChangeNotifier {
  Samples(this._engine);
  final MediaEngine _engine;

  static const photo = 'assets/samples/photo.jpg';
  static String logPhoto(CameraLog log) =>
      'assets/samples/log/${log.name}.webp';
  static const _width = 240;
  static const _height = 216;

  /// By look, as JSON.
  final _looks = <String, Uint8List?>{};

  /// By effect, way of blending or shape.
  final _stills = <Object, Uint8List?>{};
  final _films = <Object, Film?>{};
  var _filming = Future<void>.value();
  var _disposed = false;

  /// What is wanted since the last time pictures were made.
  final _wanted = <String, (Grade, List<ResourceItem>)>{};

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// The photo with [grade], or null while it is being made or if it cannot be.
  /// A colour table that [grade] uses must be one of [luts].
  Uint8List? look(Grade grade, [List<ResourceItem> luts = const []]) {
    final key = jsonEncode(grade.toJson());
    if (!_looks.containsKey(key)) {
      _looks[key] = null;
      if (_wanted.isEmpty) scheduleMicrotask(_makeLooks);
      _wanted[key] = (grade, luts);
    }
    return _looks[key];
  }

  /// The photo with an effect, or null as in [look].
  Uint8List? effect(ClipProp effect) => _still(effect, {
    for (final p in ClipProp.values)
      if (p.isEffect) p: _layersOf(p),
  });

  /// One photo over the other.
  Uint8List? blend(Blend blend) => _still(blend, {
    for (final b in Blend.values)
      b: [
        const _Layer(),
        _Layer(media: 'second', blend: b, props: const {ClipProp.scale: 0.68}),
      ],
  });

  /// What a mask leaves of the photo, or for an area the part that it changes.
  /// [drawn] is the shape if [shape] is [MaskShape.free].
  Uint8List? shape(MaskShape shape, {DrawTool? drawn, required bool area}) =>
      _still(
        (shape, drawn, area),
        {
          for (final (s, tool) in const [
            (MaskShape.circle, null),
            (MaskShape.rectangle, null),
            (MaskShape.line, null),
            (MaskShape.band, null),
            (MaskShape.free, DrawTool.heart),
            (MaskShape.free, DrawTool.star),
          ])
            (s, tool, area): [
              if (area)
                const _Layer(
                  grade: Grade(
                    props: {GradeProp.saturation: -1, GradeProp.exposure: -1.5},
                  ),
                ),
              _Layer(
                mask: Mask(s, points: [if (tool != null) ..._outline(tool)]),
                props: {
                  if (s == MaskShape.band)
                    ClipProp.maskHeight: 0.45
                  else if (s != MaskShape.line) ...{
                    ClipProp.maskWidth: 0.75,
                    ClipProp.maskHeight: 0.75,
                  },
                },
              ),
            ],
        },
      );

  static List<(double, double)> _outline(DrawTool tool) =>
      Stroke(tool: tool, points: const [(-0.3, -0.3), (0.3, 0.3)]).lines.first;

  /// From one photo to the other and back, or null as in [look].
  Film? transition(TransitionKind? kind) =>
      _film((TransitionKind, kind), 9, () {
        const second = ticksPerSecond;
        Clip clip(String media, int start, int end) => Clip(
          id: '$start',
          mediaId: media,
          start: start,
          duration: end - start,
          transition: kind == null || start == 0
              ? null
              : Transition(kind, second * 7 ~/ 10),
        );
        return (
          36,
          [
            clip('photo', 0, second * 6 ~/ 10),
            clip('second', second * 6 ~/ 10, second * 18 ~/ 10),
            clip('photo', second * 18 ~/ 10, second * 24 ~/ 10),
          ],
        );
      });

  /// The photo as it appears alone, or as it leaves if it is [leaving].
  Film? edge(TransitionKind? kind, {required bool leaving}) =>
      _film(('edge', kind, leaving), leaving ? 15 : 9, () {
        const tenth = ticksPerSecond ~/ 10;
        final move = kind == null ? null : Transition(kind, 8 * tenth);
        return (
          24,
          [
            Clip(
              id: 'edge',
              mediaId: 'photo',
              start: leaving ? 0 : 2 * tenth,
              duration: 14 * tenth,
              intro: leaving ? null : move,
              outro: leaving ? move : null,
            ),
          ],
        );
      });

  /// Words that come in, or go out if they are [leaving].
  Film? words(TextMotion motion, {required bool leaving}) =>
      _film((motion, leaving), leaving ? 19 : 7, () {
        const tenth = ticksPerSecond ~/ 10;
        return (
          32,
          [
            Clip(
              id: 'words',
              mediaId: 'text',
              start: leaving ? 0 : tenth,
              duration: 17 * tenth,
              text: TextContent(
                'Say\nhello',
                size: 0.3,
                shadow: false,
                motionIn: leaving ? TextMotion.none : motion,
                motionOut: leaving ? motion : TextMotion.none,
                motionLength: 0.8,
              ),
            ),
          ],
        );
      });

  Uint8List? _still(Object key, Map<Object, List<_Layer>> all) {
    if (!_stills.containsKey(key)) {
      for (final k in all.keys) {
        _stills[k] = null;
      }
      scheduleMicrotask(() async {
        final pictures = await _make(all.values.toList(), {});
        if (pictures == null) return;
        for (final (i, k) in all.keys.indexed) {
          _stills[k] = pictures[i];
        }
        _tell();
      });
    }
    return _stills[key];
  }

  /// One after another, so that the engine can do other things in between.
  Film? _film(Object key, int still, (int, List<Clip>) Function() scene) {
    if (!_films.containsKey(key)) {
      _films[key] = null;
      _filming = _filming.then((_) async {
        if (_disposed) return;
        final (length, clips) = scene();
        final frames = await _render(
          [clips],
          {},
          [for (var i = 0; i < length; i++) i],
          frameRate: Film.frameRate,
          size: const (160, 144),
        );
        if (frames == null) return;
        _films[key] = Film(frames, still);
        _tell();
      });
    }
    return _films[key];
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _makeLooks() async {
    final wanted = {..._wanted};
    _wanted.clear();
    final pictures = await _make(
      [
        for (final (grade, _) in wanted.values) [_Layer(grade: grade)],
      ],
      {for (final (_, luts) in wanted.values) ...luts},
    );
    if (pictures == null) return;
    for (final (i, key) in wanted.keys.indexed) {
      _looks[key] = pictures[i];
    }
    _tell();
  }

  /// Several pictures over each other for what only movement shows.
  static List<_Layer> _layersOf(ClipProp p) => switch (p) {
    ClipProp.fxShake => const [
      _Layer(props: {ClipProp.scale: 1.2}),
      _Layer(
        props: {
          ClipProp.scale: 1.2,
          ClipProp.x: 0.07,
          ClipProp.y: -0.04,
          ClipProp.rotation: 3,
          ClipProp.opacity: 0.5,
        },
      ),
      _Layer(
        props: {
          ClipProp.scale: 1.2,
          ClipProp.x: -0.06,
          ClipProp.y: 0.04,
          ClipProp.rotation: -3,
          ClipProp.opacity: 0.35,
        },
      ),
    ],
    ClipProp.fxPulse => const [
      _Layer(),
      _Layer(props: {ClipProp.scale: 1.18, ClipProp.opacity: 0.5}),
      _Layer(props: {ClipProp.scale: 1.36, ClipProp.opacity: 0.35}),
    ],
    // Bright and dark, side by side.
    ClipProp.fxFlicker => const [
      _Layer(grade: Grade(props: {GradeProp.exposure: 0.5})),
      _Layer(
        grade: Grade(props: {GradeProp.exposure: -1.2}),
        props: {ClipProp.maskRotation: 90},
        mask: Mask(MaskShape.line),
      ),
    ],
    ClipProp.fxGlow || ClipProp.fxGrain || ClipProp.fxLines => [
      _Layer(props: {p: 1}),
    ],
    _ => [
      _Layer(props: {p: 0.6}),
    ],
  };

  /// One picture for each entry of [pictures], or null if it did not work: the
  /// cards then show the plain photo.
  Future<List<Uint8List>?> _make(
    List<List<_Layer>> pictures,
    Set<ResourceItem> luts,
  ) {
    // Each is seen for a second, long enough for effects that move.
    const second = ticksPerSecond;
    return _render(
      [
        for (var layer = 0; layer < 3; layer++)
          [
            for (final (i, layers) in pictures.indexed)
              if (layers.elementAtOrNull(layer) case final l?)
                Clip(
                  id: '$i $layer',
                  mediaId: l.media,
                  start: i * second,
                  duration: second,
                  grade: l.grade,
                  mask: l.mask,
                  blend: l.blend,
                  props: {
                    for (final MapEntry(:key, :value) in l.props.entries)
                      key: Animated(value.toDouble()),
                  },
                ),
          ],
      ],
      luts,
      [for (var i = 0; i < pictures.length; i++) i * 30 + 12],
      frameRate: 30,
      size: const (_width, _height),
    );
  }

  Future<List<Uint8List>?> _render(
    List<List<Clip>> tracks,
    Set<ResourceItem> luts,
    List<int> frames, {
    required int frameRate,
    required (int, int) size,
  }) async {
    try {
      final (width, height) = size;
      final timeline = Timeline(
        id: 't',
        name: '',
        width: width,
        height: height,
        frameRate: FrameRate(frameRate),
        tracks: [
          for (final (i, clips) in tracks.indexed)
            Track(id: '$i', kind: TrackKind.video, clips: clips),
        ],
      );
      return await _engine.stills(
        Project(
          id: 'samples',
          name: '',
          media: [
            for (final name in ['photo', 'second'])
              MediaItem(
                id: name,
                kind: MediaKind.image,
                path: await _file(name),
                name: '',
                duration: 0,
                width: _width * 2,
                height: _height * 2,
              ),
          ],
          luts: luts.toList(),
          timelines: [timeline],
        ),
        timeline,
        frames,
        longest: width,
      );
    } on Object catch (e) {
      debugPrint('No pictures for the cards: $e');
      return null;
    }
  }

  /// A photo as a file, which the engine needs. Android may delete it.
  static Future<String> _file(String name) async {
    final file = File('${Directory.systemTemp.path}/single_scene_$name.jpg');
    final bytes = await rootBundle.load('assets/samples/$name.jpg');
    // An update of the app may bring another photo.
    if (!await file.exists() || await file.length() != bytes.lengthInBytes) {
      await file.writeAsBytes(Uint8List.sublistView(bytes));
    }
    return file.path;
  }
}

/// A short moving picture that starts again at its end.
class Film {
  const Film(this.frames, this.still);
  static const frameRate = 15;
  final List<Uint8List> frames;

  /// The frame for people who do not want movement.
  final int still;
}

class _Layer {
  const _Layer({
    this.media = 'photo',
    this.grade = Grade.none,
    this.props = const {},
    this.mask,
    this.blend = Blend.normal,
  });
  final String media;
  final Grade grade;
  final Map<ClipProp, num> props;
  final Mask? mask;
  final Blend blend;
}
