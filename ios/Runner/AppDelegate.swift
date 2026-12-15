import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    // Localized application identity channel. iOS does not support changing
    // the launcher / display name at runtime; CFBundleDisplayName is localized
    // via InfoPlist.strings (Base.lproj + ar.lproj) at install time based on
    // the device language. This channel is registered as a no-op so the Flutter
    // side never sees an unhandled platform exception when it requests a
    // launcher name change. Renaming on iOS requires the user to change the
    // device language or reinstall the app.
    let channel = FlutterMethodChannel(
      name: "inoov.app.yallanews/app_identity",
      binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { (call, result) in
      if call.method == "setLauncherName" {
        result(nil) // No-op: runtime launcher renaming unsupported on iOS.
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
