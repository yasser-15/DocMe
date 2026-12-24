import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:patient_app/data/label.dart';
import 'package:patient_app/data/photo_reader.dart';

/// One line of text under the other, 20 high unless [heights] says otherwise.
List<PhotoLine> page(
  List<String> lines, {
  Map<int, double> heights = const {},
}) {
  var top = 0.0;
  return [
    for (final (i, text) in lines.indexed)
      (
        text: text,
        box: Rect.fromLTWH(
          0,
          (top += 60) - 60,
          text.length * 10,
          heights[i] ?? 20,
        ),
      ),
  ];
}

LabelMedicine one(List<String> lines) => readLabel(page(lines)).single;

void main() {
  test('a pharmacy bottle', () {
    final medicine = one([
      'KIRA ROAD PHARMACY  Tel 0414 000 000',
      'Patient: Joseph Kato   12/09/2026',
      'METFORMIN HCL 500MG TABLET',
      'TAKE 1 TABLET BY MOUTH',
      'TWICE DAILY WITH FOOD',
      'Qty: 60   Refills: 2',
      'Dr. Amara Osei',
    ]);
    expect(medicine.name, 'Metformin HCL');
    expect(medicine.strength, '500 mg');
    expect(medicine.dosage, '1 tablet, with food');
    expect(medicine.times, ['08:00', '20:00']);
  });

  test('directions above the name', () {
    final medicine = one([
      'Take one capsule every 8 hours',
      'Amoxicillin 250 mg capsules',
    ]);
    expect(medicine.label, 'Amoxicillin 250 mg');
    expect(medicine.dosage, 'one capsule');
    expect(medicine.times, ['06:00', '14:00', '22:00']);
  });

  test('a French box with brand, ingredient and pack size', () {
    final medicines = readLabel(
      page([
        'Doliprane 1000 mg',
        'Paracétamol',
        'Chaque comprimé contient 1000 mg de paracétamol',
        '8 comprimés',
        'Tenir hors de la portée des enfants',
      ]),
    );
    expect(medicines.single.label, 'Doliprane 1000 mg');
    expect(medicines.single.dosage, '', reason: '8 is the size of the pack');
    expect(medicines.single.times, isNull);
  });

  test('a prescription with several medicines keeps directions apart', () {
    final medicines = readLabel(
      page([
        'Dr. Lena Fischer, Northgate Health',
        'Rx',
        '1. Amoxicillin 500 mg caps',
        '1 cap TDS for 7 days',
        '2) Tab Amlodipine 5mg OD',
        '3. Atorvastatin 20 mg',
        '1 tab at bedtime',
        'Signature',
      ]),
    );
    expect(medicines.map((m) => m.label), [
      'Amoxicillin 500 mg',
      'Amlodipine 5 mg',
      'Atorvastatin 20 mg',
    ]);
    expect(medicines.map((m) => m.dosage), ['1 capsule', '', '1 tablet']);
    expect(medicines.map((m) => m.times), [
      ['08:00', '14:00', '20:00'],
      ['08:00'],
      ['22:00'],
    ]);
  });

  test('a French prescription', () {
    final medicines = readLabel(
      page([
        'Ordonnance   Casablanca, le 12/09/2026',
        'Augmentin 1 g/125 mg',
        '1 sachet matin et soir pendant les repas, 7 jours',
        'Doliprane 500 mg cp',
        '1 comprimé 3 fois par jour',
      ]),
    );
    expect(medicines.map((m) => m.label), [
      'Augmentin 1 g/125 mg',
      'Doliprane 500 mg',
    ]);
    expect(medicines[0].dosage, '1 sachet, pendant les repas');
    expect(medicines[0].times, ['08:00', '20:00']);
    expect(medicines[1].times, ['08:00', '14:00', '20:00']);
  });

  test('strength on the line under the name, or beside it', () {
    expect(one(['LIPITOR', '20 mg']).label, 'Lipitor 20 mg');
    expect(
      readLabel([
        (text: '20 mg', box: const Rect.fromLTWH(300, 2, 80, 22)),
        (text: 'Lipitor', box: const Rect.fromLTWH(0, 0, 200, 26)),
      ]).single.label,
      'Lipitor 20 mg',
    );
  });

  test('strengths in every notation', () {
    for (final (text, strength) in [
      ('Amoxil 250MG/5ML', '250 mg/5 ml'),
      ('Septrin 800/160 mg', '800/160 mg'),
      ('Levothyroxine 0,05 mg', '0,05 mg'),
      ('Levothyroxine 50µg', '50 µg'),
      ('Hydrocortisone cream 1% 30 g', '1%'),
      ('Vitamin D3 1000 IU', '1000 IU'),
      ('Glucophage 1 g', '1 g'),
    ]) {
      expect(one([text]).strength, strength, reason: text);
    }
    expect(one(['Vitamin D3 1000 IU']).name, 'Vitamin D3');
    expect(one(['Hydrocortisone cream 1%']).name, 'Hydrocortisone');
  });

  test('how often, in words, Latin and patterns', () {
    for (final (text, times) in [
      ('once daily', ['08:00']),
      ('1 tablet daily', ['08:00']),
      ('two times a day', ['08:00', '20:00']),
      ('2x/day', ['08:00', '20:00']),
      ('b.i.d.', ['08:00', '20:00']),
      ('QID', ['08:00', '12:00', '16:00', '20:00']),
      ('q12h', ['08:00', '20:00']),
      ('toutes les 6 heures', ['00:00', '06:00', '12:00', '18:00']),
      ('3 fois/jour', ['08:00', '14:00', '20:00']),
      ('1-0-1', ['08:00', '20:00']),
      ('1 - 1 - 1', ['08:00', '13:00', '20:00']),
      ('0-0-0-1', ['22:00']),
      ('once daily in the evening', ['20:00']),
      ('au coucher', ['22:00']),
      ('for 7 days', null),
      ('12-09-2026', null),
    ]) {
      expect(one(['Zestril 10 mg', text]).times, times, reason: text);
    }
  });

  test('never turns a weekly medicine into a daily one', () {
    for (final text in [
      '1 tablet once a week',
      'Take 4 tablets weekly',
      'once weekly on Monday',
      '1 comprimé par semaine',
      'every other day',
      'un jour sur deux',
      'every 3 days',
    ]) {
      final medicine = one(['Methotrexate 2.5 mg', text]);
      expect(medicine.notDaily, isTrue, reason: text);
      expect(medicine.times, isNull, reason: text);
    }
    for (final text in [
      'twice daily for a week',
      '3 fois par jour, 1 semaine',
    ]) {
      expect(one(['Zestril 10 mg', text]).notDaily, isFalse, reason: text);
    }
  });

  test('as needed has no times', () {
    final medicine = one([
      'Paracetamol 500 mg',
      'Take 2 tablets every 6 hours as needed',
    ]);
    expect(medicine.asNeeded, isTrue);
    expect(medicine.times, isNull);
    expect(medicine.dosage, '2 tablets');
  });

  test('without a strength, the largest text is the name', () {
    final medicine = readLabel(
      page(
        ['Laboratoires Sothema', 'ASPEGIC', 'Lot 22431 EXP 09/2027'],
        heights: {1: 50},
      ),
    ).single;
    expect((medicine.name, medicine.strength), ('Aspegic', ''));
  });

  test('finds nothing where there is nothing', () {
    expect(readLabel(const []), isEmpty);
    expect(readLabel(page(['12345 678', '09/2027'])), isEmpty);
    expect(readLabel(page(['Take 5 ml twice daily'])), isEmpty);
  });
}
