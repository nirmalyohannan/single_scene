import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:scene_core/scene_core.dart';

/// Where a clip is drawn, in parts of the frame. Turned around its middle.
class Placement {
  const Placement(
    this.centre,
    this.size,
    this.degrees, {
    this.tilt = Offset.zero,
    this.skew = Offset.zero,
    this.near = 0.5,
  });
  final Offset centre;
  final Size size;
  final double degrees;

  /// How a picture leans in space and is slanted, in degrees. See Tilt in
  /// Compositor.kt.
  final Offset tilt;
  final Offset skew;
  final double near;

  /// The same calculation as SceneRenderer.look in Kotlin.
  /// Text and drawings have a size of their own, [ownSize], in parts of the
  /// frame.
  factory Placement.of(
    Clip clip,
    MediaItem media,
    Timeline t,
    int ticks, {
    Size? ownSize,
  }) {
    final frame = t.width / t.height;
    final aspect = media.width > 0 && media.height > 0
        ? media.width / media.height
        : frame;
    final shape = aspect * clip.crop.width / clip.crop.height;
    final scale = clip.valueAt(ClipProp.scale, ticks);
    return Placement(
      Offset(
        0.5 + clip.valueAt(ClipProp.x, ticks),
        0.5 + clip.valueAt(ClipProp.y, ticks),
      ),
      ownSize == null
          ? Size(
              scale * (shape > frame ? 1 : shape / frame),
              scale * (shape > frame ? frame / shape : 1),
            )
          : Size(
              scale * ownSize.width * clip.crop.width,
              scale * ownSize.height * clip.crop.height,
            ),
      clip.valueAt(ClipProp.rotation, ticks),
      tilt: Offset(
        clip.valueAt(ClipProp.tiltX, ticks),
        clip.valueAt(ClipProp.tiltY, ticks),
      ),
      skew: Offset(
        clip.valueAt(ClipProp.skewX, ticks),
        clip.valueAt(ClipProp.skewY, ticks),
      ),
      near: clip.valueAt(ClipProp.perspective, ticks),
    );
  }

  /// Takes distances from the middle of the flat picture to places on a canvas
  /// of [view] size. The same calculation as the vertex shader in
  /// Compositor.kt.
  Matrix4 matrix(Size view) {
    double rad(double degrees) => degrees * pi / 180;
    final (sx, cx) = (sin(rad(tilt.dx)), cos(rad(tilt.dx)));
    final (sy, cy) = (sin(rad(tilt.dy)), cos(rad(tilt.dy)));
    final (kx, ky) = (tan(rad(skew.dx)), tan(rad(skew.dy)));
    final (s, c) = (sin(rad(degrees)), cos(rad(degrees)));
    final reach = max(size.width * view.width, size.height * view.height);
    final q = 1.2 * near / max(reach, 1e-9);

    /// Where a step of one goes: along, down, and its part of the depth.
    (double, double, double) step(double x, double y) {
      final leaning = (x * cy + y * sx * sy, y * cx);
      final (a, b) = (
        leaning.$1 + kx * leaning.$2,
        leaning.$2 + ky * leaning.$1,
      );
      return (a * c - b * s, a * s + b * c, (x * sy - y * sx * cy) * q);
    }

    final middle = Offset(centre.dx * view.width, centre.dy * view.height);
    final (ax, ay, aw) = step(1, 0);
    final (bx, by, bw) = step(0, 1);
    return Matrix4(
      ax + middle.dx * aw,
      ay + middle.dy * aw,
      0,
      aw, //
      bx + middle.dx * bw,
      by + middle.dy * bw,
      0,
      bw, //
      0,
      0,
      1,
      0, //
      middle.dx,
      middle.dy,
      0,
      1,
    );
  }

  /// Where in the drawn part of the picture a point of the [view] is, from 0
  /// to 1 in both directions, or null outside it.
  Offset? inside(Offset point, Size view) {
    final at = part(point, view);
    return (Offset.zero & const Size(1, 1)).contains(at) ? at : null;
  }

  /// Like [inside], but also for points outside the picture.
  Offset part(Offset point, Size view) {
    final from = MatrixUtils.transformPoint(
      Matrix4.inverted(matrix(view)),
      point,
    );
    return Offset(
      from.dx / (size.width * view.width) + 0.5,
      from.dy / (size.height * view.height) + 0.5,
    );
  }

  /// A distance on the screen as the unturned picture sees it.
  Offset turnBack(Offset distance) {
    final angle = -degrees * pi / 180;
    return Offset(
      distance.dx * cos(angle) - distance.dy * sin(angle),
      distance.dx * sin(angle) + distance.dy * cos(angle),
    );
  }

  /// The edge of the clip's mask on a canvas of [view] size. The same
  /// calculation as Compositor.setMask in Kotlin.
  Path maskEdge(Clip clip, int ticks, Size view) {
    double now(ClipProp p) => clip.valueAt(p, ticks);
    final across = size.width * view.width;
    final down = size.height * view.height;
    final side = min(across, down);
    final box = Rect.fromCenter(
      center: Offset.zero,
      width: now(ClipProp.maskWidth) * side,
      height: now(ClipProp.maskHeight) * side,
    );
    final long = view.longestSide * 4;
    final path = Path();
    switch (clip.mask!.shape) {
      case MaskShape.line:
        path
          ..moveTo(-long, 0)
          ..lineTo(long, 0);
      case MaskShape.band:
        for (final y in [box.top, box.bottom]) {
          path
            ..moveTo(-long, y)
            ..lineTo(long, y);
        }
      case MaskShape.circle:
        path.addOval(box);
      case MaskShape.rectangle:
        path.addRRect(
          RRect.fromRectAndRadius(
            box,
            Radius.circular(now(ClipProp.maskRound) * box.shortestSide / 2),
          ),
        );
      case MaskShape.people || MaskShape.object:
        break; // Wherever they are.
      case MaskShape.free:
        final (w, h) = clip.mask!.reach;
        path.addPolygon([
          for (final (x, y) in clip.mask!.points)
            Offset(x / w * box.width, y / h * box.height),
        ], true);
    }
    final place = matrix(view)
      ..translateByDouble(
        now(ClipProp.maskX) * across,
        now(ClipProp.maskY) * down,
        0,
        1,
      )
      ..rotateZ(now(ClipProp.maskRotation) * pi / 180);
    return path.transform(place.storage);
  }

  /// The corners on a canvas of [view] size.
  List<Offset> corners(Size view) {
    final to = matrix(view);
    return [
      for (final (x, y) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)])
        MatrixUtils.transformPoint(
          to,
          Offset(
            x * size.width * view.width / 2,
            y * size.height * view.height / 2,
          ),
        ),
    ];
  }
}

/// The smallest size at which an unturned [clip] leaves no bars.
double coverScale(Clip clip, MediaItem media, Timeline t) {
  final fitted = Placement.of(
    clip.withProp(ClipProp.scale, const Animated(1)),
    media,
    t,
    clip.start,
  ).size;
  return 1 / min(fitted.width, fitted.height);
}

/// Rounds to [target] when close, so centring and straightening are easy.
double stick(double value, double target, double reach) =>
    (value - target).abs() <= reach ? target : value;
