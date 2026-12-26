import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

/// Loads again when its tab is opened again. Give [reloads] to a [ResultBuilder]
/// as its `query`.
mixin ReloadWhenShown<T extends StatefulWidget> on State<T> {
  int reloads = 0;
  bool _shown = true;

  void reload() => setState(() => reloads++);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = Visibility.of(context);
    if (shown && !_shown) {
      reloads++;
      onShownAgain();
    }
    _shown = shown;
  }

  /// For what is not loaded by a [ResultBuilder].
  void onShownAgain() {}
}

/// A button that cannot be pressed again until its work is done.
class WaitButton extends StatefulWidget {
  const WaitButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.quiet = false,
  });

  final String label;
  final Future<void> Function()? onTap;
  final IconData? icon;
  final bool quiet;

  @override
  State<WaitButton> createState() => _WaitButtonState();
}

class _WaitButtonState extends State<WaitButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onTap!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = _busy ? 'One moment…' : widget.label;
    final onTap = _busy || widget.onTap == null ? null : _run;
    // Its own node, or screen readers merge it with the rest of the card.
    return Semantics(
      container: true,
      child: widget.quiet
          ? DocMeButton.quiet(
              context,
              label: label,
              icon: widget.icon,
              onTap: onTap,
            )
          : DocMeButton(label: label, icon: widget.icon, onTap: onTap),
    );
  }
}

/// A small button with only an icon.
class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;

  /// For screen readers.
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: Pressable(
      semanticLabel: label,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Icon(icon, size: 18, color: DocMeTokens.of(context).ink),
      ),
    ),
  );
}

/// A text field with its label above it, so that it is still there once filled in.
class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.controller,
    required this.label,
    this.hint = '',
    this.keyboard,
    this.capitalization = TextCapitalization.none,
    this.maxLength,
    this.maxLines = 1,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final TextInputType? keyboard;
  final TextCapitalization capitalization;
  final int? maxLength;
  final int maxLines;
  final VoidCallback? onChanged;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: MutedText(label),
        ),
        DocMeTextField(
          controller: controller,
          label: hint,
          keyboard: keyboard,
          capitalization: capitalization,
          maxLength: maxLength,
          maxLines: maxLines,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
        ),
      ],
    ),
  );
}

class LabeledSwitch extends StatelessWidget {
  const LabeledSwitch({
    super.key,
    required this.title,
    this.message,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? message;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Row(
      spacing: 12,
      children: [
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
                  color: DocMeTokens.of(context).ink,
                ),
              ),
              if (message case final message?) MutedText(message),
            ],
          ),
        ),
        CupertinoSwitch(value: value, onChanged: onChanged),
      ],
    ),
  );
}

class MutedText extends StatelessWidget {
  const MutedText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 14,
      height: 1.35,
      color: DocMeTokens.of(context).inkMuted,
    ),
  );
}

/// What went wrong, also read out by screen readers.
class ProblemText extends StatelessWidget {
  const ProblemText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      style: TextStyle(
        fontSize: 15,
        height: 1.35,
        color: DocMeTokens.of(context).accent(DocMeAccent.emergency),
      ),
    ),
  );
}

/// The button that saves a page, below what keeps it from being saved.
class SaveBar extends StatelessWidget {
  const SaveBar({
    super.key,
    required this.label,
    required this.onTap,
    this.problem,
  });

  final String label;
  final Future<void> Function() onTap;
  final String? problem;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      if (problem case final problem?) ProblemText(problem),
      WaitButton(label: label, onTap: onTap),
    ],
  );
}

/// Two columns when there is room for them, else one below the other.
class TwoColumns extends StatelessWidget {
  const TwoColumns({super.key, required this.first, required this.second});

  final List<Widget> first;
  final List<Widget> second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      Widget column(List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
      if (constraints.maxWidth < DocMeLayout.twoColumnBreakpoint) {
        return column([...first, ...second]);
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 24,
        children: [
          Expanded(child: column(first)),
          Expanded(child: column(second)),
        ],
      );
    },
  );
}

/// Something in a list of short things. Pressing it takes it out.
class RemovableChip extends StatelessWidget {
  const RemovableChip({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.onRemove,
  });

  final String label;

  /// Says that it is removed.
  final String semanticLabel;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(22));
    return Semantics(
      container: true,
      child: Pressable(
        semanticLabel: semanticLabel,
        borderRadius: radius,
        onTap: onRemove,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: radius,
            border: Border.all(color: tokens.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
              ),
              Icon(CupertinoIcons.xmark, size: 13, color: tokens.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of a few things to choose, with a tick on what is chosen.
class ChoiceRow extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.title,
    this.detail = '',
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String detail;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Semantics(
      container: true,
      child: Pressable(
        selected: selected,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            spacing: 12,
            children: [
              Icon(
                selected
                    ? CupertinoIcons.checkmark_circle_fill
                    : CupertinoIcons.circle,
                size: 24,
                color: selected
                    ? tokens.accent(DocMeAccent.primary)
                    : tokens.inkMuted,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 16, color: tokens.ink),
                    ),
                    if (detail.isNotEmpty) MutedText(detail),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
