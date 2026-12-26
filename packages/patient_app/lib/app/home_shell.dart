import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../data/alert_controller.dart';
import '../data/alerts.dart';
import '../data/app_settings.dart';
import '../data/backend.dart';
import '../data/health_controller.dart';
import '../features/appointments/appointments_sheet.dart';
import '../features/appointments/calendar_offer.dart';
import '../features/discover/discover_screen.dart';
import '../features/home/home_screen.dart';
import '../features/home/widgets/dose_log_sheet.dart';
import '../features/notifications/notifications_sheet.dart';
import '../features/pharmacy/orders.dart';
import '../features/profile/profile_screen.dart';
import '../features/records/records_screen.dart';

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
  // Read once: the settings object stays the same.
  late final _settings = context
      .getInheritedWidgetOfExactType<SettingsScope>()!
      .notifier!;
  late final _health = HealthController(
    widget.backend.health,
    _settings,
    clock: widget.clock,
  );
  late final _account = Account(
    widget.backend,
    widget.session,
    clock: widget.clock,
  );
  late final _alerts = AlertController(
    widget.backend.alerts,
    widget.backend.calendar,
    _settings,
    _account.medicines,
    _account.orders,
    _account.appointments,
    offerOnTime: _offerOnTime,
    offerCalendar: () async {
      if (mounted) await offerCalendar(context, _account);
    },
  );
  late final StreamSubscription<AuthSession?> _sessions;
  late final Timer _clock;
  late final AppLifecycleListener _lifecycle;
  final _visited = {AppTab.today};
  AppTab _tab = AppTab.today;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      _account.medicines.tick();
      final state = WidgetsBinding.instance.lifecycleState;
      final isOpen = state == null || state == AppLifecycleState.resumed;
      if (!isOpen) return;
      if (_account.orders.hasOpen) _account.orders.load();
      if (_account.appointments.upcoming.isNotEmpty) {
        _account.appointments.load();
      }
    });
    // Signing out clears the phone before this widget is gone. Nothing may be
    // planned again after that.
    _sessions = widget.backend.auth.changes.listen((session) {
      if (session == null) _alerts.dispose();
    });
    widget.backend.alerts.onOpen = _openAlert;
    _refresh();
    // A clinic may have confirmed something, and there may be new readings,
    // since the app was last open.
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  void _refresh() {
    // First, because the history to load depends on what day it is.
    _account.medicines.tick();
    _alerts.refresh();
    _account.refresh();
    _health.refresh();
  }

  /// On top of whatever is open, so that a half-filled form is not lost.
  void _openAlert(AlertTopic topic) => switch (topic) {
    AlertTopic.dose => showDoseLog(context, _account.medicines),
    AlertTopic.order => showOrders(context, _account.orders),
    AlertTopic.visit => showAppointments(context, _account.appointments),
  };

  Future<bool> _offerOnTime() async =>
      mounted &&
      await confirm(
        context,
        title: 'Get reminders on time?',
        message:
            'To save battery, your phone can deliver reminders up to an hour '
            'late. Allow alarms for DocMe on the next screen to get them on '
            'the minute.',
        action: 'Continue',
        keep: 'Not now',
        isDestructive: false,
      );

  @override
  void dispose() {
    _sessions.cancel();
    _clock.cancel();
    _lifecycle.dispose();
    widget.backend.alerts.onOpen = null;
    _alerts.dispose();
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
            child: NavRail(
              places: [
                for (final tab in AppTab.values)
                  (
                    label: tab.label,
                    icon: tab.icon,
                    activeIcon: tab.activeIcon,
                  ),
              ],
              selected: _tab.index,
              onSelected: (index) => _select(AppTab.values[index]),
            ),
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
    AppTab.records => RecordsScreen(account: _account),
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
