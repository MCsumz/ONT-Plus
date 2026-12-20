import UIKit
import Flutter
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// Background time asked for by the app (lib/core/utils/background_time.dart).
  private var backgroundTasks = Set<UIBackgroundTaskIdentifier>()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    registerBackgroundTime()
    // Required by flutter_local_notifications so foreground notifications
    // are displayed instead of being silently dropped (#312).
    // FlutterAppDelegate already conforms to UNUserNotificationCenterDelegate,
    // so the direct assignment type-checks at compile time. The previous
    // shape used `self as? UNUserNotificationCenterDelegate`, which would
    // silently resolve to nil (and drop foreground notifications) if a
    // future Flutter / plugin reorganisation ever lost the conformance.
    // With the unconditional assignment, that scenario surfaces as a
    // compile error instead.
    UNUserNotificationCenter.current().delegate = self
    // Exclude the documents folder from iCloud backup.
    try! setExcludeFromiCloudBackup(isExcluded: true)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func registerBackgroundTime() {
    guard let registrar = self.registrar(forPlugin: "OntPlusBackgroundTime") else { return }
    let channel = FlutterMethodChannel(
      name: "ont_plus/background_time",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "begin":
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "Home sync") { [weak self] in
          self?.endBackgroundTime(task)
        }
        if task == .invalid { return result(nil) }
        self.backgroundTasks.insert(task)
        result(task.rawValue)
      case "end":
        if let raw = call.arguments as? Int {
          self.endBackgroundTime(UIBackgroundTaskIdentifier(rawValue: raw))
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Once per task: either the work finished or iOS ran out of patience.
  private func endBackgroundTime(_ task: UIBackgroundTaskIdentifier) {
    guard backgroundTasks.remove(task) != nil else { return }
    UIApplication.shared.endBackgroundTask(task)
  }
}

private func setExcludeFromiCloudBackup(isExcluded: Bool) throws {
    var fileOrDirectoryURL = try! FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = isExcluded
    try fileOrDirectoryURL.setResourceValues(values)
}
