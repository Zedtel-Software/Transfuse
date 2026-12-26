import SwiftUI

/// Sleep Mode (design 5a): stop playback on a timer and/or don't remember progress while asleep.
struct SleepModeSheet: View {
    var episodeRemaining: TimeInterval

    @Environment(AppModel.self) private var model

    var body: some View {
        let sleep = model.sleep
        @Bindable var bindableSleep = sleep

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.Zedtel.tealLight, Palette.Zedtel.night], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 48, height: 48)
                    .overlay(Image(systemName: "moon").font(.system(size: 20, weight: .medium)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sleep Mode").font(.zTitle2).tracking(-0.4)
                    Text("Stops playback while you drift off").font(.zed(13)).foregroundStyle(.secondary)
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
                ForEach(MockData.sleepOptions) { option in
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
            }
            .padding(.bottom, 22)

            Toggle(isOn: $bindableSleep.dontRememberProgress) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Don't remember progress").font(.zed(15, .semibold))
                    Text("If you fall asleep, keep your place at the last active moment — not where it stopped.")
                        .font(.zed(12.5)).foregroundStyle(.secondary)
                }
            }
            .tint(Palette.Zedtel.tealBright)
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, .dark)
    }
}

#Preview {
    Color.black.sheet(isPresented: .constant(true)) {
        SleepModeSheet(episodeRemaining: 1800).environment(AppModel())
    }
}
