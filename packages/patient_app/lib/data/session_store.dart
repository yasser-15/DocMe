import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps the session in the Android Keystore or iOS Keychain.
class SecureSessionStore implements SessionStore {
  static const _key = 'docme.session';
  static const _storage = FlutterSecureStorage();

  @override
  Future<AuthSession?> read() async {
    try {
      return AuthSession.fromJson(await _storage.read(key: _key));
    } on PlatformException {
      // The key can be lost, for example when a backup is restored on another
      // phone. The user signs in again instead of the app failing to start.
      await clear();
      return null;
    }
  }

  @override
  Future<void> write(AuthSession session) =>
      _storage.write(key: _key, value: jsonEncode(session.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
