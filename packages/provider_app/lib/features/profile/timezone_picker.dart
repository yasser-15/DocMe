import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';

import '../connections/browser.dart';
import 'choose_page.dart';

/// "America/New York" for `America/New_York`.
String timezoneLabel(String timezone) => timezone.replaceAll('_', ' ');

/// A name such as `Africa/Casablanca`, or null when closed without choosing.
Future<String?> showTimezonePicker(BuildContext context, String current) =>
    chooseFrom(
      context,
      title: 'Time zone',
      selected: timezoneLabel(current),
      load: () async => Ok(await browser.timezones()),
      label: timezoneLabel,
    );
