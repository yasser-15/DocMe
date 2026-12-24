import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'docme_palette.dart';

/// App-wide glass theme. Glass is only used for navigation chrome and sheets.
GlassThemeData buildDocMeGlassTheme() {
  return GlassThemeData(
    light: GlassThemeVariant(
      settings: const GlassThemeSettings(
        thickness: 24,
        blur: 10,
        fresnelStrength: 0.5,
        saturation: 1.1,
        glassColor: Color(0x8CFFFFFF),
      ),
      quality: GlassQuality.standard,
    ),
    dark: GlassThemeVariant(
      settings: const GlassThemeSettings(
        thickness: 30,
        blur: 12,
        fresnelStrength: 0.6,
        saturation: 1.15,
        glassColor: Color(0x66171C19),
      ),
      quality: GlassQuality.standard,
    ),
  );
}

/// The page background: a flat canvas with one soft glow at the top.
///
/// Deliberately static. An animated backdrop behind glass or blur forces every
/// surface above it to re-render on every frame, even when the user is not
/// touching the phone. That was the main cause of the app feeling slow.
class DocMeBackdrop extends StatelessWidget {
  const DocMeBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.canvas,
          gradient: RadialGradient(
            center: const Alignment(0.7, -1.2),
            radius: 1.1,
            colors: [tokens.canvasGlow, tokens.canvas],
          ),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}
