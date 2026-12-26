import 'package:flutter/material.dart';

import '../widgets/choice_row.dart';
import '../widgets/scene_icons.dart';
import 'edit_instructions.dart';

/// Lets the user add ready-made instructions to a request. Changes [chosen].
class InstructionsSheet extends StatefulWidget {
  const InstructionsSheet({super.key, required this.chosen});
  final List<EditInstruction> chosen;

  @override
  State<InstructionsSheet> createState() => _InstructionsSheetState();
}

class _InstructionsSheetState extends State<InstructionsSheet> {
  var _category = editInstructions.keys.first;

  void _toggle(EditInstruction item) => setState(() {
    if (!widget.chosen.remove(item)) widget.chosen.add(item);
  });

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Instructions',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    widget.chosen.isEmpty
                        ? 'Done'
                        : 'Add ${widget.chosen.length}',
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ChoiceRow([
              for (final category in editInstructions.keys)
                ChoiceChip(
                  label: Text(category),
                  showCheckmark: false,
                  selected: category == _category,
                  onSelected: (_) => setState(() => _category = category),
                ),
            ]),
          ),
          Expanded(
            child: ListView(
              key: ValueKey(_category),
              children: [
                for (final item in editInstructions[_category]!)
                  ListTile(
                    selected: widget.chosen.contains(item),
                    title: Text(item.title),
                    subtitle: Text(
                      item.text,
                      maxLines: widget.chosen.contains(item) ? null : 2,
                      overflow: widget.chosen.contains(item)
                          ? null
                          : TextOverflow.ellipsis,
                    ),
                    trailing: widget.chosen.contains(item)
                        ? const Icon(
                            SceneIcons.checkCircle,
                            semanticLabel: 'Added',
                          )
                        : const Icon(SceneIcons.add, semanticLabel: 'Add'),
                    onTap: () => _toggle(item),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
