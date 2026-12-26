import 'dart:js_interop';

@JS('window.history')
external _History get _history;

@JS('window.location')
external _Location get _location;

@JS('Intl.DateTimeFormat')
external _TimeFormat _timeFormat(JSArray<JSString> locales, _Options options);

extension type _History._(JSObject _) implements JSObject {
  external JSAny? get state;
  external void replaceState(JSAny? state, String unused, String url);
}

extension type _Location._(JSObject _) implements JSObject {
  external String get pathname;
  external String get hash;
}

extension type _Options._(JSObject _) implements JSObject {
  external factory _Options({String hour});
}

extension type _TimeFormat._(JSObject _) implements JSObject {
  external _Resolved resolvedOptions();
}

extension type _Resolved._(JSObject _) implements JSObject {
  external bool? get hour12;
}

/// Takes what follows `?` out of the address bar and the history, so that a
/// sign-in code is neither sent again nor left behind.
void forgetQuery() => _history.replaceState(
  _history.state,
  '',
  '${_location.pathname}${_location.hash}',
);

/// What the browser's language uses. Flutter does not ask on the web.
bool? uses24HourClock() {
  final hour12 = _timeFormat(
    <JSString>[].toJS,
    _Options(hour: 'numeric'),
  ).resolvedOptions().hour12;
  return hour12 == null ? null : !hour12;
}
