/// Typed reads from a decoded JSON row.
///
/// JSON has no date or decimal type, so timestamps arrive as ISO-8601 strings
/// and Django decimals usually arrive as numeric strings. Integer primary keys
/// arrive as `int`. The models want `DateTime`, `num` and `String`.
///
/// A missing required value or an unreadable one throws a [FormatException]
/// naming the column. The value itself is left out because it may be PHI.
library;

String readId(Map<String, dynamic> row, String column) =>
    readIdOrNull(row, column) ?? _missing(column);

String? readIdOrNull(Map<String, dynamic> row, String column) =>
    switch (row[column]) {
      null => null,
      final String value => value,
      final int value => value.toString(),
      _ => _unreadable(column, 'an id'),
    };

DateTime readDateTime(Map<String, dynamic> row, String column) =>
    readDateTimeOrNull(row, column) ?? _missing(column);

DateTime? readDateTimeOrNull(Map<String, dynamic> row, String column) =>
    switch (row[column]) {
      null => null,
      final DateTime value => value,
      final String value =>
        DateTime.tryParse(value) ?? _unreadable(column, 'an ISO-8601 date'),
      _ => _unreadable(column, 'an ISO-8601 date'),
    };

num readNum(Map<String, dynamic> row, String column) =>
    readNumOrNull(row, column) ?? _missing(column);

num? readNumOrNull(Map<String, dynamic> row, String column) =>
    switch (row[column]) {
      null => null,
      final num value => value,
      final String value =>
        num.tryParse(value) ?? _unreadable(column, 'a number'),
      _ => _unreadable(column, 'a number'),
    };

Never _missing(String column) =>
    throw FormatException('$column: missing required value');

Never _unreadable(String column, String expected) =>
    throw FormatException('$column: expected $expected');
