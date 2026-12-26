import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

Uri callLink(Pharmacy pharmacy) => phoneLink(pharmacy.phone);

Uri phoneLink(String phone) =>
    Uri(scheme: 'tel', path: phone.replaceAll(RegExp('[^0-9+]'), ''));

/// Opens in the phone's own maps app.
Uri mapLink(Pharmacy pharmacy, TargetPlatform platform) {
  final place = '${pharmacy.latitude},${pharmacy.longitude}';
  final name = Uri.encodeComponent(
    pharmacy.name.replaceAll(RegExp('[()]'), ''),
  );
  return Uri.parse(
    platform == TargetPlatform.android
        ? 'geo:0,0?q=$place($name)'
        : 'https://maps.apple.com/?ll=$place&q=$name',
  );
}

Future<void> openLink(BuildContext context, Uri link) async {
  var opened = false;
  try {
    opened = await launchUrl(link, mode: LaunchMode.externalApplication);
  } on Exception {
    // No app for it, such as a tablet without a phone.
  }
  if (!opened && context.mounted) {
    await showNotAvailable(
      context,
      title: 'Couldn’t open this',
      message: 'No app on this device can open it.',
    );
  }
}
