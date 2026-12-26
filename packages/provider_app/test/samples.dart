import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_server.dart';
import 'office_samples.dart';

/// Days from [officeNow], a Tuesday, in local time.
DateTime day(int days, [int hour = 0, int minute = 0]) => DateTime(
  officeNow.year,
  officeNow.month,
  officeNow.day + days,
  hour,
  minute,
);

String iso(DateTime instant) => instant.toUtc().toIso8601String();

/// Answers for visits as the server does, as far as the app can tell.
class VisitServer extends OfficeServer {
  VisitServer() {
    on('GET /api/provider/appointments/', (request) {
      final query = request.url.queryParameters;
      // Requests that have passed are left out.
      final from =
          DateTime.tryParse(query['from'] ?? '') ??
          (query['status'] == 'requested' ? officeNow : null);
      final to = DateTime.tryParse(query['to'] ?? '');
      return {
        'results': [
          for (final visit in visits)
            if (query['status'] == null || visit['status'] == query['status'])
              if (_starts(visit) case final starts
                  when !(from != null && starts.isBefore(from)) &&
                      !(to != null && !starts.isBefore(to)))
                visit,
        ],
      };
    });
    on('GET /api/provider/calendars/busy/', (_) => {'results': busy});
  }

  final List<Map<String, Object?>> visits = [];
  List<Object?> busy = [];
  List<DateTime> openTimes = [];

  static DateTime _starts(Map<String, Object?> visit) =>
      DateTime.parse(visit['starts_at']! as String);

  /// Adds a visit with its actions.
  void add(
    String id, {
    required DateTime at,
    String status = 'requested',
    String patient = 'Ann Example',
    String phone = '+212 600-000 001',
    String mode = 'in_person',
    String address = '',
    String reason = 'Chest pain\nHow long: A few days',
    String service = 'Consultation',
    int minutes = 30,
    bool overlaps = false,
    String cancelledBy = '',
    String note = '',
  }) {
    final visit = <String, Object?>{
      'id': id,
      'status': status,
      'visit_mode': mode,
      'patient_name': patient,
      'patient_phone': phone,
      'reason': reason,
      'address': address,
      'service_id': 's1',
      'service_name': service,
      'starts_at': iso(at),
      'ends_at': iso(at.add(Duration(minutes: minutes))),
      'price': '60.00',
      'currency': 'USD',
      'created_at': iso(day(-1, 9)),
      'cancelled_by': cancelledBy,
      'clinic_note': note,
      'overlaps_calendar': overlaps,
    };
    visits.add(visit);
    final path = '/api/provider/appointments/$id';
    void action(String name, void Function(Map<String, Object?> body) change) =>
        on('POST $path/$name/', (request) {
          change(request.body.isEmpty ? const {} : bodyOf(request));
          return visit;
        });
    action('confirm', (_) => visit['status'] = 'confirmed');
    action('complete', (_) => visit['status'] = 'completed');
    action('no-show', (_) => visit['status'] = 'no_show');
    action('cancel', (body) {
      visit['status'] = 'cancelled';
      visit['cancelled_by'] = 'clinic';
      visit['clinic_note'] = body['note'];
      visit['patient_phone'] = '';
    });
    action('reschedule', (body) {
      final start = DateTime.parse(body['starts_at']! as String);
      visit['status'] = 'confirmed';
      visit['starts_at'] = iso(start);
      visit['ends_at'] = iso(start.add(Duration(minutes: minutes)));
      visit['clinic_note'] = body['note'];
    });
    on(
      'GET $path/open-times/',
      (_) => {
        'results': [for (final time in openTimes) iso(time)],
      },
    );
  }

  void addBusy(DateTime from, DateTime to) =>
      busy.add({'starts_at': iso(from), 'ends_at': iso(to)});
}

/// The time format puts a narrow no-break space before AM and PM.
String clock(String text) =>
    text.replaceAllMapped(RegExp(' (AM|PM)'), (match) => '\u202f${match[1]}');

/// What the device says its time zone is.
void setDeviceZone(WidgetTester tester, String zone) {
  const channel = MethodChannel('flutter_timezone');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => zone);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

/// Calls to the browser itself: its title and the clipboard.
List<MethodCall> watchPlatform(WidgetTester tester) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    calls.add(call);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

Never refuse(int status, String detail) => throw Refusal(status, detail);

Finder button(String label) => find.byWidgetPredicate(
  (widget) => widget is DocMeButton && widget.label == label,
);

Finder dayButton(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is Pressable && (widget.semanticLabel?.startsWith(label) ?? false),
);

/// A week with something of every kind.
void setUpFullOffice(VisitServer server) {
  server.listing['is_listed'] = false;
  server.add(
    'r1',
    at: day(1, 10),
    patient: 'Ann Example-With-A-Very-Long-Family-Name',
    overlaps: true,
    reason: 'Chest pain, Palpitations\n${'It hurts on the stairs. ' * 12}',
  );
  server.add(
    'r2',
    at: day(2, 9),
    patient: 'Ben Sample',
    mode: 'home_visit',
    phone: '',
    address: '2 Sample Road, third floor, door on the left, Casablanca',
  );
  server.add(
    'v1',
    at: day(0, 14),
    status: 'confirmed',
    patient: 'Cy Placeholder',
  );
  server.add('v2', at: day(0, 9), status: 'completed', minutes: 15);
  server.add('v3', at: day(0, 9, 15), status: 'no_show', minutes: 15);
  server.add('v4', at: day(3, 11), status: 'cancelled', cancelledBy: 'patient');
  server.add('v5', at: day(3, 11), status: 'confirmed', mode: 'video');
  server.add('v6', at: day(4, 23, 30), status: 'confirmed', minutes: 60);
  server.addBusy(day(0, 16), day(0, 18));
  server.addBusy(day(2), day(3));
  server.openTimes = [
    for (var i = 1; i < 20; i++)
      for (var hour = 9; hour < 17; hour++) day(i, hour),
  ];
}

/// Taps the first [target], which the page may build only once it is scrolled
/// there.
Future<void> scrollToAndTap(WidgetTester tester, Finder target) async {
  final page = tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(DocMePage),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;
  while (target.evaluate().isEmpty && page.extentAfter > 0) {
    page.jumpTo((page.pixels + 200).clamp(0, page.maxScrollExtent));
    await tester.pumpAndSettle();
  }
  await tapOn(tester, target.first);
}
