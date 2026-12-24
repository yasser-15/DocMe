import 'dart:async';

import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../data/dose_controller.dart';
import '../features/discover/discover_screen.dart';
import '../features/home/home_screen.dart';
import '../features/notifications/notifications_sheet.dart';
import '../features/profile/profile_screen.dart';
import '../features/records/records_screen.dart';
import 'nav_rail.dart';

enum AppTab {
  today('Today', CupertinoIcons.house, CupertinoIcons.house_fill),
  discover(
    'Discover',
    CupertinoIcons.search,
    CupertinoIcons.search_circle_fill,
  ),
  records(
    'Records',
    CupertinoIcons.square_list,
    CupertinoIcons.square_list_fill,
  ),
  profile('Profile', CupertinoIcons.person, CupertinoIcons.person_fill);

  const AppTab(this.label, this.icon, this.activeIcon);

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// Root navigation shell: glass app bar, and a tab bar that becomes a side rail
/// when there is room for one.
///
/// Tab bodies live in an `IndexedStack` so scroll position and in-progress
/// state survive tab changes. Each is built on first visit, not at launch.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.doses});

  /// Injected by tests to fix the clock.
  final DoseController? doses;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final DoseController _doses = widget.doses ?? DoseController();
  late final Timer _clock;
  final _visited = {AppTab.today};
  AppTab _tab = AppTab.today;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) => _doses.tick());
  }

  @override
  void dispose() {
    _clock.cancel();
    if (widget.doses == null) _doses.dispose();
    super.dispose();
  }

  void _select(AppTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final media = MediaQuery.of(context);
    final useRail = media.size.width >= DocMeLayout.railBreakpoint;

    final appBar = GlassAppBar(
      title: Text(
        _tab.label,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: tokens.ink,
        ),
      ),
      // GlassAppBar takes `actions:`; there is no `trailing:` parameter.
      actions: [
        GlassIconButton(
          // GlassIconButton takes `onPressed`, the opposite of GlassButton.
          icon: Icon(CupertinoIcons.bell, size: 20, color: tokens.ink),
          onPressed: () => showNotifications(context, now: _doses.now),
          semanticLabel: 'Notifications',
        ),
        const SizedBox(width: 4),
      ],
    );
    final tabBar = useRail ? null : _buildTabBar(tokens);

    // GlassScaffold lets the body run underneath its bars and does not inset
    // it, so report the bars as padding. DocMePage reads it back.
    final pagePadding = media.padding.copyWith(
      left: media.padding.left + (useRail ? NavRail.width : 0),
      top: media.padding.top + appBar.preferredSize.height,
      bottom: media.padding.bottom + (tabBar?.preferredSize.height ?? 0),
    );

    return GlassScaffold(
      background: const DocMeBackdrop(),
      backgroundColor: tokens.canvas,
      statusBarStyle: GlassStatusBarStyle.auto,
      appBar: appBar,
      bottomBar: tabBar,
      bodyOverlays: [
        if (useRail)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: NavRail(selected: _tab, onSelected: _select),
          ),
      ],
      body: MediaQuery(
        data: media.copyWith(padding: pagePadding),
        child: IndexedStack(
          index: _tab.index,
          children: [
            for (final tab in AppTab.values)
              _visited.contains(tab) ? _screen(tab) : const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }

  Widget _screen(AppTab tab) => switch (tab) {
    AppTab.today => HomeScreen(doses: _doses, onOpenTab: _select),
    AppTab.discover => const DiscoverScreen(),
    AppTab.records => const RecordsScreen(),
    AppTab.profile => const ProfileScreen(),
  };

  // `GlassBottomBar` was deleted in 1.0; `GlassTabBar.bottom` replaces it.
  GlassTabBar _buildTabBar(DocMeTokens tokens) => GlassTabBar.bottom(
    selectedIndex: _tab.index,
    onTabSelected: (i) => _select(AppTab.values[i]),
    verticalPadding: 12,
    // Dense enough that the labels stay readable over any content.
    settings: LiquidGlassSettings(
      glassColor: tokens.surface.withValues(alpha: 0.82),
      blur: 12,
      thickness: 24,
    ),
    selectedIconColor: tokens.ink,
    selectedLabelColor: tokens.ink,
    unselectedIconColor: tokens.inkMuted,
    unselectedLabelColor: tokens.inkMuted,
    tabs: [
      for (final tab in AppTab.values)
        GlassTab(
          icon: Icon(tab.icon, size: 22),
          activeIcon: Icon(tab.activeIcon, size: 22),
          label: tab.label,
        ),
    ],
  );
}
