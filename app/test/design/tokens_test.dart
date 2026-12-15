import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/design/theme.dart';
import 'package:material_ui/material_ui.dart';

import '../../tool/gen_tokens.dart' as gen;

double _lum(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

void main() {
  test('tokens.g.dart matches design/system/tokens.json', () {
    final json = File(gen.tokensPath).readAsStringSync();
    // Compared without whitespace, so `dart format` on the file is fine.
    String squash(String s) => s
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAllMapped(RegExp(r',([)\]}])'), (m) => m[1]!);
    expect(
      squash(File(gen.outPath).readAsStringSync()),
      squash(gen.generate(json)),
      reason: 'run `dart run tool/gen_tokens.dart` in app/',
    );
  });

  for (final (name, c) in [
    ('dark', LabColors.dark),
    ('light', LabColors.light),
  ]) {
    test('$name theme: text passes WCAG AA on ground and surface', () {
      for (final bg in [c.ground, c.surface]) {
        expect(contrast(c.ink, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(c.inkMuted, bg), greaterThanOrEqualTo(4.5));
      }
      expect(contrast(c.onBrand, c.brand), greaterThanOrEqualTo(4.5));
    });
  }

  test('themes carry the design system', () {
    final dark = labTheme(Brightness.dark);
    expect(dark.colorScheme.primary, LabDarkColors.brand);
    expect(dark.extension<LabColors>(), LabColors.dark);
    expect(dark.scaffoldBackgroundColor, LabDarkColors.ground);
    final light = labTheme(Brightness.light);
    expect(light.extension<LabColors>()!.brandText, LabLightColors.brandText);
    expect(light.textTheme.bodyMedium!.fontFamily, LabFonts.sans);
    expect(light.textTheme.headlineMedium!.fontFamily, LabFonts.display);
  });
}
