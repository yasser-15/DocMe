import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
import '../../data/sample_data.dart';

Future<void> showNotifications(BuildContext context, {required DateTime now}) {
  return showDocMeSheet(
    context,
    title: 'Notifications',
    builder: (context) {
      final appointment = SampleData.nextAppointment(now);
      final start = appointment.startsAt!;
      return ContentGroup(
        children: [
          const ContentTile(
            icon: CupertinoIcons.arrow_2_circlepath,
            accent: DocMeAccent.medication,
            title: 'Refill due in 3 days',
            subtitle: 'Metformin 500 mg, 6 tablets left',
          ),
          ContentTile(
            icon: CupertinoIcons.checkmark_seal_fill,
            accent: DocMeAccent.info,
            title: 'Appointment confirmed',
            subtitle:
                '${appointment.specialtyName}, ${formatDay(start)} at '
                '${formatTime(context, start)}',
          ),
          const ContentTile(
            icon: CupertinoIcons.doc_text_fill,
            accent: DocMeAccent.primary,
            title: 'Visit summary ready',
            subtitle: 'Dr. Amara Osei published notes from your last visit',
          ),
        ],
      );
    },
  );
}
