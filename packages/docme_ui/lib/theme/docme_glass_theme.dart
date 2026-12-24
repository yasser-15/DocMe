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

/// Hides content that scrolls behind the app bar, so the title stays readable.
///
/// Goes in `GlassScaffold.bodyOverlays`, because the package's own fade is
/// nearly transparent at the height of the title. This draws [DocMeBackdrop]
/// again over the bar, so nothing shows until something scrolls under it.
///
/// Leave the package's fade on: with it off, `GlassScaffold` rebuilds the page
/// and loses its state when the bottom bar goes away on a wide screen.
class DocMeTopFade extends StatelessWidget {
  const DocMeTopFade({super.key, required this.height});

  /// The status bar and app bar together.
  final double height;

  @override
  Widget build(BuildContext context) {
    final page = MediaQuery.sizeOf(context).height;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: height + 12,
      child: IgnorePointer(
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
            stops: [0, 0.72, 1],
          ).createShader(bounds),
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: page,
              maxHeight: page,
              child: const DocMeBackdrop(),
            ),
          ),
        ),
      ),
    );
  }
}
