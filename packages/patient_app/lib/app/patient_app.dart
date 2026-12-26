import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../data/app_settings.dart';
import '../data/backend.dart';
import '../data/phone_calendar.dart';
import '../features/account/sign_in_page.dart';
import 'home_shell.dart';

/// Root widget.
///
/// `CupertinoApp`, not `MaterialApp`: `liquid_glass_widgets` is Material-free
/// by design.
class PatientApp extends StatefulWidget {
  const PatientApp({super.key, required this.settings, required this.backend});

  final AppSettings settings;
  final Backend backend;

  @override
  State<PatientApp> createState() => _PatientAppState();
}

class _PatientAppState extends State<PatientApp> {
  final _navigator = GlobalKey<NavigatorState>();
  late final StreamSubscription<AuthSession?> _sessions;

  @override
  void initState() {
    super.initState();
    _sessions = widget.backend.auth.changes.listen((session) {
      if (session != null) return;
      // Whoever signs in next must not see this person's pages, address,
      // health readings, reminders or visits.
      _navigator.currentState?.popUntil((route) => route.isFirst);
      widget.settings
        ..homeAddress = ''
        ..healthConnected = false
        ..writeOrderStatuses(const {})
        ..writeVisits(const {}, asked: null);
      widget.backend.alerts.clear();
      leaveCalendar(widget.backend.calendar, widget.settings, on: null);
    });
  }

  @override
  void dispose() {
    _sessions.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Above the navigator, so pushed pages, sheets and dialogs see it too.
    return SettingsScope(
      settings: widget.settings,
      child: Builder(
        builder: (context) {
          final settings = SettingsScope.of(context);
          final brightness = settings.appearance.brightness;
          return CupertinoApp(
            title: 'DocMe',
            debugShowCheckedModeBanner: false,
            navigatorKey: _navigator,
            theme: CupertinoThemeData(brightness: brightness),
            home: _Home(backend: widget.backend),
            builder: (context, child) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                // The glass package reads some colours from the device setting
                // rather than the theme, so override both.
                data: media.copyWith(
                  platformBrightness: brightness,
                  alwaysUse24HourFormat: settings.clockStyle.use24Hour,
                ),
                child: GlassNavigationShell(
                  child: child ?? const SizedBox.shrink(),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Home extends StatelessWidget {
  const _Home({required this.backend});

  final Backend backend;

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: backend.auth.changes,
    initialData: backend.auth.current,
    builder: (context, snapshot) => switch (snapshot.data) {
      null => SignInPage(auth: backend.auth),
      final session => HomeShell(
        key: ValueKey(session.token),
        backend: backend,
        session: session,
      ),
    },
  );
}
