import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../data/alerts.dart';
import '../../data/app_settings.dart';
import '../../data/phone_calendar.dart';
import 'alerts_tile.dart';
import 'calendar_tile.dart';
import 'home_address.dart';

/// App preferences. Every option here takes effect immediately.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.alerts, required this.calendar});

  final Alerts alerts;
  final PhoneCalendar calendar;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);

    Widget choice<T extends Enum>(
      List<T> values,
      T selected,
      String Function(T) label,
      ValueChanged<T> onSelected,
    ) => ChoiceChips(
      options: values.map(label).toList(),
      selected: label(selected),
      onSelected: (chosen) =>
          onSelected(values.firstWhere((v) => label(v) == chosen)),
    );

    return DetailPage(
      title: 'Settings',
      children: [
        const SectionHeader('Notifications'),
        AlertsTile(alerts: alerts),
        const SectionHeader('Calendar'),
        CalendarTile(calendar: calendar),
        const SectionHeader('Appearance'),
        choice(
          Appearance.values,
          settings.appearance,
          (v) => v.label,
          (v) => settings.appearance = v,
        ),
        const SectionHeader('Time format'),
        choice(
          ClockStyle.values,
          settings.clockStyle,
          (v) => v.label,
          (v) => settings.clockStyle = v,
        ),
        const SectionHeader('Distance'),
        choice(
          DistanceUnit.values,
          settings.distanceUnit,
          (v) => v.label,
          (v) => settings.distanceUnit = v,
        ),
        const SectionHeader('Home visits'),
        ContentGroup(
          children: [
            ContentTile(
              icon: CupertinoIcons.house_fill,
              accent: DocMeAccent.primary,
              title: 'Home address',
              subtitle: settings.homeAddress.isEmpty
                  ? 'Not set'
                  : settings.homeAddress,
              onTap: () => editHomeAddress(context),
            ),
          ],
        ),
      ],
    );
  }
}
