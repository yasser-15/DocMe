/// The most the server takes.
const maxPhoneLength = 32;

/// The server's rule: digits, spaces and + ( ) - . with at least 6 digits.
bool isPhoneNumber(String text) =>
    RegExp(r'^[0-9 +().-]+$').hasMatch(text) &&
    RegExp('[0-9]').allMatches(text).length >= 6;
