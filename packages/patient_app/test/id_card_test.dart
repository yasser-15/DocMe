import 'dart:ui';

import 'package:docme_core/docme_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patient_app/data/id_card.dart';
import 'package:patient_app/data/photo_reader.dart';

// The specimen card on cnie.ma, not a real person: the text and where it is.

PhotoLine at(double left, double top, double height, String text) => (
  text: text,
  box: Rect.fromLTWH(left, top, text.length * height * 0.5, height),
);

final front = [
  at(12, 14, 12, 'ROYAUME DU MAROC'),
  at(12, 32, 9, 'CARTE NATIONALE D\'IDENTITE'),
  at(158, 62, 10, 'EL ALAMI'),
  at(158, 90, 10, 'ZAINEB'),
  at(158, 103, 7, 'Née le'),
  at(249, 101, 10, '05/12/1983'),
  at(350, 101, 9, 'aijls'),
  at(158, 131, 10, 'à OUARZAZATE'),
  at(180, 193, 14, 'Specimen'),
  at(28, 238, 8, 'N°'),
  at(55, 236, 11, 'U1234567'),
  at(234, 233, 7, 'Valable jusqu\'au'),
  at(292, 231, 10, '22/07/2029'),
];

final printedBack = [
  at(8, 12, 7, 'N°'),
  at(30, 11, 10, 'U1234567'),
  at(118, 12, 7, 'N° état civil'),
  at(160, 11, 10, '1234/5678/1983'),
  at(353, 14, 11, 'VSI99998'),
  at(356, 51, 9, 'Sexe F'),
  at(8, 71, 9, 'Fille de LARBI BEN MOHAMMED'),
  at(8, 85, 9, 'Et de SARA BENT M\'BAREK'),
  at(8, 139, 9, 'Adresse NUM 370 LOT ESSALAM AV MOULAY YOUSSEF OUJDA'),
];

const code = [
  'I<MARVSI99998<5U1234567<<<<<<<',
  '8312055F2907228MAR<<<<<<<<<<<8',
  'EL<ALAMI<<ZAINEB<<<<<<<<<<<<<<',
];

List<PhotoLine> coded([List<String> lines = code]) => [
  for (final (i, line) in lines.indexed) at(16, 180 + i * 21, 13, line),
];

final now = DateTime(2026, 12, 25);

IdCard read(List<List<PhotoLine>> photos) => readIdCard(photos, now: now);

void main() {
  void expectSpecimen(IdCard card, {bool hasBack = true}) {
    expect(card.country, 'MAR');
    expect(card.idNumber, 'U1234567');
    expect(card.surname, 'EL ALAMI');
    expect(card.givenNames, 'ZAINEB');
    expect(card.birthDate, DateTime(1983, 12, 5));
    expect(card.expiresOn, DateTime(2029, 7, 22));
    if (!hasBack) return;
    expect(card.sex, Sex.female);
    expect(card.fatherName, 'LARBI BEN MOHAMMED');
    expect(card.motherName, 'SARA BENT M\'BAREK');
    expect(card.address, 'NUM 370 LOT ESSALAM AV MOULAY YOUSSEF OUJDA');
  }

  group('the Moroccan card', () {
    test('both sides, in any order', () {
      final back = [...printedBack, ...coded()];
      for (final photos in [
        [front, back],
        [back, front],
      ]) {
        final card = read(photos);
        expectSpecimen(card);
        expect(card.birthPlace, 'OUARZAZATE');
      }
    });

    test('the front alone', () {
      final card = read([front]);
      expectSpecimen(card, hasBack: false);
      expect(card.birthPlace, 'OUARZAZATE');
      expect(card.sex, isNull);
      expect(card.address, isEmpty);
    });

    test('the back alone', () {
      expectSpecimen(
        read([
          [...printedBack, ...coded()],
        ]),
      );
    });

    test('never takes the serial number of the card for the person’s', () {
      // The code says who it is even when nothing else could be read.
      expect(read([coded()]).idNumber, 'U1234567');
      final noCode = [
        for (final line in printedBack)
          if (line.text != 'U1234567') line,
        at(353, 14, 11, 'VS199998'),
      ];
      expect(read([noCode]).idNumber, isEmpty);
    });

    test('a man, with his address on two lines', () {
      final card = read([
        [
          at(356, 51, 9, 'Sexe M'),
          at(8, 71, 9, 'Fils de LARBI'),
          at(8, 139, 9, 'Adresse NUM 370 LOT ESSALAM'),
          at(8, 154, 9, 'AV MOULAY YOUSSEF OUJDA'),
          ...coded(),
        ],
      ]);
      expect(card.fatherName, 'LARBI');
      expect(card.address, 'NUM 370 LOT ESSALAM AV MOULAY YOUSSEF OUJDA');
      final front = read([
        [at(8, 71, 9, 'Né le 01.02.2003'), at(356, 51, 9, 'Sexe M')],
      ]);
      expect(front.birthDate, DateTime(2003, 2));
      expect(front.sex, Sex.male);
    });
  });

  group('the code', () {
    test('without the fillers at the end, and with spaces', () {
      expectSpecimen(
        read([
          [
            ...printedBack,
            ...coded([
              'I<MARVSI99998<5U1234567<<',
              '8312055F2907228MAR <<<< 8',
              'EL<ALAMI<<ZAINEB<',
            ]),
          ],
        ]),
      );
    });

    test('digits recognised as letters', () {
      final card = read([
        coded([
          'I<MARVSI99998<5UI234567<<<<<<<',
          '83I2O55F29O7228MAR<<<<<<<<<<<8',
          code[2],
        ]),
      ]);
      expect(card.idNumber, 'U1234567');
      expect(card.birthDate, DateTime(1983, 12, 5));
      expect(card.expiresOn, DateTime(2029, 7, 22));
    });

    test('the printed number wins when a check digit does not match', () {
      final wrong = coded([
        code[0].replaceAll('U1234567', 'U1234587'),
        ...code.skip(1),
      ]);
      expect(
        read([
          [...printedBack, ...wrong],
        ]).idNumber,
        'U1234567',
      );
      // And the code wins when it does.
      final misread = [
        for (final line in printedBack)
          line.text == 'U1234567' ? at(30, 11, 10, 'U1234561') : line,
      ];
      expect(
        read([
          [...misread, ...coded()],
        ]).idNumber,
        'U1234567',
      );
    });

    test('a date whose check digit does not match is not used', () {
      final card = read([
        [
          ...printedBack,
          ...coded([code[0], '8312056F2907228MAR<<<<<<<<<<<8', code[2]]),
        ],
      ]);
      expect(card.birthDate, isNull);
      final expiry = read([
        coded([code[0], '8312055F2907238MAR<<<<<<<<<<<8', code[2]]),
      ]);
      expect(expiry.birthDate, DateTime(1983, 12, 5));
      expect(expiry.expiresOn, isNull);
    });

    test('the century comes from the printed date, or is the past', () {
      // 5 January 1921 and 2021 look the same in the code.
      final old = coded([code[0], '2101059F2907228MAR<<<<<<<<<<<8', code[2]]);
      expect(read([old]).birthDate, DateTime(2021, 1, 5));
      expect(
        read([
          [at(158, 103, 7, 'Née le 05/01/1921')],
          old,
        ]).birthDate,
        DateTime(1921, 1, 5),
      );
    });

    test('a card of another country', () {
      // The specimen in ICAO 9303 part 5.
      final card = read([
        coded([
          'I<UTOD231458907<<<<<<<<<<<<<<<',
          '7408122F1204159UTO<<<<<<<<<<<6',
          'ERIKSSON<<ANNA<MARIA<<<<<<<<<<',
        ]),
      ]);
      expect(card.country, 'UTO');
      expect(card.idNumber, 'D23145890');
      expect(card.surname, 'ERIKSSON');
      expect(card.givenNames, 'ANNA MARIA');
      expect(card.birthDate, DateTime(1974, 8, 12));
      expect(card.sex, Sex.female);
      expect(card.expiresOn, DateTime(2012, 4, 15));
    });

    test('a number longer than nine characters', () {
      final card = read([
        coded([
          'I<UTOD23145890<AB112234566<<<<',
          '7408122<1204159UTO<<<<<<<<<<<4',
          'ERIKSSON<<ANNA<MARIA<<<<<<<<<<',
        ]),
      ]);
      expect(card.idNumber, 'D23145890AB11223456');
      expect(card.sex, isNull);
    });

    test('a country with one letter, and someone with one name', () {
      final card = read([
        coded([
          'IDD<<T220001293<<<<<<<<<<<<<<<',
          '6408125F2010315D<<<<<<<<<<<<<4',
          'MUSTERMANN<<<<<<<<<<<<<<<<<<<<',
        ]),
      ]);
      expect(card.country, 'D');
      expect(card.surname, 'MUSTERMANN');
      expect(card.givenNames, isEmpty);
    });
  });

  test('other photos give nothing', () {
    for (final photo in [
      <PhotoLine>[],
      [at(0, 0, 20, 'METFORMIN HCL 500MG TABLET'), at(0, 30, 10, 'N° 12')],
      [at(0, 0, 10, 'Né le 31/02/2003')],
    ]) {
      expect(read([photo]).isEmpty, isTrue);
    }
    expect(read([]).isEmpty, isTrue);
  });
}
