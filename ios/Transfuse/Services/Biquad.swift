import Foundation

/// A peaking filter (Robert Bristow-Johnson's cookbook), one per equaliser band.
struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    static let frequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    static func peaking(frequency: Double, gain: Double, sampleRate: Double, q: Double = 1.41) -> Biquad {
        guard gain != 0, frequency < sampleRate / 2 else { return Biquad() }
        let a = pow(10, gain / 40), w = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w) / (2 * q), a0 = 1 + alpha / a
        return Biquad(b0: (1 + alpha * a) / a0, b1: -2 * cos(w) / a0, b2: (1 - alpha * a) / a0,
                      a1: -2 * cos(w) / a0, a2: (1 - alpha / a) / a0)
    }

    /// Transposed direct form II; `state` carries over between buffers.
    func process(_ x: Double, _ state: inout (Double, Double)) -> Double {
        let y = b0 * x + state.0
        state = (b1 * x - a1 * y + state.1, b2 * x - a2 * y)
        return y
    }
}
