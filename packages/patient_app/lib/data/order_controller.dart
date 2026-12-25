import 'dart:math';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

/// The signed-in user's medicine orders.
class OrderController extends ChangeNotifier {
  OrderController(this._repository, this._session, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final PharmacyRepository _repository;
  final AuthSession _session;
  final DateTime Function() _clock;

  bool _disposed = false;

  DateTime get now => _clock();

  /// Newest first.
  List<MedicineOrder> get orders => _orders;
  List<MedicineOrder> _orders = const [];

  bool get isLoaded => _isLoaded;
  bool _isLoaded = false;

  /// Whether a pharmacy still has something to do.
  bool get hasOpen => _orders.any((order) => order.status.isOpen);

  /// What the user is waiting for, and what a pharmacy declined this week.
  List<MedicineOrder> get current => [
    for (final order in _orders)
      if (order.status.isOpen ||
          order.status == OrderStatus.declined &&
              now.difference(order.createdAt).inDays < 7)
        order,
  ];

  /// Keeps what was loaded before when it fails.
  Future<void> load() async {
    final result = await _repository.orders(_session);
    if (_disposed) return;
    if (result case Ok(:final value)) {
      _orders = value;
      _isLoaded = true;
      notifyListeners();
    }
  }

  /// See [PharmacyRepository.order].
  Future<Result<MedicineOrder>> place({
    required String requestId,
    required Pharmacy pharmacy,
    required Uint8List photo,
    required List<String> items,
    required String reason,
    String? address,
  }) async => _apply(
    await _repository.order(
      _session,
      requestId: requestId,
      pharmacy: pharmacy,
      photo: photo,
      items: items,
      reason: reason,
      address: address,
    ),
  );

  Future<Result<MedicineOrder>> cancel(MedicineOrder order) async =>
      _apply(await _repository.cancel(_session, order));

  Future<Result<MedicineOrder>> _apply(Result<MedicineOrder> result) async {
    if (_disposed) return result;
    switch (result) {
      case Ok(value: final changed):
        _orders = [
          for (final order in _orders)
            if (order.id != changed.id) order,
          changed,
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        notifyListeners();
      case Err():
        // The server may have done it even though the answer was lost, or the
        // pharmacy may have changed something.
        await load();
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A random (version 4) UUID.
String newRequestId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = bytes[6] & 0x0f | 0x40;
  bytes[8] = bytes[8] & 0x3f | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join('-');
}
