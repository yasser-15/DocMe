import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../connections/parts.dart';

/// One of a long list, with a search field. Null when closed without choosing.
Future<T?> chooseFrom<T>(
  BuildContext context, {
  required String title,
  required String selected,
  required Future<Result<List<T>>> Function() load,
  required String Function(T) label,
}) => Navigator.of(context).push(
  CupertinoPageRoute<T>(
    builder: (_) => _ChoosePage<T>(
      title: title,
      selected: selected,
      load: load,
      label: label,
    ),
  ),
);

class _ChoosePage<T> extends StatefulWidget {
  const _ChoosePage({
    required this.title,
    required this.selected,
    required this.load,
    required this.label,
  });

  final String title;

  /// The label of the current choice.
  final String selected;
  final Future<Result<List<T>>> Function() load;
  final String Function(T) label;

  @override
  State<_ChoosePage<T>> createState() => _ChoosePageState<T>();
}

class _ChoosePageState<T> extends State<_ChoosePage<T>> {
  final _search = TextEditingController();
  Result<List<T>>? _options;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final options = await widget.load();
    if (mounted) setState(() => _options = options);
  }

  List<Widget> _rows(List<T> options) {
    final tokens = DocMeTokens.of(context);
    final wanted = _search.text.trim().toLowerCase();
    final found = [
      for (final option in options)
        if (widget.label(option).toLowerCase().contains(wanted)) option,
    ];
    return [
      if (found.isEmpty)
        const Padding(
          padding: EdgeInsets.all(4),
          child: MutedText('Nothing found. Try another word.'),
        ),
      // Straight in the page, which builds only what is in view.
      for (final option in found)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Pressable(
            onTap: () => Navigator.of(context).pop(option),
            selected: widget.label(option) == widget.selected,
            borderRadius: ContentCard.radius,
            child: ContentCard(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: Text(
                      widget.label(option),
                      style: TextStyle(fontSize: 16, color: tokens.ink),
                    ),
                  ),
                  if (widget.label(option) == widget.selected)
                    Icon(
                      CupertinoIcons.checkmark_alt,
                      size: 20,
                      color: tokens.accent(DocMeAccent.primary),
                    ),
                ],
              ),
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => DetailPage(
    title: widget.title,
    children: [
      DocMeTextField(
        controller: _search,
        label: 'Search',
        onChanged: () => setState(() {}),
        onSubmitted: () => FocusManager.instance.primaryFocus?.unfocus(),
      ),
      const SizedBox(height: 12),
      ...switch (_options) {
        null => const [
          Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: CupertinoActivityIndicator(),
          ),
        ],
        Ok(:final value) => _rows(value),
        Err(:final failure) => [
          LoadFailure(
            failure: failure,
            onRetry: () {
              setState(() => _options = null);
              _load();
            },
          ),
        ],
      },
    ],
  );
}
