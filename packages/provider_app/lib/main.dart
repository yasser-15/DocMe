import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/provider_app.dart';
import 'data/backend.dart';
import 'data/session_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final (prefs, _) = await (
    SharedPreferences.getInstance(),
    LiquidGlassWidgets.initialize(),
  ).wait;
  final backend = Backend(store: BrowserSessionStore(prefs));
  await backend.auth.restore();
  runApp(
    LiquidGlassWidgets.wrap(
      adaptiveQuality: true,
      respectSystemAccessibility: true,
      theme: buildDocMeGlassTheme(),
      child: ProviderApp(backend: backend, openedAt: Uri.base),
    ),
  );
}
