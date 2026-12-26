/// What Google or Microsoft put in the address when they send the doctor back.
/// [code] is null when access was refused.
typedef ConnectionAnswer = ({String state, String? code});

/// Null when [address] is an ordinary visit.
ConnectionAnswer? connectionAnswer(Uri address) {
  final query = address.queryParameters;
  final state = query['state'] ?? '';
  final code = query['code'] ?? '';
  if (state.isNotEmpty && code.isNotEmpty) return (state: state, code: code);
  return query.containsKey('error') ? (state: state, code: null) : null;
}
