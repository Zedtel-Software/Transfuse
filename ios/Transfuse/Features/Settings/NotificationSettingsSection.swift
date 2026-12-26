import SwiftUI
import UIKit

/// Settings › Transfuse Server › Notifications: recording alerts on this device.
struct NotificationSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var testing = false
    @State private var testResult: String?

    private var push: PushNotifications { model.push }
    private var server: ServerConnection { model.server }
    private var serverCanPush: Bool { server.status?.pushNotifications == true }

    private static let labels = ["started": "Recording Started", "finished": "Recording Finished", "failed": "Recording Failed"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Notifications", size: 10.5).padding(.top, 10)
            GroupCard {
                toggleRow("Recording Alerts", isOn: Binding { push.isOn } set: { on in
                    if on { Task { await push.turnOn() } } else { push.turnOff() }
                })
                if push.isOn {
                    ForEach(PushNotifications.events, id: \.self) { event in
                        toggleRow(Self.labels[event] ?? event, isOn: Binding { push.chosenEvents.contains(event) } set: { on in
                            if on { push.chosenEvents.insert(event) } else { push.chosenEvents.remove(event) }
                        })
                    }
                }
            }
            Text(footer).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
            if push.authorization == .denied {
                WideButton(title: "Open Settings", systemImage: "gear", prominent: false) {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            } else if push.isOn, serverCanPush, let token = push.deviceToken {
                WideButton(title: testing ? "Sending…" : "Send Test Notification", systemImage: "bell.badge", prominent: false) {
                    testing = true
                    testResult = nil
                    Task {
                        defer { testing = false }
                        do {
                            try await server.testPush(token: token)
                            testResult = "Sent. It should arrive in a few seconds."
                        } catch {
                            testResult = error.localizedDescription
                        }
                    }
                }
                .disabled(testing)
                if let testResult { Text(testResult).font(.zed(12.5)).foregroundStyle(Palette.textSecondary) }
            }
        }
        .task { await push.refreshAuthorization() }
    }

    private var footer: String {
        if push.authorization == .denied { return "Notifications are off for Transfuse in Settings." }
        if !serverCanPush { return "\(server.name) can't send notifications yet. Add an APNs key or a push relay to the server (README › Push notifications)." }
        if let error = push.registrationError { return "Couldn't register for notifications: \(error)" }
        if push.isOn && push.deviceToken == nil { return "Registering with Apple…" }
        return push.isOn ? "Only \(model.profileName)'s recordings and everyone's." : "Get a notification when a recording starts, finishes or fails, even when Transfuse is closed."
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(.zed(15))
            .tint(Palette.accent)
            .padding(.horizontal, 16).padding(.vertical, 11)
    }
}
