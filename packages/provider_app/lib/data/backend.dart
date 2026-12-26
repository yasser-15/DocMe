import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

import 'visits.dart';

class Backend {
  factory Backend({ApiClient? api, SessionStore? store}) =>
      Backend._(
        api ??
            ApiClient(
              // For a calendar or Google the server has to wait for others too.
              config: ApiConfig.fromEnvironment(defaultTimeoutSeconds: 60),
            ),
        store,
      );

  Backend._(ApiClient api, SessionStore? store)
    : auth = AuthRepository(api: api, store: store),
      profiles = ProfileRepository(api: api),
      provider = ProviderRepository(api: api);

  final AuthRepository auth;
  final ProfileRepository profiles;
  final ProviderRepository provider;
}

/// What the screens need for the signed-in doctor.
class Office {
  Office(this._backend, this.session, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Backend _backend;
  final AuthSession session;
  final DateTime Function() _clock;

  /// Null until loaded.
  final account = ValueNotifier<ProviderAccount?>(null);

  late final visits = VisitsController(provider, session, _clock);

  bool _disposed = false;

  ProviderRepository get provider => _backend.provider;

  ProfileRepository get profiles => _backend.profiles;

  DateTime get now => _clock();

  /// Also call it after something that changes the profile or the listing.
  Future<DocMeFailure?> loadAccount() async =>
      _keep(await provider.account(session));

  Future<DocMeFailure?> saveProfile(Map<String, Object?> changes) async =>
      _keep(await provider.saveProfile(session, changes));

  DocMeFailure? _keep(Result<ProviderAccount> result) {
    switch (result) {
      case Ok(:final value):
        if (!_disposed) account.value = value;
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  Future<void> signOut() => _backend.auth.signOut();

  void dispose() {
    _disposed = true;
    account.dispose();
    visits.dispose();
  }
}
