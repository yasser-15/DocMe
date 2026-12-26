import 'dart:math' as math;

import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

/// A day to choose, in a row of seven.
class DayButton extends StatelessWidget {
  const DayButton({
    super.key,
    required this.day,
    required this.selected,
    required this.marked,
    required this.markLabel,
    required this.onTap,
  });

  final DateTime day;
  final bool selected;

  /// Shows a dot, which screen readers call [markLabel].
  final bool marked;
  final String markLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(14));
    return Pressable(
      onTap: onTap,
      selected: selected,
      semanticLabel:
          '${DateFormat('EEEE d MMMM').format(day)}'
          '${marked ? ', $markLabel' : ''}',
      borderRadius: radius,
      child: Container(
        height: math.min(MediaQuery.textScalerOf(context).scale(56), 84),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? tokens.action : tokens.surface,
          borderRadius: radius,
          border: Border.all(color: tokens.hairline),
        ),
        // Seven columns are narrow, so shrink large text rather than clip it.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            children: [
              Text(
                DateFormat.E().format(day),
                style: TextStyle(
                  fontSize: 12,
                  color: selected ? tokens.onAction : tokens.inkMuted,
                ),
              ),
              Text(
                '${day.day}',
                style: TextStyle(
                  fontSize: 17,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: selected ? tokens.onAction : tokens.ink,
                ),
              ),
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: !marked
                      ? null
                      : selected
                      ? tokens.onAction
                      : tokens.accent(DocMeAccent.primary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
