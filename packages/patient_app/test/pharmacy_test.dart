import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/app/links.dart';
import 'package:patient_app/data/location.dart';
import 'package:patient_app/data/order_controller.dart';
import 'package:patient_app/data/photo_reader.dart';
import 'package:patient_app/features/medicines/add_medicine_page.dart';
import 'package:patient_app/features/pharmacy/order_page.dart';
import 'package:patient_app/features/pharmacy/orders.dart';

import 'fake_server.dart';

const _bottle = [
  'METFORMIN HCL 850MG TABLET',
  'TAKE 1 TABLET TWICE DAILY WITH FOOD',
];
const _prescription = [
  'Dr. Lena Fischer',
  'Amoxicillin 500 mg',
  '1 cap TDS',
  'Ibuprofen 400 mg',
  '1 tab twice daily',
];

/// Everything on one screen, so that nothing is left out for being far down.
const _tallPhone = Size(412, 2600);

/// South of every demo pharmacy, closest to Corner, then Baobab, then Acacia.
Future<LatLng?> _here({required bool ask}) async =>
    (latitude: 0.31, longitude: 32.58);

Future<void> _tap(WidgetTester tester, String text) =>
    _tapOn(tester, find.text(text).last);

/// For small screens, where the page builds only what is close by.
Future<void> _scrollAndTap(WidgetTester tester, String text) async {
  await tester.scrollUntilVisible(
    find.text(text),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await _tap(tester, text);
}

Future<void> _tapOn(WidgetTester tester, Finder target) async {
  // In the middle, where no bar covers it.
  // Twice, because the length of a page is a guess until its end was built.
  for (var i = 0; i < 2; i++) {
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
    await tester.pumpAndSettle();
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _photograph(WidgetTester tester, {bool camera = true}) async {
  final another = find.text('Use another photo');
  await _tap(
    tester,
    another.evaluate().isEmpty ? 'Add a photo' : 'Use another photo',
  );
  await _tap(tester, camera ? 'Take a photo' : 'Choose a photo');
}

List<Map<String, Object?>> _posted(FakeServer server, String path) => [
  for (final request in server.requests)
    if (request.method == 'POST' && request.url.path == path)
      jsonDecode(request.body) as Map<String, Object?>,
];

String _field(WidgetTester tester, int index) => tester
    .widget<CupertinoTextField>(find.byType(CupertinoTextField).at(index))
    .controller!
    .text;

void main() {
  group('a medicine from a photo', () {
    late FakeServer server;
    late FakePhotos photos;

    Future<void> open(WidgetTester tester, List<String> lines) async {
      resize(tester, _tallPhone);
      server = FakeServer();
      photos = FakePhotos(lines);
      final account = accountFor(server, photos: photos);
      await account.refresh();
      await pumpScreen(
        tester,
        // On top of something, so that closing it can be seen.
        Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => addMedicine(context, account.medicines, photos),
            child: const Text('Open'),
          ),
        ),
      );
      await _tap(tester, 'Open');
    }

    testWidgets('is filled in, and saved only by the user', (tester) async {
      await open(tester, _bottle);
      await _photograph(tester);
      expect(photos.taken, [true]);
      expect(_field(tester, 0), 'Metformin HCL');
      expect(_field(tester, 1), '850 mg');
      expect(_field(tester, 2), '1 tablet, with food');
      expect(find.textContaining('Check every field'), findsOneWidget);
      expect(_posted(server, '/api/medicines/'), isEmpty);

      await tester.enterText(find.byType(CupertinoTextField).at(1), '500 mg');
      await _tap(tester, 'Save');
      expect(_posted(server, '/api/medicines/'), [
        {
          'name': 'Metformin HCL',
          'strength': '500 mg',
          'dosage': '1 tablet, with food',
          'times': ['08:00', '20:00'],
        },
      ]);
      expect(find.byType(AddMedicinePage), findsNothing);
    });

    testWidgets('a prescription is added one medicine at a time', (
      tester,
    ) async {
      await open(tester, _prescription);
      await _photograph(tester, camera: false);
      expect(photos.taken, [false]);
      expect(_field(tester, 0), 'Amoxicillin');

      // Another one can be chosen first.
      await _tap(tester, 'Ibuprofen 400 mg');
      expect(_field(tester, 0), 'Ibuprofen');
      await _tap(tester, 'Save');
      expect(
        find.text('Also in the photo: Amoxicillin 500 mg.'),
        findsOneWidget,
      );
      await _tap(tester, 'Add next');
      expect(_field(tester, 0), 'Amoxicillin');
      expect(_field(tester, 1), '500 mg');
      await _tap(tester, 'Save');
      expect(
        [for (final m in _posted(server, '/api/medicines/')) m['times']],
        [
          ['08:00', '20:00'],
          ['08:00', '14:00', '20:00'],
        ],
      );
      expect(find.byType(AddMedicinePage), findsNothing);
    });

    testWidgets('a failed save keeps the medicine in the list', (tester) async {
      await open(tester, _prescription);
      await _photograph(tester);
      server.intercept = (_) => throw http.ClientException('offline');
      await _tap(tester, 'Save');
      expect(find.textContaining('Could not reach the server'), findsOneWidget);
      expect(find.text('Saved. Add the next one?'), findsNothing);
      expect(_field(tester, 0), 'Amoxicillin');
      expect(find.text('Ibuprofen 400 mg'), findsOneWidget);
    });

    testWidgets('a weekly medicine is refused, not made daily', (tester) async {
      await open(tester, ['Methotrexate 2.5 mg', 'Take 4 tablets once a week']);
      await _photograph(tester);
      expect(find.textContaining('is not taken every day'), findsOneWidget);
      expect(_field(tester, 0), isEmpty);
      await _tap(tester, 'Save');
      expect(_posted(server, '/api/medicines/'), isEmpty);
    });

    testWidgets('says when nothing was found, or how often is missing', (
      tester,
    ) async {
      await open(tester, const []);
      await _photograph(tester);
      expect(find.textContaining('No medicine was found'), findsOneWidget);
      photos.lines = ['Zestril 10 mg'];
      await _photograph(tester);
      expect(find.textContaining('set the times yourself'), findsOneWidget);
    });

    testWidgets('typed text survives a photo that was not taken', (
      tester,
    ) async {
      await open(tester, _bottle);
      await tester.enterText(find.byType(CupertinoTextField).at(0), 'Aspirin');
      photos.closed = true;
      await _photograph(tester);
      expect(_field(tester, 0), 'Aspirin');
      photos.failure = const PhotoFailure('Allow the camera.');
      await _photograph(tester);
      expect(find.text('Allow the camera.'), findsOneWidget);
      await _tap(tester, 'OK');
      expect(_field(tester, 0), 'Aspirin');
    });
  });

  group('an order', () {
    testWidgets('goes from a photo to the closest pharmacy', (tester) async {
      resize(tester, _tallPhone);
      final server = FakeServer();
      await pumpScreen(
        tester,
        shellFor(server, locate: _here, photos: FakePhotos(_prescription)),
      );
      await _tap(tester, 'Order meds');
      expect(find.text('Add the prescription first'), findsOneWidget);
      await _photograph(tester);
      expect(find.text('Amoxicillin 500 mg'), findsOneWidget);

      // Correct one and drop the other.
      await _tap(tester, 'Amoxicillin 500 mg');
      await tester.enterText(
        find.byType(CupertinoTextField).last,
        'Amoxicillin 250 mg',
      );
      await _tap(tester, 'Done');
      await _tapOn(tester, find.byIcon(CupertinoIcons.xmark).last);

      final names = [for (final p in demoPharmacies) p['name']! as String];
      final byHeight = [...names]
        ..sort(
          (a, b) => tester
              .getTopLeft(find.text(a))
              .dy
              .compareTo(tester.getTopLeft(find.text(b)).dy),
        );
      expect(byHeight, names.reversed, reason: 'closest first');
      expect(find.textContaining('0.6 km'), findsOneWidget);

      // Corner is closest but has to be called.
      expect(find.textContaining('Call or visit to order'), findsOneWidget);
      await _tap(tester, 'Corner Pharmacy');
      expect(find.text('Choose a pharmacy'), findsOneWidget);

      await _tap(tester, 'Baobab Pharmacy');
      expect(find.text('Delivery'), findsNothing);
      await _tap(tester, 'Send order');
      expect(_posted(server, '/api/orders/'), isEmpty, reason: 'asks first');
      await _tap(tester, 'Send order');

      final sent = _posted(server, '/api/orders/').single;
      expect(sent['pharmacy_id'], 'baobab');
      expect(sent['items'], ['Amoxicillin 250 mg']);
      expect(sent['delivery'], false);
      expect(base64Decode(sent['photo']! as String), tinyImage);
      expect(find.text('Order sent'), findsOneWidget);
      await _tap(tester, 'OK');

      expect(find.byType(OrderPage), findsNothing);
      expect(find.text('Waiting for the pharmacy'), findsOneWidget);

      // Where the user is stays on the phone.
      for (final request in server.requests) {
        expect(request.url.query, isNot(contains('0.31')));
        if (request.url.path != '/api/orders/') {
          expect(request.body, isNot(contains('latitude')));
        } else if (request.method == 'POST') {
          expect((jsonDecode(request.body) as Map).keys, {
            'request_id', 'pharmacy_id', 'photo', //
            'items', 'reason', 'delivery', 'address',
          });
        }
      }
    });

    Future<FakeServer> open(
      WidgetTester tester, {
      List<String> lines = _prescription,
      Locate? locate,
      Map<String, Object> settings = const {},
      List<Map<String, Object?>>? pharmacies,
      List<Map<String, Object?>> history = const [],
    }) async {
      resize(tester, _tallPhone);
      final server = FakeServer()..history.addAll(history);
      if (pharmacies != null) {
        server.pharmacies
          ..clear()
          ..addAll(pharmacies);
      }
      final account = accountFor(
        server,
        locate: locate,
        photos: FakePhotos(lines),
      );
      await account.record.load();
      await pumpScreen(
        tester,
        OrderPage(account: account),
        settings: await settingsWith(settings),
      );
      return server;
    }

    Map<String, Object?> entry(String kind, String title) => {
      'id': title,
      'kind': kind,
      'title': title,
      'notes': 'Secret note',
      'year': 2001,
      'created_at': '2026-01-01T00:00:00Z',
    };

    testWidgets('says what it is for, and nothing else from the file', (
      tester,
    ) async {
      final server = await open(
        tester,
        history: [
          entry('condition', 'Asthma'),
          entry('condition', 'Diabetes'),
          entry('allergy', 'Penicillin'),
        ],
      );
      await _photograph(tester);
      expect(find.text('Penicillin'), findsNothing);
      await _tap(tester, 'Asthma');
      await _tap(tester, 'Diabetes');
      await tester.enterText(find.byType(CupertinoTextField), ' High sugar ');
      await _tap(tester, 'Baobab Pharmacy');
      await _tap(tester, 'Send order');
      expect(find.textContaining('what it is for'), findsOneWidget);
      await _tap(tester, 'Send order');
      final request = server.requests.singleWhere(
        (r) => r.method == 'POST' && r.url.path == '/api/orders/',
      );
      expect(
        (jsonDecode(request.body) as Map)['reason'],
        'Diabetes\nHigh sugar',
      );
      for (final secret in ['Asthma', 'Penicillin', 'Secret note', '2001']) {
        expect(request.body, isNot(contains(secret)));
      }
    });

    testWidgets('what it is for can be left out or taken back', (tester) async {
      final server = await open(tester, history: [entry('condition', 'Gout')]);
      await _photograph(tester);
      await _tap(tester, 'Gout');
      await _tap(tester, 'Gout');
      await _tap(tester, 'Baobab Pharmacy');
      await _tap(tester, 'Send order');
      expect(find.textContaining('what it is for'), findsNothing);
      await _tap(tester, 'Send order');
      expect(_posted(server, '/api/orders/').single['reason'], '');
    });

    testWidgets('can be sent when nothing could be read', (tester) async {
      final server = await open(tester, lines: const ['~~ scribble ~~']);
      await _photograph(tester);
      expect(find.textContaining('could not be read'), findsOneWidget);
      await _tap(tester, 'Baobab Pharmacy');
      await _tap(tester, 'Send order');
      await _tap(tester, 'Send order');
      expect(_posted(server, '/api/orders/').single['items'], isEmpty);
    });

    testWidgets('delivery asks for the address first', (tester) async {
      final server = await open(tester);
      await _photograph(tester);
      await _tap(tester, 'Acacia Pharmacy');
      await _tap(tester, 'Delivery');
      await _tap(tester, 'Send order');
      expect(find.text('Home address'), findsOneWidget);
      await _tap(tester, 'Cancel');
      expect(_posted(server, '/api/orders/'), isEmpty);

      await _tap(tester, 'Send order');
      await tester.enterText(
        find.byType(CupertinoTextField).last,
        '1 Main Street',
      );
      await _tap(tester, 'Save');
      expect(find.textContaining('your address'), findsOneWidget);
      await _tap(tester, 'Send order');
      final sent = _posted(server, '/api/orders/').single;
      expect((sent['delivery'], sent['address']), (true, '1 Main Street'));
    });

    testWidgets('delivery ends when the next pharmacy has none', (
      tester,
    ) async {
      final server = await open(
        tester,
        settings: {'docme.home_address': '1 Main Street'},
      );
      await _photograph(tester);
      await _tap(tester, 'Acacia Pharmacy');
      await _tap(tester, 'Delivery');
      await _tap(tester, 'Baobab Pharmacy');
      await _tap(tester, 'Send order');
      await _tap(tester, 'Send order');
      final sent = _posted(server, '/api/orders/').single;
      expect((sent['delivery'], sent['address']), (false, ''));
    });

    testWidgets('trying again does not order twice', (tester) async {
      final server = await open(tester);
      await _photograph(tester);
      await _tap(tester, 'Baobab Pharmacy');
      server.intercept = (request) =>
          request.method == 'POST' ? http.Response('', 502) : null;
      Future<void> send() async {
        await _tap(tester, 'Send order');
        await _tap(tester, 'Send order');
        expect(find.text('Not sent'), findsOneWidget);
        await _tap(tester, 'OK');
      }

      await send();
      await send();
      await _tap(tester, 'Acacia Pharmacy');
      await send();
      final ids = [
        for (final sent in _posted(server, '/api/orders/')) sent['request_id'],
      ];
      expect(ids[0], ids[1]);
      expect(ids[2], isNot(ids[0]), reason: 'it is another order');
    });

    testWidgets('without a location it offers to find the closest', (
      tester,
    ) async {
      LatLng? place;
      await open(tester, locate: ({required ask}) async => ask ? place : null);
      expect(find.textContaining('km'), findsNothing);
      await _tap(tester, 'Show the closest first');
      expect(find.text('Couldn’t find your location'), findsOneWidget);
      await _tap(tester, 'OK');
      place = (latitude: 33.57, longitude: -7.59);
      await _tap(tester, 'Show the closest first');
      expect(find.textContaining('no pharmacies near you'), findsOneWidget);
      expect(find.text('Show the closest first'), findsNothing);
    });

    testWidgets('a long list opens in steps', (tester) async {
      await open(
        tester,
        pharmacies: [
          for (var i = 10; i < 25; i++)
            {...demoPharmacies.first, 'id': '$i', 'name': 'Pharmacy $i'},
        ],
      );
      expect(find.text('Pharmacy 20'), findsNothing);
      await _tap(tester, 'Show more');
      expect(find.text('Pharmacy 24'), findsOneWidget);
      expect(find.text('Show more'), findsNothing);
    });

    testWidgets('does not say to call without a number', (tester) async {
      await open(
        tester,
        pharmacies: [
          {...demoPharmacies.last, 'phone': ''},
        ],
      );
      expect(find.text('Visit to order'), findsOneWidget);
      expect(find.text('Call'), findsNothing);
      expect(find.text('Directions'), findsOneWidget);
      expect(find.textContaining('© OpenStreetMap'), findsOneWidget);
    });

    testWidgets('no pharmacies at all is said plainly', (tester) async {
      await open(tester, pharmacies: []);
      expect(find.text('No pharmacies yet'), findsOneWidget);
    });
  });

  group('Today', () {
    testWidgets('shows what the pharmacy answered, and cancels', (
      tester,
    ) async {
      final server = FakeServer();
      server.orders.addAll([
        demoOrder(
          status: 'confirmed',
          note: 'UGX 40,000, from 17:00',
          reason: 'Diabetes',
        ),
        demoOrder(
          id: 'o2',
          status: 'completed',
          items: ['Aspirin 100 mg'],
          reason: 'Heart',
        ),
      ]);
      await pumpScreen(tester, shellFor(server));
      final confirmed = find.descendant(
        of: find.byType(OrderCard),
        matching: find.text('Confirmed'),
      );
      expect(confirmed, findsOneWidget);
      expect(find.textContaining('UGX 40,000'), findsOneWidget);
      expect(find.text('Aspirin 100 mg'), findsNothing);
      expect(find.textContaining('Diabetes'), findsNothing);

      await _tapOn(tester, confirmed);
      for (final reason in ['Diabetes', 'Heart']) {
        expect(
          find.text('You told the pharmacy it is for:\n$reason'),
          findsOneWidget,
        );
      }
      expect(find.text('Aspirin 100 mg'), findsOneWidget);
      expect(find.text('Cancel order'), findsOneWidget);
      await _tap(tester, 'Cancel order');
      await _tap(tester, 'Keep it');
      expect(server.orders.first['status'], 'confirmed');
      await _tap(tester, 'Cancel order');
      await _tap(tester, 'Cancel order');
      expect(server.orders.first['status'], 'cancelled');
      expect(find.text('Cancelled'), findsOneWidget);
      expect(confirmed, findsNothing);
    });

    testWidgets('a refused cancel shows how it is now', (tester) async {
      final server = FakeServer()..orders.add(demoOrder());
      await pumpScreen(tester, shellFor(server));
      await _tap(tester, 'Waiting for the pharmacy');
      server.orders.first['status'] = 'ready';
      await _tap(tester, 'Cancel order');
      await _tap(tester, 'Cancel order');
      expect(find.text('It is already prepared.'), findsOneWidget);
      await _tap(tester, 'OK');
      expect(find.text('Ready'), findsWidgets);
      expect(find.text('Cancel order'), findsNothing);
    });

    testWidgets('a declined order stays for a week', (tester) async {
      final server = FakeServer()
        ..orders.addAll([
          demoOrder(status: 'declined', note: 'Out of stock'),
          demoOrder(
            id: 'o2',
            status: 'declined',
            note: 'Too old',
            createdAt: DateTime(2026, 9, 1),
          ),
        ]);
      await pumpScreen(tester, shellFor(server));
      expect(find.textContaining('Out of stock'), findsOneWidget);
      expect(find.textContaining('Too old'), findsNothing);
    });
  });

  for (final (size, scale) in [
    (const Size(320, 640), 2.0),
    (const Size(412, 915), 1.0),
    (const Size(1100, 800), 1.0),
  ]) {
    void fit(WidgetTester tester) {
      resize(tester, size);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    testWidgets('an order fits $size at ${scale}x text', (tester) async {
      fit(tester);
      final server = FakeServer()
        ..orders.add(
          demoOrder(
            delivery: true,
            address: '1 Main Street',
            note: 'At 5',
            reason: 'High blood pressure',
          ),
        )
        ..history.add({
          'id': 'h1',
          'kind': 'condition',
          'title': 'A condition with a name as long as they come, ' * 2,
          'notes': '',
          'year': null,
          'created_at': '2026-01-01T00:00:00Z',
        });
      final photos = FakePhotos(_prescription);
      await pumpScreen(tester, shellFor(server, locate: _here, photos: photos));
      await _scrollAndTap(tester, 'Order meds');
      await _photograph(tester);
      expect(find.text('Use another photo'), findsOneWidget);
      await _scrollAndTap(tester, 'Acacia Pharmacy');
      await _scrollAndTap(tester, 'Delivery');
      await _scrollAndTap(tester, 'Your orders');
      expect(find.text('Cancel order'), findsOneWidget);
    });

    testWidgets('a photo of a label fits $size at ${scale}x text', (
      tester,
    ) async {
      fit(tester);
      final photos = FakePhotos(_prescription);
      final account = accountFor(FakeServer(), photos: photos);
      await account.refresh();
      await pumpScreen(
        tester,
        AddMedicinePage(medicines: account.medicines, photos: photos),
      );
      await _photograph(tester);
    });
  }

  test('links for calling and directions', () {
    const pharmacy = Pharmacy(
      id: 'p',
      name: 'Al-Amal (Centre)',
      phone: '+212 5 22-00 00',
      latitude: 33.5,
      longitude: -7.6,
    );
    expect('${callLink(pharmacy)}', 'tel:+2125220000');
    expect(
      '${mapLink(pharmacy, TargetPlatform.android)}',
      'geo:0,0?q=33.5,-7.6(Al-Amal%20Centre)',
    );
    expect(
      '${mapLink(pharmacy, TargetPlatform.iOS)}',
      'https://maps.apple.com/?ll=33.5,-7.6&q=Al-Amal%20Centre',
    );
  });

  test('request ids are UUIDs and differ', () {
    final ids = {for (var i = 0; i < 50; i++) newRequestId()};
    expect(ids, hasLength(50));
    expect(
      ids,
      everyElement(
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
            r'[0-9a-f]{12}$',
          ),
        ),
      ),
    );
  });
}
