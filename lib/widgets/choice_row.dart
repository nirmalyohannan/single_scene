import 'package:flutter/material.dart';

/// The colours offered for text and drawings.
const swatchColors = [
  '#FFFFFF',
  '#000000',
  '#FFCC00',
  '#FF7A00',
  '#FF3B30',
  '#FF5CA8',
  '#8E5CFF',
  '#2F80FF',
  '#22C7D6',
  '#2ECC71',
];

/// Reads "#RRGGBB" or "#AARRGGBB".
Color parseColor(String color) {
  final value = int.parse(color.substring(1), radix: 16);
  return Color(color.length == 7 ? 0xFF000000 | value : value);
}

/// A round button that picks a colour.
class ColorDot extends StatelessWidget {
  const ColorDot({
    super.key,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final String color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    selected: selected,
    child: InkResponse(
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: parseColor(color),
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.primary
                : Colors.white24,
            width: selected ? 3 : 1,
          ),
        ),
      ),
    ),
  );
}

/// Choices in one line that scrolls sideways.
class ChoiceRow extends StatelessWidget {
  const ChoiceRow(this.children, {super.key, this.label});
  final String? label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: Row(
      children: [
        if (label case final label?) SizedBox(width: 84, child: Text(label)),
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: children.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => Center(child: children[i]),
          ),
        ),
      ],
    ),
  );
}
