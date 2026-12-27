import 'animation.dart';
import 'grade.dart';
import 'mask.dart';

/// A part of a clip's picture with colours and effects of its own, on top of
/// those of the whole clip. It moves with the clip.
class Area {
  const Area({
    required this.id,
    required this.mask,
    this.props = const {},
    this.grade = Grade.none,
  });
  final String id;

  /// Which part. Unlike a clip's mask it can also be the people.
  final Mask mask;

  /// The place of the mask, and effects. Only what [has] allows.
  final Map<ClipProp, Animated> props;
  final Grade grade;

  static const most = 8;

  /// Whether an area has [p] of its own.
  static bool has(ClipProp p) =>
      p.isMask ||
      // These move the whole picture.
      p.isEffect && p != ClipProp.fxShake && p != ClipProp.fxPulse;

  Area withProps(Map<ClipProp, Animated> props) =>
      Area(id: id, mask: mask, props: props, grade: grade);

  Map<String, Object?> toJson() => {
    'id': id,
    'mask': mask.toJson(),
    if (props.isNotEmpty)
      'props': {
        for (final MapEntry(:key, :value) in props.entries)
          key.name: value.toJson(),
      },
    if (!grade.isNone || grade.range != null || grade.strength != 1)
      'grade': grade.toJson(),
  };

  factory Area.fromJson(Map<String, Object?> j) => Area(
    id: j['id']! as String,
    mask: Mask.fromJson(j['mask']! as List),
    props: {
      for (final e in ((j['props'] ?? const {}) as Map).entries)
        ClipProp.values.byName(e.key as String): Animated.fromJson(e.value),
    },
    grade: j['grade'] == null
        ? Grade.none
        : Grade.fromJson((j['grade']! as Map).cast<String, Object?>()),
  );
}
