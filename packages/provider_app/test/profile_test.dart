import 'dart:convert';

import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider_app/features/connections/parts.dart';
import 'package:provider_app/features/profile/edit_profile_page.dart';
import 'package:provider_app/features/profile/profile_screen.dart';

import 'fake_server.dart';
import 'office_samples.dart';

/// The smallest picture there is.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9'
  'awAAAABJRU5ErkJggg==',
);

Map<String, Object?> _review(
  String id, {
  String source = 'docme',
  String author = '',
  String text = 'Kind and clear.',
}) => {
  'id': id,
  'provider_id': 'p1',
  'stars': 4,
  'review': text,
  'author_name': author,
  'source': source,
  'created_at': '2026-10-05T08:00:00Z',
};

Map<String, Object?> _clinic({String problem = ''}) => {
  'id': 'loc-1',
  'name': 'Example Clinic Casablanca',
  'review_count': 128,
  'average_rating': 4.8,
  'imported_at': '2026-12-01T08:00:00Z',
  'problem': problem,
};

const _locations = {
  'results': [
    {
      'id': 'loc-1',
      'name': 'Example Clinic Casablanca',
      'detail': '1 Example Street',
    },
    {'id': 'loc-2', 'name': 'Example Clinic Rabat', 'detail': '2 Other Road'},
  ],
};

void main() {
  late OfficeServer server;
  setUp(() => server = OfficeServer());

  Future<void> open(WidgetTester tester) async {
    await server.office.loadAccount();
    await pumpOffice(tester, ProfileScreen(office: server.office));
  }

  void connectGoogle({bool needsSignIn = false}) => server.connections = [
    connectionRow('google_business', connected: true, needsSignIn: needsSignIn),
  ];

  group('how patients see the doctor', () {
    testWidgets('is shown with both ratings apart', (tester) async {
      server.profile['google_rating'] = 4.8;
      server.profile['google_review_count'] = 128;
      await open(tester);
      expect(find.text('Dr. Ann Example'), findsOneWidget);
      expect(find.text('Cardiology · Example Clinic'), findsOneWidget);
      expect(find.text('4.5 on DocMe (2)'), findsOneWidget);
      expect(find.text('4.8 on Google (128)'), findsOneWidget);
      expect(find.text('Verified'), findsOneWidget);
      expect(find.text('1 Example Street, Casablanca'), findsOneWidget);
    });

    testWidgets('says what is missing to be found', (tester) async {
      server.listing['google_reviews'] = 3;
      await open(tester);
      expect(find.textContaining('Not yet.'), findsOneWidget);
      expect(
        find.textContaining('has 3 of the 6 reviews on Google'),
        findsOneWidget,
      );
      expect(find.textContaining('Make a service visible'), findsOneWidget);
    });

    testWidgets('a hidden service does not count', (tester) async {
      server.listing['is_listed'] = true;
      server.services = [serviceRow('a', published: false)];
      await open(tester);
      expect(find.textContaining('Not yet.'), findsOneWidget);
      expect(find.text('Your profile is approved'), findsOneWidget);
    });

    testWidgets('says when patients can find them, but not book', (
      tester,
    ) async {
      server.listing['is_listed'] = true;
      server.services = [serviceRow('a', times: const [])];
      await open(tester);
      expect(find.text('Yes, patients can find you'), findsOneWidget);
      expect(find.textContaining('nobody can book'), findsOneWidget);
    });
  });

  group('editing', () {
    testWidgets('sends only what changed', (tester) async {
      await open(tester);
      await tapText(tester, 'Edit profile');
      await tester.enterText(field('Clinic'), 'New Clinic');
      await tester.enterText(field('Region'), 'Casablanca-Settat');
      await tapOn(tester, iconAction('Remove French'));
      // Typed and not added: it still counts.
      await tester.enterText(
        field('Another language you speak with patients'),
        'Arabic',
      );
      await tapText(tester, 'Save');
      expect(server.bodies('PATCH /api/provider/'), [
        {
          'clinic': 'New Clinic',
          'region': 'Casablanca-Settat',
          'languages': ['English', 'Arabic'],
        },
      ]);
      expect(find.byType(EditProfilePage), findsNothing);
      expect(find.text('Cardiology · New Clinic'), findsOneWidget);
    });

    testWidgets('sends nothing when nothing changed', (tester) async {
      await open(tester);
      await tapText(tester, 'Edit profile');
      await tapText(tester, 'Save');
      expect(server.sent('PATCH /api/provider/'), isEmpty);
      expect(find.byType(EditProfilePage), findsNothing);
    });

    testWidgets('specialty and time zone are chosen from a list', (
      tester,
    ) async {
      useFakeBrowser();
      await open(tester);
      await tapText(tester, 'Edit profile');
      await tapText(tester, 'Cardiology');
      await tapText(tester, 'Dermatology');
      await tapText(tester, 'Africa/Casablanca');
      await tester.enterText(find.byType(CupertinoTextField), 'new y');
      await tester.pumpAndSettle();
      expect(find.text('Europe/Paris'), findsNothing);
      await tapText(tester, 'America/New York');
      await tapText(tester, 'Save');
      expect(server.bodies('PATCH /api/provider/'), [
        {'specialty_id': 's2', 'timezone': 'America/New_York'},
      ]);
    });

    testWidgets('the place on the map is checked by the doctor', (
      tester,
    ) async {
      final browser = useFakeBrowser();
      await open(tester);
      await tapText(tester, 'Edit profile');
      await tester.enterText(field('Latitude'), '34,02');
      await tapText(tester, 'Check on OpenStreetMap');
      final (:link, :sameTab) = browser.opened.single;
      expect(sameTab, isFalse);
      expect(link.host, 'www.openstreetmap.org');
      expect(link.queryParameters, {'mlat': '34.02', 'mlon': '-7.5898'});

      await tester.enterText(field('Latitude'), '134');
      await tapText(tester, 'Save');
      expect(find.textContaining('a latitude from -90 to 90'), findsOneWidget);
      expect(server.sent('PATCH /api/provider/'), isEmpty);

      await tester.enterText(field('Latitude'), '');
      await tester.enterText(field('Longitude'), '');
      await tapText(tester, 'Save');
      expect(server.bodies('PATCH /api/provider/'), [
        {'latitude': null, 'longitude': null},
      ]);
    });

    testWidgets('keeps what was typed when the server refuses', (tester) async {
      await open(tester);
      server.on(
        'PATCH /api/provider/',
        (_) => throw const Refusal(400, 'This phone number is too long.'),
      );
      await tapText(tester, 'Edit profile');
      await tester.enterText(field('Name'), '');
      await tapText(tester, 'Save');
      expect(find.text('Fill in your name.'), findsOneWidget);
      await tester.enterText(field('Name'), 'Dr. Ann Other');
      await tapText(tester, 'Save');
      expect(find.text('This phone number is too long.'), findsOneWidget);
      expect(fieldText(tester, 'Name'), 'Dr. Ann Other');
    });

    testWidgets('fields have a name for screen readers', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      await tapText(tester, 'Edit profile');
      expect(
        tester.getSemantics(field('Clinic')),
        isSemantics(label: 'Clinic', isTextField: true),
      );
      semantics.dispose();
    });
  });

  group('photos', () {
    void answerPhotos() {
      server
        ..on('POST /api/provider/photos/', (_) {
          final photos = server.profile['photos']! as List;
          final photo = photoRow('new${photos.length}');
          photos.add(photo);
          return photo;
        })
        ..on('POST /api/provider/photos/order/', (request) {
          final photos = server.profile['photos']! as List;
          final ids = bodyOf(request)['ids']! as List;
          server.profile['photos'] = [
            for (final id in ids)
              photos.firstWhere((p) => (p as Map)['id'] == id),
          ];
          return {'results': server.profile['photos']};
        })
        ..on('DELETE /api/provider/photos/a/', (_) {
          (server.profile['photos']! as List).removeAt(0);
          return null;
        });
    }

    testWidgets('several are added one after the other', (tester) async {
      answerPhotos();
      final browser = useFakeBrowser()
        ..photos = [XFile.fromData(_png), XFile.fromData(_png)];
      await open(tester);
      await tapText(tester, 'Add photos');
      expect(browser.photos, hasLength(2));
      expect(server.bodies('POST /api/provider/photos/'), [
        {'image': base64Encode(_png)},
        {'image': base64Encode(_png)},
      ]);
      expect(iconAction('Remove photo 2'), findsOneWidget);
    });

    testWidgets('one that fails can be tried again or left out', (
      tester,
    ) async {
      answerPhotos();
      final works = server.answers['POST /api/provider/photos/']!;
      server.on(
        'POST /api/provider/photos/',
        (_) => throw const Refusal(400, 'This is not a photo.'),
      );
      useFakeBrowser().photos = [XFile.fromData(_png), XFile.fromData(_png)];
      await open(tester);
      await tapText(tester, 'Add photos');
      expect(find.text('This is not a photo.'), findsNWidgets(2));

      await tapOn(tester, find.text('Leave it out').first);
      server.on('POST /api/provider/photos/', works);
      await tapText(tester, 'Try again');
      expect(find.text('This is not a photo.'), findsNothing);
      expect(iconAction('Remove photo 1'), findsOneWidget);
    });

    testWidgets('no more than eight', (tester) async {
      answerPhotos();
      server.profile['photos'] = [for (var i = 0; i < 7; i++) photoRow('p$i')];
      useFakeBrowser().photos = [XFile.fromData(_png), XFile.fromData(_png)];
      await open(tester);
      await tapText(tester, 'Add photos');
      expect(find.text('Not all photos were added'), findsOneWidget);
      await tapText(tester, 'OK');
      expect(server.sent('POST /api/provider/photos/'), hasLength(1));
      expect(find.textContaining('the most possible'), findsOneWidget);
    });

    testWidgets('are put in order with the arrows or by dragging', (
      tester,
    ) async {
      answerPhotos();
      server.profile['photos'] = [
        photoRow('a'),
        photoRow('b'),
        photoRow('c', source: 'google'),
      ];
      await open(tester);
      expect(find.text('Photo 3, Google'), findsOneWidget);
      await tapOn(tester, iconAction('Move photo 3 forward'));
      expect(server.bodies('POST /api/provider/photos/order/').last, {
        'ids': ['a', 'c', 'b'],
      });

      final pictures = find.byWidgetPredicate((w) => w is LongPressDraggable);
      final drag = await tester.startGesture(tester.getCenter(pictures.at(2)));
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveTo(tester.getCenter(pictures.at(0)));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(server.bodies('POST /api/provider/photos/order/').last, {
        'ids': ['b', 'a', 'c'],
      });
    });

    testWidgets('one is removed after asking', (tester) async {
      answerPhotos();
      server.profile['photos'] = [photoRow('a'), photoRow('b')];
      await open(tester);
      await tapOn(tester, iconAction('Remove photo 1'));
      await tapText(tester, 'Cancel');
      expect(server.sent('DELETE /api/provider/photos/a/'), isEmpty);
      await tapOn(tester, iconAction('Remove photo 1'));
      await tapText(tester, 'Remove');
      expect(server.sent('DELETE /api/provider/photos/a/'), hasLength(1));
      expect(iconAction('Remove photo 2'), findsNothing);
    });
  });

  testWidgets('reviews from Google are apart, with their author', (
    tester,
  ) async {
    server.profile['google_rating'] = 4.8;
    server.profile['google_review_count'] = 128;
    server.reviews = [
      for (var i = 0; i < 7; i++)
        _review('g$i', source: 'google', author: 'Sam $i', text: 'Text $i'),
      _review('d1'),
    ];
    await open(tester);
    expect(find.text('4.5 on DocMe, from 2 reviews'), findsOneWidget);
    expect(find.text('4.8 on Google, from 128 reviews'), findsOneWidget);
    expect(find.text('Sam 0, October 2026, from Google'), findsOneWidget);
    expect(find.text('Patient, October 2026'), findsOneWidget);
    expect(find.text('Text 6'), findsNothing);
    await tapText(tester, 'Show 2 more from Google');
    expect(find.text('Text 6'), findsOneWidget);
  });

  group('Google Business', () {
    testWidgets('cannot be connected before DocMe is registered', (
      tester,
    ) async {
      server.connections = [
        connectionRow('google_business', configured: false),
      ];
      await open(tester);
      expect(
        find.text(
          'Not available yet: DocMe is still being registered with Google.',
        ),
        findsOneWidget,
      );
      expect(find.text('Connect'), findsNothing);
    });

    testWidgets('connects in the same tab', (tester) async {
      final browser = useFakeBrowser();
      server.on(
        'POST /api/provider/connections/',
        (_) => {'url': 'https://accounts.example.test/start?x=1'},
      );
      await open(tester);
      await tapText(tester, 'Connect');
      expect(server.bodies('POST /api/provider/connections/'), [
        {'service': 'google_business'},
      ]);
      expect(browser.opened, [
        (
          link: Uri.parse('https://accounts.example.test/start?x=1'),
          sameTab: true,
        ),
      ]);
    });

    testWidgets('imports the reviews of the chosen clinic', (tester) async {
      connectGoogle();
      server
        ..on('GET /api/provider/google-business/locations/', (_) => _locations)
        ..on('POST /api/provider/google-business/import/', (_) {
          server.clinic = _clinic();
          return {'clinic': server.clinic};
        });
      await open(tester);
      // Nothing to import before one is chosen.
      expect(
        tester
            .widget<WaitButton>(
              find.widgetWithText(WaitButton, 'Import the reviews'),
            )
            .onTap,
        isNull,
      );
      final loads = server.sent('GET /api/provider/').length;
      await tapText(tester, 'Example Clinic Rabat');
      expect(find.textContaining('Replaces the clinic’s name'), findsOneWidget);
      await tapText(tester, 'Import the reviews');
      expect(server.bodies('POST /api/provider/google-business/import/'), [
        {'location': 'loc-2', 'details': false},
      ]);
      expect(find.textContaining('4.8 on Google (128)'), findsOneWidget);
      expect(find.textContaining('Last import: Today'), findsOneWidget);
      // The reviews may have made them listed.
      expect(server.sent('GET /api/provider/').length, greaterThan(loads));
    });

    testWidgets('takes over the details only when asked', (tester) async {
      connectGoogle();
      server
        ..on('GET /api/provider/google-business/locations/', (_) => _locations)
        ..on(
          'POST /api/provider/google-business/import/',
          (_) => throw const Refusal(409, 'Google has not approved DocMe yet.'),
        );
      await open(tester);
      await tapText(tester, 'Example Clinic Casablanca');
      await tapOn(tester, find.byType(CupertinoSwitch));
      await tapText(tester, 'Import reviews and details');
      expect(server.bodies('POST /api/provider/google-business/import/'), [
        {'location': 'loc-1', 'details': true},
      ]);
      expect(find.text('Google has not approved DocMe yet.'), findsOneWidget);
    });

    testWidgets('imports the same clinic again, without its details', (
      tester,
    ) async {
      connectGoogle();
      server.clinic = _clinic(problem: 'Google did not answer yesterday.');
      server
        ..on('GET /api/provider/google-business/locations/', (_) => _locations)
        ..on('POST /api/provider/google-business/import/', (_) {
          server.clinic = _clinic();
          return {'clinic': server.clinic};
        });
      await open(tester);
      expect(find.text('Google did not answer yesterday.'), findsOneWidget);
      await tapText(tester, 'Import the reviews again');
      expect(
        server.sent('GET /api/provider/google-business/locations/'),
        isEmpty,
      );
      expect(server.bodies('POST /api/provider/google-business/import/'), [
        {'location': 'loc-1', 'details': false},
      ]);
      expect(find.text('Google did not answer yesterday.'), findsNothing);
    });

    testWidgets('asks to connect again', (tester) async {
      connectGoogle(needsSignIn: true);
      server.clinic = _clinic();
      await open(tester);
      expect(find.text('Connect again'), findsOneWidget);
      expect(find.text('Import the reviews again'), findsNothing);
      expect(find.text('Disconnect'), findsOneWidget);
    });

    testWidgets('says what goes before disconnecting', (tester) async {
      connectGoogle();
      server.clinic = _clinic();
      server.on('DELETE /api/provider/connections/google_business/', (_) {
        server.connections = [connectionRow('google_business')];
        return null;
      });
      await open(tester);
      await tapText(tester, 'Disconnect');
      expect(
        find.textContaining('reviews and photos imported from Google are'),
        findsOneWidget,
      );
      await tapText(tester, 'Disconnect');
      expect(
        server.sent('DELETE /api/provider/connections/google_business/'),
        hasLength(1),
      );
      expect(find.text('Connect'), findsOneWidget);
    });
  });

  testWidgets('loads again when its tab is opened again', (tester) async {
    await server.office.loadAccount();
    final index = ValueNotifier(0);
    addTearDown(index.dispose);
    await pumpOffice(
      tester,
      ValueListenableBuilder(
        valueListenable: index,
        builder: (context, value, _) => IndexedStack(
          index: value,
          children: [
            ProfileScreen(office: server.office),
            const SizedBox(),
          ],
        ),
      ),
    );
    index.value = 1;
    await tester.pumpAndSettle();
    expect(server.sent('GET /api/provider/connections/'), hasLength(1));
    index.value = 0;
    await tester.pumpAndSettle();
    expect(server.sent('GET /api/provider/connections/'), hasLength(2));
    expect(server.sent('GET /api/provider/'), hasLength(2));
  });

  testWidgets('signs out', (tester) async {
    server
      ..on(
        'POST /api/auth/login/',
        (_) => {'user_id': 'u1', 'email': 'ann@example.test', 'token': 'a'},
      )
      ..on('POST /api/auth/logout/', (_) => null);
    await server.backend.auth.signIn(email: 'ann@example.test', password: 'p');
    expect(server.backend.auth.current, isNotNull);
    await open(tester);
    expect(find.text('ann@example.test'), findsOneWidget);
    await tapText(tester, 'Sign out');
    expect(server.backend.auth.current, isNull);
    expect(server.sent('POST /api/auth/logout/'), hasLength(1));
  });

  onEveryScreen('fits', (tester, pump) async {
    connectGoogle();
    server
      ..clinic = _clinic(problem: 'Google did not answer yesterday.')
      ..reviews = [_review('g', source: 'google', author: 'Sam'), _review('d')]
      ..services = [serviceRow('a')]
      ..on('GET /api/provider/google-business/locations/', (_) => _locations);
    server.profile['google_rating'] = 4.8;
    server.profile['google_review_count'] = 128;
    server.profile['photos'] = [
      for (var i = 0; i < 5; i++) photoRow('p$i', source: 'google'),
    ];
    await server.office.loadAccount();
    await pump(ProfileScreen(office: server.office));
    await scrollThrough(tester);
    await tapText(tester, 'Import the details, or another clinic');
    await scrollThrough(tester);
    await tapText(tester, 'Edit profile');
    expect(find.byType(EditProfilePage), findsOneWidget);
    expect(find.byType(DetailPage), findsOneWidget);
    await scrollThrough(tester);
  });
}
