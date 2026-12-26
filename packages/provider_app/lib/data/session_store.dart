import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the session in the browser, readable only by this app's own pages.
class BrowserSessionStore implements SessionStore {
  const BrowserSessionStore(this._prefs);

  static const _key = 'docme.provider.session';

  final SharedPreferences _prefs;

  @override
  Future<AuthSession?> read() async =>
      AuthSession.fromJson(_prefs.getString(_key));

  @override
  Future<void> write(AuthSession session) =>
      _prefs.setString(_key, jsonEncode(session.toJson()));

  @override
  Future<void> clear() => _prefs.remove(_key);
}
