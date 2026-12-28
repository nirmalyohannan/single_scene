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
    this.film,
    this.asset = Samples.photo,
    this.selected = false,
    required this.onTap,
    this.onDelete,
  }) : icon = null,
       child = null,
       faded = false;

  /// A card for doing something, with an icon in place of the picture.
  const SampleCard.action(
    this.name,
    IconData this.icon, {
    this.selected = false,
    this.faded = false,
    required this.onTap,
  }) : note = null,
       picture = null,
       film = null,
       asset = null,
       child = null,
       onDelete = null;

  /// A card with something drawn in place of the picture.
  const SampleCard.drawn(
    this.name,
    Widget this.child, {
    this.film,
    this.selected = false,
    this.faded = false,
    required this.onTap,
  }) : note = null,
       picture = null,
       asset = null,
       icon = null,
       onDelete = null;

  final String name;

  /// Below the name, in small letters.
  final String? note;

  /// Shown instead of [asset] as soon as there is one.
  final Uint8List? picture;

  /// Shown instead of all others as soon as there is one. It is only asked for
  /// while the card is near the screen, because making it takes a while.
  final Film? Function()? film;
  final String? asset;
  final IconData? icon;
  final Widget? child;
  final bool selected;

  /// Looks as if it could not be chosen, but [onTap] says why.
  final bool faded;

  /// Null if it cannot be chosen now.
  final VoidCallback? onTap;
  final VoidCallback? onDelete;
}

/// Cards in a line that scrolls sideways. A selected one is in view at first.
class SampleCards extends StatefulWidget {
  const SampleCards(this.cards, {super.key, this.label, this.width = 80});
  final List<SampleCard> cards;

  /// Above the cards.
  final String? label;
  final double width;

  @override
  State<SampleCards> createState() => _SampleCardsState();
}

class _SampleCardsState extends State<SampleCards>
    with SingleTickerProviderStateMixin {
  static const _gap = 8.0;
  late final _scroll = ScrollController(
    // With a part of the one before it, to show that there are more.
    initialScrollOffset: max(
      0,
      widget.cards.indexWhere((c) => c.selected) * (widget.width + _gap) -
          widget.width / 2,
    ),
  );

  /// Moves all films together. Its value is a part of their length.
  late final _clock = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(SampleCards old) {
    super.didUpdateWidget(old);
    _run();
  }

  void _run([Film? film]) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _clock.stop();
    } else if (film != null && !_clock.isAnimating) {
      _clock.repeat(
        period: Duration(seconds: 1) * film.frames.length ~/ Film.frameRate,
      );
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cards = SizedBox(
      height: SampleCardView.heightOf(
        context,
        notes: widget.cards.any((c) => c.note != null),
      ),
      child: ListView.separated(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        itemCount: widget.cards.length,
        separatorBuilder: (_, _) => const SizedBox(width: _gap),
        itemBuilder: (_, i) {
          final card = widget.cards[i];
          final film = card.film?.call();
          _run(film);
          return SampleCardView(
            card,
            film: film,
            width: widget.width,
            clock: _clock,
          );
        },
      ),
    );
    if (widget.label case final label?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 6),
            child: Text(label),
          ),
          cards,
        ],
      );
    }
    return cards;
  }
}

/// One card of [SampleCards], or of a grid.
class SampleCardView extends StatelessWidget {
  const SampleCardView(
    this.card, {
    super.key,
    this.film,
    required this.width,
    this.clock,
  });
  final SampleCard card;
  final Film? film;
  final double width;

  /// Where films are, from 0 to 1.
  final Animation<double>? clock;

  static double heightOf(BuildContext context, {bool notes = false}) {
    final scaler = MediaQuery.textScalerOf(context);
    return 80 + scaler.scale(11) * 1.4 + (notes ? scaler.scale(9) * 1.4 : 0);
  }

  Widget _film(BuildContext context, Film film) {
    Widget frame(int i) =>
        Image.memory(film.frames[i], fit: BoxFit.cover, gaplessPlayback: true);
    final clock = this.clock;
    if (clock == null || MediaQuery.disableAnimationsOf(context)) {
      return frame(film.still);
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: clock,
        builder: (_, _) => frame(
          (clock.value * film.frames.length).floor() % film.frames.length,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final picture = switch (card) {
      _ when film != null => _film(context, film!),
      SampleCard(:final picture?) => Image.memory(
        picture,
        fit: BoxFit.cover,
        gaplessPlayback: true,
      ),
      SampleCard(:final asset?) => Image.asset(asset, fit: BoxFit.cover),
      SampleCard(:final child?) => ColoredBox(
        color: SceneColors.box,
        child: child,
      ),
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
        opacity: card.onTap == null || card.faded ? 0.4 : 1,
        child: SizedBox(
          width: width,
          child: Stack(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: card.onTap,
                child: Column(
                  children: [
                    Container(
                      height: 72,
                      width: width,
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
