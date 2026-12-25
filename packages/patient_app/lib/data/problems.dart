/// What people often go to each specialty for, in the words they use themselves.
/// Never the name of an illness the app has worked out: DocMe passes on what
/// the patient says and suggests nothing.
const _bySpecialty = {
  'cardiology': [
    'Chest pain',
    'Palpitations',
    'High blood pressure',
    'Shortness of breath',
    'Swollen legs',
    'Dizziness or fainting',
  ],
  'dermatology': [
    'Rash',
    'Itching',
    'Acne',
    'A mole or spot that changed',
    'Hair loss',
    'Nail problem',
  ],
  'paediatrics': [
    'Fever',
    'Cough or cold',
    'Stomach pain',
    'Vomiting or diarrhoea',
    'Rash',
    'Eating or growth',
    'Vaccination',
  ],
  'dental': [
    'Toothache',
    'Bleeding gums',
    'Broken tooth',
    'Sensitive teeth',
    'Lost filling',
    'Cleaning',
  ],
  'ophthalmology': [
    'Blurred vision',
    'Red or sore eye',
    'Itchy or watery eyes',
    'Spots or flashes of light',
    'Glasses or contact lenses',
  ],
  'neurology': [
    'Headache or migraine',
    'Dizziness',
    'Numbness or tingling',
    'Seizure',
    'Memory problems',
    'Shaking',
  ],
};

/// A specialty without a list of its own still has the last two, and the
/// patient can always write their own words.
List<String> problemsFor(String? specialtySlug) => [
  ...?_bySpecialty[specialtySlug],
  'Check-up',
  'Follow-up visit',
];

const problemDurations = [
  'Since today',
  'A few days',
  'A few weeks',
  'Months or longer',
];

/// What the clinic reads. Empty until the patient picked or wrote something.
String describeProblem({
  required Iterable<String> picked,
  required String words,
  String? duration,
}) {
  final problem = [
    if (picked.isNotEmpty) picked.join(', '),
    if (words.trim().isNotEmpty) words.trim(),
  ];
  if (problem.isEmpty) return '';
  return [...problem, if (duration != null) 'How long: $duration'].join('\n');
}
