import 'row_parsing.dart';

enum Sex {
  female('F', 'Female'),
  male('M', 'Male');

  const Sex(this.code, this.label);

  /// As on identity cards and in the API.
  final String code;
  final String label;

  /// Null when the card does not say.
  static Sex? parse(String? raw) => switch (raw) {
    null || '' => null,
    'F' => female,
    'M' => male,
    _ => throw const FormatException('sex has an unexpected value'),
  };
}

/// Who the patient is, as on their identity card.
///
/// Typed in or read from a photo by the patient. Nobody has checked it.
class MedicalFile {
  const MedicalFile({
    required this.country,
    required this.idNumber,
    required this.surname,
    required this.givenNames,
    required this.birthDate,
    this.sex,
    this.birthPlace = '',
    this.address = '',
    this.fatherName = '',
    this.motherName = '',
    this.cardExpiresOn,
  });

  /// The code on the card, such as MAR.
  final String country;

  /// The person's own number, which stays the same on their next card.
  final String idNumber;
  final String surname;
  final String givenNames;

  /// A calendar day, as local midnight.
  final DateTime birthDate;
  final Sex? sex;

  // Empty when not known.
  final String birthPlace;
  final String address;
  final String fatherName;
  final String motherName;
  final DateTime? cardExpiresOn;

  String get fullName => '$givenNames $surname';

  /// In whole years on the day of [now].
  int ageOn(DateTime now) {
    final hadBirthday =
        now.month > birthDate.month ||
        now.month == birthDate.month && now.day >= birthDate.day;
    return now.year - birthDate.year - (hadBirthday ? 0 : 1);
  }

  static MedicalFile fromRow(Map<String, dynamic> row) => MedicalFile(
    country: row['country']! as String,
    idNumber: row['id_number']! as String,
    surname: row['surname']! as String,
    givenNames: row['given_names']! as String,
    birthDate: readDateTime(row, 'birth_date'),
    sex: Sex.parse(row['sex'] as String?),
    birthPlace: row['birth_place'] as String? ?? '',
    address: row['address'] as String? ?? '',
    fatherName: row['father_name'] as String? ?? '',
    motherName: row['mother_name'] as String? ?? '',
    cardExpiresOn: readDateTimeOrNull(row, 'card_expires_on'),
  );

  Map<String, Object?> toRow() => {
    'country': country,
    'id_number': idNumber,
    'surname': surname,
    'given_names': givenNames,
    'birth_date': _day(birthDate),
    'sex': sex?.code ?? '',
    'birth_place': birthPlace,
    'address': address,
    'father_name': fatherName,
    'mother_name': motherName,
    'card_expires_on': switch (cardExpiresOn) {
      null => null,
      final day => _day(day),
    },
  };

  static String _day(DateTime day) => day.toIso8601String().substring(0, 10);
}

enum HistoryKind {
  condition,
  allergy,
  operation,
  vaccination;

  static HistoryKind parse(String? raw) =>
      values.asNameMap()[raw] ??
      (throw const FormatException('kind has an unexpected value'));
}

/// One thing in the patient's medical history, in their own words.
class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.kind,
    required this.title,
    this.notes = '',
    this.year,
  });

  final String id;
  final HistoryKind kind;
  final String title;
  final String notes;

  /// When it began or happened. Null when the patient does not know.
  final int? year;

  static HistoryEntry fromRow(Map<String, dynamic> row) => HistoryEntry(
    id: readId(row, 'id'),
    kind: HistoryKind.parse(row['kind'] as String?),
    title: row['title']! as String,
    notes: row['notes'] as String? ?? '',
    year: readNumOrNull(row, 'year')?.toInt(),
  );
}

/// [file] is null until the patient has added their identity card.
typedef MedicalRecord = ({MedicalFile? file, List<HistoryEntry> history});
