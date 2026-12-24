import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

/// A text field in the style of the content cards.
class DocMeTextField extends StatelessWidget {
  const DocMeTextField({
    super.key,
    required this.controller,
    required this.label,
    this.autofill,
    this.keyboard,
    this.capitalization = TextCapitalization.none,
    this.obscure = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? autofill;
  final TextInputType? keyboard;
  final TextCapitalization capitalization;
  final bool obscure;

  /// Set on the last field; the others move to the next one.
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return CupertinoTextField(
      controller: controller,
      placeholder: label,
      autofillHints: [?autofill],
      keyboardType: keyboard,
      textCapitalization: capitalization,
      obscureText: obscure,
      autocorrect: false,
      enableSuggestions: !obscure,
      textInputAction: onSubmitted == null
          ? TextInputAction.next
          : TextInputAction.done,
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      style: TextStyle(fontSize: 16, color: tokens.ink),
      placeholderStyle: TextStyle(fontSize: 16, color: tokens.inkMuted),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.all(Radius.circular(20)),
        border: Border.all(color: tokens.hairline),
      ),
    );
  }
}
