import 'package:flutter/services.dart';
import 'package:flutter_timezone/flutter_timezone.dart';

/// Such as `Africa/Casablanca`, or null when the device does not say.
Future<String?> deviceTimezone() async {
  try {
    return (await FlutterTimezone.getLocalTimezone()).identifier;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}
