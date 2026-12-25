import 'dart:math';
import 'dart:ui';

import 'package:scene_core/scene_core.dart';

/// Where a clip is drawn, in parts of the frame. Turned around its middle.
class Placement {
  const Placement(this.centre, this.size, this.degrees);
  final Offset centre;
  final Size size;
  final double degrees;

  /// The same calculation as SceneRenderer.look in Kotlin.
  /// Text has a size of its own, [textSize], in parts of the frame.
  factory Placement.of(
    Clip clip,
    MediaItem media,
    Timeline t,
    int ticks, {
    Size? textSize,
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
      textSize == null
          ? Size(
              scale * (shape > frame ? 1 : shape / frame),
              scale * (shape > frame ? frame / shape : 1),
            )
          : Size(
              scale * textSize.width * clip.crop.width,
              scale * textSize.height * clip.crop.height,
            ),
      clip.valueAt(ClipProp.rotation, ticks),
    );
  }

  /// The corners on a canvas of [view] size.
  List<Offset> corners(Size view) {
    final angle = degrees * pi / 180;
    final middle = Offset(centre.dx * view.width, centre.dy * view.height);
    return [
      for (final (x, y) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)])
        () {
          final dx = x * size.width * view.width / 2;
          final dy = y * size.height * view.height / 2;
          return middle +
              Offset(
                dx * cos(angle) - dy * sin(angle),
                dx * sin(angle) + dy * cos(angle),
              );
        }(),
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
