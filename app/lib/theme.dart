import 'package:material_ui/material_ui.dart';

// A minimal slice of design/system/tokens.json for the spike: dark surfaces,
// Lab gold for actions, tailnet blue for network state only.
class Lab {
  static const bg = Color(0xFF0E1014);
  static const surface = Color(0xFF161920);
  static const raised = Color(0xFF1E222B);
  static const line = Color(0xFF2A2F3A);
  static const text = Color(0xFFE8EAF0);
  static const muted = Color(0xFF9AA1AF);
  static const gold = Color(0xFFF0B44C);
  static const tailnet = Color(0xFF6EA8FE);
  static const ok = Color(0xFF4CC38A);
  static const bad = Color(0xFFF06A6A);
}

ThemeData labradorTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: Lab.gold,
        brightness: Brightness.dark,
      ).copyWith(
        primary: Lab.gold,
        onPrimary: Lab.bg,
        surface: Lab.surface,
        onSurface: Lab.text,
        secondary: Lab.tailnet,
      );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: Lab.bg,
    cardTheme: const CardThemeData(
      color: Lab.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
    ),
    dividerColor: Lab.line,
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Lab.raised,
      border: OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.all(Radius.circular(10)),
      ),
      isDense: true,
    ),
  );
}
