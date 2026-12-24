import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import 'home_shell.dart';

/// Side navigation for tablets, desktop windows and phones held sideways.
class NavRail extends StatelessWidget {
  const NavRail({super.key, required this.selected, required this.onSelected});

  /// Space the rail takes up beside the page, not counting the safe area.
  static const width = 104.0;

  final AppTab selected;
  final ValueChanged<AppTab> onSelected;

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
                  for (final tab in AppTab.values)
                    Pressable(
                      onTap: () => onSelected(tab),
                      selected: tab == selected,
                      borderRadius: radius,
                      child: Container(
                        width: 76,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: tab == selected ? tokens.action : null,
                          borderRadius: radius,
                        ),
                        child: Column(
                          spacing: 4,
                          children: [
                            Icon(
                              tab == selected ? tab.activeIcon : tab.icon,
                              size: 22,
                              color: tab == selected
                                  ? tokens.onAction
                                  : tokens.inkMuted,
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                tab.label,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: tab == selected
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
