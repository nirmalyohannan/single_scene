import 'package:scene_core/scene_core.dart';

/// Moves [ticks] to the closest of [targets] within [reach], if there is one.
int snapTo(int ticks, Iterable<int> targets, int reach) {
  var best = ticks;
  var distance = reach + 1;
  for (final target in targets) {
    final d = (target - ticks).abs();
    if (d < distance) {
      best = target;
      distance = d;
    }
  }
  return best;
}

/// Where [clip] goes in its track after being dragged by [offset] ticks.
///
/// The edge in the direction of travel counts, so passing half of the
/// neighbour is enough however long [clip] is.
int dropIndex(List<Clip> clips, Clip clip, int offset) {
  final edge = offset < 0 ? clip.start + offset : clip.end + offset;
  return clips
      .where((c) => c.id != clip.id && c.start + c.duration ~/ 2 < edge)
      .length;
}

/// How far the edges of [clip] can be trimmed, as (earliest start, latest end).
///
/// With [ripple], neighbours move out of the way, so only the length of the
/// media counts and the start may even go below zero.
(int, int) trimLimits(
  Track track,
  Clip clip,
  MediaItem media,
  FrameRate rate, {
  required bool ripple,
}) {
  const farAway = 24 * 3600 * ticksPerSecond;
  var first = -farAway;
  var last = clip.end + farAway;
  if (media.kind != MediaKind.image) {
    first = clip.start - clip.sourceIn * 100 ~/ clip.speedPercent;
    last =
        clip.start +
        (media.duration - clip.sourceIn) * 100 ~/ clip.speedPercent;
  }
  if (!ripple) {
    if (first < 0) first = 0;
    for (final c in track.clips) {
      if (c.end <= clip.start && c.end > first) first = c.end;
      if (c.start >= clip.end && c.start < last) last = c.start;
    }
  }
  // Whole frames inside the limits.
  final frame = rate.ticksPerFrame;
  return ((first / frame).ceil() * frame, (last / frame).floor() * frame);
}
