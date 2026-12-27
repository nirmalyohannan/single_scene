import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scene_core/scene_core.dart';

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

/// Every font, shown with the user's own words.
class FontSheet extends StatefulWidget {
  const FontSheet({super.key, required this.controller});
  final EditorController controller;

  @override
  State<FontSheet> createState() => _FontSheetState();
}

class _FontSheetState extends State<FontSheet> {
  /// Null shows all.
  late FontGroup? _group = _fitting();

  EditorController get _c => widget.controller;

  /// The fonts for the script of the words, if they are not in Latin letters.
  FontGroup? _fitting() {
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
    for (final rune in _c.selected?.$2.text?.text.runes ?? const <int>[]) {
      for (final (from, to, group) in scripts) {
        if (rune >= from && rune <= to) return group;
      }
    }
    return null;
  }

  static final _loaded = <String>{};

  /// Makes the project's own fonts known, to show words in them.
  Future<void> _load(ResourceItem font) async {
    if (!_loaded.add(font.id)) return;
    try {
      final bytes = await File(font.path).readAsBytes();
      final loader = FontLoader(font.id)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      if (mounted) setState(() {});
    } on Exception {
      // The name is still shown.
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      final clip = _c.selected?.$2;
      final text = clip?.text;
      if (clip == null || text == null) return const SizedBox.shrink();
      final words = text.text.trim().split('\n').first;
      Widget row(
        String name,
        TextStyle style,
        bool selected,
        Map<String, Object?> choice,
      ) => ListTile(
        selected: selected,
        title: Text(
          words,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(fontSize: 22),
        ),
        subtitle: Text(name),
        trailing: selected ? const Icon(SceneIcons.check) : null,
        onTap: () => _c.edit('text_set', {'clipId': clip.id, ...choice}),
      );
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
                child: ListView(
                  children: [
                    if (_group == null) ...[
                      for (final font in _c.project.fonts)
                        () {
                          _load(font);
                          return row(
                            '${font.name} · yours',
                            TextStyle(fontFamily: font.id),
                            text.fontId == font.id,
                            {'fontId': font.id},
                          );
                        }(),
                      for (final font in TextFont.values)
                        row(
                          _phoneFont(font),
                          TextStyle(fontFamily: font.family),
                          text.fontId == null && text.font == font,
                          {'font': font.name},
                        ),
                    ],
                    for (final font in packFonts)
                      if (_group == null || font.group == _group)
                        row(
                          font.name,
                          TextStyle(
                            fontFamily: font.file,
                            fontVariations: [
                              if (font.weighted)
                                FontVariation.weight(text.bold ? 700 : 400),
                            ],
                          ),
                          text.fontId == font.id,
                          {'fontId': font.id},
                        ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
