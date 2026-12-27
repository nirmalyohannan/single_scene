import 'dart:math';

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

/// The start closest to [wanted] at which [length] fits between [clips], which
/// are in order. There is always room after the last one.
int nearestFree(List<Clip> clips, int wanted, int length) {
  int? best;
  var from = 0;
  void gap(int? to) {
    if (to != null && to - from < length) return;
    final last = to == null ? max(from, wanted) : to - length;
    final start = wanted.clamp(from, last);
    if (best == null || (start - wanted).abs() < (best! - wanted).abs()) {
      best = start;
    }
  }

  for (final c in clips) {
    gap(c.start);
    from = max(from, c.end);
  }
  gap(null);
  return best!;
}

/// The first start from [wanted] on at which [length] fits between [clips].
int nextFree(List<Clip> clips, int wanted, int length) {
  var start = wanted;
  for (final c in clips) {
    if (c.end > start && c.start < start + length) start = c.end;
  }
  return start;
}

/// Which of the rows with these [heights] is at [y]. Above and below them, the
/// first and the last.
int rowAt(List<double> heights, double y) {
  var bottom = 0.0;
  for (final (i, height) in heights.indexed) {
    bottom += height;
    if (y < bottom) return i;
  }
  return heights.length - 1;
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
  if (!clip.isStill(media)) {
    first = clip.ticksAt(0);
    last = clip.ticksAt(media.duration);
    // A nested timeline can have become shorter than its clip.
    if (last < clip.end) last = clip.end;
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

/// Where [clip] can start when slid between its neighbours, as (earliest,
/// latest). Null without a clip right before and right after it.
(int, int)? slideLimits(
  Track track,
  Clip clip,
  MediaItem Function(Clip) mediaOf,
  FrameRate rate,
) {
  final before = track.clips.where((c) => c.end == clip.start).firstOrNull;
  final after = track.clips.where((c) => c.start == clip.end).firstOrNull;
  if (before == null || after == null) return null;
  (int, int) reach(Clip c) =>
      trimLimits(track, c, mediaOf(c), rate, ripple: true);
  final frame = rate.ticksPerFrame;
  return (
    max(before.start + frame, reach(after).$1 - clip.duration),
    min(reach(before).$2, after.end - frame - clip.duration),
  );
}
