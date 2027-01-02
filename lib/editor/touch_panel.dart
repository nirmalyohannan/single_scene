import 'dart:async';

import 'package:flutter/material.dart';

import 'editor_controller.dart';

/// A part of a panel during which touches of the preview do [touch].
class TouchPanel extends StatefulWidget {
  const TouchPanel({
    super.key,
    required this.controller,
    required this.touch,
    required this.children,
  });
  final EditorController controller;
  final PreviewTouch touch;

  /// Built again whenever the project changes.
  final List<Widget> Function() children;

  @override
  State<TouchPanel> createState() => _TouchPanelState();
}

class _TouchPanelState extends State<TouchPanel> {
  @override
  void initState() {
    super.initState();
    // The preview cannot rebuild while this is being built.
    scheduleMicrotask(() {
      if (mounted) widget.controller.useTouch(this, widget.touch);
    });
  }

  @override
  void dispose() {
    final c = widget.controller;
    scheduleMicrotask(() => c.releaseTouch(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (_, _) => ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: widget.children(),
    ),
  );
}
