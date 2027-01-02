import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// The parts of a panel, each with its icon, in a line that scrolls sideways.
/// The chosen one comes fully into view.
class PanelTabs<T> extends StatefulWidget {
  const PanelTabs({
    super.key,
    required this.tabs,
    required this.chosen,
    required this.onChosen,
    this.first,
    this.faded = const {},
  });
  final Map<T, (IconData, String)> tabs;

  /// Null if none is.
  final T? chosen;
  final ValueChanged<T> onChosen;

  /// Shown in front of the tabs.
  final Widget? first;

  /// These look as if they could not be chosen, but [onChosen] says why.
  final Set<T> faded;

  @override
  State<PanelTabs<T>> createState() => _PanelTabsState<T>();
}

class _PanelTabsState<T> extends State<PanelTabs<T>> {
  final _chosen = GlobalKey();

  @override
  void initState() {
    super.initState();
    _bringIntoView();
  }

  @override
  void didUpdateWidget(PanelTabs<T> old) {
    super.didUpdateWidget(old);
    if (old.chosen != widget.chosen) _bringIntoView();
  }

  void _bringIntoView() => WidgetsBinding.instance.addPostFrameCallback((_) {
    for (final end in const [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      final tab = _chosen.currentContext;
      if (tab != null) Scrollable.ensureVisible(tab, alignmentPolicy: end);
    }
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 40,
    child: ListView(
      scrollDirection: Axis.horizontal,
      // All are built, to find the chosen one.
      scrollCacheExtent: const ScrollCacheExtent.pixels(4000),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        ?widget.first,
        for (final MapEntry(key: tab, value: (icon, name))
            in widget.tabs.entries)
          Padding(
            key: tab == widget.chosen ? _chosen : null,
            padding: const EdgeInsets.only(right: 6),
            child: Opacity(
              opacity: widget.faded.contains(tab) ? 0.4 : 1,
              child: ChoiceChip(
                showCheckmark: false,
                avatar: Icon(
                  icon,
                  size: 18,
                  color: tab == widget.chosen ? Colors.black : Colors.white,
                ),
                label: Text(name),
                selected: tab == widget.chosen,
                onSelected: (_) => widget.onChosen(tab),
              ),
            ),
          ),
      ],
    ),
  );
}
