import CryptoKit
import ImageIO
import SwiftUI
import UIKit

/// Posters, covers and logos kept on the device, so they're downloaded once and show at once.
/// The copies live in Caches: iOS may clear them when space runs short, and Reset All Data removes them.
final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache()

    /// After this a picture is fetched again, in case it changed at the same address.
    private let maxAge: TimeInterval = 7 * 24 * 60 * 60
    private let diskLimit = 500 * 1024 * 1024
    private let maxPixels = 2000
    private let memory = NSCache<NSString, UIImage>()
    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Artwork", isDirectory: true)

    private init() {
        memory.totalCostLimit = 120 * 1024 * 1024
        Task.detached(priority: .background) { self.trim() }
    }

    /// The picture if it's already in memory, for drawing without a placeholder first.
    func remembered(_ url: URL) -> UIImage? { memory.object(forKey: key(url) as NSString) }

    /// From memory, then the device, then the network. An old copy is shown straight away and
    /// fetched again behind it. `fetch` is for pictures behind a sign-in.
    func image(for url: URL, fetch: (@Sendable () async -> Data?)? = nil) async -> UIImage? {
        if url.isFileURL { return (try? Data(contentsOf: url)).flatMap(decode) }
        let name = key(url)
        if let image = memory.object(forKey: name as NSString) { return image }
        let file = folder.appendingPathComponent(name)
        if let saved = (try? Data(contentsOf: file)).flatMap(decode) {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if date.map({ Date().timeIntervalSince($0) >= maxAge }) ?? true {
                Task.detached(priority: .utility) { _ = await self.refetch(url, name, file, fetch) }
            }
            return remember(saved, name)
        }
        return await refetch(url, name, file, fetch)
    }

    /// Downloads a picture and keeps it. Offline, or the server said no: the old copy stays.
    private func refetch(_ url: URL, _ name: String, _ file: URL, _ fetch: (@Sendable () async -> Data?)?) async -> UIImage? {
        let data: Data?
        if let fetch { data = await fetch() } else { data = await download(url) }
        guard let data, let image = decode(data) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return remember(image, name)
    }

    private func download(_ url: URL) async -> Data? {
        guard (try? await HomeCheck.shared.allow(url)) != nil,
              let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) { return nil }
        return data
    }

    private func remember(_ image: UIImage, _ name: String) -> UIImage {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        memory.setObject(image, forKey: name as NSString, cost: cost)
        return image
    }

    /// Unpacked here, off the main thread, and no larger than a screen needs.
    private func decode(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// The address without its sign-in token, so signing in again keeps the pictures.
    private func key(_ url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        let kept = parts?.queryItems?.filter { !["apikey", "api_key"].contains($0.name.lowercased()) }
        parts?.queryItems = kept
        let text = parts?.string ?? url.absoluteString
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Drops the oldest downloads once the folder is over its limit.
    private func trim() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        var entries = files.map { file -> (file: URL, date: Date, size: Int) in
            let values = try? file.resourceValues(forKeys: Set(keys))
            return (file, values?.contentModificationDate ?? .distantPast, values?.fileSize ?? 0)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > diskLimit else { return }
        entries.sort { $0.date < $1.date }
        for entry in entries where total > diskLimit * 3 / 4 {
            try? FileManager.default.removeItem(at: entry.file)
            total -= entry.size
        }
    }
}

/// `AsyncImage`, but kept: shows the placeholder only until the picture has been read once.
struct CachedImage<Content: View, Placeholder: View>: View {
    var url: URL
    @ViewBuilder var content: (Image) -> Content
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        ZStack {
            if let image = ArtworkCache.shared.remembered(url) ?? (loaded?.url == url ? loaded?.image : nil) {
                content(Image(uiImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            if let image = await ArtworkCache.shared.image(for: url) { loaded = (url, image) }
        }
    }
}
