import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

Future<void> showLocationProblem(BuildContext context) => showNotAvailable(
  context,
  title: 'Couldn’t find your location',
  message:
      'Check that location is on, and allowed for DocMe in your device '
      'settings.',
);
