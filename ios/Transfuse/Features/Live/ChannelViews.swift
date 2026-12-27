import SwiftUI

/// Channel lineup from the connected server: search, and add to favorites.
struct ChannelLineupView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var favoritesOnly = false

    private var channels: [Channel] {
        model.liveChannels.filter { channel in
            (query.isEmpty || channel.name.localizedCaseInsensitiveContains(query) || channel.number.contains(query))
                && (!favoritesOnly || isFavorite(channel))
        }
    }

    private func isFavorite(_ channel: Channel) -> Bool {
        model.favorites.contains { $0.key == channel.key }
    }

    var body: some View {
        List {
            Section {
                ForEach(channels) { channel in
                    HStack(spacing: 15) {
                        ChannelTile(channel: channel, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.name).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                            Text(channel.category).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer()
                        Image(systemName: isFavorite(channel) ? "star.fill" : "star")
                            .foregroundStyle(isFavorite(channel) ? Palette.highlight : Palette.textTertiary)
                        Button(isFavorite(channel) ? "Added" : "Add") { toggle(channel) }
                            .buttonStyle(.glass)
                            .font(.zed(13.5, .semibold))
                            .tint(isFavorite(channel) ? Palette.textSecondary : Palette.accent)
                    }
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: isFavorite(channel) ? "Remove from favorites" : "Add to favorites") { toggle(channel) }
                }
            } header: {
                Picker("Show", selection: $favoritesOnly) {
                    Text("All Channels").tag(false)
                    Text("Favorites").tag(true)
                }
                .pickerStyle(.segmented)
                .textCase(nil)
                .padding(.bottom, 6)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Palette.background.ignoresSafeArea())
        .searchable(text: $query, prompt: "Search \(model.liveChannels.count) channels")
        .navigationTitle("Channel Lineup")
    }

    private func toggle(_ channel: Channel) {
        if let index = model.favorites.firstIndex(where: { $0.key == channel.key }) {
            model.favorites.remove(at: index)
        } else {
            model.favorites.append(FavoriteChannel(key: channel.key, number: channel.number, name: channel.name, category: channel.category))
        }
    }
}

/// Manage Favorites (design 16a/17a): drag to reorder, star, remove, add from lineup.
struct ManageFavoritesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        List {
            Section {
                ForEach(Array(model.favorites.enumerated()), id: \.element.id) { index, channel in
                    HStack(spacing: 16) {
                        Text("\(index + 1)").font(.zed(15, .bold)).monospacedDigit().foregroundStyle(Palette.textTertiary).frame(width: 22)
                        LetterTile(letter: channel.number.isEmpty ? channel.name : channel.number, hue: JellyfinConnection.hue(channel.name), size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.name).font(.zed(16, .semibold)).foregroundStyle(Palette.textPrimary)
                            Text(channel.number.isEmpty ? channel.category : "Ch \(channel.number) · \(channel.category)").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "star.fill").foregroundStyle(Palette.highlight)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Palette.surface)
                }
                .onMove { model.favorites.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { model.favorites.remove(atOffsets: $0) }
            } header: {
                Text("Drag to reorder.").font(.zed(13)).textCase(nil)
            }

            Section {
                NavigationLink(value: LiveRoute.lineup) {
                    Label("Add from channel lineup", systemImage: "plus.circle")
                        .font(.zed(15, .semibold))
                }
            } footer: {
                Text("\(model.liveChannels.count) channels").font(.zCaption)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Manage Favorites")
        .toolbar { EditButton() }
    }
}

/// Routes pushed inside the Live tab.
enum LiveRoute: Hashable {
    case program(Channel)
    case lineup
    case favorites
    case dvr
}
