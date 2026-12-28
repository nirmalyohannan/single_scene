import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import 'media_engine.dart';

/// Pictures that show what filters and effects do, on a photo that comes with
/// the app. They are made by the engine once and kept while the app runs.
class Samples extends ChangeNotifier {
  Samples(this._engine);
  final MediaEngine _engine;

  static const photo = 'assets/samples/photo.jpg';
  static String logPhoto(CameraLog log) =>
      'assets/samples/log/${log.name}.webp';
  static const _width = 240;
  static const _height = 216;

  final _looks = <String, Uint8List?>{};
  final _effects = <ClipProp, Uint8List>{};
  var _askedEffects = false;

  /// What is wanted since the last time pictures were made.
  final _wanted = <String, (Grade, List<ResourceItem>)>{};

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
  Uint8List? effect(ClipProp effect) {
    if (!_askedEffects) {
      _askedEffects = true;
      scheduleMicrotask(_makeEffects);
    }
    return _effects[effect];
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
    notifyListeners();
  }

  Future<void> _makeEffects() async {
    final all = [
      for (final p in ClipProp.values)
        if (p.isEffect) p,
    ];
    final pictures = await _make([for (final p in all) _layersOf(p)], {});
    if (pictures == null) return;
    for (final (i, p) in all.indexed) {
      _effects[p] = pictures[i];
    }
    notifyListeners();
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
  ) async {
    // Each is seen for a second, long enough for effects that move.
    const second = ticksPerSecond;
    try {
      final timeline = Timeline(
        id: 't',
        name: '',
        width: _width,
        height: _height,
        frameRate: const FrameRate(30),
        tracks: [
          for (var layer = 0; layer < 3; layer++)
            Track(
              id: '$layer',
              kind: TrackKind.video,
              clips: [
                for (final (i, layers) in pictures.indexed)
                  if (layer < layers.length)
                    Clip(
                      id: '$i $layer',
                      mediaId: 'photo',
                      start: i * second,
                      duration: second,
                      grade: layers[layer].grade,
                      mask: layers[layer].mask,
                      props: {
                        for (final MapEntry(:key, :value)
                            in layers[layer].props.entries)
                          key: Animated(value.toDouble()),
                      },
                    ),
              ],
            ),
        ],
      );
      return await _engine.stills(
        Project(
          id: 'samples',
          name: '',
          media: [
            MediaItem(
              id: 'photo',
              kind: MediaKind.image,
              path: await _file(),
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
        [for (var i = 0; i < pictures.length; i++) i * 30 + 12],
        longest: _width,
      );
    } on Object catch (e) {
      debugPrint('No pictures for the cards: $e');
      return null;
    }
  }

  /// The photo as a file, which the engine needs. Android may delete it.
  static Future<String> _file() async {
    final file = File('${Directory.systemTemp.path}/single_scene_sample.jpg');
    final bytes = await rootBundle.load(photo);
    // An update of the app may bring another photo.
    if (!await file.exists() || await file.length() != bytes.lengthInBytes) {
      await file.writeAsBytes(Uint8List.sublistView(bytes));
    }
    return file.path;
  }
}

class _Layer {
  const _Layer({this.grade = Grade.none, this.props = const {}, this.mask});
  final Grade grade;
  final Map<ClipProp, num> props;
  final Mask? mask;
}
