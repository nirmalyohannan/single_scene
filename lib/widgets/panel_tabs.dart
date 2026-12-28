import 'package:flutter/material.dart';

/// The parts of a panel, each with its icon, in a line that scrolls sideways.
class PanelTabs<T> extends StatelessWidget {
  const PanelTabs({
    super.key,
    required this.tabs,
    required this.chosen,
    required this.onChosen,
    this.first,
  });
  final Map<T, (IconData, String)> tabs;

  /// Null if none is.
  final T? chosen;
  final ValueChanged<T> onChosen;

  /// Shown in front of the tabs.
  final Widget? first;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 40,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        ?first,
        for (final MapEntry(key: tab, value: (icon, name)) in tabs.entries)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              showCheckmark: false,
              avatar: Icon(
                icon,
                size: 18,
                color: tab == chosen ? Colors.black : Colors.white,
              ),
              label: Text(name),
              selected: tab == chosen,
              onSelected: (_) => onChosen(tab),
            ),
          ),
      ],
    ),
  );
}
