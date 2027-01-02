/// A number on a clip that can change over time.
enum ClipProp {
  x(0, -4, 4, 'Horizontal position. 0 is centred, 1 is one frame width right'),
  y(0, -4, 4, 'Vertical position. 0 is centred, 1 is one frame height down'),
  scale(1, 0.01, 20, 'Size. 1 fits the frame'),
  rotation(0, -3600, 3600, 'Clockwise turn in degrees'),
  tiltX(
    0,
    -80,
    80,
    'Leans the picture in space, in degrees: its top goes back',
  ),
  tiltY(
    0,
    -80,
    80,
    'Turns the picture in space, in degrees: its right side goes back',
  ),
  skewX(
    0,
    -45,
    45,
    'Slants it sideways, in degrees: its lower edge goes right',
  ),
  skewY(0, -45, 45, 'Slants it upright, in degrees: its right edge goes down'),
  perspective(
    0.5,
    0,
    1,
    'How near the viewer of a tilted picture is: 0 is far away, without '
    'perspective',
  ),
  corners(
    0,
    0,
    1,
    'Rounds the corners of the picture, after cropping. 1 is half of its '
    'shorter side, which makes a square a circle. Not for text and drawings',
  ),
  opacity(1, 0, 1, '0 is invisible, 1 is solid'),
  volume(1, 0, 4, '0 is silent, 1 is original'),
  maskX(0, -2, 2, "Mask's middle. 0 is the clip's middle, 0.5 its right edge"),
  maskY(0, -2, 2, "Mask's middle. 0 is the clip's middle, 0.5 its lower edge"),
  maskWidth(0.6, 0, 8, "Mask's width. 1 is the clip's shorter side"),
  maskHeight(0.6, 0, 8, "Mask's height. 1 is the clip's shorter side"),
  maskRotation(0, -3600, 3600, "Mask's clockwise turn in degrees"),
  maskRound(0, 0, 1, 'Corners of a rectangle mask. 1 is fully round'),
  maskFeather(0, 0, 1, "Soft edge of the mask. 1 is the clip's shorter side"),
  drawn(1, 0, 1, 'How much of a drawing is there, in the order it was drawn'),
  focusBlur(
    0,
    0,
    1,
    'Blurs what is nearer or further than focusAt, like a large lens. Needs '
    'the depth of the clip',
  ),
  focusAt(1, 0, 1, 'What is sharp: 1 is the nearest thing, 0 the furthest'),
  fxBlur(0, 0, 1, 'Effect: out of focus'),
  fxGlow(0, 0, 1, 'Effect: light parts shine'),
  fxPixels(0, 0, 1, 'Effect: large pixels'),
  fxWave(0, 0, 1, 'Effect: moves like water'),
  fxGlitch(0, 0, 1, 'Effect: strips jump sideways, as on a broken screen'),
  fxSplit(0, 0, 1, 'Effect: red and blue move apart'),
  fxLines(0, 0, 1, 'Effect: lines of an old screen'),
  fxGrain(0, 0, 1, 'Effect: film grain'),
  fxFlicker(0, 0, 1, 'Effect: brightness of an old projector'),
  fxShake(0, 0, 1, 'Effect: handheld camera'),
  fxPulse(0, 0, 1, 'Effect: small zooms, twice a second from its start'),
  sndPitch(0, -12, 12, 'Sound: higher or lower, in semitones'),
  sndClean(0, 0, 1, 'Sound: removes steady noise, such as wind or hiss'),
  sndDuck(
    0,
    0,
    1,
    'Sound: gets quieter while clips without this can be heard. For music '
    'under speech',
  ),
  sndEcho(0, 0, 1, 'Sound effect: echo'),
  sndRoom(0, 0, 1, 'Sound effect: large room'),
  sndPhone(0, 0, 1, 'Sound effect: heard through a telephone'),
  sndRobot(0, 0, 1, 'Sound effect: robot voice');

  const ClipProp(this.initial, this.min, this.max, this.description);
  final double initial;
  final double min;
  final double max;
  final String description;

  /// Effects are off at 0 and change the whole frame on a colour layer.
  bool get isEffect => name.startsWith('fx');

  /// Places a mask on the clip.
  bool get isMask => name.startsWith('mask');

  /// Leans or slants the picture.
  bool get isTilt =>
      const {tiltX, tiltY, skewX, skewY, perspective}.contains(this);

  /// Changes what is heard, not what is seen.
  bool get isSound => this == volume || name.startsWith('snd');
}

/// How a value moves from one keyframe to the next.
enum Easing {
  linear,
  hold,
  easeInOut,
  easeIn,
  easeOut;

  /// The engine has the same formulas in Animated.kt.
  double apply(double t) => switch (this) {
    linear => t,
    hold => 0,
    easeInOut => t * t * (3 - 2 * t),
    easeIn => t * t,
    easeOut => t * (2 - t),
  };
}

class Keyframe {
  const Keyframe(this.at, this.value, [this.easing = Easing.linear]);

  /// Position in the media, in ticks. Trims, splits and speed changes
  /// therefore leave a keyframe on the same moment of the footage.
  final int at;
  final double value;

  /// Used from this keyframe to the next.
  final Easing easing;
}

/// A fixed value, or one that follows keyframes.
class Animated {
  const Animated(this.fixed) : keys = const [];

  Animated.keyed(List<Keyframe> keys)
    : keys = List.unmodifiable([...keys]..sort((a, b) => a.at.compareTo(b.at))),
      fixed = 0;

  final double fixed;

  /// Empty if the value does not change.
  final List<Keyframe> keys;

  bool get moves => keys.isNotEmpty;

  double valueAt(int source) {
    if (keys.isEmpty) return fixed;
    if (source <= keys.first.at) return keys.first.value;
    for (var i = 1; i < keys.length; i++) {
      final b = keys[i];
      if (source >= b.at) continue;
      final a = keys[i - 1];
      final t = a.easing.apply((source - a.at) / (b.at - a.at));
      return a.value + (b.value - a.value) * t;
    }
    return keys.last.value;
  }

  Object toJson() => keys.isEmpty
      ? fixed
      : [
          for (final k in keys) [k.at, k.value, k.easing.name],
        ];

  factory Animated.fromJson(Object? json) => json is num
      ? Animated(json.toDouble())
      : Animated.keyed([
          for (final k in (json as List).cast<List>())
            Keyframe(
              k[0] as int,
              (k[1] as num).toDouble(),
              Easing.values.byName(k[2] as String),
            ),
        ]);
}

/// How a picture mixes with what is below it.
enum Blend {
  normal('Normal'),
  add('Add'),
  screen('Screen'),
  multiply('Multiply'),
  overlay('Overlay'),
  softLight('Soft light'),
  hardLight('Hard light'),
  lighten('Lighten'),
  darken('Darken'),
  dodge('Dodge'),
  burn('Burn'),
  difference('Difference'),

  /// The colour of the upper picture with the brightness of the lower one.
  color('Colour'),

  /// The other way round.
  luminosity('Brightness');

  const Blend(this.label);
  final String label;
}

/// Parts cut off a picture, each from 0 to 1 of its size.
class Crop {
  const Crop({this.left = 0, this.top = 0, this.right = 0, this.bottom = 0});
  final double left;
  final double top;
  final double right;
  final double bottom;

  static const none = Crop();
  bool get isNone => left == 0 && top == 0 && right == 0 && bottom == 0;
  double get width => 1 - left - right;
  double get height => 1 - top - bottom;

  List<double> toJson() => [left, top, right, bottom];

  factory Crop.fromJson(List<Object?> j) {
    double at(int i) => (j[i] as num).toDouble();
    return Crop(left: at(0), top: at(1), right: at(2), bottom: at(3));
  }
}

/// Named by the way that the picture moves; [slide] and [wipe] go to the left.
enum TransitionKind {
  dissolve('Dissolve'),
  black('Through black'),
  white('Through white'),
  flash('Flash'),
  blur('Blur'),
  slide('Slide'),
  slideRight('Slide right'),
  slideUp('Slide up'),
  slideDown('Slide down'),
  cover('Cover'),
  whip('Whip'),
  whipUp('Whip up'),
  zoomIn('Zoom in'),
  zoomOut('Zoom out'),
  spin('Spin'),
  wipe('Wipe'),
  wipeRight('Wipe right'),
  wipeUp('Wipe up'),
  wipeDown('Wipe down'),
  diagonal('Diagonal'),
  doors('Doors'),
  circle('Circle'),
  clock('Clock'),
  blinds('Blinds'),
  glitch('Glitch'),
  pixels('Pixels'),
  ripple('Ripple');

  const TransitionKind(this.label);
  final String label;

  /// Those that also work with only one clip, which appears from nothing or
  /// leaves. There, [black] would be the same as [dissolve].
  static final edges = [
    for (final k in values)
      if (k != black) k,
  ];

  /// What it is called where there is only one clip.
  String get edgeLabel => switch (this) {
    dissolve => 'Fade',
    white => 'White',
    _ => label,
  };
}

/// How a clip takes over from the one before it on its track. Centred on the
/// cut, using footage beyond it, so it does not change any timing.
class Transition {
  const Transition(this.kind, this.duration);
  final TransitionKind kind;

  /// Whole length in ticks, half on each side of the cut.
  final int duration;

  List<Object> toJson() => [kind.name, duration];

  factory Transition.fromJson(List<Object?> j) =>
      Transition(TransitionKind.values.byName(j[0] as String), j[1] as int);
}
