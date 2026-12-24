import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';

/// Tells the user plainly that something is not built yet, instead of leaving a
/// button that does nothing when tapped.
Future<void> showNotAvailable(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (context) => CupertinoAlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// Waits for [change] and says so when it could not be saved. True when it was.
Future<bool> saved(BuildContext context, Future<DocMeFailure?> change) async {
  final failure = await change;
  if (failure != null && context.mounted) {
    await showNotAvailable(
      context,
      title: 'Not saved',
      message: failure.message,
    );
  }
  return failure == null;
}

Future<void> showLocationProblem(BuildContext context) => showNotAvailable(
  context,
  title: 'Couldn’t find your location',
  message:
      'Check that location is on, and allowed for DocMe in your device '
      'settings.',
);

/// Asks before something that cannot be undone.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  String keep = 'Cancel',
  bool isDestructive = true,
}) async =>
    await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(keep),
          ),
          CupertinoDialogAction(
            isDestructiveAction: isDestructive,
            isDefaultAction: !isDestructive,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
