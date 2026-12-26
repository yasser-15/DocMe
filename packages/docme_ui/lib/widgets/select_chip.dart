import 'package:flutter/cupertino.dart';

import '../theme/docme_palette.dart';
import 'controls.dart';

/// One choice among several, for use in a [Wrap].
class SelectChip extends StatelessWidget {
  const SelectChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(22));
    return Pressable(
      onTap: onTap,
      selected: selected,
      borderRadius: radius,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 88),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? tokens.action : tokens.surface,
          borderRadius: radius,
          border: Border.all(color: tokens.hairline),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: selected ? tokens.onAction : tokens.ink,
          ),
        ),
      ),
    );
  }
}
