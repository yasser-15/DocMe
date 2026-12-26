import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';

import 'content_card.dart';
import 'controls.dart';

/// Loads something from the server and shows a spinner, the result, or what went
/// wrong with a way to try again.
class ResultBuilder<T> extends StatefulWidget {
  const ResultBuilder({
    super.key,
    required this.load,
    required this.builder,
    this.query,
  });

  final Future<Result<T>> Function() load;
  final Widget Function(BuildContext context, T value) builder;

  /// Loads again when this changes, showing the old result until then. To start
  /// over with a spinner instead, change the key.
  final Object? query;

  @override
  State<ResultBuilder<T>> createState() => _ResultBuilderState<T>();
}

class _ResultBuilderState<T> extends State<ResultBuilder<T>> {
  Result<T>? _result;
  int _latest = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ResultBuilder<T> old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _load();
  }

  Future<void> _load() async {
    final request = ++_latest;
    final result = await widget.load();
    // A slow answer to an earlier query must not replace a newer one.
    if (mounted && request == _latest) setState(() => _result = result);
  }

  void _retry() {
    setState(() => _result = null);
    _load();
  }

  @override
  Widget build(BuildContext context) => switch (_result) {
    null => const Padding(
      padding: EdgeInsets.symmetric(vertical: 40),
      child: CupertinoActivityIndicator(),
    ),
    Ok(:final value) => widget.builder(context, value),
    Err(:final failure) => LoadFailure(failure: failure, onRetry: _retry),
  };
}

class LoadFailure extends StatelessWidget {
  const LoadFailure({super.key, required this.failure, required this.onRetry});

  final DocMeFailure failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: CupertinoIcons.exclamationmark_circle,
    title: 'Couldn’t load this',
    message: failure.message,
    action: DocMeButton(label: 'Try again', onTap: onRetry),
  );
}
