import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// Runs from launch on, with or without a screen, because iOS can start the
  /// app in the background to receive notes. The screen uses this same engine:
  /// a second one would have its own copy of the notes.
  let engine = FlutterEngine(name: "main")

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    keepNotesOutOfCloudBackup()
    BleClient.shared.restoreIfEnabled()
    engine.run()
    GeneratedPluginRegistrant.register(with: engine)
    BleClient.shared.attach(messenger: engine.binaryMessenger)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Notes must not be stored in the cloud, and iCloud Backup would do that.
  private func keepNotesOutOfCloudBackup() {
    do {
      var folder = try FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try folder.setResourceValues(values)
    } catch {
      NSLog("Could not exclude notes from backups: \(error)")
    }
  }
}
