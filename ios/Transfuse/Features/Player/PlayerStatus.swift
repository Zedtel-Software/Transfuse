import SwiftUI
import UIKit

/// The time and this device's battery, as the video hides the status bar.
struct PlayerStatus: View {
    var font: Font = .zed(13, .semibold)

    @State private var level = -1.0
    @State private var charging = false

    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.everyMinute) { context in
                Text(context.date, format: .dateTime.hour().minute()).monospacedDigit()
            }
            if level >= 0 {
                HStack(spacing: 4) {
                    Image(systemName: symbol).foregroundStyle(charging ? Palette.success : level <= 0.2 ? Palette.live : .white)
                    Text("\(Int((level * 100).rounded()))%").monospacedDigit()
                }
            }
        }
        .font(font)
        .foregroundStyle(.white)
        .lineLimit(1)
        .fixedSize()
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            read()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in read() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in read() }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows batteries")
    }

    private func read() {
        let device = UIDevice.current
        level = Double(device.batteryLevel)
        charging = device.batteryState == .charging || device.batteryState == .full
    }

    private var symbol: String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

/// Devices & Battery over the player.
struct BatteriesSheet: View {
    var body: some View {
        NavigationStack { DevicesView().navigationBarTitleDisplayMode(.inline) }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }
}
