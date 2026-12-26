import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../data/backend.dart';
import '../features/account/sign_in_page.dart';
import 'connection_answer.dart';
import 'home_shell.dart';
import 'page_address.dart';

class ProviderApp extends StatefulWidget {
  const ProviderApp({
    super.key,
    required this.backend,
    required this.openedAt,
    this.clock,
  });

  final Backend backend;

  /// The address in the browser. Google and Microsoft come back to it with
  /// `state` and `code`.
  final Uri openedAt;

  /// Set by tests to fix the time.
  final DateTime Function()? clock;

  @override
  State<ProviderApp> createState() => _ProviderAppState();
}

class _ProviderAppState extends State<ProviderApp> {
  final _navigator = GlobalKey<NavigatorState>();
  late final _sessions = widget.backend.auth.changes.listen((session) {
    // Whoever signs in next must not see this person's pages.
    if (session == null) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
      setState(() => _waiting = 0);
    }
  });

  /// Kept until somebody is signed in, then used once.
  late ConnectionAnswer? _answer = connectionAnswer(widget.openedAt);

  /// Requests without an answer, for the title of the browser's tab.
  int _waiting = 0;

  final _is24Hour = uses24HourClock();

  String get _title => '${_waiting > 0 ? '($_waiting) ' : ''}DocMe for doctors';

  @override
  void initState() {
    super.initState();
    _sessions;
    if (_answer != null) forgetQuery();
  }

  void _onWaiting(int count) {
    setState(() => _waiting = count);
    // A background tab draws nothing, so the title is set without waiting for that.
    SystemChrome.setApplicationSwitcherDescription(
      ApplicationSwitcherDescription(label: _title),
    );
  }

  ConnectionAnswer? _takeAnswer() {
    final answer = _answer;
    _answer = null;
    return answer;
  }

  @override
  void dispose() {
    _sessions.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CupertinoApp(
    title: _title,
    debugShowCheckedModeBanner: false,
    navigatorKey: _navigator,
    home: StreamBuilder(
      stream: widget.backend.auth.changes,
      initialData: widget.backend.auth.current,
      builder: (context, snapshot) => switch (snapshot.data) {
        null => SignInPage(auth: widget.backend.auth),
        final AuthSession session => HomeShell(
          key: ValueKey(session.token),
          backend: widget.backend,
          session: session,
          takeAnswer: _takeAnswer,
          onWaiting: _onWaiting,
          clock: widget.clock,
        ),
      },
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: _is24Hour),
      child: GlassNavigationShell(child: child ?? const SizedBox.shrink()),
    ),
  );
}
