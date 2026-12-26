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
export 'theme/formats.dart';
export 'widgets/content_card.dart';
export 'widgets/controls.dart';
export 'widgets/detail_page.dart';
export 'widgets/dialogs.dart';
export 'widgets/nav_rail.dart';
export 'widgets/result_builder.dart';
export 'widgets/select_chip.dart';
export 'widgets/sheets.dart';
export 'widgets/text_field.dart';
