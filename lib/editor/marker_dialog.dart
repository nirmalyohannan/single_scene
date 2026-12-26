import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import '../widgets/scene_icons.dart';
import 'editor_controller.dart';

Color markerColor(MarkerColor color) => switch (color) {
  MarkerColor.red => Colors.red,
  MarkerColor.orange => Colors.orange,
  MarkerColor.yellow => Colors.yellow,
  MarkerColor.green => Colors.green,
  MarkerColor.blue => Colors.lightBlue,
  MarkerColor.purple => Colors.purpleAccent,
};

/// Goes to [marker] and offers to rename, recolour or delete it.
Future<void> showMarkerDialog(
  BuildContext context,
  EditorController controller,
  Marker marker,
) {
  controller.seek(marker.at);
  return showDialog<void>(
    context: context,
    builder: (_) => _MarkerDialog(controller: controller, marker: marker),
  );
}

class _MarkerDialog extends StatefulWidget {
  const _MarkerDialog({required this.controller, required this.marker});
  final EditorController controller;
  final Marker marker;

  @override
  State<_MarkerDialog> createState() => _MarkerDialogState();
}

class _MarkerDialogState extends State<_MarkerDialog> {
  late final _name = TextEditingController(text: widget.marker.name);
  late var _color = widget.marker.color;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _close(String command, [Map<String, Object?> args = const {}]) {
    widget.controller.edit(command, {'markerId': widget.marker.id, ...args});
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Marker'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Name'),
          textCapitalization: TextCapitalization.sentences,
        ),
        const SizedBox(height: 16),
        Wrap(
          children: [
            for (final color in MarkerColor.values)
              IconButton(
                tooltip: color.name,
                isSelected: _color == color,
                onPressed: () => setState(() => _color = color),
                color: markerColor(color),
                icon: Icon(
                  _color == color ? SceneIcons.checkCircle : SceneIcons.dot,
                  color: markerColor(color),
                ),
              ),
          ],
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => _close('marker_delete'),
        child: const Text('Delete'),
      ),
      FilledButton(
        onPressed: () => _close('marker_set', {
          'name': _name.text.trim(),
          'color': _color.name,
        }),
        child: const Text('Done'),
      ),
    ],
  );
}
