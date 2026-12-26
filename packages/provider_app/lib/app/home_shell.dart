import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../data/backend.dart';
import '../features/calendars/calendars_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/services/services_screen.dart';
import '../features/setup/setup_page.dart';
import '../features/visits/visits_screen.dart';
import 'connection_answer.dart';
import 'count_badge.dart';
import 'plain_page.dart';

enum AppTab {
  visits('Visits', CupertinoIcons.calendar, CupertinoIcons.calendar_today),
  services(
    'Services',
    CupertinoIcons.square_list,
    CupertinoIcons.square_list_fill,
  ),
  calendars('Calendars', CupertinoIcons.link, CupertinoIcons.link),
  profile('Profile', CupertinoIcons.person, CupertinoIcons.person_fill);

  const AppTab(this.label, this.icon, this.activeIcon);

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// The tabs of a signed-in doctor, and what comes before them: loading, the
/// first-time set-up, or an account that is not a doctor's.
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.backend,
    required this.session,
    required this.takeAnswer,
    required this.onWaiting,
    this.clock,
  });

  final Backend backend;
  final AuthSession session;

  /// What Google or Microsoft answered, once.
  final ConnectionAnswer? Function() takeAnswer;

  /// Told how many requests wait whenever that changes.
  final ValueChanged<int> onWaiting;
  final DateTime Function()? clock;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final _office = Office(
    widget.backend,
    widget.session,
    clock: widget.clock,
  );
  final _visited = {AppTab.visits};
  AppTab _tab = AppTab.visits;

  /// Why the account could not be loaded.
  DocMeFailure? _failure;
  bool _connecting = false;
  bool _hasProfile = false;
  int _waiting = 0;
  late final Timer _timer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _office.account.addListener(_onAccount);
    _office.visits.addListener(_onVisits);
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
    // The window has the focus again.
    _lifecycle = AppLifecycleListener(
      onResume: () => _refresh(all: _tab == AppTab.visits),
    );
    unawaited(_start());
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    _office.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final failure = await _office.loadAccount();
    if (!mounted) return;
    setState(() => _failure = failure);
    if (failure != null) return;
    if (widget.takeAnswer() case final answer?) await _connect(answer);
  }

  Future<void> _connect(ConnectionAnswer answer) async {
    final code = answer.code;
    OutsideService? service;
    var problem = 'You did not give DocMe access, so nothing was connected.';
    if (code != null) {
      setState(() => _connecting = true);
      final result = await _office.provider.finishConnection(
        widget.session,
        state: answer.state,
        code: code,
      );
      if (!mounted) return;
      setState(() => _connecting = false);
      service = result.valueOrNull;
      problem = result.failureOrNull?.message ?? '';
    }
    _select(
      service == OutsideService.googleBusiness
          ? AppTab.profile
          : AppTab.calendars,
    );
    if (service == null) {
      await showNotAvailable(context, title: 'Not connected', message: problem);
    }
  }

  void _onAccount() {
    final hasProfile = _office.account.value?.profile != null;
    if (hasProfile == _hasProfile) return;
    setState(() => _hasProfile = hasProfile);
    _refresh(all: true);
  }

  void _onVisits() {
    final waiting = _office.visits.requests?.length ?? 0;
    if (waiting == _waiting) return;
    setState(() => _waiting = waiting);
    widget.onWaiting(waiting);
  }

  /// Also in a background tab, where the title shows how many requests wait. The
  /// browser slows the timer down there.
  void _tick() {
    if (!_office.visits.isLoading) _refresh();
  }

  /// With [all], also what keeps patients from finding the doctor.
  void _refresh({bool all = false}) {
    if (!_hasProfile) return;
    unawaited(_office.visits.refresh());
    if (!all) return;
    unawaited(_office.visits.loadServices());
    if (!_office.account.value!.isListed) unawaited(_office.loadAccount());
  }

  void _select(AppTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (tab == AppTab.visits && _tab != tab) _refresh(all: true);
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_connecting) {
      return const PlainPage(
        children: [
          CupertinoActivityIndicator(),
          EmptyState(
            icon: CupertinoIcons.link,
            title: 'Connecting your account',
            message: 'This takes a moment.',
          ),
        ],
      );
    }
    if (_hasProfile) return _buildTabs(context);
    if (_office.account.value != null) return SetupPage(office: _office);
    return PlainPage(
      children: [
        switch (_failure) {
          null => const CupertinoActivityIndicator(),
          DocMeFailure(kind: DocMeFailureKind.permissionDenied) => EmptyState(
            icon: CupertinoIcons.person_crop_circle,
            title: 'This is a patient’s account',
            message:
                '${widget.session.email} belongs to the DocMe app for '
                'patients. Sign out, then sign in as a doctor or create an '
                'account with another email address.',
          ),
          final failure => LoadFailure(
            failure: failure,
            onRetry: () {
              setState(() => _failure = null);
              _start();
            },
          ),
        },
        if (_failure != null)
          DocMeButton.quiet(context, label: 'Sign out', onTap: _office.signOut),
      ],
    );
  }

  Widget _buildTabs(BuildContext context) {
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
    );
    final tabBar = useRail ? null : _buildTabBar(tokens);

    // GlassScaffold does not inset its body, so report the bars as padding.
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
              badges: {AppTab.visits.index: _waiting},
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
    AppTab.visits => VisitsScreen(
      office: _office,
      onServices: () => _select(AppTab.services),
      onProfile: () => _select(AppTab.profile),
    ),
    AppTab.services => ServicesScreen(office: _office),
    AppTab.calendars => CalendarsScreen(office: _office),
    AppTab.profile => ProfileScreen(office: _office),
  };

  GlassTabBar _buildTabBar(DocMeTokens tokens) => GlassTabBar.bottom(
    selectedIndex: _tab.index,
    onTabSelected: (i) => _select(AppTab.values[i]),
    verticalPadding: 12,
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
          icon: _tabIcon(tab, tab.icon),
          activeIcon: _tabIcon(tab, tab.activeIcon),
          label: tab.label,
          semanticLabel: tab == AppTab.visits && _waiting > 0
              ? '${tab.label}, $_waiting waiting'
              : null,
        ),
    ],
  );

  Widget _tabIcon(AppTab tab, IconData icon) =>
      tab == AppTab.visits && _waiting > 0
      ? Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(icon, size: 22),
            Positioned(left: 14, top: -5, child: CountBadge(count: _waiting)),
          ],
        )
      : Icon(icon, size: 22);
}
