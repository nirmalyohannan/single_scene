/// Ticks per second. Divides evenly into every common video frame rate,
/// including the 1001-based ones, and into 44.1 and 48 kHz audio samples.
const int ticksPerSecond = 705600000;

/// An exact frame rate such as 30/1 or 30000/1001.
class FrameRate {
  const FrameRate(this.num, [this.den = 1]);

  final int num;
  final int den;

  static const supported = [
    FrameRate(24000, 1001),
    FrameRate(24),
    FrameRate(25),
    FrameRate(30000, 1001),
    FrameRate(30),
    FrameRate(50),
    FrameRate(60000, 1001),
    FrameRate(60),
  ];

  int get ticksPerFrame => ticksPerSecond * den ~/ num;

  int toTicks(int frames) => frames * ticksPerFrame;

  /// The last whole frame at or before [ticks].
  int floorFrame(int ticks) => ticks ~/ ticksPerFrame;

  /// The frame boundary closest to [ticks].
  int nearestFrame(int ticks) => (ticks + ticksPerFrame ~/ 2) ~/ ticksPerFrame;

  String toJson() => '$num/$den';

  /// Reads "30000/1001" or "30". Throws [FormatException] if unsupported.
  factory FrameRate.parse(String text) {
    final parts = text.split('/');
    final n = int.tryParse(parts.first);
    final d = parts.length == 1 ? 1 : int.tryParse(parts.last);
    for (final rate in supported) {
      if (parts.length <= 2 && rate.num == n && rate.den == d) return rate;
    }
    throw FormatException('Unsupported frame rate', text);
  }

  @override
  bool operator ==(Object other) =>
      other is FrameRate && other.num == num && other.den == den;

  @override
  int get hashCode => Object.hash(num, den);

  @override
  String toString() => toJson();
}
