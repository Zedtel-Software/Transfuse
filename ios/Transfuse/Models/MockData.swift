import Foundation

/// Placeholder content from the design prototype.
enum MockData {
    static let featured = Movie(
        title: "Neon Harvest", year: 2025, runtime: "1h 58m", formats: ["4K", "Dolby Vision"],
        synopsis: "A drought-struck valley, a night market that only opens under neon, and one harvest worth stealing."
    )

    static let jumpBackIn: [FeedItem] = [
        FeedItem(chip: "RESUME", kind: .film, title: "Neon Harvest", subtitle: "44m left · Film", progress: 0.38),
        FeedItem(chip: "LIVE", kind: .live, title: "Harbor FC v Vale", subtitle: "2nd Half · Lumen Sports", progress: nil),
        FeedItem(chip: "ALBUM", kind: .album, title: "Slow Tides", subtitle: "Marah Vane · 11 tracks", progress: nil),
        FeedItem(chip: "BOOK", kind: .book, title: "Long Way North", subtitle: "67% · Chapter 7", progress: 0.67),
        FeedItem(chip: "SERIES", kind: .series, title: "The Coastal Line", subtitle: "S2 · E5 · Next up", progress: nil),
        FeedItem(chip: "PODCAST", kind: .podcast, title: "Field Notes", subtitle: "Ep. 112 · 38 min", progress: nil),
    ]

    static let movies: [Movie] = [
        featured,
        Movie(title: "Paper Moons", year: 2024, runtime: "1h 46m", formats: ["HDR"], synopsis: ""),
        Movie(title: "The Undertow", year: 2023, runtime: "2h 04m", formats: [], synopsis: ""),
        Movie(title: "Glasshouse", year: 2025, runtime: "1h 39m", formats: ["4K"], synopsis: ""),
        Movie(title: "Cinder & Ash", year: 2022, runtime: "1h 52m", formats: [], synopsis: ""),
        Movie(title: "Long Way North", year: 2024, runtime: "2h 11m", formats: [], synopsis: ""),
        Movie(title: "Static", year: 2025, runtime: "1h 33m", formats: ["4K"], synopsis: ""),
    ]

    static let continueWatching: [ContinueItem] = [
        ContinueItem(title: "The Coastal Line", subtitle: "S2 · E4", progress: 0.42),
        ContinueItem(title: "Neon Harvest", subtitle: "44m left", progress: 0.38),
        ContinueItem(title: "Harbor FC — Highlights", subtitle: "Matchday 18", progress: 0.70),
        ContinueItem(title: "Wildlands", subtitle: "S1 · E2", progress: 0.15),
        ContinueItem(title: "The Late Brief", subtitle: "Tonight", progress: 0.55),
        ContinueItem(title: "Deep Field", subtitle: "S3 · E1", progress: 0.88),
    ]

    static let featuredLive = Channel(
        number: "02", name: "Apex One", category: "Drama",
        programmes: [
            Programme(title: "Midnight Frequency", time: "8:00 – 9:15", weight: 2.4, isLive: true),
            Programme(title: "The Signal", time: "9:15 – 9:45", weight: 1.2),
            Programme(title: "Nightwatch News", time: "9:45 – 10:15", weight: 1.4),
        ],
        progress: 0.62, remaining: "28m"
    )

    static let featuredLiveSynopsis = "A late-night radio host starts receiving broadcasts that haven't happened yet. Season 3 premiere, airing now on Apex One."

    static let channels: [Channel] = [
        featuredLive,
        Channel(number: "04", name: "Meridian", category: "Docuseries", programmes: [
            Programme(title: "The Coastal Line", time: "7:30 – 8:30", weight: 1.6, isLive: true),
            Programme(title: "Deep Field", time: "8:30 – 9:30", weight: 2),
            Programme(title: "Archive", time: "9:30 –", weight: 1.2),
        ], progress: 0.40, remaining: "22m"),
        Channel(number: "07", name: "Lumen Sports", category: "Live Sport", programmes: [
            Programme(title: "Harbor FC v Vale — 2nd Half", time: "7:45 – 10:00", weight: 3, isLive: true),
            Programme(title: "Full Time", time: "10:00 –", weight: 1.4),
        ], progress: 0.68, remaining: "31m"),
        Channel(number: "09", name: "Nocturne", category: "Film", programmes: [
            Programme(title: "Reels After Dark", time: "8:00 – 9:50", weight: 2.6, isLive: true),
            Programme(title: "Short Cuts", time: "9:50 –", weight: 1.4),
        ], progress: 0.74, remaining: "25m"),
        Channel(number: "12", name: "Vertex News", category: "News", programmes: [
            Programme(title: "The Late Brief", time: "8:00 – 8:30", weight: 1.2, isLive: true),
            Programme(title: "Markets Tonight", time: "8:30 – 9:00", weight: 1.2),
            Programme(title: "World in Focus", time: "9:00 – 10:00", weight: 2),
        ], progress: 0.55, remaining: "8m"),
        Channel(number: "16", name: "Cascade", category: "Nature", programmes: [
            Programme(title: "Wildlands", time: "7:00 – 8:30", weight: 1.4, isLive: true),
            Programme(title: "Tidepool", time: "8:30 – 9:30", weight: 2),
            Programme(title: "Nightfall", time: "9:30 –", weight: 1.2),
        ], progress: 0.30, remaining: "48m"),
    ]

    static let guideTimes = ["8:00", "8:45", "9:15", "9:45"]

    static let albums: [Album] = [
        Album(title: "Slow Tides", artist: "Marah Vane", hue: 165),
        Album(title: "Paper Cities", artist: "The Everlows", hue: 40),
        Album(title: "North Signal", artist: "Coben", hue: 200),
        Album(title: "Amber Route", artist: "Sol Vera", hue: 30),
        Album(title: "Nightgraft", artist: "Two Rivers", hue: 280),
        Album(title: "Held Light", artist: "Mara K.", hue: 140),
    ]

    static let nowPlayingTrack = Track(title: "Harbor Lights", artist: "Marah Vane", album: "Slow Tides", duration: 222)

    static let podcasts: [PodcastEpisode] = [
        PodcastEpisode(show: "Field Notes", episode: "Ep. 112 · The Frozen Sound", length: "38 min", progress: 0.24),
        PodcastEpisode(show: "The Long Cut", episode: "Ep. 47 · Editing the Edit", length: "1h 04m", progress: 0),
        PodcastEpisode(show: "Signal / Noise", episode: "Ep. 209 · After the Feed", length: "52 min", progress: 0.61),
        PodcastEpisode(show: "Nightshift", episode: "Ep. 8 · Graveyard Radio", length: "44 min", progress: 0),
    ]

    static let radioGenres = ["All", "News/Talk", "Jazz", "Ambient", "Classical", "Electronic", "Indie"]

    static let radioStations: [RadioStation] = [
        RadioStation(name: "Zedtel Web Radio", detail: "radio.example.com · Eclectic", nowPlaying: "The Night Shift", listeners: "1.2k", hue: 165),
        RadioStation(name: "KEXP 90.3", detail: "Seattle · Indie / Eclectic", nowPlaying: "The Midday Show", listeners: "12.4k", hue: 25),
        RadioStation(name: "NTS Radio 1", detail: "London · Underground", nowPlaying: "Slow Focus w/ Ravi", listeners: "8.1k", hue: 285),
        RadioStation(name: "Jazz24", detail: "24/7 Jazz", nowPlaying: "Miles Davis — So What", listeners: "5.6k", hue: 210),
        RadioStation(name: "SomaFM Drone", detail: "Ambient / Space", nowPlaying: "Deep Space One", listeners: "3.2k", hue: 190),
        RadioStation(name: "BBC World", detail: "News / Talk", nowPlaying: "Newshour", listeners: "21.7k", hue: 12),
    ]

    static let books: [Book] = [
        Book(title: "Long Way North", author: "H. Sorenson", progress: 0.67, chapter: "Chapter 7 · The Frozen Sound"),
        Book(title: "The Undertow", author: "M. Rees", progress: 0.12),
        Book(title: "Paper Cities", author: "A. Vale", progress: 0),
        Book(title: "Cinder & Ash", author: "J. Okafor", progress: 1),
        Book(title: "Held Light", author: "S. Marlow", progress: 0.44),
        Book(title: "North Signal", author: "D. Coben", progress: 0),
        Book(title: "The Frozen Sound", author: "H. Sorenson", progress: 0),
        Book(title: "Glasshouse", author: "R. Tan", progress: 0.88),
    ]

    static let readerParagraphs = [
        "The ice did not creak so much as it spoke — long, low vowels that rolled beneath the hull for hours after the sun had gone. Neel had stopped pretending to sleep. He lay listening, counting the pauses, learning the grammar of a thing that had no interest in being understood.",
        "By the fourth night the compass had given up entirely. It swung and settled, swung and settled, pointing at nothing in particular with the calm insistence of an instrument that knows it is broken and no longer cares. North, it seemed to say, was a rumor. There was only the sound, and the direction the sound came from, and the direction it did not.",
        "In the morning they found the first of the markers — a cairn of black stone, salt-bleached and leaning, with something folded carefully into its heart.",
    ]

    static let integrationGroups: [IntegrationGroup] = [
        IntegrationGroup(label: "Media Sources", rows: [
            Integration(name: "Jellyfin", detail: "home.local · 12,480 items synced", letter: "J", hue: 268, action: .connected, actionTitle: "Connected"),
            Integration(name: "Transfuse Server", detail: "UHF live TV · 214 channels · EPG live", letter: "T", hue: 165, action: .connected, actionTitle: "Connected"),
            Integration(name: "Calibre", detail: "Your ebook library", letter: "C", hue: 30, action: .connect, actionTitle: "Connect"),
            Integration(name: "Import M3U Playlist", detail: "Load channels from a .m3u / .m3u8 file or URL", letter: "M", hue: 30, action: .chooseFile, actionTitle: "Choose File"),
            Integration(name: "Local Files", detail: "On-device library · 38 GB", letter: "L", hue: 150, action: .connected, actionTitle: "Connected"),
        ]),
        IntegrationGroup(label: "Metadata & Scrobbling", rows: [
            Integration(name: "Trakt", detail: "Scrobble what you watch · watch history", letter: "Tk", hue: 12, action: .connect, actionTitle: "Connect"),
            Integration(name: "TheTVDB", detail: "Series artwork & episode data for recordings", letter: "DB", hue: 150, action: .connect, actionTitle: "Set Up"),
            Integration(name: "OpenSubtitles", detail: "Find subtitles for anything you play", letter: "OS", hue: 95, action: .connect, actionTitle: "Set Up"),
            Integration(name: "API Keys", detail: "Keys for Trakt, TheTVDB and OpenSubtitles", letter: "K", hue: 220, action: .connect, actionTitle: "Edit"),
        ]),
        IntegrationGroup(label: "Network & Privacy", rows: [
            Integration(name: "VPN Exits", detail: "Route individual streams through a VPN location", letter: "V", hue: 205, action: .connect, actionTitle: "Set Up"),
        ]),
    ]

    static let sleepOptions: [SleepOption] = [
        SleepOption(label: "15 minutes", minutes: 15),
        SleepOption(label: "30 minutes", minutes: 30),
        SleepOption(label: "45 minutes", minutes: 45),
        SleepOption(label: "1 hour", minutes: 60),
        SleepOption(label: "End of episode", minutes: nil),
    ]

    // MARK: Playables

    static let neonHarvest = PlayableVideo(
        title: "Neon Harvest", subtitle: "2025 · 4K Dolby Vision · From Library",
        duration: 7080, position: 2678, chapterMarks: [0.22, 0.40, 0.68], upNext: "Paper Moons"
    )

    static let coastalLine = PlayableVideo(
        title: "The Coastal Line", subtitle: "S2 · E5 · Meridian",
        duration: 2880, position: 120,
        segments: [
            SkipSegment(kind: .intro, start: 0, end: 0.09),
            SkipSegment(kind: .commercial, start: 0.46, end: 0.57),
            SkipSegment(kind: .outro, start: 0.93, end: 1),
        ]
    )

    static func playable(for channel: Channel) -> PlayableVideo {
        let start = channel.now?.time.components(separatedBy: " ").first ?? "8:00"
        return PlayableVideo(
            title: channel.now?.title ?? channel.name,
            subtitle: "\(channel.number) · \(channel.name) · \(channel.now?.time ?? "")",
            isLive: true, duration: 4500, position: 4500 * channel.progress,
            programmeStart: start
        )
    }
}
