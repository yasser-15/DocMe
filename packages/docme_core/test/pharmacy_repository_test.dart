import 'dart:convert';
import 'dart:typed_data';

import 'package:docme_core/docme_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

final _session = AuthSession(
  userId: '7',
  email: 'a@b.com',
  token: 'tok',
  issuedAt: DateTime.utc(2026),
);

const _pharmacyRow = {
  'id': 'p1',
  'name': 'Acacia Pharmacy',
  'address': '12 Kira Road',
  'city': 'Kampala',
  'phone': '+256 000 000 001',
  'latitude': 0.33,
  'longitude': 32,
  'delivers': true,
  'accepts_orders': true,
};
const _orderRow = {
  'id': 'o1',
  'status': 'requested',
  'items': ['Metformin 500 mg'],
  'reason': 'Diabetes',
  'delivery': true,
  'address': '1 Main Street',
  'pharmacy_note': '',
  'created_at': '2026-09-15T06:00:00Z',
  'pharmacy': _pharmacyRow,
};

void main() {
  test('only an order that is not ready can be cancelled', () {
    expect(OrderStatus.values.where((s) => s.canCancel), [
      OrderStatus.requested,
      OrderStatus.confirmed,
    ]);
    expect(OrderStatus.values.where((s) => s.isOpen), [
      OrderStatus.requested,
      OrderStatus.confirmed,
      OrderStatus.ready,
    ]);
  });

  group('requests', () {
    final sent = <http.Request>[];
    PharmacyRepository repository(Object body, {int status = 200}) {
      sent.clear();
      return PharmacyRepository(
        api: ApiClient(
          config: const ApiConfig(baseUrl: 'http://api.test'),
          client: MockClient((request) async {
            sent.add(request);
            return http.Response(jsonEncode(body), status);
          }),
        ),
      );
    }

    tearDown(() {
      expect(sent.single.headers['Authorization'], 'Bearer tok');
    });

    test('pharmacies are read without sending anything', () async {
      final result = await repository({
        'results': [_pharmacyRow],
      }).pharmacies(_session);
      expect(sent.single.url.path, '/api/pharmacies/');
      expect(sent.single.url.hasQuery, isFalse);
      final pharmacy = result.valueOrNull!.single;
      expect(pharmacy.place, '12 Kira Road, Kampala');
      expect(pharmacy.longitude, 32.0);
      expect(pharmacy.delivers, isTrue);
      expect(pharmacy.acceptsOrders, isTrue);
    });

    test('orders are read with their pharmacy', () async {
      final result = await repository({
        'results': [_orderRow],
      }).orders(_session);
      final order = result.valueOrNull!.single;
      expect(order.status, OrderStatus.requested);
      expect(order.items, ['Metformin 500 mg']);
      expect(order.reason, 'Diabetes');
      expect(order.pharmacy.name, 'Acacia Pharmacy');
      expect(order.createdAt, DateTime.utc(2026, 9, 15, 6));
    });

    test('an unknown status is an error, not a guess', () async {
      final result = await repository({
        'results': [
          {..._orderRow, 'status': 'lost'},
        ],
      }).orders(_session);
      expect(result.failureOrNull!.kind, DocMeFailureKind.server);
    });

    test('order sends the photo and where to deliver', () async {
      await repository(_orderRow, status: 201).order(
        _session,
        requestId: 'r1',
        pharmacy: Pharmacy.fromRow(_pharmacyRow),
        photo: Uint8List.fromList([1, 2, 3]),
        items: ['Metformin 500 mg'],
        reason: 'Diabetes',
        address: '1 Main Street',
      );
      expect(sent.single.url.path, '/api/orders/');
      expect(jsonDecode(sent.single.body), {
        'request_id': 'r1',
        'pharmacy_id': 'p1',
        'photo': 'AQID',
        'items': ['Metformin 500 mg'],
        'reason': 'Diabetes',
        'delivery': true,
        'address': '1 Main Street',
      });
    });

    test('without an address or a reason the patient collects it', () async {
      await repository(_orderRow, status: 201).order(
        _session,
        requestId: 'r1',
        pharmacy: Pharmacy.fromRow(_pharmacyRow),
        photo: Uint8List(1),
      );
      final body = jsonDecode(sent.single.body) as Map;
      expect((body['delivery'], body['address']), (false, ''));
      expect(body['reason'], '');
    });

    test('cancel addresses one order', () async {
      final result = await repository({..._orderRow, 'status': 'cancelled'})
          .cancel(_session, MedicineOrder.fromRow(_orderRow));
      expect(sent.single.url.path, '/api/orders/o1/cancel/');
      expect(result.valueOrNull!.status.isOpen, isFalse);
    });
  });
}
