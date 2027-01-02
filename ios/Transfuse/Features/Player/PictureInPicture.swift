import AVKit
import Observation

/// The system's Picture in Picture for the player's video layer: from the button, or by
/// itself when you leave the app.
@MainActor
@Observable
final class PictureInPicture {
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private let delegate = PictureInPictureDelegate()
    /// Called once the picture is back in the app.
    @ObservationIgnored var restored: (() -> Void)?
    var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
    var isActive: Bool { controller?.isPictureInPictureActive == true }

    func attach(_ layer: AVPlayerLayer) {
        // Rotating makes a new layer; keep the one that's floating.
        guard isSupported, controller?.playerLayer !== layer, controller?.isPictureInPictureActive != true else { return }
        controller = AVPictureInPictureController(playerLayer: layer)
        controller?.canStartPictureInPictureAutomaticallyFromInline = true
        delegate.restored = { [weak self] in self?.restored?() }
        controller?.delegate = delegate
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive { controller.stopPictureInPicture() } else { controller.startPictureInPicture() }
    }
}

/// The system pauses on the way back unless the app says it has taken the picture over.
@MainActor
private final class PictureInPictureDelegate: NSObject, @preconcurrency AVPictureInPictureControllerDelegate {
    var restored: (() -> Void)?
    private var restoring = false

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        restoring = true
        completionHandler(true)
    }

    /// Closing the floating window (no restore first) is left paused.
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard restoring else { return }
        restoring = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            restored?()
        }
    }
}
