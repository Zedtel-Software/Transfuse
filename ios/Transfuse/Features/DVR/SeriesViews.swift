import SwiftUI

/// The active profile's series (everyone's too), each opening the editor.
struct SeriesListSection: View {
    @Environment(AppModel.self) private var model
    @State private var editing: ServerSeries?

    private var server: ServerConnection { model.server }

    var body: some View {
        if !server.activeSeries.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: "Series").padding(.bottom, 10)
                ForEach(server.activeSeries) { series in
                    Button { editing = series } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "repeat").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.accent)
                                .frame(width: 34, height: 34)
                                .background(Palette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(series.title).font(.zed(14, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                                Text(SeriesFormat.summary(series, channel: server.channels.first { $0.id == series.channelId }?.name))
                                    .font(.zCaption).lineLimit(2).foregroundStyle(Palette.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.textTertiary)
                        }
                        .padding(.vertical, 12)
                        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edit series")
                }
            }
            .sheet(item: $editing) { SeriesEditorSheet(series: $0) }
        }
    }
}

enum SeriesFormat {
    static let dayNames = Calendar.current.shortWeekdaySymbols

    /// "Apex One · Mon, Wed at 20:00 · 1 hr · keeps 5"
    static func summary(_ series: ServerSeries, channel: String?) -> String {
        var parts: [String] = []
        if let channel { parts.append(channel) }
        if series.guide == true {
            parts.append(series.newOnly == true ? "New episodes" : "Every episode")
            if let keep = series.keepLatest, keep > 0 { parts.append("keeps \(keep)") }
            return parts.joined(separator: " · ")
        }
        let days = series.weekdays.count == 7 ? "Every day" : series.weekdays.sorted().map { dayNames[$0] }.joined(separator: ", ")
        parts.append("\(days) at \(series.startLocal)")
        parts.append(DVRFormat.duration(TimeInterval(series.durationSeconds)))
        if let keep = series.keepLatest, keep > 0 { parts.append("keeps \(keep)") }
        return parts.joined(separator: " · ")
    }
}

/// Edit a series: what and when it records, where it's stored, whose it is, and how many
/// episodes to keep. The next episode is rescheduled when saved.
struct SeriesEditorSheet: View {
    var series: ServerSeries

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var channelID = ""
    @State private var weekdays: Set<Int> = []
    @State private var start = Date()
    @State private var minutes = 60
    @State private var target = ""
    @State private var keep = 0
    @State private var mine = true
    @State private var working = false
    @State private var failure: String?
    @State private var confirmsCancel = false

    private var server: ServerConnection { model.server }
    private static let days = ["S", "M", "T", "W", "T", "F", "S"]
    private static let keepOptions = [0, 1, 2, 3, 5, 10, 20]

    private var zone: TimeZone { TimeZone(identifier: series.timeZone) ?? .current }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    if !server.channels.isEmpty, series.channelId != nil {
                        Picker("Channel", selection: $channelID) {
                            ForEach(server.channels) { channel in
                                Text([channel.number, channel.name].compactMap { $0 }.joined(separator: "  ")).tag(channel.id)
                            }
                        }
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
                            .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    DatePicker("Starts", selection: $start, displayedComponents: .hourAndMinute)
                        .environment(\.timeZone, zone)
                    Stepper(value: $minutes, in: 5...600, step: 5) {
                        LabeledContent("Length", value: DVRFormat.duration(TimeInterval(minutes * 60)))
                    }
                } header: {
                    Text("When")
                } footer: {
                    Text("Times are in \(zone.identifier), where the series was set up.")
                }
                Section {
                    Picker("Keep", selection: $keep) {
                        ForEach(Self.keepOptions, id: \.self) { n in
                            Text(n == 0 ? "All Episodes" : n == 1 ? "Latest Episode" : "Latest \(n)").tag(n)
                        }
                    }
                    if !server.storage.isEmpty {
                        Picker("Storage", selection: $target) {
                            Text("Active Storage").tag("")
                            ForEach(server.storage) { Text($0.name).tag($0.id) }
                        }
                    }
                    if !model.isKidsMode {
                        Toggle("Only for \(model.profileName)", isOn: $mine)
                    }
                } header: {
                    Text("Recordings")
                } footer: {
                    Text(keep > 0 ? "Older episodes are deleted from the server as new ones finish, including ones already recorded." :
                            mine ? "Other profiles won't see this series unless they show everyone's recordings." : "Everyone on this server sees this series.")
                }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.live) }
                }
                Section {
                    Button("Cancel Series", role: .destructive) { confirmsCancel = true }
                } footer: {
                    Text("A recording in progress finishes; recorded episodes are kept.")
                }
            }
            .navigationTitle("Edit Series")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else { Button("Save", action: save).disabled(weekdays.isEmpty) }
                }
            }
            .confirmationDialog("Cancel \(series.title)?", isPresented: $confirmsCancel, titleVisibility: .visible) {
                Button("Cancel Series", role: .destructive) {
                    Task {
                        do {
                            try await server.cancelSeries(series.id)
                            dismiss()
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        title = series.title
        channelID = series.channelId ?? ""
        weekdays = Set(series.weekdays)
        minutes = series.durationSeconds / 60
        target = series.target ?? ""
        keep = series.keepLatest ?? 0
        mine = !(series.profile ?? "").isEmpty
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = series.startLocal.split(separator: ":").compactMap { Int($0) }
        start = calendar.date(bySettingHour: parts.first ?? 20, minute: parts.count > 1 ? parts[1] : 0, second: 0, of: Date()) ?? Date()
    }

    private func save() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let clock = calendar.dateComponents([.hour, .minute], from: start)
        var patch = ServerSeriesPatch()
        let name = title.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty, name != series.title { patch.title = name }
        if !channelID.isEmpty, channelID != series.channelId { patch.channelId = channelID }
        if weekdays.sorted() != series.weekdays.sorted() { patch.weekdays = weekdays.sorted() }
        let startLocal = String(format: "%02d:%02d", clock.hour ?? 0, clock.minute ?? 0)
        if startLocal != series.startLocal { patch.startLocal = startLocal }
        if minutes * 60 != series.durationSeconds { patch.durationSeconds = minutes * 60 }
        if target != (series.target ?? "") { patch.target = target }
        if keep != (series.keepLatest ?? 0) { patch.keepLatest = keep }
        let owner = mine || model.isKidsMode ? model.profileName : ""
        if owner != (series.profile ?? "") { patch.profile = owner }

        working = true
        failure = nil
        Task {
            defer { working = false }
            do {
                try await server.updateSeries(series.id, patch)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
