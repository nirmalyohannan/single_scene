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

  test('values stick to a target only when close', () {
    expect(stick(0.01, 0, 0.015), 0);
    expect(stick(0.02, 0, 0.015), 0.02);
  });
}
