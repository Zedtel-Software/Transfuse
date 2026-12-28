import SwiftUI
import UserNotifications

/// Puts the app back as it was when first installed. Servers keep everything of theirs.
struct ResetSection: View {
    @State private var asking = false

    var body: some View {
        Section {
            Button("Reset All Data", role: .destructive) { asking = true }
        } footer: {
            Text("Removes every sign-in, address, setting and download on this device. Nothing on your servers is touched.")
        }
        .alert("Erase everything on this device?", isPresented: $asking) {
            Button("Erase and Close", role: .destructive, action: erase)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone. Transfuse closes, and starts fresh when you open it again.")
        }
    }

    private func erase() {
        Keychain.deleteAll()
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        let files = FileManager.default
        for folder in [FileManager.SearchPathDirectory.documentDirectory, .applicationSupportDirectory, .cachesDirectory] {
            for root in files.urls(for: folder, in: .userDomainMask) {
                for item in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                    try? files.removeItem(at: item)
                }
            }
        }
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        URLCache.shared.removeAllCachedResponses()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UserDefaults.standard.synchronize()
        // Closing at once keeps what's still in memory from being written back.
        exit(0)
    }
}
