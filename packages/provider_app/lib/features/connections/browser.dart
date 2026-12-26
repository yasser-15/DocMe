import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

/// Set by tests, which have no browser.
Browser browser = const Browser();

/// What the screens ask of the browser.
class Browser {
  const Browser();

  /// False when it could not be opened.
  Future<bool> open(Uri link, {bool sameTab = false}) =>
      launchUrl(link, webOnlyWindowName: sameTab ? '_self' : '_blank');

  Future<List<XFile>> pickPhotos() =>
      ImagePicker().pickMultiImage(maxWidth: 1600);

  /// Names such as `Africa/Casablanca`.
  Future<List<String>> timezones() async => [
    for (final zone in await FlutterTimezone.getAvailableTimezones())
      zone.identifier,
  ];
}

Future<void> openLink(
  BuildContext context,
  Uri link, {
  bool sameTab = false,
}) async {
  var opened = false;
  try {
    opened = await browser.open(link, sameTab: sameTab);
  } on Exception {
    // Said below.
  }
  if (!opened && context.mounted) {
    await showNotAvailable(
      context,
      title: 'Couldn’t open the page',
      message: 'Your browser did not open it. Please try again.',
    );
  }
}
