import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/sample_card.dart';
import '../widgets/scene_icons.dart';
import 'editor_controller.dart';

String _phoneFont(TextFont font) => switch (font) {
  TextFont.sans => 'Sans',
  TextFont.condensed => 'Narrow',
  TextFont.heavy => 'Heavy',
  TextFont.serif => 'Serif',
  TextFont.mono => 'Mono',
  TextFont.casual => 'Casual',
  TextFont.script => 'Script',
};

/// What the user calls the font of [text].
String fontName(TextContent text, Project project) =>
    packFont(text.fontId)?.name ??
    project.fonts.where((f) => f.id == text.fontId).firstOrNull?.name ??
    _phoneFont(text.font);

/// The fonts for the script of [text], or null if its letters are Latin.
FontGroup? fittingFonts(TextContent text) {
  const scripts = [
    (0x0600, 0x06FF, FontGroup.arabic),
    (0x0900, 0x097F, FontGroup.devanagari),
    (0x0980, 0x09FF, FontGroup.bengali),
    (0x0A00, 0x0A7F, FontGroup.gurmukhi),
    (0x0A80, 0x0AFF, FontGroup.gujarati),
    (0x0B80, 0x0BFF, FontGroup.tamil),
    (0x0C00, 0x0C7F, FontGroup.telugu),
    (0x0C80, 0x0CFF, FontGroup.kannada),
    (0x0D00, 0x0D7F, FontGroup.malayalam),
  ];
  for (final rune in text.text.runes) {
    for (final (from, to, group) in scripts) {
      if (rune >= from && rune <= to) return group;
    }
  }
  return null;
}

/// The fonts of [group], or all, each with the words of [clip] or, if [short],
/// with its first word.
List<SampleCard> fontCards(
  EditorController c,
  Clip clip, {
  FontGroup? group,
  bool short = false,
}) {
  final text = clip.text!;
  final line = text.text.trim().split('\n').first;
  final words = short ? line.split(RegExp(r'\s')).first : line;
  SampleCard card(
    String name,
    TextStyle style,
    bool selected,
    Map<String, Object?> choice,
  ) => SampleCard.drawn(
    name,
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Center(
        child: Text(
          // Enough to see the letters. More would make them too small.
          short ? '${words.characters.take(6)}' : words,
          maxLines: short ? 1 : 2,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(fontSize: short ? 18 : 22, color: Colors.white),
        ),
      ),
    ),
    selected: selected,
    onTap: () => c.edit('text_set', {'clipId': clip.id, ...choice}),
  );
  return [
    if (group == null) ...[
      for (final font in c.project.fonts)
        card(
          font.name,
          TextStyle(fontFamily: font.id),
          text.fontId == font.id,
          {'fontId': font.id},
        ),
      for (final font in TextFont.values)
        card(
          _phoneFont(font),
          TextStyle(
            fontFamily: font.family,
            fontWeight: font == TextFont.heavy ? FontWeight.w900 : null,
          ),
          text.fontId == null && text.font == font,
          {'font': font.name},
        ),
    ],
    for (final font in packFonts)
      if (group == null || font.group == group)
        card(
          font.name,
          TextStyle(
            fontFamily: font.file,
            fontVariations: [
              if (font.weighted) FontVariation.weight(text.bold ? 700 : 400),
            ],
          ),
          text.fontId == font.id,
          {'fontId': font.id},
        ),
  ];
}

final _loaded = <String>{};

/// Makes the project's own fonts known, to show words in them. Flutter then
/// draws the words again by itself.
Future<void> loadFonts(Project project) async {
  for (final font in project.fonts) {
    if (!_loaded.add(font.id)) continue;
    try {
      final bytes = await File(font.path).readAsBytes();
      final loader = FontLoader(font.id)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    } on Exception {
      // The name is still shown.
    }
  }
}

/// Every font, shown with the user's own words.
class FontSheet extends StatefulWidget {
  const FontSheet({super.key, required this.controller});
  final EditorController controller;

  @override
  State<FontSheet> createState() => _FontSheetState();
}

class _FontSheetState extends State<FontSheet> {
  /// Null shows all.
  late FontGroup? _group = switch (_c.selected?.$2.text) {
    final text? => fittingFonts(text),
    null => null,
  };

  EditorController get _c => widget.controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      final clip = _c.selected?.$2;
      final text = clip?.text;
      if (clip == null || text == null) return const SizedBox.shrink();
      loadFonts(_c.project);
      final cards = fontCards(_c, clip, group: _group);
      return SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.5,
          child: Column(
            children: [
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    ActionChip(
                      avatar: const Icon(SceneIcons.add, size: 18),
                      label: const Text('Your own'),
                      onPressed: _c.importFont,
                    ),
                    for (final group in [null, ...FontGroup.values])
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: ChoiceChip(
                          showCheckmark: false,
                          label: Text(group?.label ?? 'All'),
                          selected: _group == group,
                          onSelected: (_) => setState(() => _group = group),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, size) {
                    const gap = 10.0;
                    final columns = (size.maxWidth / 180).ceil();
                    final width =
                        (size.maxWidth - 32 - gap * (columns - 1)) / columns;
                    return GridView.builder(
                      key: ValueKey(_group),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: gap,
                        crossAxisSpacing: gap,
                        mainAxisExtent: SampleCardView.heightOf(context),
                      ),
                      itemCount: cards.length,
                      itemBuilder: (_, i) =>
                          SampleCardView(cards[i], width: width),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
