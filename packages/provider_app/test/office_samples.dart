import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:provider_app/data/backend.dart';
import 'package:provider_app/features/connections/browser.dart';
import 'package:provider_app/features/connections/parts.dart';

import 'fake_server.dart';

/// 1 December 2026 was a Tuesday.
final officeNow = DateTime(2026, 12, 1, 15);

const phone = Size(360, 780);
const laptop = Size(1100, 800);
const desktop = Size(1600, 1000);

/// Everything on one screen, so that nothing is left out for being far down.
const tallPhone = Size(400, 6000);

/// Answers like the server, for a doctor whose data a test can change.
class OfficeServer extends FakeServer {
  OfficeServer() {
    on('GET /api/provider/', (_) => account);
    on('PATCH /api/provider/', (request) {
      profile.addAll(bodyOf(request));
      return account;
    });
    on('GET /api/profile/', (_) => user);
    on(
      'GET /api/specialties/',
      (_) => {
        'results': [
          {'id': 's1', 'slug': 'cardiology', 'name': 'Cardiology'},
          {'id': 's2', 'slug': 'dermatology', 'name': 'Dermatology'},
        ],
      },
    );
    on('GET /api/provider/services/', (_) => {'results': services});
    on('GET /api/provider/reviews/', (_) => {'results': reviews});
    on('GET /api/provider/connections/', (_) => {'results': connections});
    on('GET /api/provider/google-business/', (_) => {'clinic': clinic});
    on('GET /api/provider/calendars/', (_) => ownCalendars);
  }

  final profile = <String, Object?>{
    'id': 'p1',
    'full_name': 'Dr. Ann Example',
    'specialty_id': 's1',
    'specialty_name': 'Cardiology',
    'specialty_slug': 'cardiology',
    'clinic': 'Example Clinic',
    'bio': 'Hearts of all ages.',
    'years_experience': 12,
    'languages': ['English', 'French'],
    'phone': '+212500000000',
    'address': '1 Example Street',
    'city': 'Casablanca',
    'region': '',
    'latitude': 33.5731,
    'longitude': -7.5898,
    'timezone': 'Africa/Casablanca',
    'is_verified': true,
    'average_rating': 4.5,
    'review_count': 2,
    'google_rating': null,
    'google_review_count': 0,
    'photos': <Object?>[],
  };
  final listing = <String, Object?>{
    'is_listed': false,
    'google_reviews': 0,
    'reviews_needed': 6,
  };
  final user = <String, Object?>{
    'id': 'u1',
    'role': 'provider',
    'full_name': 'Ann Example',
    'country_code': 'MA',
    'locale': 'en',
    'created_at': '2026-11-01T08:00:00Z',
  };
  List<Object?> services = [];
  List<Object?> reviews = [];
  List<Object?> calendars = [];
  String feedPath = '/api/calendar-feed/secret-one.ics';
  Map<String, Object?>? clinic;
  List<Object?> connections = [
    connectionRow('google_calendar'),
    connectionRow('microsoft_calendar'),
    connectionRow('google_business'),
  ];

  Map<String, Object?> get account => {'profile': profile, 'listing': listing};

  Map<String, Object?> get ownCalendars => {
    'results': calendars,
    'feed_path': feedPath,
  };

  late final office = Office(
    backend,
    AuthSession(
      userId: 'u1',
      email: 'ann@example.test',
      token: 'made-up',
      issuedAt: officeNow,
    ),
    clock: () => officeNow,
  );

  /// What was sent to [key], oldest first.
  List<Map<String, Object?>> bodies(String key) => [
    for (final request in sent(key)) bodyOf(request),
  ];
}

Map<String, Object?> bodyOf(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

Map<String, Object?> connectionRow(
  String service, {
  bool configured = true,
  bool connected = false,
  bool needsSignIn = false,
}) => {
  'service': service,
  'is_configured': configured,
  'is_connected': connected,
  'needs_sign_in': needsSignIn,
  'account': connected ? 'clinic@example.test' : '',
};

Map<String, Object?> serviceRow(
  String id, {
  String name = 'First visit',
  Object price = '60.00',
  String currency = 'MAD',
  bool published = true,
  List<(int, String)> times = const [(1, '09:00'), (3, '09:30')],
}) => {
  'id': id,
  'provider_id': 'p1',
  'name': name,
  'description': 'A first talk and a check.',
  'price': price,
  'currency': currency,
  'duration_min': 30,
  'visit_mode': 'in_person',
  'weekdays': [
    ...{for (final (day, _) in times) day},
  ],
  'is_published': published,
  'opening_times': [
    for (final (day, time) in times) {'weekday': day, 'time': time},
  ],
};

Map<String, Object?> calendarRow(
  String id, {
  String kind = 'google',
  String name = 'Work',
  bool addsVisits = false,
  String? syncedAt = '2026-12-01T08:00:00Z',
  String problem = '',
}) => {
  'id': id,
  'kind': kind,
  'name': name,
  'adds_visits': addsVisits,
  'synced_at': syncedAt,
  'problem': problem,
};

Map<String, Object?> photoRow(String id, {String source = 'upload'}) => {
  'id': id,
  'path': '/api/photos/$id/',
  'source': source,
};

/// Remembers what was opened instead of opening it.
class FakeBrowser extends Browser {
  final List<({Uri link, bool sameTab})> opened = [];
  List<XFile> photos = [];
  bool opens = true;

  @override
  Future<bool> open(Uri link, {bool sameTab = false}) async {
    opened.add((link: link, sameTab: sameTab));
    return opens;
  }

  @override
  Future<List<XFile>> pickPhotos() async => photos;

  @override
  Future<List<String>> timezones() async => const [
    'Africa/Casablanca',
    'America/New_York',
    'Europe/Paris',
  ];
}

FakeBrowser useFakeBrowser() {
  final fake = FakeBrowser();
  browser = fake;
  addTearDown(() => browser = const Browser());
  return fake;
}

/// Shows [screen] with the room the bars of the shell leave it.
Future<void> pumpOffice(
  WidgetTester tester,
  Widget screen, {
  Size size = tallPhone,
  bool dark = false,
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.platformBrightnessTestValue = dark
      ? Brightness.dark
      : Brightness.light;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    CupertinoApp(
      home: Builder(
        builder: (context) {
          final media = MediaQuery.of(context);
          final rail = size.width >= DocMeLayout.railBreakpoint;
          return MediaQuery(
            data: media.copyWith(
              padding: EdgeInsets.only(
                left: rail ? NavRail.width : 0,
                top: 44,
                bottom: rail ? 0 : 80,
              ),
            ),
            child: screen,
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> tapOn(WidgetTester tester, Finder target) async {
  // In the middle, where no bar covers it.
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> tapText(WidgetTester tester, String text) =>
    tapOn(tester, find.text(text).last);

Finder iconAction(String label) => find.byWidgetPredicate(
  (widget) =>
      (widget is IconAction && widget.label == label) ||
      (widget is RemovableChip && widget.semanticLabel == label),
);

Finder field(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is LabeledField && widget.label == label,
  ),
  matching: find.byType(CupertinoTextField),
);

String fieldText(WidgetTester tester, String label) =>
    tester.widget<CupertinoTextField>(field(label)).controller!.text;

/// Down to the end of the page, so that all of it was laid out.
Future<void> scrollThrough(WidgetTester tester) async {
  final page = tester.state<ScrollableState>(
    find
        .descendant(
          of: find.byType(DocMePage).last,
          matching: find.byType(Scrollable),
        )
        .first,
  );
  while (page.position.extentAfter > 0) {
    page.position.jumpTo(
      (page.position.pixels + 300).clamp(0, page.position.maxScrollExtent),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }
}

/// Runs [body] for each size, light and dark, with normal and double text.
void onEveryScreen(
  String name,
  Future<void> Function(
    WidgetTester tester,
    Future<void> Function(Widget screen) pump,
  )
  body,
) {
  for (final size in [phone, laptop, desktop]) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 2.0]) {
        final look =
            '${size.width.toInt()} wide, ${dark ? 'dark' : 'light'}, '
            '${scale.toInt()}x text';
        testWidgets('$name, $look', (tester) async {
          useFakeBrowser();
          await body(
            tester,
            (screen) => pumpOffice(
              tester,
              screen,
              size: size,
              dark: dark,
              textScale: scale,
            ),
          );
        });
      }
    }
  }
}
