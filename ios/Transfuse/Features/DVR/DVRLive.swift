import SwiftUI
import Photos
import UIKit

// Transfuse Server data in the DVR screens' design.

extension Recording {
    /// A server recording, with TheTVDB's episode name and artwork when it was matched.
    init(_ r: ServerRecording, match: TVDBMatch?) {
        self.init(r)
        if let match {
            subtitle = [match.episodeLabel, r.channelName].compactMap { $0 }.first ?? subtitle
            artwork = match.still ?? match.poster
        }
    }

    init(_ r: ServerRecording) {
        let badge: String
        switch r.status {
        case .recording: badge = "LIVE REC"
        case .stopped: badge = "STOPPED"
        default:
            let breaks = r.commercials?.count ?? 0
            badge = breaks > 0 ? "\(breaks) AD BREAK\(breaks == 1 ? "" : "S")" : ""
        }
        self.init(
            title: r.title,
            subtitle: r.channelName ?? "Recording",
            date: DVRFormat.recordedDate(r.start),
            duration: DVRFormat.duration(r.status == .recording ? TimeInterval(r.durationSeconds) : r.capturedSeconds),
            progress: r.status == .recording ? min(r.capturedSeconds / Double(max(r.durationSeconds, 1)), 1) : 0,
            badge: badge,
            hue: DVRFormat.hue(r.channelName ?? r.title),
            sizeGB: Double(r.bytes) / 1_000_000_000,
            serverID: r.id
        )
    }
}

enum DVRFormat {
    /// "1h 15m", "52m", "16s".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)s" }
        let h = total / 3600, m = (total % 3600) / 60
        return h > 0 ? String(format: "%dh %02dm", h, m) : "\(m)m"
    }

    /// "Rec. today", "Rec. last night", "Rec. Fri", "Rec. Sep 28".
    static func recordedDate(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return calendar.component(.hour, from: date) >= 18 ? "Rec. tonight" : "Rec. today" }
        if calendar.isDateInYesterday(date) { return calendar.component(.hour, from: date) >= 18 ? "Rec. last night" : "Rec. yesterday" }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7 {
            return "Rec. " + date.formatted(.dateTime.weekday(.abbreviated))
        }
        return "Rec. " + date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "Today · 8:00 PM", "Tue · 8:00 PM", "Oct 21 · 8:00 PM".
    static func when(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "Today · \(time)" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow · \(time)" }
        if let days = calendar.dateComponents([.day], from: now, to: date).day, days < 6 {
            return date.formatted(.dateTime.weekday(.abbreviated)) + " · " + time
        }
        return date.formatted(.dateTime.month(.abbreviated).day()) + " · " + time
    }

    /// Stable artwork hue for a name (String.hashValue changes every launch).
    static func hue(_ name: String) -> Double {
        var hash: UInt32 = 5381
        for scalar in name.unicodeScalars { hash = (hash &* 33) &+ scalar.value }
        return Double(hash % 360)
    }

    static func gigabytes(_ bytes: UInt64) -> Double { Double(bytes) / 1_000_000_000 }

    /// "7.9 MB", "3.2 GB" (a recording's size in GB, as `Recording.sizeGB` holds it).
    static func size(gigabytes: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(gigabytes * 1_000_000_000), countStyle: .file)
    }

    /// "1 of 2 tuners busy", "1 of 1 tuner busy".
    static func tunersBusy(_ busy: Int, of tuners: Int) -> String {
        "\(busy) of \(tuners) tuner\(tuners == 1 ? "" : "s") busy"
    }

    /// "All 2 tuners are" / "The only tuner is" — for "… in use at 8:00 PM".
    static func allTuners(_ tuners: Int) -> String {
        tuners == 1 ? "The only tuner is" : "All \(tuners) tuners are"
    }
}

/// Schedule a one-off recording or a weekly series on the Transfuse Server.
struct ScheduleRecordingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var channelID = ""
    @State private var title = ""
    @State private var start = Calendar.current.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
    @State private var minutes = 60
    @State private var weekdays: Set<Int> = []
    @State private var working = false
    @State private var error: String?
    @State private var conflicts: [ServerConflict] = []

    private var server: ServerConnection { model.server }
    private static let days = ["S", "M", "T", "W", "T", "F", "S"]
    private static let dayNames = Calendar.current.weekdaySymbols

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Channel", selection: $channelID) {
                        ForEach(server.channels) { channel in
                            Text([channel.number, channel.name].compactMap { $0 }.joined(separator: "  ")).tag(channel.id)
                        }
                    }
                    TextField("Title", text: $title, prompt: Text("Programme name"))
                }
                Section {
                    DatePicker("Starts", selection: $start, in: Date.now.addingTimeInterval(-3600)...)
                    Stepper(value: $minutes, in: 5...600, step: 5) {
                        LabeledContent("Length", value: DVRFormat.duration(TimeInterval(minutes * 60)))
                    }
                }
                Section {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { day in
                            let on = weekdays.contains(day)
                            Button {
                                if on { weekdays.remove(day) } else { weekdays.insert(day) }
                            } label: {
                                Text(Self.days[day])
                                    .font(.zed(13, .bold))
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .foregroundStyle(on ? Palette.primaryButtonText : Palette.textSecondary)
                                    .background(on ? Palette.accent : Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Self.dayNames[day])
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                } header: {
                    Text("Repeat")
                } footer: {
                    Text(weekdays.isEmpty
                         ? "Records once. Choose days to record every week at this time."
                         : "Records every \(weekdays.sorted().map { Self.dayNames[$0] }.formatted()) at \(start.formatted(date: .omitted, time: .shortened)) (\(TimeZone.current.identifier)).")
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.live)
                        if !conflicts.isEmpty {
                            Button("Record Anyway") { submit(force: true) }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Schedule Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Schedule") { submit(force: false) }
                        .disabled(working || channelID.isEmpty)
                }
            }
            .onAppear { if channelID.isEmpty { channelID = server.channels.first?.id ?? "" } }
        }
    }

    private func submit(force: Bool) {
        guard !working else { return }
        working = true
        error = nil
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty
            ? (server.channels.first { $0.id == channelID }?.name ?? "Recording")
            : title.trimmingCharacters(in: .whitespaces)
        Task {
            defer { working = false }
            do {
                if weekdays.isEmpty {
                    try await server.schedule(NewServerRecording(title: name, channelId: channelID, start: start, durationSeconds: minutes * 60, force: force ? true : nil))
                } else {
                    let clock = Calendar.current.dateComponents([.hour, .minute], from: start)
                    try await server.scheduleSeries(NewServerSeries(
                        title: name, channelId: channelID, weekdays: weekdays.sorted(),
                        startLocal: String(format: "%02d:%02d", clock.hour ?? 0, clock.minute ?? 0),
                        durationSeconds: minutes * 60, timeZone: TimeZone.current.identifier))
                }
                dismiss()
            } catch let failure as ServerError {
                conflicts = failure.conflicts
                error = failure.isConflict
                    ? "\(DVRFormat.allTuners(server.tuners)) already recording then."
                    : failure.message
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The system share sheet (AirDrop, Messages, Save to Files…).
struct ActivityView: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

enum PhotoLibrary {
    /// Adds a video file to the Photos library (asks for add-only access the first time).
    static func saveVideo(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw ServerError(status: 0, message: "Allow Transfuse to add videos in Settings › Privacy › Photos.")
        }
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}
