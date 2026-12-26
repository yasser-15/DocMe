import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

/// Text one can select and copy, such as a phone number or an address.
class Selectable extends StatefulWidget {
  const Selectable({super.key, required this.child});

  final Widget child;

  @override
  State<Selectable> createState() => _SelectableState();
}

class _SelectableState extends State<Selectable> {
  // Tab goes from button to button.
  final _focus = FocusNode(skipTraversal: true);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectableRegion(
    focusNode: _focus,
    selectionControls: switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS => cupertinoTextSelectionHandleControls,
      _ => cupertinoDesktopTextSelectionHandleControls,
    },
    child: widget.child,
  );
}
