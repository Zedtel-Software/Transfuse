import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Touch controls over the video. Swiping up or down on the right half sets the volume; on the
/// left half it sets the brightness, or changes channel on live TV. Swiping left or right scrubs. A double tap on the left or
/// right half skips back or ahead, and each quick tap after it skips again. A single tap is left to
/// the player (it shows and hides the controls).
struct PlayerGestureLayer: View {
    var isLive: Bool
    /// Where playback is, and how far it can go (the live edge on live TV).
    var position: TimeInterval
    var limit: TimeInterval
    /// Stills to show while swiping through the video, when the server has them.
    var trickplay: Trickplay? = nil
    var onScrub: (TimeInterval) -> Void
    var onTap: () -> Void
    var onSkip: (TimeInterval) -> Void
    /// +1 for the next channel, -1 for the one before.
    var onChannel: (Int) -> Void

    enum Drag { case volume, brightness, channel, scrub }

    @State var drag: Drag?
    @State var target: TimeInterval?
    @State var startPosition: TimeInterval = 0
    @State var startLevel: CGFloat = 0
    @State var level: CGFloat?
    @State var volume = SystemVolume()
    @State var taps = SkipTaps()
    /// A first tap, until it's clear no second one follows.
    @State var singleTap: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture()
                        .onEnded { tapped($0.location.x > geo.size.width / 2 ? .ahead : .back) }
                )
                .gesture(
                    DragGesture(minimumDistance: 16)
                        .onChanged { value in
                            if drag == nil { begin(value, width: geo.size.width) }
                            let change = -value.translation.height / max(geo.size.height * 0.8, 1)
                            let next = min(max(startLevel + change, 0), 1)
                            switch drag {
                            case .volume:
                                volume.level = Float(next)
                                level = next
                            case .brightness:
                                screen?.brightness = next
                                level = next
                            case .scrub:
                                // A swipe across the whole screen is three minutes.
                                let moved = value.translation.width / max(geo.size.width, 1) * 180
                                target = min(max(startPosition + moved, 0), limit)
                            default: break
                            }
                        }
                        .onEnded { value in
                            if drag == .channel, abs(value.translation.height) > 40 {
                                onChannel(value.translation.height < 0 ? 1 : -1)
                            }
                            if drag == .scrub, let target { onScrub(target) }
                            drag = nil
                            level = nil
                            target = nil
                        }
                )
        }
        .background { VolumeHost(volume: volume).frame(width: 1, height: 1).opacity(0.01) }
        .overlay {
            if let target {
                VStack(spacing: 10) {
                    if let trickplay, let tile = trickplay.tile(at: target) {
                        TrickplayPreview(trickplay: trickplay, tile: tile, width: 220, time: target, showsTime: false)
                    }
                    VStack(spacing: 2) {
                        Text(target.clock).font(.zed(28, .bold)).monospacedDigit()
                        Text((target >= startPosition ? "+" : "−") + abs(target - startPosition).clock)
                            .font(.zed(14, .semibold)).monospacedDigit().opacity(0.7)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .allowsHitTesting(false)
            }
            if let level, let drag {
                HStack(spacing: 10) {
                    Image(systemName: drag == .volume ? "speaker.wave.2.fill" : "sun.max.fill")
                    ProgressView(value: Double(level)).tint(.white).frame(width: 120)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.black.opacity(0.6), in: Capsule())
                .allowsHitTesting(false)
            }
        }
    }

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    private func tapped(_ side: SkipTaps.Side) {
        singleTap?.cancel()
        if taps.tap(side, at: Date().timeIntervalSinceReferenceDate) {
            onSkip(side == .ahead ? 10 : -10)
        } else {
            singleTap = Task { @MainActor in
                try? await Task.sleep(for: .seconds(SkipTaps.double))
                if !Task.isCancelled { onTap() }
            }
        }
    }

    private func begin(_ value: DragGesture.Value, width: CGFloat) {
        if abs(value.translation.width) > abs(value.translation.height) {
            drag = .scrub
            startPosition = position
        } else if value.startLocation.x > width / 2 {
            drag = .volume
            startLevel = CGFloat(volume.level)
        } else if isLive {
            drag = .channel
        } else {
            drag = .brightness
            startLevel = screen?.brightness ?? 0.5
        }
    }
}

/// iOS only lets an app set the device volume through the slider inside MPVolumeView.
@MainActor
final class SystemVolume {
    let view = MPVolumeView()

    private var slider: UISlider? { view.subviews.compactMap { $0 as? UISlider }.first }

    var level: Float {
        get { slider?.value ?? AVAudioSession.sharedInstance().outputVolume }
        set { slider?.value = newValue }
    }
}

private struct VolumeHost: UIViewRepresentable {
    var volume: SystemVolume

    func makeUIView(context: Context) -> MPVolumeView { volume.view }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
