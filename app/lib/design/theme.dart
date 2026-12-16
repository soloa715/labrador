import 'package:material_ui/material_ui.dart';

import 'tokens.g.dart';

export 'tokens.g.dart';

/// The design system's colours for the current theme. Read it with
/// `context.lab`. Every colour in the app comes from here, which keeps the
/// two-accent rule: gold is for actions, tailnet blue is for the network.
@immutable
class LabColors extends ThemeExtension<LabColors> {
  const LabColors({
    required this.ground,
    required this.surface,
    required this.surfaceRaised,
    required this.line,
    required this.ink,
    required this.inkMuted,
    required this.brand,
    required this.brandText,
    required this.onBrand,
    required this.tailnet,
    required this.ok,
    required this.warn,
    required this.down,
    required this.chart1,
    required this.chart2,
  });

  static const dark = LabColors(
    ground: LabDarkColors.ground,
    surface: LabDarkColors.surface,
    surfaceRaised: LabDarkColors.surfaceRaised,
    line: LabDarkColors.line,
    ink: LabDarkColors.ink,
    inkMuted: LabDarkColors.inkMuted,
    brand: LabDarkColors.brand,
    brandText: LabDarkColors.brandText,
    onBrand: LabDarkColors.onBrand,
    tailnet: LabDarkColors.tailnet,
    ok: LabDarkColors.ok,
    warn: LabDarkColors.warn,
    down: LabDarkColors.down,
    chart1: LabDarkColors.chart1,
    chart2: LabDarkColors.chart2,
  );

  static const light = LabColors(
    ground: LabLightColors.ground,
    surface: LabLightColors.surface,
    surfaceRaised: LabLightColors.surfaceRaised,
    line: LabLightColors.line,
    ink: LabLightColors.ink,
    inkMuted: LabLightColors.inkMuted,
    brand: LabLightColors.brand,
    brandText: LabLightColors.brandText,
    onBrand: LabLightColors.onBrand,
    tailnet: LabLightColors.tailnet,
    ok: LabLightColors.ok,
    warn: LabLightColors.warn,
    down: LabLightColors.down,
    chart1: LabLightColors.chart1,
    chart2: LabLightColors.chart2,
  );

  final Color ground,
      surface,
      surfaceRaised,
      line,
      ink,
      inkMuted,
      brand,
      brandText,
      onBrand,
      tailnet,
      ok,
      warn,
      down,
      chart1,
      chart2;

  @override
  LabColors copyWith() => this;

  @override
  LabColors lerp(LabColors? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// Font families bundled in assets/fonts (SIL Open Font License).
abstract final class LabFonts {
  static const display = 'Bricolage Grotesque';
  static const sans = 'Inter';
  static const mono = 'JetBrains Mono';
}

TextStyle _style(
  ({String family, double size, double height, int weight}) t,
  Color color,
) {
  final family = switch (t.family) {
    'display' => LabFonts.display,
    'mono' => LabFonts.mono,
    _ => LabFonts.sans,
  };
  return TextStyle(
    fontFamily: family,
    fontSize: t.size,
    height: t.height / t.size,
    fontWeight: FontWeight.values[(t.weight ~/ 100 - 1).clamp(0, 8)],
    // The fonts are variable; set the axis too so every platform renders
    // the weight the tokens ask for.
    fontVariations: [FontVariation.weight(t.weight.toDouble())],
    color: color,
  );
}

/// The design system's type styles, coloured for the current theme.
class LabText {
  LabText(LabColors c)
    : display = _style(LabTypeScale.display, c.ink),
      title = _style(LabTypeScale.title, c.ink),
      heading = _style(LabTypeScale.heading, c.ink),
      body = _style(LabTypeScale.body, c.ink),
      label = _style(LabTypeScale.label, c.ink),
      caption = _style(LabTypeScale.caption, c.inkMuted),
      mono = _style(LabTypeScale.mono, c.ink),
      metric = _style(LabTypeScale.metric, c.ink);

  final TextStyle display, title, heading, body, label, caption, mono, metric;
}

extension LabContext on BuildContext {
  LabColors get lab => Theme.of(this).extension<LabColors>() ?? LabColors.dark;
  LabText get labText => LabText(lab);
}

ThemeData labTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? LabColors.dark : LabColors.light;
  final t = LabText(c);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.brand,
    onPrimary: c.onBrand,
    secondary: c.tailnet,
    onSecondary: c.ground,
    error: c.down,
    onError: c.ground,
    surface: c.surface,
    onSurface: c.ink,
    onSurfaceVariant: c.inkMuted,
    outline: c.line,
    outlineVariant: c.line,
    surfaceContainerLowest: c.ground,
    surfaceContainerLow: c.surface,
    surfaceContainer: c.surface,
    surfaceContainerHigh: c.surfaceRaised,
    surfaceContainerHighest: c.surfaceRaised,
  );
  final radiusMd = BorderRadius.circular(LabRadius.md);
  final radiusSm = BorderRadius.circular(LabRadius.sm);
  return ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    extensions: [c],
    fontFamily: LabFonts.sans,
    scaffoldBackgroundColor: c.ground,
    canvasColor: c.ground,
    dividerColor: c.line,
    dividerTheme: DividerThemeData(color: c.line, thickness: 1, space: 1),
    textTheme: TextTheme(
      displayLarge: t.display,
      headlineMedium: t.title,
      titleLarge: t.heading,
      titleMedium: t.label.copyWith(fontSize: 15),
      titleSmall: t.label,
      bodyLarge: t.body,
      bodyMedium: t.body,
      bodySmall: t.caption,
      labelLarge: t.label.copyWith(fontWeight: FontWeight.w600),
      labelMedium: t.label,
      labelSmall: t.caption,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: c.ground,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: t.heading,
    ),
    cardTheme: CardThemeData(
      color: c.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: radiusMd,
        side: BorderSide(color: c.line),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surfaceRaised,
      isDense: true,
      // Touch guidelines: at least 48 high.
      constraints: const BoxConstraints(minHeight: 48),
      labelStyle: t.label.copyWith(color: c.inkMuted),
      hintStyle: t.body.copyWith(color: c.inkMuted),
      border: OutlineInputBorder(
        borderRadius: radiusSm,
        borderSide: BorderSide(color: c.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radiusSm,
        borderSide: BorderSide(color: c.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radiusSm,
        borderSide: BorderSide(color: c.brand, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.brand,
        foregroundColor: c.onBrand,
        minimumSize: const Size(64, 44),
        shape: RoundedRectangleBorder(borderRadius: radiusMd),
        textStyle: t.label.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: c.surfaceRaised,
        foregroundColor: c.ink,
        minimumSize: const Size(64, 44),
        side: BorderSide(color: c.line),
        shape: RoundedRectangleBorder(borderRadius: radiusMd),
        textStyle: t.label.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.brandText,
        textStyle: t.label.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.surface,
      indicatorColor: c.brand,
      surfaceTintColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? c.onBrand : c.inkMuted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => t.caption.copyWith(
          color: s.contains(WidgetState.selected) ? c.brandText : c.inkMuted,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: c.surface,
      indicatorColor: c.brand,
      selectedIconTheme: IconThemeData(color: c.onBrand),
      unselectedIconTheme: IconThemeData(color: c.inkMuted),
      selectedLabelTextStyle: t.label.copyWith(
        color: c.brandText,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: t.label.copyWith(color: c.inkMuted),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.surfaceRaised,
      contentTextStyle: t.body,
      behavior: SnackBarBehavior.floating,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(LabRadius.lg),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(LabRadius.lg)),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.inkMuted,
      textColor: c.ink,
      subtitleTextStyle: t.caption,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.onBrand : c.inkMuted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.brand : c.surfaceRaised,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.brand),
  );
}
