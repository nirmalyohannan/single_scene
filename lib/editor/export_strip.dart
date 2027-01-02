import 'dart:async';

import 'package:flutter/material.dart';

import '../data/exports.dart';
import '../data/space.dart';
import '../theme.dart';
import '../widgets/notice.dart';
import '../widgets/scene_icons.dart';
import 'film_player.dart';

/// The project's exports that are still in the gallery, newest first. Nothing
/// if there are none.
class ExportStrip extends StatelessWidget {
  const ExportStrip({super.key, required this.exports, this.enabled = true});
  final Exports exports;

  /// False during an export, which needs the decoders for itself.
  final bool enabled;

  static const _width = 84.0;
  static const _height = 112.0;

  Future<void> _open(BuildContext context, PastExport export) async {
    final navigator = Navigator.of(context);
    // It may have been deleted while this was open.
    await exports.refresh();
    if (!context.mounted) return;
    if (!exports.there.any((e) => e.address == export.address)) {
      return showNotice(
        context,
        'This video is not in the gallery any more',
        NoticeKind.info,
      );
    }
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => FilmPlayer(
          title: export.name,
          address: Uri.parse(export.address),
          hdr: export.hdr,
          onShare: () => unawaited(exports.engine.share(export.address)),
        ),
      ),
    );
    await exports.refresh();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: exports,
    builder: (context, _) {
      final all = exports.there;
      if (all.isEmpty) return const SizedBox.shrink();
      final text = Theme.of(context).textTheme;
      final lines = MediaQuery.textScalerOf(context).scale(11) * 1.4 * 2;
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Previous exports', style: text.titleSmall),
            const SizedBox(height: 8),
            SizedBox(
              height: _height + 6 + lines,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: all.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                // Not the card's own context: the card goes if its video is gone.
                itemBuilder: (_, i) => _card(context, all[i]),
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _card(BuildContext context, PastExport e) {
    final day = MaterialLocalizations.of(context).formatShortMonthDay(e.at);
    final note = [
      day,
      if (e.bytes case final bytes?) sizeInWords(bytes),
    ].join(', ');
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Play ${e.name}, ${timeInWords(e.duration)}, $note',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: enabled ? () => unawaited(_open(context, e)) : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.4,
          child: SizedBox(
            width: _width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: _width,
                    height: _height,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: SceneColors.box),
                        FutureBuilder(
                          future: exports.picture(e),
                          builder: (_, found) => found.data == null
                              ? const Icon(SceneIcons.video)
                              : Image.memory(
                                  found.data!,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                ),
                        ),
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              child: Text(
                                timeInWords(e.duration),
                                style: const TextStyle(fontSize: 10),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                for (final line in [e.name, note])
                  Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.3,
                      color: line == e.name ? null : SceneColors.muted,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
