enum TextFont {
  sans('sans-serif'),
  condensed('sans-serif-condensed'),
  heavy('sans-serif-black'),
  serif('serif'),
  mono('monospace'),
  casual('casual'),
  script('cursive');

  const TextFont(this.family);

  /// The name Android knows it by.
  final String family;
}

enum TextSide { left, center, right }

/// How words appear. They leave in the same way backwards.
enum TextMotion {
  none('Cut'),
  fade('Fade'),
  rise('Rise'),
  fall('Fall'),
  pop('Pop'),
  type('Type'),

  /// In from the left, out to the right.
  slide('Slide'),

  /// In from the right, out to the left.
  slideLeft('Slide left'),

  /// In from below the frame, out above it.
  slideUp('Slide up'),

  /// Large at first, or getting large.
  zoom('Zoom'),

  /// Out of focus.
  blur('Blur'),

  /// Falls from above and bounces.
  bounce('Bounce'),

  /// Half a turn while growing.
  spin('Spin'),

  /// Like a sign on a nail.
  swing('Swing'),

  /// Turns over from its edge.
  flip('Flip'),

  /// Wide and flat at first.
  stretch('Stretch'),

  /// Uncovered from its first letter on.
  wipe('Wipe'),

  /// Like a neon light that is switched on.
  flicker('Flicker'),
  glitch('Glitch'),

  /// Letters move apart from the middle.
  spread('Spread'),

  /// One line after another comes up from behind an edge.
  lines('Line by line'),

  /// One word after another fades in.
  words('Word by word'),

  /// One word after another pops up.
  wordsPop('Words pop'),

  /// One letter after another rises.
  letters('Letter by letter'),
  lettersPop('Letters pop'),
  lettersFall('Letters fall'),

  /// Letters fade in, in no order.
  lettersMixed('Letters mixed');

  const TextMotion(this.label);
  final String label;
}

/// Words shown by a clip, and their style.
class TextContent {
  const TextContent(
    this.text, {
    this.font = TextFont.sans,
    this.fontId,
    this.size = 0.06,
    this.color = '#FFFFFF',
    this.bold = true,
    this.italic = false,
    this.align = TextSide.center,
    this.outline = 0,
    this.outlineColor = '#000000',
    this.shadow = true,
    this.background,
    this.motionIn = TextMotion.none,
    this.motionOut = TextMotion.none,
    this.motionLength = defaultMotionLength,
    this.highlight,
    this.wordStarts = const [],
  });

  static const defaultMotionLength = 0.4;
  static const minMotionLength = 0.1;
  static const maxMotionLength = 5.0;

  static const minSize = 0.01;
  static const maxSize = 0.5;

  final String text;
  final TextFont font;

  /// One of the project's own fonts or a [PackFont], used instead of [font].
  final String? fontId;

  /// Height of a line, as a part of the frame's height.
  final double size;

  /// Colours are "#RRGGBB" or "#AARRGGBB".
  final String color;
  final bool bold;
  final bool italic;
  final TextSide align;

  /// Thickness from 0 to 1.
  final double outline;
  final String outlineColor;
  final bool shadow;

  /// A box behind the words, or null for none.
  final String? background;
  final TextMotion motionIn;
  final TextMotion motionOut;

  /// How long appearing and leaving take, in seconds. Typing has its own speed.
  final double motionLength;

  /// The colour of the word that is being said, or null for none.
  final String? highlight;

  /// When each word is said, on the clip's footage clock. If the number is not
  /// that of the words, they share the clip's time by their length.
  final List<int> wordStarts;

  /// The engine splits words in the same way.
  List<String> get words => [
    for (final w in text.split(RegExp(r'\s+')))
      if (w.isNotEmpty) w,
  ];

  /// Shares [length] between the words, starting at [from].
  List<int> evenStarts(int from, int length) {
    final total = words.fold(0, (n, w) => n + w.length);
    var before = 0;
    return [
      for (final w in words)
        from + length * ((before += w.length) - w.length) ~/ total,
    ];
  }

  TextContent withWordStarts(List<int> starts) =>
      TextContent.fromJson({...toJson(), 'wordStarts': starts});

  TextContent withMotion({TextMotion? motionIn, TextMotion? motionOut}) =>
      TextContent.fromJson({
        ...toJson(),
        'motionIn': (motionIn ?? this.motionIn).name,
        'motionOut': (motionOut ?? this.motionOut).name,
      });

  /// The first rule that is broken, or null.
  String? get problem {
    if (text.trim().isEmpty) return 'the text is empty';
    if (text.length > 2000) return 'the text is too long';
    if (!(size >= minSize && size <= maxSize)) {
      return 'the text size must be from $minSize to $maxSize';
    }
    if (!(outline >= 0 && outline <= 1)) {
      return 'the outline must be from 0 to 1';
    }
    final valid = RegExp(r'^#([0-9a-fA-F]{2})?[0-9a-fA-F]{6}$');
    if (!(motionLength >= minMotionLength && motionLength <= maxMotionLength)) {
      return 'the motion must take $minMotionLength to $maxMotionLength seconds';
    }
    for (var i = 1; i < wordStarts.length; i++) {
      if (wordStarts[i] < wordStarts[i - 1]) {
        return 'the words must be said in order';
      }
    }
    for (final c in [color, outlineColor, ?background, ?highlight]) {
      if (!valid.hasMatch(c)) return '"$c" is not a colour like #FFCC00';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'text': text,
    'font': font.name,
    if (fontId != null) 'fontId': fontId,
    'size': size,
    'color': color,
    'bold': bold,
    'italic': italic,
    'align': align.name,
    'outline': outline,
    'outlineColor': outlineColor,
    'shadow': shadow,
    'background': background,
    'motionIn': motionIn.name,
    'motionOut': motionOut.name,
    if (motionLength != defaultMotionLength) 'motionLength': motionLength,
    if (highlight != null) 'highlight': highlight,
    if (wordStarts.isNotEmpty) 'wordStarts': wordStarts,
  };

  factory TextContent.fromJson(Map<String, Object?> j) => TextContent(
    j['text']! as String,
    font: TextFont.values.byName(j['font']! as String),
    fontId: j['fontId'] as String?,
    size: (j['size']! as num).toDouble(),
    color: j['color']! as String,
    bold: j['bold']! as bool,
    italic: j['italic']! as bool,
    align: TextSide.values.byName(j['align']! as String),
    outline: (j['outline']! as num).toDouble(),
    outlineColor: j['outlineColor']! as String,
    shadow: j['shadow']! as bool,
    background: j['background'] as String?,
    motionIn: TextMotion.values.byName(j['motionIn']! as String),
    motionOut: TextMotion.values.byName(j['motionOut']! as String),
    motionLength:
        (j['motionLength'] as num?)?.toDouble() ?? defaultMotionLength,
    highlight: j['highlight'] as String?,
    wordStarts: List.unmodifiable(
      (j['wordStarts'] as List? ?? const []).cast<int>(),
    ),
  );
}
