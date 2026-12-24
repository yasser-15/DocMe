import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/patient_app.dart';

const _qualityKey = 'docme.glass_quality';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Independent of each other, so load together to reach the first frame sooner.
  // `initialize` pre-warms the shaders, which prevents a white first frame.
  final (prefs, _) = await (
    SharedPreferences.getInstance(),
    LiquidGlassWidgets.initialize(),
  ).wait;

  // Restore the previously settled quality tier. GlassAdaptiveScope runs a
  // ~3s warmup benchmark on first launch; without persistence that benchmark
  // repeats on every cold start and the user sees degraded glass each time.
  final initialQuality = GlassQuality.values
      .asNameMap()[prefs.getString(_qualityKey)];

  runApp(
    LiquidGlassWidgets.wrap(
      adaptiveQuality: true,
      respectSystemAccessibility: true,
      theme: buildDocMeGlassTheme(),
      adaptiveConfig: GlassAdaptiveScopeConfig(
        initialQuality: initialQuality,
        allowStepUp: true,
        onQualityChanged: (_, quality) =>
            prefs.setString(_qualityKey, quality.name),
      ),
      child: const PatientApp(),
    ),
  );
}
