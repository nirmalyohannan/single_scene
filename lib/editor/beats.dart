import 'dart:math';

/// Finds the beat of music with a steady pulse, in seconds.
///
/// [onsets] says how strongly new sounds start in each hundredth of a second.
/// Follows "Beat Tracking by Dynamic Programming" (Ellis, 2007): find the
/// tempo, then the evenly spaced moments that hit the most onsets.
/// Empty if there is no clear pulse.
List<double> findBeats(List<double> onsets) {
  const perSecond = 100;
  final n = onsets.length;
  if (n < 4 * perSecond) return const [];

  // Compared with the second around it, so quiet parts count too.
  final sums = List.filled(n + 1, 0.0);
  for (var i = 0; i < n; i++) {
    sums[i + 1] = sums[i] + onsets[i];
  }
  final strength = [
    for (var i = 0; i < n; i++)
      if ((max(0, i - 50), min(n, i + 50)) case (final a, final b))
        max(0.0, onsets[i] - (sums[b] - sums[a]) / (b - a)),
  ];
  final power = strength.fold(0.0, (sum, v) => sum + v * v) / n;
  if (power < 1e-9) return const [];
  final scale = 1 / sqrt(power);
  for (var i = 0; i < n; i++) {
    strength[i] *= scale;
  }
  // Players are never exact to a hundredth of a second.
  double smooth(int i) {
    var sum = 0.0;
    for (var d = -3; d <= 3; d++) {
      final at = i + d;
      if (at >= 0 && at < n) sum += strength[at] * exp(-d * d / 3);
    }
    return sum;
  }

  final local = [for (var i = 0; i < n; i++) smooth(i)];
  final mean = local.fold(0.0, (sum, v) => sum + v) / n;

  /// How alike the music is to itself [lag] later.
  double alike(int lag) {
    if (lag >= n) return 0;
    var sum = 0.0;
    for (var i = lag; i < n; i++) {
      sum += (local[i] - mean) * (local[i - lag] - mean);
    }
    return sum / (n - lag);
  }

  // 50 to 200 beats a minute, preferring those near 120.
  var period = 0;
  var best = 0.0;
  for (var lag = 30; lag <= 120; lag++) {
    final octaves = log(lag / 50) / ln2;
    final score =
        (alike(lag) + 0.5 * alike(lag * 2)) * exp(-0.6 * octaves * octaves);
    if (score > best) {
      best = score;
      period = lag;
    }
  }
  if (period == 0 || alike(period) < 0.12 * alike(0)) return const [];

  // The best chain of beats that ends at each moment.
  final total = List.filled(n, 0.0);
  final before = List.filled(n, -1);
  for (var i = 0; i < n; i++) {
    var top = 0.0;
    for (var gap = period ~/ 2; gap <= period * 2 && gap <= i; gap++) {
      final off = log(gap / period);
      final score = total[i - gap] - 100 * off * off;
      if (score > top) {
        top = score;
        before[i] = i - gap;
      }
    }
    total[i] = local[i] + top;
  }
  var last = max(0, n - period);
  for (var i = last; i < n; i++) {
    if (total[i] > total[last]) last = i;
  }
  final beats = <int>[];
  for (var i = last; i >= 0; i = before[i]) {
    beats.add(i);
  }

  // Leave out beats that were only guessed before the start and after the end.
  double around(int i) =>
      local.sublist(max(0, i - 5), min(n, i + 6)).reduce(max);
  final typical = beats.fold(0.0, (sum, i) => sum + around(i)) / beats.length;
  while (beats.isNotEmpty && around(beats.last) < 0.3 * typical) {
    beats.removeLast();
  }
  while (beats.isNotEmpty && around(beats.first) < 0.3 * typical) {
    beats.removeAt(0);
  }
  return [for (final i in beats.reversed) i / perSecond];
}
