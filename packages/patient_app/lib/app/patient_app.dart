import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'home_shell.dart';

/// Root widget.
///
/// `CupertinoApp`, not `MaterialApp`: `liquid_glass_widgets` is Material-free
/// by design. The theme sets no brightness, so the app follows the device.
class PatientApp extends StatelessWidget {
  const PatientApp({super.key});

  @override
  Widget build(BuildContext context) {
    return CupertinoApp(
      title: 'DocMe',
      debugShowCheckedModeBanner: false,
      home: const HomeShell(),
      builder: (context, child) =>
          GlassNavigationShell(child: child ?? const SizedBox.shrink()),
    );
  }
}
