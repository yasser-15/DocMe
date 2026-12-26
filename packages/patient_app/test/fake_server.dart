import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:patient_app/app/home_shell.dart';
import 'package:patient_app/data/alerts.dart';
import 'package:patient_app/data/app_settings.dart';
import 'package:patient_app/data/backend.dart';
import 'package:patient_app/data/health_controller.dart';
import 'package:patient_app/data/health_source.dart';
import 'package:patient_app/data/location.dart';
import 'package:patient_app/data/phone_calendar.dart';
import 'package:patient_app/data/photo_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 07:18 on a Tuesday, before the first dose (Metformin, 08:00).
DateTime morning() => DateTime(2026, 9, 15, 7, 18);

final session = AuthSession(
  userId: 'u1',
  email: 'joseph@docme.test',
  token: 'tok',
  issuedAt: DateTime.utc(2026),
);

typedef _Hours = ({Set<int> weekdays, List<(int, int)> times});

/// An in-memory server that follows docs/API.md closely enough for the app.
class FakeServer {
  FakeServer({this.clock = morning}) {
    // One confirmed clinic visit with Dr. Osei, tomorrow at 09:00.
    appointments.add(
      _appointment('osei-in_person', DateTime(2026, 9, 16, 9), 'confirmed'),
    );
    // Two medicines with every dose so far taken, except for one evening
    // without an answer and one skipped noon.
    final now = clock();
    for (final (id, name, strength, dosage, times) in [
      (
        'metformin',
        'Metformin',
        '500 mg',
        '1 tablet, with food',
        ['08:00', '20:00'],
      ),
      ('amlodipine', 'Amlodipine', '5 mg', '1 tablet', ['13:00']),
    ]) {
      medicines.add({
        'id': id,
        'name': name,
        'strength': strength,
        'dosage': dosage,
        'times': times,
        'started_at': _utc(DateTime(now.year, now.month, now.day - 29)),
        'stopped_at': null,
        'created_at': _utc(now),
      });
      for (var ago = 29; ago >= 0; ago--) {
        final day = DateTime(now.year, now.month, now.day - ago);
        for (final time in times) {
          final dayText = day.toIso8601String().substring(0, 10);
          if (!DateTime.parse('$dayText $time').isBefore(now)) continue;
          if (ago == 9 && time == '20:00') continue;
          doses.add({
            'medicine_id': id,
            'day': dayText,
            'time': time,
            'skipped': ago == 5 && id == 'amlodipine',
            'logged_at': _utc(now),
          });
        }
      }
    }
  }

  final DateTime Function() clock;
  final requests = <http.Request>[];
  final appointments = <Map<String, Object?>>[];
  final medicines = <Map<String, Object?>>[];
  final doses = <Map<String, Object?>>[];
  final pharmacies = [...demoPharmacies];

  /// Newest first.
  final orders = <Map<String, Object?>>[];

  /// The user's own, as the last booking left it.
  String phone = '+256 700 000 111';

  Map<String, Object?> get profile => {
    'id': 'u1',
    'role': 'patient',
    'full_name': 'Joseph Kato',
    'phone': phone,
    'country_code': 'UG',
    'locale': 'en',
    'created_at': '2026-03-10T09:00:00Z',
  };

  /// Null until the user has added their identity card.
  Map<String, Object?>? file;

  /// Latest first.
  final history = <Map<String, Object?>>[];

  /// Answers instead of the server when it returns something.
  http.Response? Function(http.Request request)? intercept;

  late final api = ApiClient(
    config: const ApiConfig(baseUrl: 'http://api.test'),
    client: MockClient((request) async {
      requests.add(request);
      return intercept?.call(request) ?? _answer(request);
    }),
  );

  http.Response _answer(http.Request request) {
    final path = request.url.path;
    final query = request.url.queryParameters;
    Map<String, Object?> body() =>
        jsonDecode(request.body) as Map<String, Object?>;

    if (path == '/api/auth/login/') {
      return body()['password'] == 'right'
          ? _json(200, {'user_id': 'u1', 'email': 'a@b.com', 'token': 'tok'})
          : _json(401, {'detail': 'Wrong email or password.'});
    }
    if (path == '/api/auth/register/') {
      return _json(201, {'user_id': 'u1', 'email': 'a@b.com', 'token': 'tok'});
    }
    if (request.headers['Authorization'] != 'Bearer tok') {
      return _json(401, {'detail': 'Sign in again.'});
    }
    if (path == '/api/auth/logout/') return http.Response('', 204);
    if (path == '/api/profile/') {
      return _json(200, profile);
    }
    if (path == '/api/specialties/') {
      return _list([
        for (final name in ['Cardiology', 'Dental', 'Dermatology', 'Neurology'])
          {'id': name, 'slug': name.toLowerCase(), 'name': name},
      ]);
    }
    if (path == '/api/providers/') {
      final q = (query['q'] ?? '').toLowerCase();
      return _list([
        for (final p in providers)
          if ((query['category'] ?? p['specialty_slug']) ==
                  p['specialty_slug'] &&
              [
                'full_name',
                'specialty_name',
                'clinic',
              ].any((field) => (p[field]! as String).toLowerCase().contains(q)))
            p,
      ]);
    }
    final parts = path.split('/');
    if (path.startsWith('/api/providers/') && parts[4] == 'reviews') {
      return _list(reviews[parts[3]] ?? const []);
    }
    if (path.startsWith('/api/providers/') && parts[4] == 'slots') {
      return _list([
        for (final start in _open(query['service']!, int.parse(query['days']!)))
          _utc(start),
      ]);
    }
    if (path == '/api/appointments/' && request.method == 'GET') {
      return _list([
        for (final a in appointments)
          if (query['upcoming'] != 'true' ||
              _isActive(a) &&
                  DateTime.parse('${a['ends_at']}').isAfter(clock()))
            a,
      ]);
    }
    if (path == '/api/appointments/') {
      final serviceId = body()['service_id']! as String;
      if ('${body()['reason'] ?? ''}'.trim().isEmpty) {
        return _json(400, {
          'reason': ['Say what the problem is.'],
        });
      }
      final atHome = _service(serviceId)['visit_mode'] == 'home_visit';
      final number = atHome ? '' : '${body()['phone'] ?? ''}'.trim();
      if (!atHome && !_phone.hasMatch(number)) {
        return _json(400, {
          'phone': ['Enter a phone number the clinic can call.'],
        });
      }
      final start = DateTime.parse(body()['starts_at']! as String).toLocal();
      if (!_open(serviceId, 60).contains(start)) {
        return _json(409, {'detail': 'Someone just took that time.'});
      }
      final created = {
        ..._appointment(serviceId, start, 'requested'),
        'reason': body()['reason'],
        'address': body()['address'] ?? '',
      };
      appointments.add(created);
      if (number.isNotEmpty) phone = number;
      return _json(201, created);
    }
    if (path.startsWith('/api/record/')) return _record(request, body);
    if (path == '/api/pharmacies/') return _list(pharmacies);
    if (path == '/api/orders/' && request.method == 'GET') return _list(orders);
    if (path == '/api/orders/') return _order(body());
    if (path.startsWith('/api/orders/')) {
      final order = orders.firstWhere((o) => o['id'] == parts[3]);
      if (!['requested', 'confirmed'].contains(order['status'])) {
        return _json(409, {'detail': 'It is already prepared.'});
      }
      order['status'] = 'cancelled';
      return _json(200, order);
    }
    if (parts.length > 4 && parts[4] == 'cancel') {
      final found = appointments.firstWhere((a) => a['id'] == parts[3]);
      found
        ..['status'] = 'cancelled'
        ..['cancelled_by'] = 'patient';
      return _json(200, found);
    }
    if (path == '/api/doses/') {
      return _list([
        for (final dose in doses)
          if ('${dose['day']}'.compareTo(query['since']!) >= 0) dose,
      ]);
    }
    if (path == '/api/medicines/' && request.method == 'GET') {
      return _list(medicines);
    }
    if (path == '/api/medicines/') {
      final created = {
        'id': 'm${medicines.length + 1}',
        'strength': '',
        'dosage': '',
        ...body(),
        'started_at': _utc(clock()),
        'stopped_at': null,
        'created_at': _utc(clock()),
      };
      medicines.add(created);
      return _json(201, created);
    }
    if (path.startsWith('/api/medicines/')) {
      return _changeMedicine(request.method, parts, body);
    }
    return _json(404, {'detail': 'Not found.'});
  }

  http.Response _record(
    http.Request request,
    Map<String, Object?> Function() body,
  ) {
    switch ((request.method, request.url.path)) {
      case ('GET', _):
        return _json(200, {'file': file, 'history': history});
      case ('PUT', _):
        if (body()['id_number'] == takenNumber) {
          return _json(409, {
            'detail':
                'Another DocMe account already uses this identity number.',
          });
        }
        return _json(200, file = {...body(), 'created_at': _utc(clock())});
      case ('POST', _):
        final entry = {
          'id': 'h${history.length + 1}',
          ...body(),
          'created_at': _utc(clock()),
        };
        history.insert(0, entry);
        return _json(201, entry);
      case ('DELETE', '/api/record/file/'):
        file = null;
      case (_, final path):
        history.removeWhere((e) => path.endsWith('/${e['id']}/'));
    }
    return http.Response('', 204);
  }

  http.Response _order(Map<String, Object?> body) {
    final id = 'o-${body['request_id']}';
    final before = orders.where((o) => o['id'] == id).firstOrNull;
    if (before != null) return _json(200, before);
    final pharmacy = pharmacies.firstWhere(
      (p) => p['id'] == body['pharmacy_id'],
    );
    if (pharmacy['accepts_orders'] == false) {
      return _json(409, {'detail': 'This pharmacy does not take orders.'});
    }
    final order = demoOrder(
      id: id,
      pharmacy: pharmacy,
      items: body['items']! as List,
      reason: body['reason']! as String,
      delivery: body['delivery']! as bool,
      address: body['address']! as String,
      createdAt: clock(),
    );
    orders.insert(0, order);
    return _json(201, order);
  }

  http.Response _changeMedicine(
    String method,
    List<String> parts,
    Map<String, Object?> Function() body,
  ) {
    final medicine = medicines.where((m) => m['id'] == parts[3]).firstOrNull;
    if (medicine == null) return _json(404, {'detail': 'Not found.'});
    if (parts[4] == 'stop') {
      medicine['stopped_at'] = _utc(clock());
      return _json(200, medicine);
    }
    if (parts[4] == 'doses') {
      final [..., day, time, _] = parts;
      doses.removeWhere(
        (d) =>
            d['medicine_id'] == parts[3] &&
            d['day'] == day &&
            d['time'] == time,
      );
      if (method == 'DELETE') return http.Response('', 204);
      final log = {
        'medicine_id': parts[3],
        'day': day,
        'time': time,
        'skipped': body()['skipped'],
        'logged_at': _utc(clock()),
      };
      doses.add(log);
      return _json(200, log);
    }
    medicines.remove(medicine);
    doses.removeWhere((d) => d['medicine_id'] == parts[3]);
    return http.Response('', 204);
  }

  /// What the clinic does with the visit [id], or the first one.
  void clinicConfirms([String? id]) => _visit(id)['status'] = 'confirmed';

  void clinicMoves(DateTime start, {String? id, String note = ''}) {
    final visit = _visit(id);
    final length = DateTime.parse('${visit['ends_at']}')
        .difference(DateTime.parse('${visit['starts_at']}'));
    visit.addAll({
      'status': 'confirmed',
      'starts_at': _utc(start),
      'ends_at': _utc(start.add(length)),
      'clinic_note': note,
    });
  }

  void clinicCancels({String? id, String note = ''}) => _visit(id).addAll({
    'status': 'cancelled',
    'cancelled_by': 'clinic',
    'clinic_note': note,
  });

  Map<String, Object?> _visit(String? id) =>
      appointments.firstWhere((a) => id == null || a['id'] == id);

  static bool _isActive(Map<String, Object?> appointment) =>
      ['requested', 'confirmed'].contains(appointment['status']);

  /// Local starts that have not passed and overlap nothing booked.
  List<DateTime> _open(String serviceId, int days) {
    final (:weekdays, :times) = _hours[serviceId]!;
    final length = Duration(
      minutes: _service(serviceId)['duration_min']! as int,
    );
    final now = clock();
    return [
      for (var i = 0; i < days; i++)
        for (final (hour, minute) in times)
          if (DateTime(now.year, now.month, now.day + i, hour, minute)
              case final start
              when weekdays.contains(start.weekday) &&
                  start.isAfter(now) &&
                  !appointments.any(
                    (a) =>
                        _isActive(a) &&
                        start.isBefore(DateTime.parse('${a['ends_at']}')) &&
                        start
                            .add(length)
                            .isAfter(DateTime.parse('${a['starts_at']}')),
                  ))
            start,
    ];
  }

  Map<String, Object?> _appointment(
    String serviceId,
    DateTime start,
    String status,
  ) {
    final service = _service(serviceId);
    final provider = providers.firstWhere(
      (p) => p['id'] == service['provider_id'],
    );
    return {
      'id': 'a${appointments.length + 1}-$serviceId',
      'patient_id': 'u1',
      'provider_id': provider['id'],
      'service_id': serviceId,
      'status': status,
      'visit_mode': service['visit_mode'],
      'reason': '',
      'address': '',
      'cancelled_by': '',
      'clinic_note': '',
      'provider_name': provider['full_name'],
      'specialty_name': provider['specialty_name'],
      'clinic': provider['clinic'],
      'service_name': service['name'],
      'starts_at': _utc(start),
      'ends_at': _utc(
        start.add(Duration(minutes: service['duration_min']! as int)),
      ),
      'price': service['price'],
      'currency': 'USD',
      'created_at': _utc(clock()),
    };
  }
}

/// At least 6 digits, and nothing else than spaces and + ( ) - . with them.
final _phone = RegExp(r'^(?=(?:[^0-9]*[0-9]){6})[0-9 +().-]{6,32}$');

/// The identity number of someone else.
const takenNumber = 'X999999';

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
http.Response _list(List<Object> results) => _json(200, {'results': results});
String _utc(DateTime time) => time.toUtc().toIso8601String();

Map<String, Object?> _service(String id) => providers
    .expand((p) => p['services']! as List<Map<String, Object?>>)
    .firstWhere((s) => s['id'] == id);

const _weekdays = {1, 2, 3, 4, 5};
const _hours = <String, _Hours>{
  'osei-in_person': (
    weekdays: _weekdays,
    times: [(9, 0), (9, 45), (10, 30), (14, 0), (15, 30)],
  ),
  'osei-video': (
    weekdays: {1, 3, 5},
    times: [(12, 0), (12, 30), (17, 0), (17, 30)],
  ),
  'osei-home_visit': (weekdays: {2, 6}, times: [(8, 30), (11, 0), (16, 0)]),
  'menon-in_person': (weekdays: {1, 2, 4}, times: [(9, 30), (10, 15)]),
  'menon-video': (weekdays: {3, 5, 6}, times: [(10, 0), (18, 0)]),
  'fischer-in_person': (weekdays: {2, 3, 4}, times: [(8, 30), (15, 0)]),
};

Map<String, Object?> _offer(
  String provider,
  String mode,
  String name,
  String price,
  int minutes,
) => {
  'id': '$provider-$mode',
  'provider_id': provider,
  'name': name,
  'description': '',
  'price': price,
  'currency': 'USD',
  'duration_min': minutes,
  'visit_mode': mode,
  'weekdays': [..._hours['$provider-$mode']!.weekdays],
};

Map<String, Object?> _provider(
  String id,
  String name,
  String specialty,
  String clinic, {
  required String fromPrice,
  required List<Map<String, Object?>> services,
  double? rating,
  int reviewCount = 0,
  double? googleRating,
  int googleReviewCount = 0,
  List<Map<String, Object?>> photos = const [],
}) => {
  'id': id,
  'full_name': name,
  'specialty_name': specialty,
  'specialty_slug': specialty.toLowerCase(),
  'clinic': clinic,
  'bio': 'Explains every result in plain language.',
  'years_experience': 14,
  'languages': ['English', 'Luganda'],
  'is_verified': true,
  'city': 'Kampala',
  'region': 'Central Region',
  'latitude': 0.3136,
  'longitude': 32.5811,
  'average_rating': rating,
  'review_count': reviewCount,
  'google_rating': googleRating,
  'google_review_count': googleReviewCount,
  'phone': '+256 (0) 414-000 001',
  'address': '7 Hospital Road, Kampala',
  'photos': photos,
  'from_price': fromPrice,
  'currency': 'USD',
  'services': services,
};

final providers = [
  _provider(
    'osei',
    'Dr. Amara Osei',
    'Cardiology',
    'St. Mary’s Clinic',
    fromPrice: '90.00',
    rating: 4.666666,
    reviewCount: 3,
    googleRating: 4.8,
    googleReviewCount: 128,
    photos: [
      {'id': 'p1', 'path': '/api/photos/p1/', 'source': 'upload'},
      {'id': 'p2', 'path': '/api/photos/p2/', 'source': 'google'},
    ],
    services: [
      _offer('osei', 'in_person', 'In person', '120.00', 30),
      _offer('osei', 'video', 'Video call', '90.00', 20),
      _offer('osei', 'home_visit', 'Home visit', '180.00', 45),
    ],
  ),
  _provider(
    'menon',
    'Dr. Ravi Menon',
    'Dermatology',
    'Skin & Laser Centre',
    fromPrice: '60.00',
    rating: 4.5,
    reviewCount: 2,
    services: [
      _offer('menon', 'in_person', 'In person', '85.00', 30),
      _offer('menon', 'video', 'Video call', '60.00', 15),
    ],
  ),
  _provider(
    'fischer',
    'Dr. Lena Fischer',
    'Neurology',
    'Northgate Health',
    fromPrice: '150.00',
    services: [_offer('fischer', 'in_person', 'In person', '150.00', 40)],
  ),
];

final reviews = {
  'osei': [
    for (final (i, (stars, text)) in [
      (5, 'She changed a dose I had struggled with for months.'),
      (5, 'The home visit saved my mother a hard trip.'),
      (4, 'Clear advice. I waited about 20 minutes.'),
    ].indexed)
      {
        'id': 'r$i',
        'provider_id': 'osei',
        'stars': stars,
        'review': text,
        'author_name': '',
        'source': 'docme',
        'created_at': '2026-0${8 - i}-12T09:00:00Z',
      },
  ],
  'menon': [
    {
      'id': 'g1',
      'provider_id': 'menon',
      'stars': 4,
      'review': 'Kind, and quick to answer.',
      'author_name': 'Ann Example',
      'source': 'google',
      'created_at': '2026-08-12T09:00:00Z',
    },
  ],
};

Map<String, Object?> _pharmacy(
  String id,
  String name,
  double latitude, {
  bool delivers = false,
  bool acceptsOrders = true,
}) => {
  'id': id,
  'name': name,
  'address': '12 Kira Road',
  'city': 'Kampala',
  'phone': '+256 000 000 001',
  'latitude': latitude,
  'longitude': 32.58,
  'delivers': delivers,
  'accepts_orders': acceptsOrders,
};

/// By name. One hundredth of a degree is about 1.1 km.
final demoPharmacies = [
  _pharmacy('acacia', 'Acacia Pharmacy', 0.36, delivers: true),
  _pharmacy('baobab', 'Baobab Pharmacy', 0.33),
  _pharmacy('corner', 'Corner Pharmacy', 0.315, acceptsOrders: false),
];

Map<String, Object?> demoOrder({
  String id = 'o1',
  Map<String, Object?>? pharmacy,
  String status = 'requested',
  List items = const ['Metformin 500 mg'],
  String reason = '',
  bool delivery = false,
  String address = '',
  String note = '',
  DateTime? createdAt,
}) => {
  'id': id,
  'status': status,
  'items': items,
  'reason': reason,
  'delivery': delivery,
  'address': address,
  'pharmacy_note': note,
  'created_at': _utc(createdAt ?? morning()),
  'pharmacy': pharmacy ?? demoPharmacies.first,
};

/// Every photo has [lines] of text, one under the other.
class FakePhotos implements PhotoReader {
  FakePhotos([this.lines = const []]);

  List<String> lines;

  /// Whether the camera was used, for each photo taken.
  final taken = <bool>[];

  /// The user goes back without a photo.
  bool closed = false;
  PhotoFailure? failure;

  @override
  Future<ReadPhoto?> take({required bool camera}) async {
    taken.add(camera);
    if (failure case final failure?) throw failure;
    if (closed) return null;
    return ReadPhoto(
      jpeg: tinyImage,
      lines: [
        for (final (i, text) in lines.indexed)
          (text: text, box: Rect.fromLTWH(0, i * 60, text.length * 10, 20)),
      ],
    );
  }
}

/// Remembers what the phone was told instead of showing it.
class FakeAlerts implements Alerts {
  FakeAlerts({this.granted = AlertAccess.on, this.onRequest = AlertAccess.on});

  AlertAccess granted;

  /// What the user answers to the permission question.
  AlertAccess onRequest;

  /// Every question and system screen shown, in order.
  final asked = <String>[];

  /// Each time the reminders were replaced.
  final planned = <List<Reminder>>[];

  /// The same for the reminders about visits.
  final plannedVisits = <List<VisitReminder>>[];
  final shown = <({String title, String body})>[];
  bool? watching;
  int cleared = 0;
  void Function(AlertTopic topic)? open;

  @override
  Future<AlertAccess> access() async => granted;

  @override
  Future<bool> request() async {
    asked.add('allow');
    granted = onRequest;
    return granted != AlertAccess.off;
  }

  @override
  Future<void> requestOnTime() async {
    asked.add('on time');
    granted = AlertAccess.on;
  }

  @override
  Future<void> openSettings() async => asked.add('settings');

  @override
  Future<void> remind(List<Reminder> reminders) async => planned.add(reminders);

  @override
  Future<void> remindVisits(List<VisitReminder> reminders) async =>
      plannedVisits.add(reminders);

  @override
  Future<void> showVisit({
    required int id,
    required String title,
    required String body,
  }) async => shown.add((title: title, body: body));

  @override
  Future<void> showOrder({
    required int id,
    required String title,
    required String body,
  }) async => shown.add((title: title, body: body));

  @override
  Future<void> watch(bool on) async => watching = on;

  @override
  Future<void> clear() async => cleared++;

  @override
  set onOpen(void Function(AlertTopic topic)? callback) => open = callback;
}

/// The phone's calendars. Starts without DocMe's.
class FakeCalendar implements PhoneCalendar {
  FakeCalendar({
    this.granted = CalendarAccess.off,
    this.onRequest = CalendarAccess.on,
  });

  CalendarAccess granted;

  /// What the user answers to the permission question.
  CalendarAccess onRequest;

  /// Every question and system screen shown, in order.
  final asked = <String>[];

  /// Null while there is no DocMe calendar.
  Map<String, CalendarEntry>? entries;
  int _added = 0;

  /// The entries whose reminders were taken out.
  final quieted = <String>[];

  @override
  Future<CalendarAccess> access() async => granted;

  @override
  Future<bool> request() async {
    asked.add('allow');
    granted = onRequest;
    return granted == CalendarAccess.on;
  }

  @override
  Future<void> openSettings() async => asked.add('settings');

  @override
  Future<bool> prepare() async {
    if (entries != null) return false;
    entries = {};
    return true;
  }

  @override
  Future<String> add(CalendarEntry entry) async {
    final id = 'e${++_added}';
    entries![id] = entry;
    return id;
  }

  @override
  Future<void> move(String id, DateTime start, DateTime end) async {
    if (entries![id] case final entry?) {
      entries![id] = (
        title: entry.title,
        place: entry.place,
        start: start,
        end: end,
      );
    }
  }

  @override
  Future<void> removeReminders(String id) async => quieted.add(id);

  @override
  Future<void> remove(String id) async => entries!.remove(id);

  @override
  Future<void> clear() async => entries = null;
}

/// One transparent pixel.
final tinyImage = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

/// A health app with [readings], which may be read once [granted].
class FakeHealth implements HealthSource {
  FakeHealth({
    this.granted = HealthAccess.notAllowed,
    this.onRequest = HealthAccess.allowed,
    this.readings = const {},
  });

  /// Two weeks of every metric, ending on the day of [morning].
  FakeHealth.full({HealthAccess granted = HealthAccess.allowed})
    : this(
        granted: granted,
        readings: {
          for (final (metric, low, high) in [
            (HealthMetric.steps, 0.0, 6000.0),
            (HealthMetric.sleep, 0.0, 7.0),
            (HealthMetric.heartRate, 58.0, 121.0),
            (HealthMetric.bloodPressure, 79.0, 124.0),
            (HealthMetric.glucose, 5.1, 8.4),
            (HealthMetric.weight, 71.5, 71.5),
          ])
            metric: [
              for (var ago = 13; ago >= 0; ago--)
                DayReading(
                  day: DateTime(2026, 9, 15 - ago),
                  low: low,
                  high: metric == HealthMetric.steps ? high + ago * 100 : high,
                ),
            ],
        },
      );

  HealthAccess granted;

  /// What the user answers to the permission question.
  HealthAccess onRequest;
  Map<HealthMetric, List<DayReading>> readings;

  @override
  Future<HealthAccess> access() async => granted;

  @override
  Future<bool> request() async {
    granted = onRequest;
    return granted == HealthAccess.allowed;
  }

  @override
  Future<Map<HealthMetric, List<DayReading>>> read({
    required DateTime from,
    required DateTime to,
  }) async => {
    for (final MapEntry(:key, :value) in readings.entries)
      key: [
        for (final r in value)
          if (!r.day.isBefore(from) && !r.day.isAfter(to)) r,
      ],
  };
}

Backend backendFor(
  FakeServer server, {
  Locate? locate,
  HealthSource? health,
  PhotoReader? photos,
  Alerts? alerts,
  PhoneCalendar? calendar,
  SessionStore? store,
}) => Backend(
  api: server.api,
  store: store,
  locate: locate ?? ({required ask}) async => null,
  health: health ?? FakeHealth(),
  photos: photos ?? FakePhotos(),
  alerts: alerts ?? FakeAlerts(),
  // Asks nothing, so only the tests about it see its question.
  calendar: calendar ?? FakeCalendar(granted: CalendarAccess.unsupported),
);

/// Already refreshed. Connected when [settings] say so.
Future<HealthController> healthFor(
  AppSettings settings, [
  HealthSource? source,
]) async {
  final health = HealthController(
    source ?? FakeHealth(),
    settings,
    clock: morning,
  );
  addTearDown(health.dispose);
  await health.refresh();
  return health;
}

Account accountFor(
  FakeServer server, {
  Locate? locate,
  PhotoReader? photos,
  PhoneCalendar? calendar,
}) {
  final account = Account(
    backendFor(server, locate: locate, photos: photos, calendar: calendar),
    session,
    clock: server.clock,
  );
  addTearDown(account.dispose);
  account.profile.value = Profile.fromRow(server.profile);
  return account;
}

HomeShell shellFor(
  FakeServer server, {
  HealthSource? health,
  Locate? locate,
  PhotoReader? photos,
  Alerts? alerts,
  PhoneCalendar? calendar,
}) => HomeShell(
  backend: backendFor(
    server,
    health: health,
    locate: locate,
    photos: photos,
    alerts: alerts,
    calendar: calendar,
  ),
  session: session,
  clock: server.clock,
);

Future<AppSettings> settingsWith([Map<String, Object> saved = const {}]) async {
  SharedPreferences.setMockInitialValues(saved);
  final settings = AppSettings(await SharedPreferences.getInstance());
  addTearDown(settings.dispose);
  return settings;
}

Future<void> pumpScreen(
  WidgetTester tester,
  Widget screen, {
  AppSettings? settings,
}) async {
  await tester.pumpWidget(
    SettingsScope(
      settings: settings ?? await settingsWith(),
      child: CupertinoApp(home: screen),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void resize(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}
