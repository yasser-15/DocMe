import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

/// Shows a time or date [wheel] above a Done button. What [picked] says at that
/// moment, or null when closed without choosing.
Future<T?> showWheel<T>(
  BuildContext context, {
  required Widget wheel,
  required T Function() picked,
}) {
  final tokens = DocMeTokens.of(context);
  return showCupertinoModalPopup<T>(
    context: context,
    builder: (context) => ColoredBox(
      color: tokens.surface,
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: 200, child: wheel),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: DocMeButton(
                    label: 'Done',
                    onTap: () => Navigator.of(context).pop(picked()),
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
