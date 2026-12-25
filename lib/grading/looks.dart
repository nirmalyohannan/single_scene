import 'package:scene_core/scene_core.dart';

/// A named grade that can be put on any clip.
class Look {
  const Look(this.name, this.grade);
  final String name;
  final Grade grade;

  Map<String, Object?> toJson() => {'name': name, 'grade': grade.toJson()};

  factory Look.fromJson(Map<String, Object?> j) => Look(
    j['name'] as String,
    Grade.fromJson((j['grade'] as Map).cast<String, Object?>()),
  );
}

const builtInLooks = [
  Look(
    'Clean',
    Grade(
      props: {
        GradeProp.contrast: 0.15,
        GradeProp.shadows: 0.15,
        GradeProp.vibrance: 0.2,
      },
    ),
  ),
  Look(
    'Golden',
    Grade(
      props: {
        GradeProp.temperature: 0.35,
        GradeProp.highlights: -0.25,
        GradeProp.vibrance: 0.2,
        GradeProp.fade: 0.15,
      },
      wheels: {Wheel.gain: Rgb(0.08, 0.02, -0.08)},
    ),
  ),
  Look(
    'Teal and orange',
    Grade(
      props: {GradeProp.contrast: 0.25, GradeProp.vibrance: 0.15},
      wheels: {
        Wheel.lift: Rgb(-0.12, 0.02, 0.12),
        Wheel.gain: Rgb(0.12, 0.02, -0.12),
      },
    ),
  ),
  Look(
    'Film',
    Grade(
      props: {
        GradeProp.saturation: -0.15,
        GradeProp.fade: 0.35,
        GradeProp.vignette: 0.15,
      },
      curves: {
        CurveChannel.master: [(0, 0.03), (0.25, 0.21), (0.75, 0.8), (1, 0.97)],
      },
    ),
  ),
  Look(
    'Cold night',
    Grade(
      props: {
        GradeProp.exposure: -0.5,
        GradeProp.temperature: -0.4,
        GradeProp.contrast: 0.3,
        GradeProp.saturation: -0.2,
      },
    ),
  ),
  Look(
    'Vivid',
    Grade(
      props: {
        GradeProp.contrast: 0.2,
        GradeProp.saturation: 0.2,
        GradeProp.vibrance: 0.4,
      },
    ),
  ),
  Look(
    'Black and white',
    Grade(props: {GradeProp.saturation: -1, GradeProp.contrast: 0.3}),
  ),
];
