import 'dart:math';

/// The speed at one moment of a clip's footage. Between points it changes
/// evenly along the footage; before the first and after the last it is steady.
class SpeedPoint {
  const SpeedPoint(this.at, this.speed);

  /// Position on the clip's footage clock, in ticks.
  final int at;

  /// 1 is normal speed.
  final double speed;
}

double speedAt(List<SpeedPoint> curve, num at) {
  if (at <= curve.first.at) return curve.first.speed;
  for (var i = 1; i < curve.length; i++) {
    final b = curve[i];
    if (at >= b.at) continue;
    final a = curve[i - 1];
    return a.speed + (b.speed - a.speed) * (at - a.at) / (b.at - a.at);
  }
  return curve.last.speed;
}

/// How long the footage from [from] to [to] plays. Negative if [to] is first.
/// The engine has the same formulas in Retime.kt.
double playTime(List<SpeedPoint> curve, num from, num to) {
  if (to < from) return -playTime(curve, to, from);
  var time = 0.0;
  var at = from.toDouble();
  for (final edge in [
    for (final p in curve)
      if (p.at > from && p.at < to) p.at.toDouble(),
    to.toDouble(),
  ]) {
    final a = speedAt(curve, at);
    final b = speedAt(curve, edge);
    time += (b - a).abs() < 1e-9
        ? (edge - at) / a
        : (edge - at) * log(b / a) / (b - a);
    at = edge;
  }
  return time;
}

/// Where the footage is after playing for [time] from [from]. A negative time
/// goes back.
double advance(List<SpeedPoint> curve, num from, num time) {
  final back = time < 0;
  var left = time.abs().toDouble();
  var at = from.toDouble();
  final edges = [
    for (final p in back ? curve.reversed : curve)
      if (back ? p.at < from : p.at > from) p.at.toDouble(),
  ];
  for (final edge in edges) {
    final needed = playTime(curve, at, edge).abs();
    if (needed >= left) {
      final v = speedAt(curve, at);
      // Speed gained per tick of footage in the direction of travel.
      final k = (speedAt(curve, edge) - v) / (edge - at).abs();
      final way = (k * left).abs() < 1e-9
          ? v * left
          : v * (exp(k * left) - 1) / k;
      return back ? at - way : at + way;
    }
    left -= needed;
    at = edge;
  }
  final way = speedAt(curve, at) * left;
  return back ? at - way : at + way;
}
