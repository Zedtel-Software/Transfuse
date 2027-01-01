import Foundation

/// Cooking show mode: up to ten places in an episode to go back to. The player holds them,
/// so they're cleared once you've finished playing it.
struct CookingPins {
    static let limit = 10

    /// Seconds into the video, earliest first.
    private(set) var times: [TimeInterval] = []

    var isFull: Bool { times.count >= Self.limit }

    /// Pins a place, to the whole second. Nothing happens when full or already pinned.
    mutating func add(_ time: TimeInterval) {
        let second = max(0, time.rounded(.down))
        guard !isFull, !times.contains(second) else { return }
        times.append(second)
        times.sort()
    }
}
