import 'package:flutter/cupertino.dart';

import '../theme/docme_palette.dart';

/// Makes any surface behave like a button on every input type: touch, mouse,
/// keyboard and screen reader.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.semanticLabel,
    this.selected,
  });

  final Widget child;

  /// Null disables the control.
  final VoidCallback? onTap;

  /// Shape of the keyboard focus ring.
  final BorderRadius borderRadius;

  /// Replaces the child's own text for screen readers.
  final String? semanticLabel;
  final bool? selected;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  void _setPressed(bool value) => setState(() => _pressed = value);

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      label: widget.semanticLabel,
      excludeSemantics: widget.semanticLabel != null,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onTap?.call(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: widget.onTap,
          onTapDown: enabled ? (_) => _setPressed(true) : null,
          onTapUp: enabled ? (_) => _setPressed(false) : null,
          onTapCancel: enabled ? () => _setPressed(false) : null,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: widget.borderRadius,
              border: _focused
                  ? Border.all(
                      color: DocMeTokens.of(context).accent(DocMeAccent.info),
                      width: 2.5,
                    )
                  : null,
            ),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: !enabled
                  ? 0.45
                  : _pressed
                  ? 0.6
                  : _hovered
                  ? 0.85
                  : 1,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Pill button with a visible label.
///
/// Used for actions inside content. `GlassButton` is for floating chrome only,
/// and its `label` is read by screen readers but never drawn.
class DocMeButton extends StatelessWidget {
  const DocMeButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.background,
    this.foreground,
  });

  /// Quieter variant for the less important of two actions.
  factory DocMeButton.quiet(
    BuildContext context, {
    Key? key,
    required String label,
    required VoidCallback? onTap,
    IconData? icon,
  }) {
    final tokens = DocMeTokens.of(context);
    return DocMeButton(
      key: key,
      label: label,
      onTap: onTap,
      icon: icon,
      background: tokens.surfaceMuted,
      foreground: tokens.ink,
    );
  }

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final fg = foreground ?? tokens.onAction;
    const radius = BorderRadius.all(Radius.circular(26));
    return Pressable(
      onTap: onTap,
      borderRadius: radius,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: background ?? tokens.action,
          borderRadius: radius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 8,
          children: [
            if (icon != null) Icon(icon, size: 18, color: fg),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Horizontally scrolling single-choice filter.
class ChoiceChips extends StatelessWidget {
  const ChoiceChips({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<String> options;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(22));
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        spacing: 8,
        children: [
          for (final option in options)
            Pressable(
              onTap: () => onSelected(option),
              selected: option == selected,
              borderRadius: radius,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: option == selected ? tokens.action : tokens.surface,
                  borderRadius: radius,
                  border: Border.all(color: tokens.hairline),
                ),
                child: Text(
                  option,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: option == selected ? tokens.onAction : tokens.ink,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Icon in a soft circle of its accent colour.
class AccentIcon extends StatelessWidget {
  const AccentIcon({
    super.key,
    required this.icon,
    required this.accent,
    this.size = 46,
  });

  final IconData icon;
  final DocMeAccent accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tokens.accentFill(accent),
      ),
      child: Icon(icon, size: size * 0.46, color: tokens.accent(accent)),
    );
  }
}

/// Initials in a circle, for people.
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar({
    super.key,
    required this.initials,
    required this.accent,
    this.size = 48,
  });

  final String initials;
  final DocMeAccent accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tokens.accentFill(accent),
      ),
      // Fixed-size artwork, so it does not follow the text-size setting.
      child: ExcludeSemantics(
        child: Text(
          initials,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size * 0.36,
            fontWeight: FontWeight.w700,
            color: tokens.accent(accent),
          ),
        ),
      ),
    );
  }
}

/// Short status or provenance label.
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.label, {super.key, required this.accent});

  final String label;
  final DocMeAccent accent;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: tokens.accentFill(accent),
        borderRadius: const BorderRadius.all(Radius.circular(20)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: tokens.accent(accent),
        ),
      ),
    );
  }
}
