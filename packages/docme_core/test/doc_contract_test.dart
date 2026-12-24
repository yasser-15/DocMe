import 'package:docme_core/docme_core.dart';
import 'package:test/test.dart';

Medication _medication({String? brand, String? strength, String? form}) =>
    Medication(
      id: 'm1',
      genericName: 'Metformin',
      countryCode: 'GB',
      brandName: brand,
      strength: strength,
      form: form,
    );

void main() {
  group('Medication.label', () {
    test('is name, strength and form', () {
      expect(
        _medication(strength: '500mg', form: 'tablet').label,
        'Metformin 500mg tablet',
      );
      expect(_medication().label, 'Metformin');
      expect(_medication(strength: '', form: '').label, 'Metformin');
    });

    test('leads with the brand but always shows the generic name', () {
      expect(
        _medication(
          brand: 'Glucophage',
          strength: '500mg',
          form: 'tablet',
        ).label,
        'Glucophage Metformin 500mg tablet',
      );
      expect(_medication(brand: '').label, 'Metformin');
    });
  });
}
