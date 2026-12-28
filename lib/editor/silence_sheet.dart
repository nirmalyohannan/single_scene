import 'dart:math';

import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/setting_slider.dart';
import 'editor_controller.dart';
import 'silence.dart';

/// Finds the pauses in a clip and cuts them out together.
class SilenceSheet extends StatefulWidget {
  const SilenceSheet({super.key, required this.controller, required this.clip});
  final EditorController controller;
  final Clip clip;

  @override
  State<SilenceSheet> createState() => _SilenceSheetState();
}

class _SilenceSheetState extends State<SilenceSheet> {
  List<double>? _levels;

  /// Null until the sound has been measured.
  double? _quiet;
  static const _usualQuiet = 0.03;
  static const _usualShortest = 0.5;
  static const _usualMargin = 0.1;
  double _shortest = _usualShortest;
  double _margin = _usualMargin;

  static double _inDb(double level) =>
      (20 * log(level) / ln10).clamp(-48, -6).toDouble();

  EditorController get _c => widget.controller;
  FrameRate get _rate => _c.timeline.frameRate;

  int _frames(double seconds) =>
      _rate.nearestFrame((seconds * ticksPerSecond).round());

  void _measure() {
    if (_levels != null) return;
    final media = _c.project.mediaById(widget.clip.mediaId);
    final peaks = _c.waveform(media);
    if (peaks == null) return;
    _levels = frameLevels(peaks, widget.clip, media, _rate);
    _quiet = quietLevel(_levels!) ?? _usualQuiet;
  }

  void _cut(List<(int, int)> silences) {
    _c.cutOut(widget.clip, silences);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      _measure();
      final levels = _levels;
      final silences = levels == null
          ? const <(int, int)>[]
          : findSilences(
              levels,
              quiet: _quiet!,
              shortest: _frames(_shortest),
              margin: _frames(_margin),
            );
      final frames = silences.fold(0, (sum, s) => sum + s.$2 - s.$1);
      final seconds = _rate.toTicks(frames) / ticksPerSecond;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Cut silences',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              if (levels == null)
                const LinearProgressIndicator()
              else ...[
                SizedBox(
                  height: 48,
                  child: CustomPaint(
                    painter: _Levels(
                      levels,
                      silences,
                      _quiet!,
                      Theme.of(context).colorScheme,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                ...packed([
                  SettingSlider(
                    label: 'Quieter than',
                    // Steps that sound alike, as ears hear them.
                    value: 20 * log(_quiet!) / ln10,
                    min: -48,
                    max: -6,
                    normal: _inDb(quietLevel(levels) ?? _usualQuiet),
                    format: (v) => '${v.round()} dB',
                    onChanged: (v) =>
                        setState(() => _quiet = pow(10, v / 20).toDouble()),
                  ),
                  SettingSlider(
                    label: 'Longer than',
                    value: _shortest,
                    min: 0.2,
                    max: 3,
                    normal: _usualShortest,
                    format: (v) => '${v.toStringAsFixed(1)} s',
                    onChanged: (v) => setState(() => _shortest = v),
                  ),
                  SettingSlider(
                    label: 'Keep edges',
                    value: _margin,
                    min: 0,
                    max: 0.5,
                    normal: _usualMargin,
                    format: (v) => '${v.toStringAsFixed(2)} s',
                    onChanged: (v) => setState(() => _margin = v),
                  ),
                ]),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: silences.isEmpty ? null : () => _cut(silences),
                child: Text(
                  silences.isEmpty
                      ? 'No silences found'
                      : 'Cut ${silences.length}, '
                            '${seconds.toStringAsFixed(1)} s shorter',
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// The loudness of the clip, with the parts that will go in red.
class _Levels extends CustomPainter {
  const _Levels(this.levels, this.silences, this.quiet, this.colors);
  final List<double> levels;
  final List<(int, int)> silences;
  final double quiet;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = size.width / levels.length;
    for (final (from, to) in silences) {
      canvas.drawRect(
        Rect.fromLTRB(from * frame, 0, to * frame, size.height),
        Paint()..color = colors.error.withValues(alpha: 0.35),
      );
    }
    final line = Paint()
      ..color = colors.onSurface
      ..strokeWidth = 1;
    final step = (levels.length / size.width).ceil().clamp(1, levels.length);
    for (var i = 0; i < levels.length; i += step) {
      var peak = 0.0;
      for (var k = i; k < i + step && k < levels.length; k++) {
        if (levels[k] > peak) peak = levels[k];
      }
      canvas.drawLine(
        Offset(i * frame, size.height),
        Offset(i * frame, size.height * (1 - peak)),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_Levels old) =>
      old.quiet != quiet ||
      old.levels != levels ||
      old.silences.toString() != silences.toString();
}
