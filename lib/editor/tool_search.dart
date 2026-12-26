import 'package:flutter/material.dart';

/// A button of the toolbar. Without [onTap] it cannot be used now.
class ToolItem {
  const ToolItem(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
}

/// Finds a tool by its name and uses it.
class ToolSearch extends StatefulWidget {
  const ToolSearch({super.key, required this.tools});
  final List<ToolItem> tools;

  @override
  State<ToolSearch> createState() => _ToolSearchState();
}

class _ToolSearchState extends State<ToolSearch> {
  var _words = '';

  @override
  Widget build(BuildContext context) {
    final found = [
      for (final tool in widget.tools)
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
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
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
                    : ListView(
                        children: [
                          for (final tool in found)
                            ListTile(
                              leading: Icon(tool.icon),
                              title: Text(tool.label),
                              enabled: tool.onTap != null,
                              onTap: () {
                                Navigator.pop(context);
                                tool.onTap!();
                              },
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
