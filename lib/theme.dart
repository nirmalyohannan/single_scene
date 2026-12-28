import 'package:flutter/material.dart';

import 'widgets/scene_icons.dart';

/// Black and white, so that only the footage and the clips have colour.
abstract final class SceneColors {
  /// A slider's box, and the part of it that is filled.
  static const box = Color(0xFF23282D);
  static const boxFilled = Color(0xFF505962);

  static const background = Color(0xFF0C1014);
  static const track = Color(0xFF191C1F);
  static const muted = Color(0xFFAAABAD);

  // Clips on the timeline.
  static const text = Color(0xFF6E3FF2);
  static const sound = Color(0xFFB5179E);
  static const drawing = Color(0xFF2B5D7E);
  static const nested = Color(0xFF3F6B45);
}

/// For icon buttons with a white background, whose icons the theme would
/// otherwise make white too.
final onWhiteButton = ButtonStyle(
  iconColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled) ? null : SceneColors.background,
  ),
);

ThemeData sceneTheme() {
  const black = SceneColors.background;
  const raised = Color(0xFF2C3238);
  const colors = ColorScheme.dark(
    primary: Colors.white,
    onPrimary: black,
    primaryContainer: raised,
    onPrimaryContainer: Colors.white,
    secondary: Colors.white,
    onSecondary: black,
    secondaryContainer: raised,
    onSecondaryContainer: Colors.white,
    tertiary: Colors.white,
    onTertiary: black,
    error: Color(0xFFFF6B6B),
    onError: black,
    surface: black,
    onSurface: Color(0xFFF5F6F7),
    onSurfaceVariant: SceneColors.muted,
    surfaceContainerLowest: Color(0xFF07090C),
    surfaceContainerLow: SceneColors.track,
    surfaceContainer: Color(0xFF1D2125),
    surfaceContainerHigh: Color(0xFF23282D),
    surfaceContainerHighest: raised,
    outline: Color(0xFF7C8187),
    outlineVariant: raised,
    inverseSurface: Color(0xFFF5F6F7),
    onInverseSurface: black,
    inversePrimary: black,
    surfaceTint: Colors.transparent,
  );
  final corners = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(8),
  );
  Color? whenChosen(Set<WidgetState> states, Color? chosen, Color? other) =>
      states.contains(WidgetState.disabled)
      ? null
      : states.contains(WidgetState.selected)
      ? chosen
      : other;
  return ThemeData(
    colorScheme: colors,
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const Icon(SceneIcons.back),
      closeButtonIconBuilder: (_) => const Icon(SceneIcons.close),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        iconColor: WidgetStateProperty.resolveWith(
          (s) => whenChosen(s, Colors.white, Colors.white),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: corners),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: corners),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Colors.white,
      foregroundColor: black,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => whenChosen(s, Colors.white, null),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => whenChosen(s, black, Colors.white),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      color: WidgetStateProperty.resolveWith(
        (s) => whenChosen(s, Colors.white, const Color(0xFF23282D)),
      ),
      labelStyle: TextStyle(
        color: WidgetStateColor.resolveWith(
          (s) => whenChosen(s, black, Colors.white) ?? SceneColors.muted,
        ),
      ),
      checkmarkColor: black,
      side: BorderSide.none,
      shape: corners,
    ),
  );
}
