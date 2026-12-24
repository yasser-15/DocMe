import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../data/app_settings.dart';
import '../data/backend.dart';
import '../data/health_controller.dart';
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
  const HomeShell({
    super.key,
    required this.backend,
    required this.session,
    this.clock,
  });

  final Backend backend;
  final AuthSession session;

  /// Set by tests to fix the time.
  final DateTime Function()? clock;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final _health = HealthController(
    widget.backend.health,
    // Read once: the settings object stays the same.
    context.getInheritedWidgetOfExactType<SettingsScope>()!.notifier!,
    clock: widget.clock,
  );
  late final _account = Account(
    widget.backend,
    widget.session,
    clock: widget.clock,
  );
  late final Timer _clock;
  late final AppLifecycleListener _lifecycle;
  final _visited = {AppTab.today};
  AppTab _tab = AppTab.today;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _account.medicines.tick(),
    );
    _refresh();
    // A clinic may have confirmed something, and there may be new readings,
    // since the app was last open.
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  void _refresh() {
    // First, because the history to load depends on what day it is.
    _account.medicines.tick();
    _account.refresh();
    _health.refresh();
  }

  @override
  void dispose() {
    _clock.cancel();
    _lifecycle.dispose();
    _health.dispose();
    _account.dispose();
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
          onPressed: () => showNotifications(context, _account.appointments),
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
        DocMeTopFade(height: pagePadding.top),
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
    AppTab.today => HomeScreen(
      account: _account,
      health: _health,
      onOpenTab: _select,
    ),
    AppTab.discover => DiscoverScreen(account: _account),
    AppTab.records => RecordsScreen(account: _account, health: _health),
    AppTab.profile => ProfileScreen(account: _account, health: _health),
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
