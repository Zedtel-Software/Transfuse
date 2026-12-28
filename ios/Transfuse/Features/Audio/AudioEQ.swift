import AVFoundation
import MediaToolbox

/// The equaliser's gains, read by the audio thread.
final class EQSettings: @unchecked Sendable {
    static let shared = EQSettings()
    private let lock = NSLock()
    private var bands: [Double] = (UserDefaults.standard.object(forKey: "eqEnabled") as? Bool ?? true)
        ? (UserDefaults.standard.array(forKey: "eqBands") as? [Double]) ?? [] : []
    private var version = 0

    func set(_ new: [Double]) {
        lock.lock()
        defer { lock.unlock() }
        bands = new
        version += 1
    }

    func current() -> (bands: [Double], version: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (bands, version)
    }
}

/// One playing item's filters. Only the audio thread touches it.
private final class TapState {
    var sampleRate = 44100.0
    var isFloat = false
    var version = -1
    var filters: [Biquad] = []
    var history: [[(Double, Double)]] = []

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard isFloat else { return }
        let settings = EQSettings.shared.current()
        if settings.version != version {
            version = settings.version
            filters = zip(Biquad.frequencies, settings.bands).map { Biquad.peaking(frequency: $0, gain: $1, sampleRate: sampleRate) }
        }
        guard settings.bands.contains(where: { $0 != 0 }) else { return }
        var channel = 0
        for buffer in UnsafeMutableAudioBufferListPointer(list) {
            let stride = Int(max(buffer.mNumberChannels, 1))
            guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = min(frames, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * stride))
            for offset in 0..<stride {
                while history.count <= channel { history.append(Array(repeating: (0, 0), count: Biquad.frequencies.count)) }
                for frame in 0..<count {
                    var value = Double(samples[frame * stride + offset])
                    for index in filters.indices { value = filters[index].process(value, &history[channel][index]) }
                    samples[frame * stride + offset] = Float(min(max(value, -1), 1))
                }
                channel += 1
            }
        }
    }
}

enum AudioEQ {
    /// Puts the equaliser on an item whose audio track can be reached (files, not live streams).
    @MainActor static func attach(to item: AVPlayerItem) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        let state = Unmanaged.passRetained(TapState())
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: state.toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in Unmanaged<TapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                let state = Unmanaged<TapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                state.sampleRate = format.pointee.mSampleRate
                state.isFloat = format.pointee.mFormatFlags & kAudioFormatFlagIsFloat != 0
                state.version = -1
                state.history = []
            },
            unprepare: nil,
            process: { tap, frames, _, list, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, nil, framesOut) == noErr else { return }
                Unmanaged<TapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .process(list, frames: framesOut.pointee)
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
              let tap else {
            state.release()
            return
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        item.audioMix = mix
    }
}
