import AudioToolbox
import Foundation

/// The retro guide's blip and chime: short tones made here. Played as system sounds, so they
/// mix with whatever is already playing and follow the silent switch.
@MainActor
enum RetroSound {
    case blip, chime

    private static var loaded: [RetroSound: SystemSoundID] = [:]

    /// Does nothing unless "Retro sound effects" is on.
    func play() {
        guard ThemeSettings.shared.retroSounds else { return }
        if Self.loaded[self] == nil {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("retro-\(self).wav")
            var sound = SystemSoundID(0)
            guard (try? wav.write(to: file, options: .atomic)) != nil,
                  AudioServicesCreateSystemSoundID(file as CFURL, &sound) == kAudioServicesNoError else { return }
            Self.loaded[self] = sound
        }
        if let sound = Self.loaded[self] { AudioServicesPlaySystemSound(sound) }
    }

    /// Notes as (hertz, seconds).
    private var notes: [(Double, Double)] {
        switch self {
        case .blip: [(880, 0.045)]
        case .chime: [(660, 0.09), (990, 0.16)]
        }
    }

    /// A mono 16-bit WAV of the notes: square-ish tones that fade out.
    private var wav: Data {
        let rate = 22_050.0
        var samples: [Int16] = []
        for (pitch, length) in notes {
            let count = Int(length * rate)
            for i in 0..<count {
                let phase = sin(2 * .pi * pitch * Double(i) / rate)
                let fade = 1 - Double(i) / Double(count)
                samples.append(Int16(max(-1, min(1, phase * 3)) * fade * 5000))
            }
        }
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes); data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate) * 2); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(bytes)
        samples.forEach { put($0) }
        return data
    }
}
