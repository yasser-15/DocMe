import 'dart:async';

import 'package:geolocator/geolocator.dart';

typedef LatLng = ({double latitude, double longitude});

/// Finds the device, or returns null when that is not allowed or not possible.
/// Only shows the permission prompt when [ask] is true.
typedef Locate = Future<LatLng?> Function({required bool ask});

Future<LatLng?> locateDevice({required bool ask}) async {
  try {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && ask) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      return null;
    }
    final position = await _currentOrLastPosition();
    if (position == null) return null;
    return (latitude: position.latitude, longitude: position.longitude);
  } on Exception {
    // Location switched off, or no support on this device.
    return null;
  }
}

Future<Position?> _currentOrLastPosition() async {
  try {
    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        // Lower settings never turn a receiver on, so they can find nothing.
        accuracy: LocationAccuracy.medium,
        timeLimit: Duration(seconds: 10),
      ),
    );
  } on TimeoutException {
    return Geolocator.getLastKnownPosition();
  }
}

double distanceKm(LatLng from, LatLng to) =>
    Geolocator.distanceBetween(
      from.latitude,
      from.longitude,
      to.latitude,
      to.longitude,
    ) /
    1000;
