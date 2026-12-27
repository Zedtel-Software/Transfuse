import Foundation

/// Built-in choices: equalizer curves and sleep timer lengths.
enum Presets {
    static let eqStylePresets: [EQPreset] = [
        EQPreset(name: "Flat", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EQPreset(name: "Rock", bands: [5, 4, 3, 1, -1, -1, 1, 3, 4, 4]),
        EQPreset(name: "Pop", bands: [-1, 0, 2, 4, 4, 3, 1, 0, -1, -1]),
        EQPreset(name: "Jazz", bands: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
        EQPreset(name: "Classical", bands: [4, 3, 2, 0, -1, -1, 0, 2, 3, 4]),
        EQPreset(name: "Electronic", bands: [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]),
        EQPreset(name: "Hip-Hop", bands: [6, 5, 3, 2, -1, -1, 1, 2, 3, 3]),
        EQPreset(name: "Acoustic", bands: [4, 3, 1, 0, 2, 2, 3, 3, 2, 2]),
        EQPreset(name: "Bass", bands: [6, 5, 4, 2, 0, -1, -1, 0, 1, 1]),
        EQPreset(name: "Treble", bands: [-2, -1, 0, 1, 2, 3, 4, 5, 6, 6]),
    ]
    static let eqVoicePresets: [EQPreset] = [
        EQPreset(name: "Voice Boost", bands: [-3, -2, 0, 3, 5, 5, 4, 2, 0, -2]),
        EQPreset(name: "Podcast", bands: [-4, -3, -1, 2, 4, 5, 4, 2, -1, -3]),
        EQPreset(name: "Audiobook", bands: [-5, -4, -2, 1, 4, 5, 4, 1, -2, -4]),
        EQPreset(name: "Night (soft)", bands: [-1, -1, 0, 2, 3, 3, 1, -1, -3, -4]),
    ]
    static let eqFrequencies = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    static let sleepOptions: [SleepOption] = [
        SleepOption(label: "15 minutes", minutes: 15),
        SleepOption(label: "30 minutes", minutes: 30),
        SleepOption(label: "45 minutes", minutes: 45),
        SleepOption(label: "1 hour", minutes: 60),
        SleepOption(label: "End of episode", minutes: nil),
    ]
}
