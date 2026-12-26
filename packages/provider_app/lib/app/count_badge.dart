import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

/// A number on an icon of the bottom bar, like the one [NavRail] draws. Whoever
/// shows it says the number to screen readers.
class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return ExcludeSemantics(
      child: Container(
        height: 17,
        constraints: const BoxConstraints(minWidth: 17),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: tokens.accent(DocMeAccent.emergency),
          borderRadius: const BorderRadius.all(Radius.circular(9)),
        ),
        child: Text(
          count > 99 ? '99+' : '$count',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 11,
            height: 1,
            fontWeight: FontWeight.w700,
            color: tokens.surface,
          ),
        ),
      ),
    );
  }
}
