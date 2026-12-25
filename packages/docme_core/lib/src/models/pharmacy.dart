import 'row_parsing.dart';

class Pharmacy {
  const Pharmacy({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.address = '',
    this.city = '',
    this.phone = '',
    this.delivers = false,
    this.acceptsOrders = false,
  });

  final String id;
  final String name;
  final String address;
  final String city;

  /// Empty when unknown.
  final String phone;
  final double latitude;
  final double longitude;
  final bool delivers;

  /// False for pharmacies that are only listed, which have to be called.
  final bool acceptsOrders;

  /// "12 Kira Road, Kampala", or empty.
  String get place => [address, city].where((s) => s.isNotEmpty).join(', ');

  static Pharmacy fromRow(Map<String, dynamic> row) => Pharmacy(
    id: readId(row, 'id'),
    name: row['name']! as String,
    address: row['address'] as String? ?? '',
    city: row['city'] as String? ?? '',
    phone: row['phone'] as String? ?? '',
    latitude: readNum(row, 'latitude').toDouble(),
    longitude: readNum(row, 'longitude').toDouble(),
    delivers: row['delivers']! as bool,
    acceptsOrders: row['accepts_orders']! as bool,
  );
}

enum OrderStatus {
  requested('Waiting for the pharmacy'),
  confirmed('Confirmed'),
  ready('Ready'),
  completed('Completed'),
  declined('Declined'),
  cancelled('Cancelled');

  const OrderStatus(this.label);
  final String label;

  bool get isOpen => index <= ready.index;

  /// Once it is ready, the pharmacy has to be called.
  bool get canCancel => index <= confirmed.index;

  static OrderStatus parse(Object? raw) =>
      values.asNameMap()[raw] ??
      (throw const FormatException('orders.status: unexpected value'));
}

/// Medicines asked for at a pharmacy with a photo of the prescription.
class MedicineOrder {
  const MedicineOrder({
    required this.id,
    required this.status,
    required this.pharmacy,
    required this.items,
    required this.delivery,
    required this.createdAt,
    this.reason = '',
    this.address = '',
    this.pharmacyNote = '',
  });

  final String id;
  final OrderStatus status;
  final Pharmacy pharmacy;

  /// As the patient checked them, such as "Metformin 500 mg". Empty when the
  /// pharmacy has to read them from the photo.
  final List<String> items;

  /// What it is for, in the patient's words. Empty when they did not say.
  final String reason;

  /// False means the patient collects it.
  final bool delivery;
  final String address;

  /// The price, when to come, or why it was declined.
  final String pharmacyNote;
  final DateTime createdAt;

  static MedicineOrder fromRow(Map<String, dynamic> row) => MedicineOrder(
    id: readId(row, 'id'),
    status: OrderStatus.parse(row['status']),
    pharmacy: Pharmacy.fromRow(row['pharmacy']! as Map<String, dynamic>),
    items: (row['items']! as List).cast<String>().toList(),
    reason: row['reason'] as String? ?? '',
    delivery: row['delivery']! as bool,
    address: row['address'] as String? ?? '',
    pharmacyNote: row['pharmacy_note'] as String? ?? '',
    createdAt: readDateTime(row, 'created_at'),
  );
}
