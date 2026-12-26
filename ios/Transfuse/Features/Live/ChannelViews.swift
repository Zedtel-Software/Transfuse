import SwiftUI

/// Channel hub (design 7a, CBC): network header, Live Now video feeds, owned shows from your
/// library, and the network's radio stations (also listed under Audio).
struct ChannelHubView: View {
    var hub: ChannelHub

    @Environment(AppModel.self) private var model
    @State private var following = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [Color.tile(hue: hub.hue, brightness: 0.45), Palette.background], startPoint: .topLeading, endPoint: .bottom)
                        .overlay { Stripes(spacing: 18) }
                        .frame(height: 300)
                    LinearGradient(colors: [Palette.background, .clear], startPoint: .bottom, endPoint: .center).frame(height: 300)
                    header.padding(.horizontal, 20).padding(.bottom, 4)
                }

                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 9) {
                            Circle().fill(Palette.live).frame(width: 7, height: 7)
                            Text("Live Now").font(.zed(16, .bold)).foregroundStyle(Palette.textPrimary)
                            Text("VIDEO FEEDS").font(.mono(11)).tracking(1).foregroundStyle(Palette.textTertiary)
                        }
                        .padding(.horizontal, 20)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 14) {
                                ForEach(hub.feeds) { feed in
                                    Button {
                                        model.play(PlayableVideo(title: feed.now, subtitle: feed.title, isLive: true, duration: 3600, position: 3600 * feed.progress, programmeStart: "8:00"))
                                    } label: { feedCard(feed) }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 9) {
                            Text("From Your Library").font(.zed(16, .bold)).foregroundStyle(Palette.textPrimary)
                            OutlineTag(text: "OWNED · ON-DEMAND")
                        }
                        .padding(.horizontal, 20)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(hub.shows) { show in
                                    Button { model.play(MockData.coastalLine) } label: { showCard(show) }
                                        .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 9) {
                            Text("Listen").font(.zed(16, .bold)).foregroundStyle(Palette.textPrimary)
                            Text("RADIO · IN AUDIO").font(.mono(11)).tracking(1).foregroundStyle(Palette.textTertiary)
                        }
                        .padding(.horizontal, 20)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 14) {
                                ForEach(hub.stations) { station in
                                    NavigationLink(value: AudioRoute.station(station)) {
                                        StationRow(station: station, showsPlay: true).frame(width: 340)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                }
                .padding(.top, 14)
                .padding(.bottom, 32)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 18) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [Color.tile(hue: hub.hue, brightness: 0.75), Color.tile(hue: hub.hue, brightness: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 72, height: 72)
                    .overlay(Circle().fill(.white).frame(width: 36, height: 36).overlay(Circle().fill(Color.tile(hue: hub.hue, brightness: 0.6)).frame(width: 15, height: 15)))
                    .shadow(color: .black.opacity(0.3), radius: 15, y: 12)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 12) {
                        Text(hub.name).font(.zed(34, .heavy)).tracking(-0.8).foregroundStyle(Palette.textPrimary)
                        OutlineTag(text: "NETWORK", tint: Palette.textSecondary)
                    }
                    HStack(spacing: 18) {
                        stat("\(hub.feeds.count)", "live feeds")
                        stat("\(hub.shows.count)", "shows in library")
                        stat("\(hub.stations.count)", "radio stations")
                    }
                }
            }
            Text(hub.blurb).font(.zed(13)).lineSpacing(3).foregroundStyle(Palette.textSecondary).frame(maxWidth: 640, alignment: .leading)
            HStack(spacing: 10) {
                PrimaryButton(title: "Watch Live") { model.watchLive(MockData.channels[0]) }
                GlassButton(title: following ? "Following" : "Follow", systemImage: following ? "checkmark" : "plus") { following.toggle() }
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        Text("\(Text(value).font(.zed(12.5, .bold)).foregroundStyle(Palette.textPrimary)) \(label)")
            .font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
    }

    private func feedCard(_ feed: ChannelHub.Feed) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtPlaceholder(hue: hub.hue)
                .frame(width: 196, height: 110)
                .overlay(alignment: .topLeading) { LiveBadge(compact: true).padding(8) }
                .overlay(alignment: .topTrailing) {
                    Text(feed.tag).font(.mono(9, .bold)).foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 5)).padding(8)
                }
                .overlay(alignment: .bottom) { ThumbnailProgress(value: feed.progress, tint: Palette.live) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(feed.title).font(.zCardTitle).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 7)
            Text("Now: \(feed.now) · \(feed.detail)").font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary).padding(.top, 2)
        }
        .frame(width: 196, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func showCard(_ show: ChannelHub.Show) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtPlaceholder()
                .frame(width: 110, height: 110)
                .overlay(alignment: .topLeading) {
                    Text(show.kind).font(.mono(9, .bold)).foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 5)).padding(8)
                }
                .overlay(alignment: .bottom) { if show.progress > 0 { ThumbnailProgress(value: show.progress) } }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(show.title).font(.zed(13.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 7)
            Text(show.meta).font(.zed(11.5)).lineLimit(1).foregroundStyle(Palette.textSecondary).padding(.top, 2)
        }
        .frame(width: 110, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Channel lineup browser (design 17a): search 218 channels, source filter, add to favorites.
struct ChannelLineupView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var filter = "All Sources"

    private var channels: [LineupChannel] {
        MockData.lineup.filter { channel in
            (query.isEmpty || channel.name.localizedCaseInsensitiveContains(query) || channel.number.contains(query))
                && (filter == "All Sources" || (filter == "Favorites" ? isFavorite(channel) : channel.source == filter))
        }
    }

    private func isFavorite(_ channel: LineupChannel) -> Bool {
        model.favorites.contains { $0.number == channel.number }
    }

    var body: some View {
        List {
            Section {
                ForEach(channels) { channel in
                    HStack(spacing: 15) {
                        LetterTile(letter: channel.number, hue: channel.hue, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.name).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                            Text("\(channel.category) · \(channel.source)").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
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
                Picker("Source", selection: $filter) {
                    ForEach(["All Sources", "UHF Server", "M3U · IPTV", "Favorites"], id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .textCase(nil)
                .padding(.bottom, 6)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Palette.background.ignoresSafeArea())
        .searchable(text: $query, prompt: "Search 218 channels")
        .navigationTitle("Channel Lineup")
    }

    private func toggle(_ channel: LineupChannel) {
        if let index = model.favorites.firstIndex(where: { $0.number == channel.number }) {
            model.favorites.remove(at: index)
        } else {
            model.favorites.append(FavoriteChannel(number: channel.number, name: channel.name, category: channel.category, hue: channel.hue))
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
                        LetterTile(letter: channel.number, hue: channel.hue, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.name).font(.zed(16, .semibold)).foregroundStyle(Palette.textPrimary)
                            Text("Ch \(channel.number) · \(channel.category)").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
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
                Text("Drag to reorder — the guide and remote update live.").font(.zed(13)).textCase(nil)
            }

            Section {
                NavigationLink(value: LiveRoute.lineup) {
                    Label("Add from channel lineup", systemImage: "plus.circle")
                        .font(.zed(15, .semibold))
                }
            } footer: {
                Text("218 channels · UHF Server + M3U").font(.zCaption)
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
    case hub
    case lineup
    case favorites
    case dvr
}
