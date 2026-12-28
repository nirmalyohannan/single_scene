import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../engine/samples.dart';
import '../theme.dart';
import 'scene_icons.dart';

/// Something to choose by a picture of what it does.
class SampleCard {
  const SampleCard(
    this.name, {
    this.note,
    this.picture,
    this.asset = Samples.photo,
    this.selected = false,
    required this.onTap,
    this.onDelete,
  }) : icon = null;

  /// A card for doing something, with an icon in place of the picture.
  const SampleCard.action(this.name, IconData this.icon, {required this.onTap})
    : note = null,
      picture = null,
      asset = null,
      selected = false,
      onDelete = null;

  final String name;

  /// Below the name, in small letters.
  final String? note;

  /// Shown instead of [asset] as soon as there is one.
  final Uint8List? picture;
  final String? asset;
  final IconData? icon;
  final bool selected;

  /// Null if it cannot be chosen now.
  final VoidCallback? onTap;
  final VoidCallback? onDelete;
}

/// Cards in a line that scrolls sideways. A selected one is in view at first.
class SampleCards extends StatefulWidget {
  const SampleCards(this.cards, {super.key});
  final List<SampleCard> cards;

  @override
  State<SampleCards> createState() => _SampleCardsState();
}

class _SampleCardsState extends State<SampleCards> {
  static const _width = 80.0;
  static const _gap = 8.0;
  late final _scroll = ScrollController(
    // With a part of the one before it, to show that there are more.
    initialScrollOffset: max(
      0,
      widget.cards.indexWhere((c) => c.selected) * (_width + _gap) - _width / 2,
    ),
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final notes = widget.cards.any((c) => c.note != null);
    return SizedBox(
      height: 80 + scaler.scale(11) * 1.4 + (notes ? scaler.scale(9) * 1.4 : 0),
      child: ListView.separated(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        itemCount: widget.cards.length,
        separatorBuilder: (_, _) => const SizedBox(width: _gap),
        itemBuilder: (_, i) => _card(widget.cards[i]),
      ),
    );
  }

  Widget _card(SampleCard card) {
    final picture = switch (card) {
      SampleCard(:final picture?) => Image.memory(
        picture,
        fit: BoxFit.cover,
        gaplessPlayback: true,
      ),
      SampleCard(:final asset?) => Image.asset(asset, fit: BoxFit.cover),
      _ => ColoredBox(
        color: SceneColors.box,
        child: Icon(card.icon, color: Colors.white),
      ),
    };
    return Semantics(
      button: true,
      selected: card.selected,
      enabled: card.onTap != null,
      child: Opacity(
        opacity: card.onTap == null ? 0.4 : 1,
        child: SizedBox(
          width: _width,
          child: Stack(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: card.onTap,
                child: Column(
                  children: [
                    Container(
                      height: 72,
                      width: _width,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      foregroundDecoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: card.selected
                            ? Border.all(color: Colors.white, width: 2.5)
                            : null,
                      ),
                      child: ExcludeSemantics(child: picture),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      card.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.3,
                        color: card.selected ? Colors.white : SceneColors.muted,
                        fontWeight: card.selected ? FontWeight.w600 : null,
                      ),
                    ),
                    if (card.note case final note?)
                      Text(
                        note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9,
                          height: 1.3,
                          color: SceneColors.muted,
                        ),
                      ),
                  ],
                ),
              ),
              if (card.onDelete case final onDelete?)
                Positioned(
                  right: 0,
                  top: 0,
                  child: IconButton(
                    tooltip: 'Delete ${card.name}',
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    style: IconButton.styleFrom(
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onDelete,
                    icon: const DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(
                          SceneIcons.close,
                          size: 12,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
