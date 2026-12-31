import Foundation
import Observation
import UIKit
import UserNotifications

/// Push notifications from the Diffuse server: permission, the APNs device token, which
/// events to hear about, and what to do when one is tapped.
@MainActor
@Observable
final class PushNotifications {
    static let shared = PushNotifications()

    static let events = ["started", "finished", "failed"]

    /// The server sends to the development (sandbox) or production APNs host to match.
    /// Which one the app belongs to follows the profile it was signed with, not how it was
    /// built: a sideloaded release build signed for development is a sandbox app.
    static let environment: String = {
        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let profile = try? Data(contentsOf: url), let signed = pushEnvironment(inProfile: profile) {
            return signed
        }
        // No profile inside the app: it came from the App Store.
        #if DEBUG
        return "development"
        #else
        return "production"
        #endif
    }()

    /// The `aps-environment` entitlement in a provisioning profile (a signed wrapper around
    /// a property list).
    private static func pushEnvironment(inProfile data: Data) -> String? {
        guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
              start.lowerBound < end.upperBound,
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return nil }
        return entitlements["aps-environment"] as? String
    }

    private(set) var deviceToken: String?
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var registrationError: String?
    /// A tapped notification about a recording.
    struct Opened: Equatable {
        var recordingID: String
        var event: String
    }

    /// Set when a notification about a recording is tapped (see AppModel.openNotification).
    var opened: Opened?

    var isOn: Bool {
        didSet { defaults.set(isOn, forKey: Keys.on) }
    }

    /// Events the person wants (finished and failed by default).
    var chosenEvents: Set<String> {
        didSet { defaults.set(Array(chosenEvents).sorted(), forKey: Keys.events) }
    }

    private let defaults: UserDefaults
    private enum Keys { static let on = "PushOn", events = "PushEvents" }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Keys.on)
        chosenEvents = Set(defaults.stringArray(forKey: Keys.events) ?? ["finished", "failed"])
    }

    /// Called at launch: re-registers when the person had them on (tokens can change).
    func resume() async {
        await refreshAuthorization()
        if isOn && (authorization == .authorized || authorization == .provisional) {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func refreshAuthorization() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Asks for permission (the first time) and registers with APNs.
    func turnOn() async {
        registrationError = nil
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorization()
            guard granted else {
                isOn = false
                return
            }
            isOn = true
            UIApplication.shared.registerForRemoteNotifications()
        } catch {
            registrationError = error.localizedDescription
            isOn = false
        }
    }

    func turnOff() {
        isOn = false
    }

    // MARK: From the app delegate

    func didRegister(_ token: Data) {
        deviceToken = token.map { String(format: "%02x", $0) }.joined()
        registrationError = nil
    }

    func didFailToRegister(_ error: Error) {
        registrationError = error.localizedDescription
    }
}

/// Receives the APNs token and notification taps (SwiftUI apps have no delegate otherwise).
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// A download finished while the app wasn't running.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        MainActor.assumeIsolated { Downloader.backgroundCompletions[identifier] = completionHandler }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        MainActor.assumeIsolated { PushNotifications.shared.didRegister(deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        MainActor.assumeIsolated { PushNotifications.shared.didFailToRegister(error) }
    }

    /// Show recording notifications even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let id = info["recordingId"] as? String else { return }
        let event = info["event"] as? String ?? ""
        await MainActor.run { PushNotifications.shared.opened = .init(recordingID: id, event: event) }
    }
}
