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

enum TextMotion { none, fade, rise, pop, type }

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
  });

  static const minSize = 0.01;
  static const maxSize = 0.5;

  final String text;
  final TextFont font;

  /// One of the project's own fonts, used instead of [font].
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
    for (final c in [color, outlineColor, ?background]) {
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
  );
}
