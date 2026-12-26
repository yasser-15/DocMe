import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

import 'alerts.dart';
import 'appointment_controller.dart';
import 'device_alerts.dart';
import 'device_calendar.dart';
import 'device_health.dart';
import 'health_source.dart';
import 'location.dart';
import 'medicine_controller.dart';
import 'order_controller.dart';
import 'phone_calendar.dart';
import 'photo_reader.dart';
import 'record_controller.dart';

/// Where the app's data comes from: the server, and the phone itself.
class Backend {
  factory Backend({
    ApiClient? api,
    SessionStore? store,
    Locate locate = locateDevice,
    HealthSource? health,
    PhotoReader? photos,
    Alerts? alerts,
    PhoneCalendar? calendar,
  }) => Backend._(
    api ??
        ApiClient(
          config: ApiConfig.fromEnvironment(
            // The Android emulator's address for the PC it runs on.
            defaultHost:
                !kIsWeb && defaultTargetPlatform == TargetPlatform.android
                ? '10.0.2.2'
                : 'localhost',
          ),
        ),
    store,
    locate,
    health ?? DeviceHealth(),
    photos ?? DevicePhotoReader(),
    alerts ?? DeviceAlerts(),
    calendar ?? DevicePhoneCalendar(),
  );

  Backend._(
    ApiClient api,
    SessionStore? store,
    this.locate,
    this.health,
    this.photos,
    this.alerts,
    this.calendar,
  ) : resolve = api.resolve,
      auth = AuthRepository(api: api, store: store),
      discovery = DiscoveryRepository(api: api),
      appointments = AppointmentRepository(api: api),
      medicines = MedicineRepository(api: api),
      pharmacies = PharmacyRepository(api: api),
      profiles = ProfileRepository(api: api),
      records = RecordRepository(api: api);

  /// The full address of a path the server sent.
  final Uri Function(String path) resolve;
  final AuthRepository auth;
  final DiscoveryRepository discovery;
  final AppointmentRepository appointments;
  final MedicineRepository medicines;
  final PharmacyRepository pharmacies;
  final ProfileRepository profiles;
  final RecordRepository records;
  final Locate locate;
  final HealthSource health;
  final PhotoReader photos;
  final Alerts alerts;
  final PhoneCalendar calendar;
}

/// Everything the screens need for the signed-in user.
class Account {
  Account(this._backend, this._session, {DateTime Function()? clock})
    : appointments = AppointmentController(
        _backend.appointments,
        _session,
        clock: clock,
      ),
      medicines = MedicineController(
        _backend.medicines,
        _session,
        clock: clock,
      ),
      orders = OrderController(_backend.pharmacies, _session, clock: clock),
      record = RecordController(
        _backend.records,
        _backend.appointments,
        _session,
        clock: clock,
      );

  /// How far ahead appointments can be picked.
  static const bookingWeeks = 4;

  final Backend _backend;
  final AuthSession _session;
  final AppointmentController appointments;
  final MedicineController medicines;
  final OrderController orders;
  final RecordController record;

  /// Null until loaded.
  final profile = ValueNotifier<Profile?>(null);

  /// Null until the user shares it. Never sent to the server.
  final location = ValueNotifier<LatLng?>(null);

  String get email => _session.email;

  PhotoReader get photos => _backend.photos;

  Alerts get alerts => _backend.alerts;

  PhoneCalendar get calendar => _backend.calendar;

  bool _disposed = false;

  Future<void> refresh() async {
    final (_, _, _, _, loaded) = await (
      appointments.load(),
      medicines.load(),
      orders.load(),
      record.load(),
      _backend.profiles.load(_session),
    ).wait;
    if (!_disposed) profile.value = loaded.valueOrNull ?? profile.value;
  }

  Future<Result<List<Specialty>>> specialties() =>
      _backend.discovery.specialties(_session);

  Future<Result<List<ProviderListing>>> search(
    String query,
    String? category,
  ) => _backend.discovery.search(_session, query: query, category: category);

  Future<Result<List<Rating>>> reviews(Provider provider) =>
      _backend.discovery.reviews(_session, provider.id);

  Future<Result<List<DateTime>>> openStarts(ServiceOffering service) =>
      _backend.discovery.openStarts(_session, service, days: bookingWeeks * 7);

  Future<Result<List<Pharmacy>>> pharmacies() =>
      _backend.pharmacies.pharmacies(_session);

  String photoUrl(ProviderPhoto photo) =>
      _backend.resolve(photo.path).toString();

  /// True when the device was found.
  Future<bool> findLocation({required bool ask}) async {
    final found = await _backend.locate(ask: ask);
    if (!_disposed && found != null) location.value = found;
    return found != null;
  }

  Future<void> signOut() => _backend.auth.signOut();

  void dispose() {
    _disposed = true;
    appointments.dispose();
    medicines.dispose();
    orders.dispose();
    record.dispose();
    profile.dispose();
    location.dispose();
  }
}
