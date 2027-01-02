import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/choice_row.dart';

/// A named style that can be put on any text, in every project.
class SavedTextStyle {
  const SavedTextStyle(this.name, this.look);

  /// Takes the style of [text]. A project's own fonts stay in that project, so
  /// the phone's font is used instead.
  factory SavedTextStyle.of(String name, TextContent text) => SavedTextStyle(
    name,
    TextContent.fromJson({
      ...text.toJson(),
      'text': _words,
      if (packFont(text.fontId) == null) 'fontId': null,
      'wordStarts': const <int>[],
    }),
  );

  static const _words = 'Aa';
  final String name;

  /// Its words mean nothing.
  final TextContent look;

  Map<String, Object?> toJson() => {'name': name, 'look': look.toJson()};

  factory SavedTextStyle.fromJson(Map<String, Object?> j) => SavedTextStyle(
    j['name'] as String,
    TextContent.fromJson((j['look'] as Map).cast<String, Object?>()),
  );
}

const builtInTextStyles = [
  SavedTextStyle('Plain', TextContent('Aa')),
  SavedTextStyle(
    'Caption',
    TextContent(
      'Aa',
      size: 0.045,
      shadow: false,
      background: '#B0000000',
      boxRoom: 0.25,
      boxRound: 0.2,
    ),
  ),
  SavedTextStyle(
    'Label',
    TextContent(
      'Aa',
      color: '#000000',
      shadow: false,
      background: '#FFCC00',
      boxRoom: 0.2,
      boxRound: 0.1,
    ),
  ),
  SavedTextStyle(
    'Neon',
    TextContent(
      'Aa',
      size: 0.08,
      shadowColor: '#FFFF2D95',
      shadowDistance: 0,
      shadowBlur: 0.35,
      shadowSpread: 0.15,
      motionIn: TextMotion.flicker,
      motionLength: 0.8,
      motionOutLength: 0.4,
    ),
  ),
  SavedTextStyle(
    'Comic',
    TextContent(
      'Aa',
      fontId: 'pack:anton',
      size: 0.09,
      color: '#FFCC00',
      outline: 0.5,
      shadowColor: '#FF000000',
      shadowDistance: 0.12,
      shadowAngle: 45,
      shadowBlur: 0,
      motionIn: TextMotion.pop,
    ),
  ),
  SavedTextStyle(
    'Title',
    TextContent(
      'Aa',
      size: 0.1,
      bold: false,
      letterSpacing: 0.2,
      shadowBlur: 0.3,
      shadowColor: '#80000000',
      motionIn: TextMotion.blur,
      motionOut: TextMotion.fade,
      motionLength: 1,
      motionOutLength: 0.6,
    ),
  ),
];

/// Two letters that look about like [look] in a video.
class TextStyleSample extends StatelessWidget {
  const TextStyleSample(this.look, {super.key});
  final TextContent look;

  @override
  Widget build(BuildContext context) {
    const size = 26.0;
    final pack = packFont(look.fontId);
    final heavy = look.font == TextFont.heavy;
    final style = TextStyle(
      fontSize: size,
      height: 1.2,
      fontFamily: pack?.file ?? look.font.family,
      fontWeight: heavy
          ? FontWeight.w900
          : look.bold
          ? FontWeight.w700
          : FontWeight.w400,
      fontStyle: look.italic ? FontStyle.italic : null,
      letterSpacing: look.letterSpacing * size,
      fontVariations: [
        if (pack?.weighted ?? false)
          FontVariation.weight(look.bold ? 700 : 400),
      ],
    );
    Widget words(TextStyle style) =>
        Text(look.text, maxLines: 1, softWrap: false, style: style);
    return Center(
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: size * look.boxRoom),
        decoration: look.background == null
            ? null
            : BoxDecoration(
                color: parseColor(look.background!),
                borderRadius: BorderRadius.circular(size * look.boxRound),
              ),
        child: Stack(
          children: [
            if (look.outline > 0)
              words(
                style.copyWith(
                  foreground: Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeJoin = StrokeJoin.round
                    ..strokeWidth = size * look.outline / 4
                    ..color = parseColor(look.outlineColor),
                ),
              ),
            words(
              style.copyWith(
                color: parseColor(look.color),
                shadows: [
                  if (look.shadow)
                    Shadow(
                      color: parseColor(look.shadowColor),
                      offset: Offset.fromDirection(
                        look.shadowAngle * 3.14159 / 180,
                        size * look.shadowDistance,
                      ),
                      blurRadius: size * look.shadowBlur,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
