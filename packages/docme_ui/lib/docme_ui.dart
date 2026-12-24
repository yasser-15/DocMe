/// DocMe design system.
///
/// Rule enforced by this package: **glass is the navigation layer, content stays
/// opaque.** Use `GlassScaffold` + `GlassAppBar` + `GlassTabBar` for chrome and
/// [ContentCard] / [ContentGroup] for content. Do not nest glass inside glass.
///
/// Read colours from `DocMeTokens.of(context)`, never from a constant: the app
/// follows the device's light/dark setting.
///
/// See `docs/PLAN.md` §8.
library;

export 'theme/docme_glass_theme.dart';
export 'theme/docme_layout.dart';
export 'theme/docme_palette.dart';
export 'widgets/content_card.dart';
export 'widgets/controls.dart';
export 'widgets/sheets.dart';
