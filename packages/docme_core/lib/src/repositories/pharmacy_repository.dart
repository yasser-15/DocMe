import 'dart:convert';
import 'dart:typed_data';

import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';
import '../models/pharmacy.dart';

/// Pharmacies, and the signed-in patient's orders.
class PharmacyRepository {
  PharmacyRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  /// All of them, by name. The caller works out which are near, so the server
  /// never learns where the patient is.
  Future<Result<List<Pharmacy>>> pharmacies(AuthSession session) =>
      _api.getList(
        '/api/pharmacies/',
        token: session.token,
        fromRow: Pharmacy.fromRow,
      );

  /// Newest first.
  Future<Result<List<MedicineOrder>>> orders(AuthSession session) =>
      _api.getList(
        '/api/orders/',
        token: session.token,
        fromRow: MedicineOrder.fromRow,
      );

  /// Sending the same [requestId], a UUID, again returns the first order
  /// instead of placing another. [address] is for delivery; null means the
  /// patient collects it. The pharmacy reads [reason], what the medicines are
  /// for, which may be empty.
  Future<Result<MedicineOrder>> order(
    AuthSession session, {
    required String requestId,
    required Pharmacy pharmacy,
    required Uint8List photo,
    List<String> items = const [],
    String reason = '',
    String? address,
  }) => _api.post(
    '/api/orders/',
    body: {
      'request_id': requestId,
      'pharmacy_id': pharmacy.id,
      'photo': base64Encode(photo),
      'items': items,
      'reason': reason,
      'delivery': address != null,
      'address': address ?? '',
    },
    token: session.token,
    mapper: MedicineOrder.fromRow,
  );

  Future<Result<MedicineOrder>> cancel(
    AuthSession session,
    MedicineOrder order,
  ) => _api.post(
    '/api/orders/${order.id}/cancel/',
    token: session.token,
    mapper: MedicineOrder.fromRow,
  );
}
