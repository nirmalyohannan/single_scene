import 'package:flutter/material.dart';

import '../widgets/scene_icons.dart';

/// A button of the toolbar. Without [onTap] it cannot be used now, and [why]
/// tells the reason.
class ToolItem {
  const ToolItem(
    this.icon,
    this.label,
    this.onTap, {
    String? id,
    this.inside = const [],
    this.why,
    this.selected = false,
  }) : id = id ?? label;

  /// The tools in the panel that this one opens.
  final List<ToolItem> inside;
  final IconData icon;
  final String label;

  /// Stays the same when the label changes.
  final String id;
  final VoidCallback? onTap;
  final String? why;

  /// Whether what it opens is open now.
  final bool selected;
}

/// Puts the [items] that [order] names in that order. Others keep their place.
List<T> arranged<T>(List<T> items, List<String> order, String Function(T) id) {
  final known = [
    for (final name in order) ...items.where((item) => id(item) == name),
  ].iterator;
  return [
    for (final item in items)
      order.contains(id(item)) ? (known..moveNext()).current : item,
  ];
}

/// Finds a tool by its name and uses it. The list can be put in another order.
class ToolSearch extends StatefulWidget {
  const ToolSearch({super.key, required this.tools, required this.onOrder});
  final List<ToolItem> tools;

  /// Gets the ids of all [tools] after one was moved.
  final ValueChanged<List<String>> onOrder;

  @override
  State<ToolSearch> createState() => _ToolSearchState();
}

class _ToolSearchState extends State<ToolSearch> {
  var _words = '';
  late final _tools = [...widget.tools];

  void _move(int from, int to) {
    setState(() => _tools.insert(to, _tools.removeAt(from)));
    widget.onOrder([for (final t in _tools) t.id]);
  }

  Widget _row(ToolItem tool, {Widget? handle}) => ListTile(
    key: ValueKey(tool.id),
    leading: Icon(tool.icon),
    title: Text(tool.label),
    subtitle: tool.why != null && tool.onTap == null
        ? Text(tool.why!)
        : tool.inside.isEmpty
        ? null
        : Text(
            tool.inside.map((t) => t.label).join(', '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
    enabled: tool.onTap != null,
    trailing: handle,
    onTap: () {
      Navigator.pop(context);
      tool.onTap!();
    },
  );

  @override
  Widget build(BuildContext context) {
    final found = [
      for (final tool in [
        ..._tools,
        if (_words.isNotEmpty)
          for (final tool in widget.tools) ...tool.inside,
      ])
        if (tool.label.toLowerCase().contains(_words)) tool,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SizedBox(
          height: 360,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Find a tool',
                    prefixIcon: Icon(SceneIcons.search),
                  ),
                  onChanged: (v) =>
                      setState(() => _words = v.trim().toLowerCase()),
                ),
              ),
              Expanded(
                child: found.isEmpty
                    ? const Center(
                        child: Text(
                          'Nothing found. Some tools appear only when a clip '
                          'is selected',
                          textAlign: TextAlign.center,
                        ),
                      )
                    : _words.isEmpty
                    ? ReorderableListView(
                        buildDefaultDragHandles: false,
                        onReorderItem: _move,
                        children: [
                          for (final (i, tool) in _tools.indexed)
                            _row(
                              tool,
                              handle: ReorderableDragStartListener(
                                index: i,
                                child: const Icon(SceneIcons.drag),
                              ),
                            ),
                        ],
                      )
                    : ListView(children: [for (final t in found) _row(t)]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
