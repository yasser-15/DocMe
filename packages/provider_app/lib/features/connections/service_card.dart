import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import 'browser.dart';
import 'parts.dart';

/// An account at Google or Microsoft: connect it, use it, disconnect it.
class ServiceCard extends StatelessWidget {
  const ServiceCard({
    super.key,
    required this.office,
    required this.connection,
    required this.icon,
    required this.purpose,
    required this.onDisconnect,
    required this.onChanged,
    required this.children,
  });

  final Office office;
  final OutsideConnection connection;
  final IconData icon;

  /// What connecting it does, shown until then.
  final String purpose;

  /// What disconnecting it does, asked before.
  final String onDisconnect;

  /// Called after it was disconnected.
  final VoidCallback onChanged;

  /// Shown while it is connected.
  final List<Widget> children;

  OutsideService get _service => connection.service;

  Future<void> _connect(BuildContext context) async {
    final result = await office.provider.startConnection(
      office.session,
      _service,
    );
    if (!context.mounted) return;
    switch (result) {
      case Ok(:final value):
        // The browser comes back to this app's address when it is done.
        await openLink(context, value, sameTab: true);
      case Err(:final failure):
        await showNotAvailable(
          context,
          title: 'Not connected',
          message: failure.message,
        );
    }
  }

  Future<void> _disconnect(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Disconnect ${_service.label}?',
      message: onDisconnect,
      action: 'Disconnect',
    );
    if (!sure) return;
    final result = await office.provider.disconnect(office.session, _service);
    if (!context.mounted) return;
    if (await saved(context, Future.value(result.failureOrNull))) onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final OutsideConnection(:isConnected, :isConfigured, :needsSignIn) =
        connection;
    final company = _service == OutsideService.microsoftCalendar
        ? 'Microsoft'
        : 'Google';
    final status = isConnected
        ? connection.account.isEmpty
              ? 'Connected'
              : 'Connected as ${connection.account}'
        : isConfigured
        ? purpose
        : 'Not available yet: DocMe is still being registered with $company.';
    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Row(
            spacing: 14,
            children: [
              AccentIcon(
                icon: icon,
                accent: isConnected ? DocMeAccent.primary : DocMeAccent.neutral,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      _service.label,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: tokens.ink,
                      ),
                    ),
                    MutedText(status),
                  ],
                ),
              ),
            ],
          ),
          if (needsSignIn)
            ProblemText(
              '$company no longer lets DocMe in. Connect again to continue.',
            ),
          if (isConfigured && (needsSignIn || !isConnected))
            WaitButton(
              label: needsSignIn ? 'Connect again' : 'Connect',
              onTap: () => _connect(context),
            ),
          if (isConnected) ...[
            ...children,
            WaitButton(
              label: 'Disconnect',
              quiet: true,
              onTap: () => _disconnect(context),
            ),
          ],
        ],
      ),
    );
  }
}
