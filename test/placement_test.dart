import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:scene_core/scene_core.dart';
import 'package:single_scene/editor/placement.dart';

void main() {
  final timeline = Timeline(
    id: 't',
    name: 'T',
    width: 320,
    height: 240,
    frameRate: const FrameRate(30),
  );
  const square = MediaItem(
    id: 'm',
    kind: MediaKind.image,
    path: '/i',
    name: 'i',
    width: 64,
    height: 64,
  );
  const view = Size(320, 240);

  // The same cases as placesTurnsCropsAndMirrors in SceneTest.kt.
  List<Offset> corners(Clip clip) =>
      Placement.of(clip, square, timeline, 0).corners(view);
  const clip = Clip(id: 'c', mediaId: 'm', start: 0, duration: 10);

  test('the outline matches what the engine draws', () {
    expect(corners(clip).first, const Offset(40, 0));
    final small = clip
        .withProp(ClipProp.scale, const Animated(0.5))
        .withProp(ClipProp.x, const Animated(0.25))
        .withProp(ClipProp.y, const Animated(-0.25));
    expect(corners(small)[0], const Offset(180, 0));
    expect(corners(small)[2], const Offset(300, 120));
  });

  test('turning keeps the shape', () {
    final turned = corners(
      clip.withProp(ClipProp.rotation, const Animated(90)),
    );
    // The top left corner goes to the top right.
    expect(turned.first.dx, closeTo(280, 1e-6));
    expect(turned.first.dy, closeTo(0, 1e-6));
  });

  // The same case as tiltsInSpace in SceneTest.kt.
  test('a tilted picture is found by touch', () {
    final tilted = clip.withProp(ClipProp.tiltY, const Animated(60));
    final [_, right, low, _] = corners(tilted);
    expect(right.dx, closeTo(207.6, 0.1));
    expect(right.dy, closeTo(120 - 95.3, 0.1));
    expect(low.dy, closeTo(120 + 95.3, 0.1));
    final place = Placement.of(
      tilted
          .withProp(ClipProp.tiltX, const Animated(-20))
          .withProp(ClipProp.skewX, const Animated(15))
          .withProp(ClipProp.rotation, const Animated(70)),
      square,
      timeline,
      0,
    );
    final at = place.part(place.corners(view)[1], view);
    expect(at.dx, closeTo(1, 1e-6));
    expect(at.dy, closeTo(0, 1e-6));
  });

  test('values stick to a target only when close', () {
    expect(stick(0.01, 0, 0.015), 0);
    expect(stick(0.02, 0, 0.015), 0.02);
  });

  test('filling leaves no bars, also when cropped', () {
    for (final crop in [const Crop(), const Crop(top: 0.6)]) {
      final c = clip.copyWith(crop: crop);
      final filled = c.withProp(
        ClipProp.scale,
        Animated(coverScale(c, square, timeline)),
      );
      final size = Placement.of(filled, square, timeline, 0).size;
      expect([size.width, size.height], contains(closeTo(1, 1e-9)));
      expect(size.width, greaterThan(1 - 1e-9));
      expect(size.height, greaterThan(1 - 1e-9));
    }
  });

  // The same cases as masksShowOnlyTheirPart in SceneTest.kt.
  test('the mask outline matches what the engine draws', () {
    Clip masked(MaskShape shape, [Map<ClipProp, double> values = const {}]) {
      var c = clip.copyWith(mask: () => Mask(shape));
      for (final MapEntry(:key, :value) in {
        ClipProp.maskWidth: 0.5,
        ClipProp.maskHeight: 0.5,
        ...values,
      }.entries) {
        c = c.withProp(key, Animated(value));
      }
      return c;
    }

    void check(
      Clip c,
      List<(double, double)> inside,
      List<(double, double)> outside,
    ) {
      final edge = Placement.of(c, square, timeline, 0).maskEdge(c, 0, view);
      for (final (x, y) in inside) {
        expect(edge.contains(Offset(x, y)), isTrue, reason: '$x,$y');
      }
      for (final (x, y) in outside) {
        expect(edge.contains(Offset(x, y)), isFalse, reason: '$x,$y');
      }
    }

    check(
      masked(MaskShape.circle),
      [(160, 120), (216, 120), (160, 64)],
      [(224, 120), (160, 56), (210, 70)],
    );
    check(
      masked(MaskShape.circle, {ClipProp.maskX: 0.25, ClipProp.maskY: -0.25}),
      [(220, 60), (270, 60)],
      [(160, 120), (150, 60)],
    );
    check(
      masked(MaskShape.rectangle, {
        ClipProp.maskHeight: 0.25,
        ClipProp.maskRotation: 90,
      }),
      [(160, 64), (134, 176)],
      [(104, 120), (126, 120)],
    );
  });

  test('a touch is found in a turned picture', () {
    final turned = Placement.of(
      clip.withProp(ClipProp.rotation, const Animated(90)),
      square,
      timeline,
      0,
    );
    // The picture's top left corner is now at the top right.
    final at = turned.inside(const Offset(268, 24), view)!;
    expect(at.dx, closeTo(0.1, 1e-6));
    expect(at.dy, closeTo(0.05, 1e-6));
    expect(turned.inside(const Offset(20, 120), view), isNull);
  });
}
