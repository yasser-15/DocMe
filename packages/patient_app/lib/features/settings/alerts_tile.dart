import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/alerts.dart';

/// Whether notifications can arrive, and the way to change that.
class AlertsTile extends StatefulWidget {
  const AlertsTile({super.key, required this.alerts});

  final Alerts alerts;

  @override
  State<AlertsTile> createState() => _AlertsTileState();
}

class _AlertsTileState extends State<AlertsTile> {
  late final AppLifecycleListener _lifecycle;
  AlertAccess? _access;

  @override
  void initState() {
    super.initState();
    _load();
    // The user may come back from the system settings.
    _lifecycle = AppLifecycleListener(onResume: _load);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final access = await widget.alerts.access();
    if (mounted) setState(() => _access = access);
  }

  Future<void> _change() async {
    final alerts = widget.alerts;
    if (_access == AlertAccess.late) {
      await alerts.requestOnTime();
    } else if (_access == AlertAccess.on || !await alerts.request()) {
      // The system asks only once or twice. After that, only its settings help.
      await alerts.openSettings();
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) => ContentGroup(
    children: [
      ContentTile(
        icon: _access == AlertAccess.off
            ? CupertinoIcons.bell_slash_fill
            : CupertinoIcons.bell_fill,
        accent: DocMeAccent.primary,
        title: 'Doses, visits and pharmacy orders',
        subtitle: switch (_access) {
          null => 'Checking…',
          AlertAccess.unsupported => 'Not available on this device',
          AlertAccess.off => 'Off. Tap to turn on',
          AlertAccess.late =>
            'On, but reminders can be up to an hour late. Tap to fix',
          AlertAccess.on => 'On',
        },
        onTap: _access == null || _access == AlertAccess.unsupported
            ? null
            : _change,
      ),
    ],
  );
}
