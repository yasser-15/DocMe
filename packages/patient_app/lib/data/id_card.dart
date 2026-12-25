import 'package:docme_core/docme_core.dart';

import 'label.dart';
import 'photo_reader.dart';

/// What was read from an identity card. Text recognition makes mistakes, so the
/// user checks it before it is used. Anything not found is empty or null.
class IdCard {
  const IdCard({
    this.country = '',
    this.idNumber = '',
    this.surname = '',
    this.givenNames = '',
    this.birthDate,
    this.sex,
    this.birthPlace = '',
    this.address = '',
    this.fatherName = '',
    this.motherName = '',
    this.expiresOn,
  });

  final String country;
  final String idNumber;
  final String surname;
  final String givenNames;
  final DateTime? birthDate;
  final Sex? sex;
  final String birthPlace;
  final String address;
  final String fatherName;
  final String motherName;
  final DateTime? expiresOn;

  bool get isEmpty =>
      idNumber.isEmpty &&
      surname.isEmpty &&
      birthDate == null &&
      address.isEmpty;
}

/// Reads [photos] of the sides of one card, in any order.
///
/// The three lines of code on the back are the same on the cards of every
/// country that follows ICAO 9303, and have check digits. The printed text is
/// read as it is on the Moroccan card.
IdCard readIdCard(List<List<PhotoLine>> photos, {required DateTime now}) {
  _Code? code;
  var printed = const IdCard();
  for (final lines in photos) {
    final rows = [for (final row in photoRows(lines)) row.text];
    code ??= _readCode(rows, now);
    printed = _merge(printed, _readPrinted(lines, rows));
  }
  if (code == null) return printed;

  final coded = code.card;
  String name(String printed, String coded) =>
      // The code has no accents or apostrophes.
      coded.isEmpty || _letters(printed) == _letters(coded) ? printed : coded;
  return IdCard(
    country: coded.country.isEmpty ? printed.country : coded.country,
    idNumber: code.numberIsChecked || printed.idNumber.isEmpty
        ? coded.idNumber
        : printed.idNumber,
    surname: name(printed.surname, coded.surname),
    givenNames: name(printed.givenNames, coded.givenNames),
    // The code has only two digits of the year.
    birthDate: switch (printed.birthDate) {
      final day? when _sameInCode(day, coded.birthDate!) => day,
      _ => coded.birthDate,
    },
    sex: coded.sex ?? printed.sex,
    birthPlace: printed.birthPlace,
    address: printed.address,
    fatherName: printed.fatherName,
    motherName: printed.motherName,
    expiresOn: coded.expiresOn ?? printed.expiresOn,
  );
}

IdCard _merge(IdCard a, IdCard b) {
  String first(String a, String b) => a.isEmpty ? b : a;
  return IdCard(
    country: first(a.country, b.country),
    idNumber: first(a.idNumber, b.idNumber),
    surname: first(a.surname, b.surname),
    givenNames: first(a.givenNames, b.givenNames),
    birthDate: a.birthDate ?? b.birthDate,
    sex: a.sex ?? b.sex,
    birthPlace: first(a.birthPlace, b.birthPlace),
    address: first(a.address, b.address),
    fatherName: first(a.fatherName, b.fatherName),
    motherName: first(a.motherName, b.motherName),
    expiresOn: a.expiresOn ?? b.expiresOn,
  );
}

String _letters(String name) => name.replaceAll(RegExp('[^A-Z]'), '');

bool _sameInCode(DateTime a, DateTime b) =>
    a.year % 100 == b.year % 100 && a.month == b.month && a.day == b.day;

/// The day, or null when there is no such day.
DateTime? _day(int year, int month, int day) {
  final date = DateTime(year, month, day);
  return date.month == month && date.day == day ? date : null;
}

// The code on the back.

/// [card] always has a birth date.
typedef _Code = ({IdCard card, bool numberIsChecked});

final _line1 = RegExp(
  r'^[IAC][A-Z<]([A-Z][A-Z<]{2})([A-Z0-9<]{9})([0-9O<])([A-Z0-9<]*)$',
);
final _line2 = RegExp(
  r'^([0-9A-Z]{6})([0-9A-Z])([A-Z<])([0-9A-Z]{6})([0-9A-Z])([A-Z<]{3})([A-Z0-9<]*)$',
);
final _line3 = RegExp(r'^[A-Z]+(?:<[A-Z]+)*<<[A-Z<]*$');

_Code? _readCode(List<String> rows, DateTime now) {
  final lines = [
    for (final row in rows)
      row.toUpperCase().replaceAll('«', '<<').replaceAll(RegExp(r'\s'), ''),
  ];
  for (final (i, line) in lines.indexed) {
    final match = _line2.firstMatch(line);
    if (match == null) continue;
    final birth = _digits(match[1]!);
    final birthCheck = _digits(match[2]!);
    if (_checkDigit(birth) != birthCheck) continue;
    final short = _codedDay(birth, 2000);
    if (short == null) continue;
    final birthDate = short.isAfter(now) ? _codedDay(birth, 1900)! : short;

    final expiry = _digits(match[4]!);
    final expiryCheck = _digits(match[5]!);
    final names = lines.skip(i + 1).where(_line3.hasMatch).firstOrNull;
    final [surname, given, ...] = [...?names?.split('<<'), '', ''];
    final first = lines.take(i).map(_line1.firstMatch).nonNulls.lastOrNull;
    final country = first?[1]!.replaceAll('<', '') ?? '';
    final (number, isChecked) = first == null
        ? ('', false)
        : country == 'MAR'
        ? _moroccanNumber(
            first,
            rest: '$birth$birthCheck$expiry$expiryCheck',
            end: match[7]!,
          )
        : _documentNumber(first);
    return (
      card: IdCard(
        country: country,
        idNumber: number,
        surname: surname.replaceAll('<', ' ').trim(),
        givenNames: given.replaceAll('<', ' ').trim(),
        birthDate: birthDate,
        sex: switch (match[3]) {
          'F' => Sex.female,
          'M' => Sex.male,
          _ => null,
        },
        expiresOn: _checkDigit(expiry) == expiryCheck
            ? _codedDay(expiry, 2000)
            : null,
      ),
      numberIsChecked: isChecked,
    );
  }
  return null;
}

/// The Moroccan card has its own serial number where other cards have the
/// number of the person, which comes after it.
(String, bool) _moroccanNumber(
  RegExpMatch first, {
  required String rest,
  required String end,
}) {
  final read = first[4]!.split('<').first;
  final check = end.isEmpty ? '' : end.substring(end.length - 1);
  // Fillers at the end of a line are often not recognised.
  final last = end.isEmpty ? '' : end.substring(0, end.length - 1);
  bool fits(String number) {
    final optional = '$number${first[4]!.substring(read.length)}';
    return check ==
        _checkDigit(
          '${first[2]}${_digits(first[3]!)}${optional.padRight(15, '<')}'
          '$rest${last.padRight(11, '<')}',
        );
  }

  final number = _tidyNumber(read);
  // The second letter can be a digit that was recognised wrongly.
  final other = read.isEmpty ? '' : '${read[0]}${_digits(read.substring(1))}';
  for (final candidate in [number, other]) {
    if (fits(candidate)) return (candidate, true);
  }
  return (number, false);
}

(String, bool) _documentNumber(RegExpMatch first) {
  var number = first[2]!;
  var check = first[3]!;
  if (check == '<') {
    // A number longer than 9 goes on, with its check digit at the end.
    final more = first[4]!.split('<').first;
    if (more.length < 2) return (number.replaceAll('<', ''), false);
    number += more.substring(0, more.length - 1);
    check = more.substring(more.length - 1);
  }
  return (number.replaceAll('<', ''), _checkDigit(number) == _digits(check));
}

/// Undoes letters that were recognised where only digits can be.
String _digits(String text) => text
    .replaceAll(RegExp('[OQD]'), '0')
    .replaceAll(RegExp('[IL]'), '1')
    .replaceAll('Z', '2')
    .replaceAll('S', '5')
    .replaceAll('G', '6')
    .replaceAll('B', '8');

DateTime? _codedDay(String yymmdd, int century) {
  final digits = int.tryParse(yymmdd);
  if (digits == null) return null;
  return _day(century + digits ~/ 10000, digits ~/ 100 % 100, digits % 100);
}

/// ICAO 9303 part 3, 4.9.
String _checkDigit(String text) {
  const weights = [7, 3, 1];
  var sum = 0;
  for (final (i, unit) in text.codeUnits.indexed) {
    final value = switch (unit) {
      >= 0x30 && <= 0x39 => unit - 0x30,
      >= 0x41 && <= 0x5A => unit - 0x41 + 10,
      _ => 0,
    };
    sum += value * weights[i % 3];
  }
  return '${sum % 10}';
}

// The printed text.

const _date = r'(\d{2})\s?[/.\-]\s?(\d{2})\s?[/.\-]\s?(\d{4})';
const _capitals = r"[A-ZÀ-Þ][A-ZÀ-Þ'’ \-]*[A-ZÀ-Þ]";
final _born = RegExp(r'(?:^|\s)N[eéèê]{1,2}\s?(?:\(e\)\s?)?[l1I]e(?:\s|$)');
final _bornOn = RegExp('${_born.pattern}.*?$_date');
final _bornAt = RegExp('^(?:[aàáâåÀÁ]\\s*)?($_capitals)');
final _expires = RegExp('alable.*?$_date');
final _number = RegExp(
  r'(?:^|\s)N\s?[°ºo*.]?\s?([A-Z]{1,2}\s?[0-9OI]{4,7})(?:\s|$)',
);
final _bareNumber = RegExp(r'^([A-Z]{1,2}[0-9]{4,7})$');
final _sex = RegExp(r'Sexe\s?:?\s?([MF])(?:\s|$)');
final _father = RegExp('^F[il1]{1,2}[a-z]{1,3}\\s?de\\s?($_capitals)');
final _mother = RegExp('^[EF][tlf]\\s?de\\s?($_capitals)');
final _address = RegExp(r"^Adresse\s?:?\s?([A-Z0-9À-Þ][A-Z0-9À-Þ'’ ,./°\-]*)$");
final _addressMore = RegExp(r"^[A-Z0-9À-Þ][A-Z0-9À-Þ'’ ,./°\-]*$");
final _heading = RegExp('ROYAUME|MAROC|CARTE|NATIONALE|IDENTIT|SPECIMEN');

IdCard _readPrinted(List<PhotoLine> lines, List<String> rows) {
  Match? find(RegExp pattern) =>
      rows.map(pattern.firstMatch).nonNulls.firstOrNull;
  String text(RegExp pattern) => find(pattern)?[1]!.trim() ?? '';
  DateTime? day(RegExp pattern) => switch (find(pattern)) {
    final m? => _day(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!)),
    null => null,
  };

  final bornRow = rows.indexWhere(_born.hasMatch);
  final names = _printedNames(lines);
  var number = text(_number);
  if (number.isEmpty && bornRow >= 0) {
    // Only on the front: on the back it could be the serial number of the card.
    number =
        [
          for (final line in lines)
            ?_bareNumber.firstMatch(line.text.trim())?[1],
        ].firstOrNull ??
        '';
  }

  final addressRow = rows.indexWhere(_address.hasMatch);
  final address = [
    text(_address),
    if (addressRow >= 0 && addressRow + 1 < rows.length)
      ?_addressMore.stringMatch(rows[addressRow + 1]),
  ].join(' ').trim();

  return IdCard(
    country: rows.any((row) => row.contains('ROYAUME DU MAROC')) ? 'MAR' : '',
    idNumber: _tidyNumber(number),
    surname: names.length < 2 ? '' : names[names.length - 2],
    givenNames: names.length < 2 ? '' : names.last,
    birthDate: day(_bornOn),
    sex: switch (text(_sex)) {
      'F' => Sex.female,
      'M' => Sex.male,
      _ => null,
    },
    birthPlace: bornRow < 0
        ? ''
        : rows
                  .skip(bornRow + 1)
                  .take(2)
                  .map((row) => _bornAt.firstMatch(row)?[1]!.trim())
                  .nonNulls
                  .firstOrNull ??
              '',
    address: address,
    fatherName: text(_father),
    motherName: text(_mother),
    expiresOn: day(_expires),
  );
}

/// The lines in capitals above "Née le" that start where it does.
List<String> _printedNames(List<PhotoLine> lines) {
  final born = lines.where((l) => _born.hasMatch(l.text)).firstOrNull;
  if (born == null) return const [];
  final name = RegExp('^$_capitals\$');
  final above = [
    for (final line in lines)
      if (line.box.center.dy < born.box.center.dy &&
          (line.box.left - born.box.left).abs() < line.box.height * 2 &&
          name.hasMatch(line.text.trim()) &&
          !_heading.hasMatch(line.text))
        line,
  ]..sort((a, b) => a.box.center.dy.compareTo(b.box.center.dy));
  return [for (final line in above) line.text.trim()];
}

/// One or two letters, then digits.
String _tidyNumber(String text) {
  final number = text.replaceAll(' ', '');
  final letters = RegExp('^[A-Z]{1,2}(?=[0-9OI]*[0-9])').stringMatch(number);
  if (letters == null) return number;
  return '$letters${_digits(number.substring(letters.length))}';
}
