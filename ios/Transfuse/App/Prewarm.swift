import Foundation

/// Your own channels only start when someone asks for them, so the first tune takes a few
/// seconds. This asks ahead, for the few you're most likely to pick: it fetches their
/// playlists, never their video.
extension AppModel {
    static let warmLimit = 4

    /// Favourites, then the highlighted channel and its neighbours. Library channels only: a
    /// provider counts every request against your connections.
    var channelsToWarm: [Channel] {
        let mine = liveChannels.filter(\.fromLibrary)
        var picked = mine.filter { isFavorite($0) }
        if let at = mine.firstIndex(where: { $0.key == highlightedChannel }) {
            picked += [at, at + 1, at - 1].filter(mine.indices.contains).map { mine[$0] }
        } else {
            picked += mine.prefix(Self.warmLimit)
        }
        var seen: Set<String> = []
        return Array(picked.filter { seen.insert($0.key).inserted }.prefix(Self.warmLimit))
    }

    /// Run while Live TV is on screen. A warm channel is stopped by its server after about a
    /// minute unasked, so ask again before that.
    func keepChannelsWarm() async {
        while !Task.isCancelled {
            if UserDefaults.standard.object(forKey: "prewarm") as? Bool ?? true, playingVideo == nil {
                for channel in channelsToWarm {
                    if Task.isCancelled { return }
                    // Tuned in mid-pass: stop asking the server for other channels.
                    if playingVideo != nil { break }
                    if let url = channel.streamURL {
                        _ = try? await URLSession.shared.data(from: url)
                    } else {
                        await server.warm(channel)
                    }
                }
            }
            try? await Task.sleep(for: .seconds(45))
        }
    }
}
