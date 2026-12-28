import BackgroundTasks
import Foundation
import UserNotifications

/// "New Episode!" notifications, checked whenever the app refreshes and when iOS lets it
/// wake in the background.
enum EpisodeAlerts {
    static let task = "ca.zedtel.transfuse.podcasts"
    private static let key = "announcedEpisodes"

    static func turnOn() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        schedule()
    }

    /// iOS picks the real time, often hours later than asked.
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: task)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func announce(_ latest: [PodcastItem], shows: [PodcastShow], enabled: Bool) async {
        var seen = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        var fresh: [String] = []
        for show in shows {
            let newest = latest.filter { $0.feedURL == show.feedURL }.compactMap(\.published).max()?.timeIntervalSince1970
            guard let newest else { continue }
            // A show met for the first time is only noted, not announced.
            if let before = seen[show.id], newest > before { fresh.append(show.title) }
            seen[show.id] = max(newest, seen[show.id] ?? 0)
        }
        UserDefaults.standard.set(seen, forKey: key)
        guard enabled else { return }
        for title in fresh {
            let content = UNMutableNotificationContent()
            content.title = "New Episode!"
            content.body = "A new episode of \(title) has been released."
            content.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "episode:" + title, content: content, trigger: nil))
        }
    }
}
