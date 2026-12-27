import AVKit
import Observation

/// The system's Picture in Picture for the player's video layer: from the button, or by
/// itself when you leave the app.
@MainActor
@Observable
final class PictureInPicture {
    @ObservationIgnored private var controller: AVPictureInPictureController?
    var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func attach(_ layer: AVPlayerLayer) {
        // Rotating makes a new layer; keep the one that's floating.
        guard isSupported, controller?.playerLayer !== layer, controller?.isPictureInPictureActive != true else { return }
        controller = AVPictureInPictureController(playerLayer: layer)
        controller?.canStartPictureInPictureAutomaticallyFromInline = true
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive { controller.stopPictureInPicture() } else { controller.startPictureInPicture() }
    }
}
