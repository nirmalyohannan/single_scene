import 'dart:math';
import 'dart:ui';

import 'package:flutter/material.dart';

/// Places the parts of the editor. As [large] goes from 0 to 1, the picture
/// grows over the bars around it, and [strip] takes the place of the timeline.
class EditorLayout extends StatelessWidget {
  const EditorLayout({
    super.key,
    required this.large,
    required this.header,
    required this.tabs,
    required this.preview,
    required this.controls,
    required this.panel,
    required this.tools,
    required this.strip,
  });

  final Animation<double> large;

  /// Stays in its place. Its parts fade by themselves.
  final Widget header;
  final Widget tabs;
  final Widget preview;

  /// Lies below the picture, and on its lower edge when it is large.
  final Widget controls;
  final Widget panel;

  /// Null while there are none, which gives the panel their room.
  final Widget? tools;
  final Widget strip;

  static const _header = 56.0;
  static const _tabs = 44.0;
  static const _controls = 48.0;
  static const _tools = 68.0;
  static const _strip = 54.0;

  @override
  Widget build(BuildContext context) {
    final below = MediaQuery.paddingOf(context).bottom;
    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, box) => AnimatedBuilder(
          animation: large,
          builder: (context, _) {
            final t = large.value;
            final height = box.maxHeight;
            final toolsHeight = tools == null ? 0.0 : _tools + below;
            final shared = max(
              0.0,
              height - _header - _tabs - _controls - toolsHeight,
            );
            final picture = Rect.fromLTWH(
              8,
              _header + _tabs,
              box.maxWidth - 16,
              shared * 5 / 9,
            );
            final whole = Rect.fromLTRB(
              0,
              0,
              box.maxWidth,
              max(0, height - _strip - below - 12),
            );
            final now = Rect.lerp(picture, whole, t)!;
            // How far the picture has pushed the rest down.
            final pushed = now.bottom - picture.bottom;
            final panelTop = picture.bottom + _controls;
            return Stack(
              children: [
                _faded(
                  1 - t * 2,
                  tabs,
                  top: _header - t * _tabs,
                  height: _tabs,
                ),
                _faded(
                  1 - t * 1.5,
                  panel,
                  top: panelTop + pushed,
                  height: shared * 4 / 9,
                ),
                _faded(
                  1 - t * 2,
                  tools ?? const SizedBox.shrink(),
                  top: height - toolsHeight + pushed,
                  height: toolsHeight,
                ),
                Positioned.fromRect(rect: now, child: preview),
                Positioned(
                  left: 0,
                  right: 0,
                  top: now.bottom - _controls * t,
                  height: _controls,
                  child: controls,
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: _header,
                  child: header,
                ),
                if (t > 0.4)
                  _faded(
                    (t - 0.4) / 0.6,
                    strip,
                    // Comes up with the picture.
                    top: lerpDouble(height, height - below - _strip, t)!,
                    height: _strip,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  static Widget _faded(
    double opacity,
    Widget child, {
    required double top,
    required double height,
  }) => Positioned(
    left: 0,
    right: 0,
    top: top,
    height: height,
    child: FadedPart(opacity: opacity, child: child),
  );
}

/// Can be touched only while it is mostly visible.
class FadedPart extends StatelessWidget {
  const FadedPart({super.key, required this.opacity, required this.child});
  final double opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: opacity < 0.5,
    child: Opacity(opacity: opacity.clamp(0, 1), child: child),
  );
}
