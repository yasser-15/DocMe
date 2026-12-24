import 'dart:math' as math;

import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// WCAG AA for body text.
Matcher get _readable => greaterThanOrEqualTo(4.5);

void main() {
  for (final tokens in [DocMeTokens.light, DocMeTokens.dark]) {
    group('${tokens.brightness.name} text is readable', () {
      test('ink on every background', () {
        for (final background in [
          tokens.canvas,
          tokens.canvasGlow,
          tokens.surface,
          tokens.surfaceMuted,
        ]) {
          expect(_contrast(tokens.ink, background), _readable);
          expect(_contrast(tokens.inkMuted, background), _readable);
        }
        expect(_contrast(tokens.onAction, tokens.action), _readable);
      });

      for (final accent in DocMeAccent.values) {
        test('${accent.name} accent', () {
          final color = tokens.accent(accent);
          expect(_contrast(color, tokens.surface), _readable);
          expect(_contrast(color, tokens.accentFill(accent)), _readable);
        });
      }
    });
  }

  test('ink is readable across the sunrise card', () {
    for (final color in DocMeSunrise.colors) {
      expect(_contrast(DocMeSunrise.ink, color), _readable);
    }
    expect(_contrast(DocMeSunrise.onInk, DocMeSunrise.ink), _readable);
  });
}
