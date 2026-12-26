import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

/// Shown in a sheet until its list has loaded. A tapped notification can open
/// one before that.
class NotLoaded extends StatelessWidget {
  const NotLoaded({super.key, this.failure, required this.onRetry});

  final DocMeFailure? failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => switch (failure) {
    null => const Padding(
      padding: EdgeInsets.all(40),
      child: CupertinoActivityIndicator(),
    ),
    final failure => LoadFailure(failure: failure, onRetry: onRetry),
  };
}
