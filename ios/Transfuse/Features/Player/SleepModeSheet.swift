import SwiftUI

/// Sleep Mode (design 5a): stop playback on a timer and/or don't remember progress while asleep.
struct SleepModeSheet: View {
    var episodeRemaining: TimeInterval

    @Environment(AppModel.self) private var model
    @State private var choosing = false
    @AppStorage("sleepCustomMinutes") private var custom = 90

    /// A length that isn't one of the presets is running.
    private var customRunning: Bool {
        if case .minutes(let minutes)? = model.sleep.mode { return !Presets.sleepOptions.contains { $0.minutes == minutes } }
        return false
    }

    var body: some View {
        let sleep = model.sleep
        @Bindable var bindableSleep = sleep

        ScrollView {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.Zedtel.tealLight, Palette.Zedtel.night], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 48, height: 48)
                    .overlay(Image(systemName: "moon").font(.system(size: 20, weight: .medium)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sleep Mode").font(.zTitle2).tracking(-0.4)
                    Text("Stop after a while, keep your place, or both").font(.zed(13)).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 22)

            if sleep.isActive {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Eyebrow(text: "Sleeping in", color: Palette.Zedtel.goldLight, size: 10)
                            Text(sleep.remaining(at: context.date).clock)
                                .font(.zed(26, .heavy)).tracking(-0.6).monospacedDigit()
                        }
                        Spacer()
                        Button("Cancel") { sleep.cancel() }
                            .buttonStyle(.glass)
                            .font(.zed(13, .semibold))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Palette.Zedtel.teal.opacity(0.35), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.Zedtel.tealBright.opacity(0.4), lineWidth: 1))
                }
                .padding(.bottom, 22)
            }

            Eyebrow(text: "Stop playback after").padding(.bottom, 11)
            VStack(spacing: 8) {
                ForEach(Presets.sleepOptions) { option in
                    let mode: SleepTimer.Mode = option.minutes.map { .minutes($0) } ?? .endOfEpisode
                    Button {
                        sleep.start(mode, episodeRemaining: episodeRemaining)
                    } label: {
                        HStack {
                            Text(option.label).font(.zed(15, .medium))
                            Spacer()
                            if sleep.mode == mode {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Palette.Zedtel.tealBright, in: Circle())
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(sleep.mode == mode ? .isSelected : [])
                }
                Button { withAnimation(.snappy) { choosing.toggle() } } label: {
                    HStack {
                        Text("Custom time").font(.zed(15, .medium))
                        Spacer()
                        Text(length(custom)).font(.zed(13)).foregroundStyle(.secondary)
                        Image(systemName: customRunning ? "checkmark" : choosing ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if choosing {
                    Picker("Minutes", selection: $custom) {
                        ForEach(1...480, id: \.self) { Text(length($0)).tag($0) }
                    }
                    .pickerStyle(.wheel)
                    .frame(height: 140)
                    Button("Start \(length(custom)) timer") {
                        sleep.start(.minutes(custom), episodeRemaining: episodeRemaining)
                        choosing = false
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.Zedtel.teal)
                }
            }
            .padding(.bottom, 22)

            Toggle(isOn: $bindableSleep.ignoresProgress) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Keep playing, don't save my place").font(.zed(15, .semibold))
                    Text("For falling asleep to something: your place stays where it is now while it plays on. Add a timer above to stop it too.")
                        .font(.zed(12.5)).foregroundStyle(.secondary)
                }
            }
            .tint(Palette.Zedtel.tealBright)
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
        }
            .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.top, 28)
        .padding(.bottom, 12)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, .dark)
    }

    private func length(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "\(m) min" : m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}
