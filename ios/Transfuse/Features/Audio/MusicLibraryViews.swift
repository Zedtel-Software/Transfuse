import SwiftUI

/// Header for playlists / smart playlists: art, eyebrow, big title, play button.
struct CollectionHeader<Art: View>: View {
    var eyebrow: String
    var title: String
    var hue: Double
    var subtitle: Text
    @ViewBuilder var art: Art
    var action: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 22) {
                artView
                info
                Spacer()
                playButton
            }
            VStack(alignment: .leading, spacing: 16) {
                artView
                HStack(alignment: .bottom) { info; Spacer(); playButton }
            }
        }
        .padding(.top, 24)
        .background(alignment: .top) {
            LinearGradient(colors: [Color.tile(hue: hue, brightness: 0.45).opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 260)
                .padding(.horizontal, -20)
                .padding(.top, -120)
        }
    }

    private var artView: some View {
        art
            .frame(width: sizeClass == .regular ? 160 : 140, height: sizeClass == .regular ? 160 : 140)
            .shadow(color: .black.opacity(0.4), radius: 22, y: 22)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: eyebrow, color: Palette.textSecondary)
            Text(title).font(.zed(sizeClass == .regular ? 40 : 30, .heavy)).tracking(-1).foregroundStyle(Palette.textPrimary)
            subtitle.font(.zed(13)).foregroundStyle(Palette.textSecondary)
        }
    }

    private var playButton: some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Palette.primaryButtonText)
                .frame(width: 52, height: 52)
                .background(Palette.primaryButtonFill, in: Circle())
                .shadow(color: .black.opacity(0.3), radius: 11, y: 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(title)")
    }
}

/// Equalizer with the preset library (design 10a + 11a): music styles + voice presets,
/// live mini preview, and 10 draggable bands.
struct EqualizerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Toggle(isOn: $model.eqEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Equalizer").font(.zed(17, .bold))
                        Text("Preset: \(model.eqPresetName)").font(.zCaption).foregroundStyle(Palette.textSecondary)
                    }
                }
                .tint(Palette.highlight)

                EQBands(bands: model.eqBands, enabled: model.eqEnabled) { index, value in
                    model.setBand(index, to: value)
                }
                .frame(height: 300)
                .opacity(model.eqEnabled ? 1 : 0.4)
                .disabled(!model.eqEnabled)

                myPresets
                presetGroup("Music Styles", Presets.eqStylePresets)
                presetGroup("Voice & Spoken", Presets.eqVoicePresets)

                Text("Drag a band to boost or cut. It applies to music and podcasts, not radio or video.")
                    .font(.zCaption).foregroundStyle(Palette.textTertiary)
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
    }

    @State private var naming = false
    @State private var newName = ""

    private var myPresets: some View {
        VStack(alignment: .leading, spacing: 11) {
            Eyebrow(text: "My Presets · \(model.customPresets.count) of \(AppModel.customPresetLimit)")
            FlowLayout(spacing: 8) {
                ForEach(model.customPresets) { preset in
                    ChoiceChip(title: preset.name, selected: model.eqPresetName == preset.name, tint: Palette.highlight) {
                        withAnimation(.snappy) { model.applyEQ(EQPreset(name: preset.name, bands: preset.bands)) }
                    }
                    .contextMenu {
                        Button("Delete", role: .destructive) { model.customPresets.removeAll { $0.name == preset.name } }
                    }
                }
                if model.customPresets.count < AppModel.customPresetLimit {
                    ChoiceChip(title: "+ Save current", selected: false, tint: Palette.highlight) { newName = ""; naming = true }
                }
            }
            Text("Touch and hold one of yours to delete it.").font(.zCaption).foregroundStyle(Palette.textTertiary)
        }
        .disabled(!model.eqEnabled)
        .alert("Save preset", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") { model.savePreset(newName) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func presetGroup(_ title: String, _ presets: [EQPreset]) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Eyebrow(text: title)
            FlowLayout(spacing: 8) {
                ForEach(presets) { preset in
                    ChoiceChip(title: preset.name, selected: model.eqPresetName == preset.name, tint: Palette.highlight) {
                        withAnimation(.snappy) { model.applyEQ(preset) }
                    }
                }
                if title == "Voice & Spoken" {
                    ChoiceChip(title: "Custom", selected: model.eqPresetName == "Custom") {}
                        .allowsHitTesting(false)
                }
            }
        }
        .disabled(!model.eqEnabled)
    }
}

/// Ten vertical EQ sliders (−12…+12 dB).
struct EQBands: View {
    var bands: [Double]
    var enabled: Bool
    var onChange: (Int, Double) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(bands.indices, id: \.self) { index in
                VStack(spacing: 8) {
                    Text((bands[index] > 0 ? "+" : "") + String(Int(bands[index])))
                        .font(.zed(11)).monospacedDigit().foregroundStyle(Palette.textTertiary)
                    GeometryReader { geo in
                        let fill = (bands[index] + 12) / 24 * 0.84 + 0.08
                        ZStack(alignment: .bottom) {
                            Capsule().fill(Palette.textPrimary.opacity(0.1)).frame(width: 6)
                            Capsule()
                                .fill(LinearGradient(colors: [Palette.Zedtel.gold, Palette.Zedtel.goldLight], startPoint: .bottom, endPoint: .top))
                                .frame(width: 6, height: geo.size.height * fill)
                            Circle().fill(.white)
                                .frame(width: 18, height: 18)
                                .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                                .offset(y: -geo.size.height * fill + 9)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            let fraction = 1 - min(max(drag.location.y / geo.size.height, 0), 1)
                            onChange(index, (((fraction - 0.08) / 0.84) * 24 - 12).rounded())
                        })
                    }
                    Text(Presets.eqFrequencies[index]).font(.zed(10)).foregroundStyle(Palette.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("\(Presets.eqFrequencies[index]) hertz")
                .accessibilityValue("\(Int(bands[index])) decibels")
                .accessibilityAdjustableAction { direction in
                    onChange(index, bands[index] + (direction == .increment ? 1 : -1))
                }
            }
        }
    }
}
