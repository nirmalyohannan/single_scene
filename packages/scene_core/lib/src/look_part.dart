import 'model.dart';

/// The adjustments that one clip can take over from another. Speed is not one
/// of them, because it changes how long a clip is.
enum LookPart {
  colour('Colour', 'Its colours'),
  effects('Effects', 'Effects, such as blur and grain'),
  selections('Selections', 'Areas with colours of their own'),
  position('Position and size', 'Place, size, turn and tilt'),
  crop('Crop, corners and mirror', 'Cropping, round corners and mirroring'),
  opacity(
    'Opacity and blending',
    'Opacity and how it mixes with what is below',
  ),
  mask('Mask', 'Its mask'),
  edges('In and out', 'How it appears and leaves'),
  cutOut('Cut out', 'Green screen, or only the people'),
  sound('Sound', 'Volume, fades and sound effects');

  const LookPart(this.title, this.about);
  final String title;
  final String about;

  /// Whether [clip] has anything of this that could be copied.
  bool isIn(Clip clip) => switch (this) {
    colour => !clip.grade.isNone,
    effects => clip.props.keys.any((p) => p.isEffect),
    selections => clip.areas.isNotEmpty,
    position => clip.props.keys.any(
      (p) => p.isTilt || const {'x', 'y', 'scale', 'rotation'}.contains(p.name),
    ),
    crop =>
      !clip.crop.isNone ||
          clip.flipX ||
          clip.flipY ||
          clip.props.keys.any((p) => p.name == 'corners'),
    opacity =>
      clip.props.keys.any((p) => p.name == 'opacity') ||
          clip.blend.name != 'normal',
    mask => clip.mask != null,
    edges => clip.intro != null || clip.outro != null,
    cutOut => clip.key != null || clip.onlyPeople,
    sound =>
      clip.props.keys.any((p) => p.isSound) ||
          clip.fadeIn > 0 ||
          clip.fadeOut > 0 ||
          clip.pitchFollowsSpeed,
  };
}
