import Foundation

/// Tells a double tap on the video from a single one. The double tap skips, and every quick tap
/// after it on the same side skips again, without needing another double tap.
struct SkipTaps {
    enum Side { case back, ahead }

    /// Longest wait between the two taps of a double tap, and between the taps that follow it.
    static let double: TimeInterval = 0.3
    static let again: TimeInterval = 0.8

    private var last: (side: Side, time: TimeInterval)?
    private var skipping = false

    /// True when this tap skips; false when it may turn out to be a single tap.
    mutating func tap(_ side: Side, at time: TimeInterval) -> Bool {
        var skips = false
        if let last, last.side == side { skips = time - last.time <= (skipping ? Self.again : Self.double) }
        last = (side, time)
        skipping = skips
        return skips
    }
}
