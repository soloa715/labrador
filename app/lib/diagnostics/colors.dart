import '../design/tokens.g.dart';

/// The diagnostics bench predates the design system and stays dark; it
/// maps its old names onto the dark tokens.
abstract final class Lab {
  static const bg = LabDarkColors.ground;
  static const surface = LabDarkColors.surface;
  static const raised = LabDarkColors.surfaceRaised;
  static const line = LabDarkColors.line;
  static const text = LabDarkColors.ink;
  static const muted = LabDarkColors.inkMuted;
  static const gold = LabDarkColors.brand;
  static const tailnet = LabDarkColors.tailnet;
  static const ok = LabDarkColors.ok;
  static const bad = LabDarkColors.down;
}
