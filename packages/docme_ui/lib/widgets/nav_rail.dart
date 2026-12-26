import 'package:flutter/cupertino.dart';

import '../theme/docme_palette.dart';
import 'controls.dart';

/// A place the navigation leads to.
typedef NavPlace = ({String label, IconData icon, IconData activeIcon});

/// Side navigation for tablets, desktop windows and phones held sideways.
class NavRail extends StatelessWidget {
  const NavRail({
    super.key,
    required this.places,
    required this.selected,
    required this.onSelected,
    this.badges = const {},
  });

  /// Space the rail takes up beside the page, not counting the safe area.
  static const width = 104.0;

  final List<NavPlace> places;

  /// An index in [places], as for [onSelected].
  final int selected;
  final ValueChanged<int> onSelected;

  /// How many things wait at a place, by its index in [places].
  final Map<int, int> badges;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(20));
    return SafeArea(
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
        child: Center(
          widthFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: const BorderRadius.all(Radius.circular(28)),
              border: Border.all(color: tokens.hairline),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: Column(
                spacing: 4,
                children: [
                  for (final (index, place) in places.indexed)
                    Pressable(
                      onTap: () => onSelected(index),
                      selected: index == selected,
                      borderRadius: radius,
                      child: Container(
                        width: 76,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: index == selected ? tokens.action : null,
                          borderRadius: radius,
                        ),
                        child: Column(
                          spacing: 4,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(
                                  index == selected
                                      ? place.activeIcon
                                      : place.icon,
                                  size: 22,
                                  color: index == selected
                                      ? tokens.onAction
                                      : tokens.inkMuted,
                                ),
                                if (badges[index] case final count?
                                    when count > 0)
                                  Positioned(
                                    left: 14,
                                    top: -5,
                                    child: _Badge(count: count),
                                  ),
                              ],
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                place.label,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: index == selected
                                      ? tokens.onAction
                                      : tokens.inkMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Semantics(
      label: '$count waiting',
      excludeSemantics: true,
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
