import 'package:flutter_test/flutter_test.dart';
import 'package:patient_app/data/problems.dart';

void main() {
  test('every specialty has something to tap', () {
    expect(problemsFor('cardiology'), contains('Chest pain'));
    expect(problemsFor('dental'), contains('Toothache'));
    expect(problemsFor('dental'), isNot(contains('Chest pain')));
    for (final unknown in ['podiatry', '', null]) {
      expect(problemsFor(unknown), ['Check-up', 'Follow-up visit']);
    }
  });

  test('describes the problem on lines of their own', () {
    expect(
      describeProblem(
        picked: ['Chest pain', 'Palpitations'],
        words: ' Worse on stairs ',
        duration: 'A few days',
      ),
      'Chest pain, Palpitations\nWorse on stairs\nHow long: A few days',
    );
    expect(describeProblem(picked: ['Fever'], words: ''), 'Fever');
    expect(describeProblem(picked: [], words: 'Tired'), 'Tired');
  });

  test('how long alone is not a problem', () {
    expect(
      describeProblem(picked: [], words: ' \n', duration: 'A few days'),
      isEmpty,
    );
  });

  test('the longest answer is one the server takes', () {
    for (final slug in [
      'cardiology',
      'dermatology',
      'paediatrics',
      'dental',
      'ophthalmology',
      'neurology',
    ]) {
      final longest = describeProblem(
        picked: problemsFor(slug),
        words: 'x' * 700,
        duration: problemDurations.last,
      );
      expect(longest.length, lessThanOrEqualTo(1000), reason: slug);
    }
  });
}
