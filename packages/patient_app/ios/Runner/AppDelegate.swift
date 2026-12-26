import Flutter
import UIKit
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Shows notifications while the app is open, and reports taps on them.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    // Asks the server about open orders and visits. Has to be registered before this
    // method returns. The name is also in Info.plist and device_alerts.dart.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.docme.patientApp.orders",
      earliestBeginInSeconds: 15 * 60
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    PhotoText.register(with: engineBridge.applicationRegistrar.messenger())
  }
}
