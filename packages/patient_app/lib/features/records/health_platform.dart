import 'package:flutter/foundation.dart';

/// The health store on this device, or null where there is none (web, desktop).
String? get healthPlatformName {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.iOS => 'Apple Health',
    TargetPlatform.android => 'Health Connect',
    _ => null,
  };
}
