import 'dart:io';

import 'package:flutter/material.dart';

import '../data/project_store.dart';
import '../editor/text_styles.dart';
import '../projects/project_actions.dart';
import '../theme.dart';
import '../widgets/notice.dart';
import '../widgets/scene_icons.dart';

/// The text styles that the user saved, to remove them.
class TextStylesPage extends StatefulWidget {
  const TextStylesPage({super.key, required this.store});
  final ProjectStore store;

  @override
  State<TextStylesPage> createState() => _TextStylesPageState();
}

class _TextStylesPageState extends State<TextStylesPage> {
  List<SavedTextStyle>? _styles;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final styles = await widget.store.loadTextStyles();
      if (mounted) setState(() => _styles = styles);
    } on Object {
      if (!mounted) return;
      setState(() => _styles = const []);
      sayIn(
        context,
        'Your saved text styles could not be read',
        NoticeKind.error,
      );
    }
  }

  Future<void> _save(List<SavedTextStyle> styles) async {
    try {
      await widget.store.saveTextStyles(styles);
      if (mounted) setState(() => _styles = styles);
    } on FileSystemException catch (e) {
      if (mounted) {
        sayIn(context, 'Could not save: ${e.message}', NoticeKind.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Text styles')),
    body: switch (_styles) {
      null => const Center(child: CircularProgressIndicator()),
      [] => const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'None yet. Select a text in a project and choose Edit text, '
            'Styles, Save this.',
            textAlign: TextAlign.center,
            style: TextStyle(color: SceneColors.muted),
          ),
        ),
      ),
      final styles => ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              'Texts that use a style keep it when it is removed here.',
              style: TextStyle(color: SceneColors.muted),
            ),
          ),
          for (final style in styles)
            ListTile(
              leading: Container(
                width: 64,
                height: 44,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: SceneColors.box,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: TextStyleSample(style.look),
              ),
              title: Text(style.name),
              trailing: IconButton(
                tooltip: 'Remove ${style.name}',
                icon: const Icon(SceneIcons.delete),
                onPressed: () => _save([
                  for (final s in styles)
                    if (s != style) s,
                ]),
              ),
            ),
        ],
      ),
    },
  );
}
