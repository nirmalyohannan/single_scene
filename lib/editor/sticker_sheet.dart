import 'package:flutter/material.dart';
import 'package:scene_core/scene_core.dart';

import 'draw_panel.dart';
import 'editor_controller.dart';
import 'preview_view.dart';

const _emoji =
    '😀 😂 🥹 😍 😎 🤩 🥳 😭 😡 😱 🤔 🙄 😴 🤯 🫠 🤫 '
    '👍 👎 👏 🙌 🙏 💪 👀 👉 👆 👇 🤝 ✌️ 🔥 ✨ ⭐ 💥 '
    '❤️ 💔 💯 ✅ ❌ ❓ ❗ ⚡ 🎉 🎁 🎂 🏆 🎵 📍 💡 💰 '
    '🚀 ✈️ 🚗 🏠 🌍 🌈 ☀️ 🌙 🍕 ☕ 🌸 🐶 🐱 📷 🎬 ⏰';

/// Emoji and shapes to put on the picture.
class StickerSheet extends StatelessWidget {
  const StickerSheet({super.key, required this.controller});
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    void pick(VoidCallback add) {
      Navigator.pop(context);
      add();
    }

    final shapes = DrawTool.values.where((t) => t.isShape);
    return SafeArea(
      child: GridView.extent(
        maxCrossAxisExtent: 64,
        padding: const EdgeInsets.all(16),
        children: [
          for (final tool in shapes)
            Semantics(
              label: toolName(tool),
              button: true,
              child: InkWell(
                onTap: () => pick(() => controller.addShape(tool)),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: CustomPaint(
                    painter: SketchPainter([
                      Stroke(
                        tool: tool,
                        points: tool == DrawTool.arrow || tool == DrawTool.line
                            ? const [(0.12, 0.5), (0.88, 0.5)]
                            : const [(0.12, 0.12), (0.88, 0.88)],
                        width: 0.08,
                        filled: tool.isArea,
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          for (final emoji in _emoji.split(' '))
            InkWell(
              onTap: () => pick(() => controller.addEmoji(emoji)),
              child: Center(
                child: Text(emoji, style: const TextStyle(fontSize: 32)),
              ),
            ),
        ],
      ),
    );
  }
}
