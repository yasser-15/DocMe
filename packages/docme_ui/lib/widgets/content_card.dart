import 'package:flutter/cupertino.dart';

import '../theme/docme_palette.dart';
import 'controls.dart';

/// The workhorse content surface: opaque, flat, rounded.
///
/// There is no blur here on purpose. A `BackdropFilter` per card costs a full
/// offscreen pass each, on every frame that anything behind it changes, which
/// is the easiest way to destroy scroll performance.
class ContentCard extends StatelessWidget {
  const ContentCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.onTap,
    this.color,
  });

  static const radius = BorderRadius.all(Radius.circular(24));

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  /// Defaults to the theme's surface colour.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? tokens.surface,
        borderRadius: radius,
        border: Border.all(color: tokens.hairline),
      ),
      child: Padding(padding: padding, child: child),
    );
    if (onTap == null) return surface;
    return Pressable(onTap: onTap, borderRadius: radius, child: surface);
  }
}

/// A card holding a list of [ContentTile]s with hairlines between them.
class ContentGroup extends StatelessWidget {
  const ContentGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return ContentCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 68, end: 16),
                child: SizedBox(
                  height: 1,
                  child: ColoredBox(color: tokens.hairline),
                ),
              ),
            child,
          ],
        ],
      ),
    );
  }
}

/// One row of a [ContentGroup].
class ContentTile extends StatelessWidget {
  const ContentTile({
    super.key,
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final DocMeAccent accent;
  final String title;
  final String subtitle;

  /// Defaults to a chevron when the row is tappable.
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    // At large text sizes there is no room beside the text, so go below it.
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        spacing: 12,
        children: [
          AccentIcon(icon: icon, accent: accent, size: 40),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 13.5, color: tokens.inkMuted),
                ),
                if (stacked && trailing != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: trailing,
                  ),
              ],
            ),
          ),
          if (!stacked) ?trailing,
          if (trailing == null && onTap != null)
            Icon(
              CupertinoIcons.chevron_forward,
              size: 16,
              color: tokens.inkMuted,
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    return Pressable(onTap: onTap, child: row);
  }
}

/// Section title above grouped content.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.label, {super.key, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 28, 4, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        spacing: 12,
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: tokens.ink,
                ),
              ),
            ),
          ),
          if (trailing != null)
            DefaultTextStyle.merge(
              style: TextStyle(fontSize: 13.5, color: tokens.inkMuted),
              child: trailing!,
            ),
        ],
      ),
    );
  }
}

/// Placeholder for surfaces with no data yet.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 36, color: tokens.inkMuted),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: tokens.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, height: 1.4, color: tokens.inkMuted),
          ),
          if (action != null) ...[const SizedBox(height: 18), action!],
        ],
      ),
    );
  }
}

/// A large figure with its label, used for counts and adherence.
class MetricTile extends StatelessWidget {
  const MetricTile({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 32,
            height: 1.1,
            fontWeight: FontWeight.w600,
            letterSpacing: -1.2,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: tokens.ink,
          ),
        ),
        Text(label, style: TextStyle(fontSize: 13.5, color: tokens.inkMuted)),
      ],
    );
  }
}
