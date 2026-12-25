import 'dart:math' as math;

import 'photo_reader.dart';

/// A medicine as printed on a label or prescription. Only what was found: text
/// recognition makes mistakes, so the user checks it before it is used.
class LabelMedicine {
  const LabelMedicine({
    required this.name,
    this.strength = '',
    this.dosage = '',
    this.times,
    this.asNeeded = false,
    this.notDaily = false,
  });

  final String name;

  /// "500 mg", or empty.
  final String strength;

  /// "1 tablet, with food", or empty.
  final String dosage;

  /// `HH:MM`, earliest first. The number of doses comes from the label and the
  /// hours are a suggestion. Null when the label does not say.
  final List<String>? times;

  final bool asNeeded;

  /// Taken once a week or month, or every other day.
  final bool notDaily;

  String get label => strength.isEmpty ? name : '$name $strength';
}

/// The medicines on a label, box or prescription, in English or French.
///
/// A medicine is recognised by its strength. Only when there is none at all is
/// the largest text taken as the name; such a result has no strength.
List<LabelMedicine> readLabel(List<PhotoLine> lines) {
  final rows = photoRows(lines);
  final found = <({int row, String name, String strength, String rest})>[];
  for (final (i, row) in rows.indexed) {
    if (_aboutIngredients.hasMatch(row.text)) continue;
    final match = _strengthIn(row.text);
    if (match == null) continue;
    final rest = row.text.substring(match.end);
    // "Metformin 500 mg", or the name on the line above, or "500 mg Metformin".
    final before = row.text.substring(0, match.start);
    final name =
        _nameIn(before) ??
        (_hasWords.hasMatch(before)
            ? null
            : (i > 0 && _strengthIn(rows[i - 1].text) == null
                      ? _nameIn(rows[i - 1].text)
                      : null) ??
                  _nameIn(rest));
    if (name == null) continue;
    final strength = _tidyStrength(match[0]!);
    // The same medicine is often on a box more than once.
    if (found.any(
      (f) =>
          f.strength == strength &&
          (_contains(f.name, name) || _contains(name, f.name)),
    )) {
      continue;
    }
    found.add((row: i, name: name, strength: strength, rest: rest));
  }

  final all = rows.map((r) => r.text).join(' ');
  if (found.isEmpty) {
    final named = [
      for (final row in rows)
        if (_nameIn(row.text) case final name?) (name: name, row: row),
    ];
    if (named.isEmpty) return const [];
    final largest = named.reduce((a, b) => b.row.height > a.row.height ? b : a);
    return [_withDirections(largest.name, '', all)];
  }
  if (found.length == 1) {
    // On a bottle the directions can come before the name.
    return [_withDirections(found.single.name, found.single.strength, all)];
  }
  return [
    for (final (i, f) in found.indexed)
      _withDirections(
        f.name,
        f.strength,
        [
          f.rest,
          for (
            var row = f.row + 1;
            row < (i + 1 < found.length ? found[i + 1].row : rows.length);
            row++
          )
            rows[row].text,
        ].join(' '),
      ),
  ];
}

typedef PhotoRow = ({String text, double height});

/// Text next to each other becomes one row, from top to bottom.
List<PhotoRow> photoRows(List<PhotoLine> lines) {
  final rows = <List<PhotoLine>>[];
  for (final line in [
    ...lines,
  ]..sort((a, b) => a.box.center.dy.compareTo(b.box.center.dy))) {
    final row = rows.lastOrNull;
    if (row != null &&
        line.box.center.dy < row.first.box.bottom &&
        row.first.box.center.dy > line.box.top &&
        row.every(
          (l) =>
              l.box.right <= line.box.left + line.box.height ||
              line.box.right <= l.box.left + line.box.height,
        )) {
      row.add(line);
    } else {
      rows.add([line]);
    }
  }
  return [
    for (final row in rows)
      (
        text: (row..sort((a, b) => a.box.left.compareTo(b.box.left)))
            .map((l) => l.text.trim())
            .join(' '),
        height: row.map((l) => l.box.height).reduce(math.max),
      ),
  ];
}

RegExp _words(String pattern) => RegExp(
  // \b does not know accented letters.
  '(?<![a-zà-ÿ])(?:$pattern)(?![a-zà-ÿ])',
  caseSensitive: false,
);

const _number = r'\d+(?:[.,]\d+)?';
final _strength = RegExp(
  '(?<![\\d.,/])$_number(?:\\s*/\\s*$_number)?\\s*(mg|mcg|µg|μg|ug|g|iu|ui|%)'
  '(?:\\s*/\\s*(?:$_number\\s*)?(?:mg|mcg|µg|ml|g|h|dose)(?![a-z]))?'
  '(?![a-zà-ÿ])',
  caseSensitive: false,
);

RegExpMatch? _strengthIn(String text) {
  for (final match in _strength.allMatches(text)) {
    // "Cream 30 g" is the size of the tube.
    final size = double.tryParse(
      RegExp(_number).stringMatch(match[0]!)!.replaceAll(',', '.'),
    );
    if (match[1]!.toLowerCase() == 'g' && (size ?? 0) > 5) continue;
    return match;
  }
  return null;
}

/// "250MG/5ML" becomes "250 mg/5 ml".
String _tidyStrength(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAll('μ', 'µ')
    .replaceAllMapped(RegExp('(\\d)([a-zµ%])'), (m) {
      return m[2] == '%' ? '${m[1]}%' : '${m[1]} ${m[2]}';
    })
    .replaceAll(RegExp(r'\b(?:iu|ui)\b'), 'IU');

final _aboutIngredients = _words(
  'each|contains?|chaque|contient|contenant|excipients?|composition',
);
final _hasWords = RegExp('[a-zà-ÿ]{3}', caseSensitive: false);

/// Text that is on labels and prescriptions but is no medicine.
final _notAName = _words(
  r'dr|doctors?|docteur|dentist|physician|pharmac\w*|clini\w*|hospital|'
  r'h[ôo]pital|centre|center|cabinet|laboratoires?|laborator\w*|patient|name|'
  r'nom|pr[ée]nom|date|born|n[ée]e?|age|[âa]ge|sex|address|adresse|street|'
  r'road|rue|avenue|t[ée]l\w*|phone|fax|email|refills?|qty|quantity|quantit[ée]|'
  r'lot|batch|exp|expiry|mfg|keep|store|children|tenir|conserver|enfants|'
  r'warning|caution|only|prescri\w*|ordonnance|signature|total|price|prix|ppv|'
  r'take|give|apply|inject|inhale|use|swallow|dissolve|prendre|prenez|avaler|'
  r'appliquer|utiliser|daily|times?|day|days|jours?|fois|week|weeks|semaines?|'
  r'month|mois|weight|poids|dispense[dr]?|dose|maximum|max',
);
final _around = RegExp(
  r'^(?:rx|r/|℞|\d{1,2}\s*[.)\]:-]|[^a-zà-ÿ0-9])+|[^a-zà-ÿ0-9)]+$',
  caseSensitive: false,
);
final _form = _words(
  r'tablets?|tabs?|capsules?|caps?|pills?|syrup|suspension|solution|injection|'
  r'inj|cream|ointment|gel|drops?|sachets?|oral|film[- ]coated|comprim[ée]s?|'
  r'cp|cps|g[ée]lules?|sirop|cr[èe]me|pommade|gouttes?|injectable|buvable|'
  r'effervescents?|pellicul[ée]s?|s[ée]cables?|de|en|et|for|of|and',
);

/// The name of a medicine in [text], or null when it holds something else.
String? _nameIn(String text) {
  if (_notAName.hasMatch(text)) return null;
  final name = text
      .replaceAll(_around, '')
      .replaceAll(RegExp('^(?:${_form.pattern})', caseSensitive: false), '')
      .replaceAll(
        RegExp('(?:\\s*(?:${_form.pattern}))+\$', caseSensitive: false),
        '',
      )
      .replaceAll(_around, '')
      .replaceAll(RegExp(r'\s+'), ' ');
  if (!_hasWords.hasMatch(name) || name.length > 60) return null;
  if (name != name.toUpperCase()) return name;
  // "METFORMIN HCL" becomes "Metformin HCL".
  return [
    for (final word in name.split(' '))
      word.length <= 3 ? word : word[0] + word.substring(1).toLowerCase(),
  ].join(' ');
}

bool _contains(String a, String b) => a.toLowerCase().contains(b.toLowerCase());

LabelMedicine _withDirections(String name, String strength, String text) {
  final notDaily = _notEveryDay.hasMatch(text);
  final asNeeded = _asNeeded.hasMatch(text);
  return LabelMedicine(
    name: name,
    strength: strength,
    dosage: _dosageIn(text),
    times: notDaily || asNeeded ? null : _timesIn(text),
    asNeeded: asNeeded,
    notDaily: notDaily,
  );
}

final _notEveryDay = _words(
  r'weekly|fortnightly|monthly|hebdomadaire|every other day|alternate days?|'
  r'every (?:second|2nd|third|3rd|\d+|two|three) days|'
  r'(?<!for )(?:a|per|every|each|once|une|chaque|par|/)\s*'
  r'(?:week|month|semaine|mois)|un jour sur (?:deux|2)|'
  r'tous les (?:deux|trois|\d+) jours|toutes les semaines|'
  r'(?:on|every|each|le|chaque) (?:mon|tues|wednes|thurs|fri|satur|sun)days?|'
  r'(?:le|chaque) (?:lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)',
);
final _asNeeded = _words(
  r'as needed|if needed|when needed|when required|as required|if required|'
  r'p\.?r\.?n|si besoin|si n[ée]cessaire|en cas de',
);

const _counts = {
  'once': 1, 'one': 1, '1': 1, 'une': 1, 'un': 1, //
  'twice': 2, 'two': 2, '2': 2, 'deux': 2,
  'thrice': 3, 'three': 3, '3': 3, 'trois': 3,
  'four': 4, '4': 4, 'quatre': 4,
};
const _timesFor = {
  1: ['08:00'],
  2: ['08:00', '20:00'],
  3: ['08:00', '14:00', '20:00'],
  4: ['08:00', '12:00', '16:00', '20:00'],
};
const _everyHours = {
  4: ['02:00', '06:00', '10:00', '14:00', '18:00', '22:00'],
  6: ['00:00', '06:00', '12:00', '18:00'],
  8: ['06:00', '14:00', '22:00'],
  12: ['08:00', '20:00'],
  24: ['08:00'],
};

const _countWords =
    '(once|twice|thrice|(?:one|two|three|four|une|deux|trois|quatre|[1-4])'
    r'\s*(?:x|times?|fois))';
final _perDay = RegExp(
  '(?<![a-zà-ÿ\\d])$_countWords\\s*'
  r'(?:(?:a|per|every|each|par|/)\s*)?(?:day|daily|jour|d|j)(?![a-zà-ÿ])',
  caseSensitive: false,
);
final _latin = _words(
  r'(od|qd|o\.d\.?|bd|bid|b\.i\.d\.?|tds|tid|t\.i\.d\.?|qds|qid|q\.i\.d\.?)',
);
final _hourly = RegExp(
  r'(?<![a-zà-ÿ])(?:every|each|q\.?|toutes les)\s*(\d{1,2})\s*'
  r'(?:-?\s*(?:hours?|hrs?|hourly|heures?|h))(?![a-zà-ÿ])',
  caseSensitive: false,
);

/// "1-0-1": morning, noon, evening and optionally bedtime.
final _pattern = RegExp(
  r'(?<![\d/.-])([0-3])\s?[-–+]\s?([0-3])\s?[-–+]\s?([0-3])'
  r'(?:\s?[-–+]\s?([0-3]))?(?![\d/.-])',
);
const _patternTimes = ['08:00', '13:00', '20:00', '22:00'];
final _moments = {
  '08:00': _words('morning|breakfast|matin|petit[- ]d[ée]jeuner'),
  '13:00': _words(r'noon|midday|lunch(?:time)?|midi'),
  '20:00': _words('evening|dinner|supper|soir|d[îi]ner'),
  '22:00': _words(r'bedtime|night|h\.?s|coucher'),
};
final _daily = _words('daily|every day|each day|par jour|chaque jour');

List<String>? _timesIn(String text) {
  if (_pattern.firstMatch(text) case final match?) {
    final times = [
      for (final (i, time) in _patternTimes.indexed)
        if ((match[i + 1] ?? '0') != '0') time,
    ];
    if (times.isNotEmpty) return times;
  }
  if (_hourly.firstMatch(text) case final match?) {
    return _everyHours[int.parse(match[1]!)];
  }
  final count = _countIn(text);
  final moments = [
    for (final MapEntry(key: time, value: word) in _moments.entries)
      if (word.hasMatch(text)) time,
  ];
  if (moments.isNotEmpty && (count == null || count == moments.length)) {
    return moments;
  }
  return _timesFor[count ?? (_daily.hasMatch(text) ? 1 : 0)];
}

int? _countIn(String text) {
  if (_perDay.firstMatch(text) case final match?) {
    return _counts[match[1]!.toLowerCase().split(
      RegExp(r'\s|x|times?|fois'),
    )[0]];
  }
  final latin = _latin.firstMatch(text)?[1]!.toLowerCase().replaceAll('.', '');
  return switch (latin) {
    'od' || 'qd' => 1,
    'bd' || 'bid' => 2,
    'tds' || 'tid' => 3,
    'qds' || 'qid' => 4,
    _ => null,
  };
}

const _amountPattern =
    r'(\d+(?:[.,/]\d+)?|½|one|two|three|half an?|half|une?|deux|trois|demi)\s*'
    r'(tablets?|tabs?|capsules?|caps?|pills?|puffs?|drops?|ml|units?|sachets?|'
    r'comprim[ée]s?|cps?|g[ée]lules?|gouttes?|bouff[ée]es?|unit[ée]s?)'
    r'(?:\(s\))?(?![a-zà-ÿ])';
final _amountAfterVerb = RegExp(
  '(?<![a-zà-ÿ])(?:take|give|use|inject|inhale|swallow|instil|prendre|prenez|'
  'sig)[^a-z\\d]*$_amountPattern',
  caseSensitive: false,
);
final _amount = RegExp(
  '(?<![\\da-zà-ÿ.,/])$_amountPattern',
  caseSensitive: false,
);
final _food = _words(
  r'(?:with|after|before) (?:food|meals?|eating|breakfast|lunch|dinner)|'
  r'on an empty stomach|(?:pendant|apr[èe]s|avant|au cours d)(?:e?s?) '
  r'(?:les |le )?repas|[àa] jeun',
);

/// "1 tablet, with food".
String _dosageIn(String text) {
  final match =
      _amountAfterVerb.firstMatch(text) ??
      // "1 tablet twice daily", but not "30 tablets", the size of the pack.
      _amount.allMatches(text).where((m) {
        final after = text.substring(m.end, math.min(text.length, m.end + 40));
        return (double.tryParse(m[1]!.replaceAll(',', '.')) ?? 1) <= 10 &&
            (_timesIn(after) != null || _asNeeded.hasMatch(after));
      }).firstOrNull;
  return [
    if (match != null)
      '${match[1]!.toLowerCase()} ${_unit(match[2]!.toLowerCase())}',
    ?_food.stringMatch(text)?.toLowerCase(),
  ].join(', ');
}

String _unit(String unit) => switch (unit) {
  'tab' => 'tablet',
  'tabs' => 'tablets',
  'cap' => 'capsule',
  'caps' => 'capsules',
  'cp' => 'comprimé',
  'cps' => 'comprimés',
  _ => unit,
};
