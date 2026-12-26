import Foundation

/// Placeholder content for design turns 4a–19a.
extension MockData {
    // MARK: DVR (5a, 6a, 7a, 17a)

    static let recordings: [Recording] = [
        Recording(title: "Midnight Frequency", subtitle: "Apex One · S3 E1", date: "Rec. last night", duration: "1h 15m", progress: 0, badge: "NEW", hue: 170, sizeGB: 3.2),
        Recording(title: "Harbor FC v Vale", subtitle: "Lumen Sports · Full match", date: "Rec. Sun", duration: "2h 08m", progress: 0.4, badge: "LIVE REC", hue: 25, sizeGB: 5.6),
        Recording(title: "The Coastal Line", subtitle: "Meridian · S2 E5", date: "Rec. Fri", duration: "52m", progress: 1, badge: "", hue: 150, sizeGB: 1.9),
        Recording(title: "World in Focus", subtitle: "Vertex News · Special", date: "Rec. Fri", duration: "58m", progress: 0, badge: "NEW", hue: 210, sizeGB: 2.1),
        Recording(title: "Wildlands", subtitle: "Cascade · S1 E2", date: "Rec. Thu", duration: "48m", progress: 0.72, badge: "", hue: 130, sizeGB: 1.6),
        Recording(title: "Deep Field", subtitle: "Meridian · S3 E1", date: "Rec. Wed", duration: "1h 02m", progress: 0, badge: "NEW", hue: 190, sizeGB: 2.4),
    ]

    static let scheduled: [ScheduledRecording] = [
        ScheduledRecording(title: "Nightwatch News", channel: "Apex One", when: "Tonight · 9:45", isSeries: false),
        ScheduledRecording(title: "The Late Brief", channel: "Vertex News", when: "Daily · 8:00", isSeries: true),
        ScheduledRecording(title: "Reels After Dark", channel: "Nocturne", when: "Fri · 8:00", isSeries: true),
    ]

    static let conflicts: [ConflictItem] = [
        ConflictItem(title: "Midnight Frequency", channel: "02 Apex One", time: "8:00 – 9:15", keep: true),
        ConflictItem(title: "Harbor FC v Vale", channel: "07 Lumen Sports", time: "7:45 – 10:00", keep: true),
        ConflictItem(title: "The Late Brief", channel: "12 Vertex News", time: "8:00 – 8:30", keep: false),
    ]

    static let storageItems: [StorageItem] = [
        StorageItem(title: "Harbor FC — Season Pass", count: "6 recordings", size: "14.2 GB"),
        StorageItem(title: "World in Focus", count: "3 recordings", size: "5.8 GB"),
        StorageItem(title: "Wildlands", count: "2 recordings", size: "3.1 GB"),
        StorageItem(title: "The Coastal Line", count: "5 recordings", size: "9.4 GB"),
    ]

    static let dvrProviders: [DVRProvider] = [
        DVRProvider(name: "Local DVR", detail: "This device · 128 GB used of 256 GB", letter: "L", hue: 150, needsSignIn: false),
        DVRProvider(name: "Transfuse Server", detail: "UHF server · network DVR · 1.2 TB", letter: "T", hue: 170, needsSignIn: false),
        DVRProvider(name: "Network Storage (NAS)", detail: "SMB · nas.local/dvr · 4 TB", letter: "N", hue: 200, needsSignIn: true),
        DVRProvider(name: "Google Drive", detail: "alex@gmail.com · 84 GB free", letter: "G", hue: 130, needsSignIn: true),
        DVRProvider(name: "OneDrive", detail: "Microsoft 365 · 1 TB", letter: "O", hue: 220, needsSignIn: true),
        DVRProvider(name: "Dropbox", detail: "Personal · 2 TB", letter: "D", hue: 210, needsSignIn: true),
    ]

    static let exportTargets: [(name: String, systemImage: String)] = [
        ("Files", "folder"), ("Photos", "photo.on.rectangle"), ("Jellyfin", "server.rack"), ("AirDrop", "airplayaudio"),
    ]

    // MARK: Live (7a, 17a, 19a)

    static let cbc = ChannelHub(
        name: "CBC",
        blurb: "Canada's public broadcaster. Live news & local feeds, on-demand comedy and drama from your library, and two radio stations — all in one place.",
        hue: 5,
        feeds: [
            .init(title: "CBC News Network", now: "The National", detail: "News · Live", tag: "24/7", progress: 0.40),
            .init(title: "CBC TV — Local", now: "Dragons' Den", detail: "CBUT Vancouver", tag: "HD", progress: 0.62),
            .init(title: "CBC Gem — Comedy", now: "This Hour Has 22 Minutes", detail: "FAST channel", tag: "FAST", progress: 0.18),
            .init(title: "CBC Gem — Drama", now: "Heartland", detail: "FAST channel", tag: "FAST", progress: 0.75),
        ],
        shows: [
            .init(title: "This Hour Has 22 Minutes", meta: "S31 · 14 episodes", kind: "Comedy", progress: 0),
            .init(title: "Schitt's Creek", meta: "6 seasons · 80 eps", kind: "Comedy", progress: 0.34),
            .init(title: "Kim's Convenience", meta: "5 seasons · 65 eps", kind: "Comedy", progress: 0),
            .init(title: "Murdoch Mysteries", meta: "S17 · 24 episodes", kind: "Drama", progress: 0.12),
            .init(title: "Heartland", meta: "S18 · 15 episodes", kind: "Drama", progress: 0.88),
            .init(title: "The National — Archive", meta: "120+ recordings", kind: "News", progress: 0),
        ],
        stations: [
            RadioStation(name: "CBC Radio One", detail: "Talk · News · 88.1 FM", nowPlaying: "As It Happens", listeners: "9.8k", hue: 25),
            RadioStation(name: "CBC Music", detail: "Music · 105.7 FM", nowPlaying: "Mornings with Saroja", listeners: "4.1k", hue: 285),
        ]
    )

    static let programSynopsis = "A late-night radio host starts receiving broadcasts that haven't happened yet. As the calls grow more specific, Daniel Vance must decide whether to warn the city — or keep listening. Season 3 premiere."

    static let cast: [CastMember] = [
        CastMember(name: "Elias Marr", role: "Daniel Vance", hue: 170),
        CastMember(name: "Nadia Okonkwo", role: "Dr. Reyes", hue: 30),
        CastMember(name: "Tomas Brandt", role: "The Caller", hue: 210),
        CastMember(name: "Sora Whitfield", role: "Junie", hue: 150),
        CastMember(name: "Marcus Lee", role: "Chief Alvarez", hue: 320),
        CastMember(name: "Priya Anand", role: "Wren", hue: 90),
    ]

    static let programDetails: [(key: String, value: String)] = [
        ("Original air date", "July 7, 2026"), ("Network", "Apex One"), ("Studio", "Longwave Pictures"),
        ("Created by", "H. Calloway"), ("Directed by", "R. Sato"), ("Written by", "H. Calloway, M. Vise"),
        ("Genre", "Drama · Mystery · Sci-Fi"), ("Rating", "TV-14 (L, V)"), ("Runtime", "1h 15m"),
        ("Audio", "Dolby Digital+ 5.1 · EN, FR"), ("Subtitles", "EN CC, FR, ES"), ("Available", "Live · DVR · Restart"),
    ]

    static let episodes: [Episode] = [
        Episode(number: 1, title: "Static Bloom", duration: "75m", isLive: true),
        Episode(number: 2, title: "The Undertone", duration: "48m", isLive: false),
        Episode(number: 3, title: "Feedback", duration: "52m", isLive: false),
        Episode(number: 4, title: "Dead Air", duration: "49m", isLive: false),
        Episode(number: 5, title: "The Last Broadcast", duration: "58m", isLive: false),
    ]

    static let moreLikeThis: [Suggestion] = [
        Suggestion(title: "The Signal", offer: "In your library", owned: true, hue: 170),
        Suggestion(title: "Static", offer: "In your library", owned: true, hue: 220),
        Suggestion(title: "Cold Harbor", offer: "Rent · $4.99", owned: false, hue: 20),
        Suggestion(title: "Nightwatch", offer: "Buy · $12.99", owned: false, hue: 300),
        Suggestion(title: "The Undertow", offer: "In your library", owned: true, hue: 160),
        Suggestion(title: "Paper Moons", offer: "Rent · $3.99", owned: false, hue: 40),
    ]

    static let lineup: [LineupChannel] = [
        LineupChannel(number: "02", name: "Apex One", category: "Drama", source: "UHF Server", hue: 170, isFavorite: true),
        LineupChannel(number: "04", name: "Meridian", category: "Docuseries", source: "UHF Server", hue: 190, isFavorite: false),
        LineupChannel(number: "07", name: "Lumen Sports", category: "Sports", source: "UHF Server", hue: 30, isFavorite: true),
        LineupChannel(number: "09", name: "Nocturne", category: "Movies", source: "M3U · IPTV", hue: 285, isFavorite: true),
        LineupChannel(number: "12", name: "Vertex News", category: "News", source: "M3U · IPTV", hue: 210, isFavorite: true),
        LineupChannel(number: "16", name: "Cascade", category: "Nature", source: "UHF Server", hue: 150, isFavorite: true),
        LineupChannel(number: "18", name: "Kaleido Kids", category: "Kids", source: "UHF Server", hue: 45, isFavorite: false),
        LineupChannel(number: "21", name: "CBC", category: "General", source: "M3U · IPTV", hue: 350, isFavorite: true),
        LineupChannel(number: "24", name: "Aria Classical", category: "Music", source: "M3U · IPTV", hue: 320, isFavorite: false),
        LineupChannel(number: "27", name: "Terra Docs", category: "Documentary", source: "UHF Server", hue: 130, isFavorite: false),
    ]

    static let favorites: [FavoriteChannel] = [
        FavoriteChannel(number: "02", name: "Apex One", category: "Drama · HD", hue: 170),
        FavoriteChannel(number: "07", name: "Lumen Sports", category: "Sports · HD", hue: 30),
        FavoriteChannel(number: "12", name: "Vertex News", category: "News", hue: 210),
        FavoriteChannel(number: "21", name: "CBC", category: "General · HD", hue: 350),
        FavoriteChannel(number: "16", name: "Cascade", category: "Nature · 4K", hue: 150),
        FavoriteChannel(number: "09", name: "Nocturne", category: "Movies", hue: 285),
    ]

    static let multiviewFeeds: [MultiviewFeed] = [
        MultiviewFeed(id: "apex", title: "Midnight Frequency", channel: "02 · Apex One", hue: 170),
        MultiviewFeed(id: "lumen", title: "Harbor FC v Vale", channel: "07 · Lumen Sports", hue: 30),
        MultiviewFeed(id: "vertex", title: "The Late Brief", channel: "12 · Vertex News", hue: 210),
        MultiviewFeed(id: "cascade", title: "Wildlands", channel: "16 · Cascade", hue: 150),
        MultiviewFeed(id: "nocturne", title: "Reels After Dark", channel: "09 · Nocturne", hue: 285),
    ]

    // MARK: Audio (4a, 7a–11a)

    static let podcastChapters: [Chapter] = [
        Chapter(title: "Cold open", time: "0:00", fraction: 0),
        Chapter(title: "The Frozen Sound", time: "2:14", fraction: 0.06),
        Chapter(title: "Interview: H. Sorenson", time: "11:40", fraction: 0.31),
        Chapter(title: "Listener letters", time: "26:05", fraction: 0.69),
        Chapter(title: "Next week", time: "35:18", fraction: 0.93),
    ]

    static let transcript: [TranscriptLine] = [
        TranscriptLine(speaker: "HOST", text: "The ice did not creak so much as it spoke. We were four nights in when the compass finally gave up.", time: "02:14"),
        TranscriptLine(speaker: "GUEST", text: "Right — and that's the thing people miss about the far north. It isn't silent. It's loud in a register you have to learn.", time: "02:31"),
        TranscriptLine(speaker: "HOST", text: "You described it once as “the grammar of a thing that has no interest in being understood.”", time: "02:48"),
        TranscriptLine(speaker: "GUEST", text: "I stand by that. The sound comes from a direction, and then it doesn't. You stop trusting north.", time: "03:05"),
    ]

    static let lyrics: [LyricLine] = [
        "Set out before the harbor lights came on",
        "Counting every window still awake",
        "You said the tide would carry us along",
        "I said the tide takes more than it gives back",
        "And the water turns to glass at half past four",
        "Every wave a promise we forgot",
    ].map { LyricLine(text: $0) }

    static let tourDates: [TourDate] = [
        TourDate(day: "18", month: "JUL", city: "Vancouver, BC", venue: "The Commodore", status: .tickets),
        TourDate(day: "21", month: "JUL", city: "Seattle, WA", venue: "Neptune Theatre", status: .tickets),
        TourDate(day: "24", month: "JUL", city: "Portland, OR", venue: "Crystal Ballroom", status: .low),
        TourDate(day: "27", month: "JUL", city: "San Francisco, CA", venue: "The Fillmore", status: .soldOut),
        TourDate(day: "02", month: "AUG", city: "Los Angeles, CA", venue: "The Wiltern", status: .tickets),
    ]

    static let discography: [Album] = [
        Album(title: "Slow Tides", artist: "2025", hue: 165),
        Album(title: "Harbor Sessions", artist: "2023", hue: 200),
        Album(title: "Undertow EP", artist: "2021", hue: 40),
        Album(title: "First Light", artist: "2019", hue: 300),
    ]

    static let coverFlow: [Album] = [
        Album(title: "Paper Cities", artist: "The Everlows", hue: 230),
        Album(title: "North Signal", artist: "Coben", hue: 190),
        Album(title: "Slow Tides", artist: "Marah Vane", hue: 165),
        Album(title: "Amber Route", artist: "Sol Vera", hue: 40),
        Album(title: "Nightgraft", artist: "Two Rivers", hue: 265),
        Album(title: "Held Light", artist: "Mara K.", hue: 320),
    ]

    static let playlistTracks: [PlaylistTrack] = [
        PlaylistTrack(number: 1, title: "Harbor Lights", artist: "Marah Vane", duration: "3:42"),
        PlaylistTrack(number: 2, title: "North Signal", artist: "Coben", duration: "4:05"),
        PlaylistTrack(number: 3, title: "Slow Tide", artist: "Marah Vane", duration: "3:18"),
        PlaylistTrack(number: 4, title: "Amber Route", artist: "Sol Vera", duration: "5:12"),
        PlaylistTrack(number: 5, title: "Held Light", artist: "Mara K.", duration: "2:58"),
        PlaylistTrack(number: 6, title: "Paper Cities", artist: "The Everlows", duration: "3:49"),
        PlaylistTrack(number: 7, title: "Nightgraft", artist: "Two Rivers", duration: "4:33"),
    ]

    static let smartTracks: [PlaylistTrack] = [
        PlaylistTrack(number: 1, title: "Harbor Lights", artist: "Marah Vane", duration: "3:42", reason: "You liked this"),
        PlaylistTrack(number: 2, title: "Amber Route", artist: "Sol Vera", duration: "5:12", reason: "You liked this"),
        PlaylistTrack(number: 3, title: "North Signal", artist: "Coben", duration: "4:05", reason: "Similar to your likes"),
        PlaylistTrack(number: 4, title: "Held Light", artist: "Mara K.", duration: "2:58", reason: "Coastal folk · your genre"),
        PlaylistTrack(number: 5, title: "First Light", artist: "Marah Vane", duration: "3:30", reason: "More from Marah Vane"),
        PlaylistTrack(number: 6, title: "Driftwood", artist: "M. Hale", duration: "4:12", reason: "Rated ♥ in tuner"),
    ]

    static let playlists: [Playlist] = [
        Playlist(title: "Late Drive", count: 48, hue: 170),
        Playlist(title: "Deep Focus", count: 62, hue: 210),
        Playlist(title: "Rainy Sundays", count: 31, hue: 250),
        Playlist(title: "Harbor Sessions", count: 19, hue: 200),
        Playlist(title: "Morning Slow", count: 24, hue: 40),
    ]

    static let madeForYou: [Mix] = [
        Mix(title: "Daily Mix 1", subtitle: "Marah Vane, Coben, Sol Vera…", hue: 300),
        Mix(title: "Daily Mix 2", subtitle: "The Everlows, Two Rivers…", hue: 200),
        Mix(title: "Late Night", subtitle: "Ambient · downtempo", hue: 265),
        Mix(title: "Discovery", subtitle: "Fresh for you this week", hue: 150),
        Mix(title: "Coastal Folk", subtitle: "Your on-repeat genre", hue: 25),
    ]

    static let becauseYouListened: [Album] = [
        Album(title: "North Signal", artist: "Coben", hue: 190),
        Album(title: "Amber Route", artist: "Sol Vera", hue: 60),
        Album(title: "Held Light", artist: "Mara K.", hue: 320),
        Album(title: "Paper Cities", artist: "The Everlows", hue: 230),
        Album(title: "Nightgraft", artist: "Two Rivers", hue: 265),
        Album(title: "First Light", artist: "Marah Vane", hue: 300),
    ]

    static let lyricResults: [LyricResult] = [
        LyricResult(title: "Harbor Lights", artist: "Marah Vane", before: "You said the tide would ", hit: "carry us along", after: ""),
        LyricResult(title: "The Undertow", artist: "M. Rees", before: "and the current pulls, it will ", hit: "carry us", after: " under"),
        LyricResult(title: "Ferry Song", artist: "Coben", before: "let the slow water ", hit: "carry us", after: " home tonight"),
    ]

    static let tasteCards: [Album] = [
        Album(title: "Understory", artist: "P. Lund", hue: 150),
        Album(title: "Winter Count", artist: "S. Okoro", hue: 265),
        Album(title: "The Salt Road", artist: "K. Amara", hue: 25),
        Album(title: "Driftwood", artist: "M. Hale", hue: 200),
        Album(title: "Ninth Harbor", artist: "R. Vale", hue: 300),
    ]

    static let eqFrequencies = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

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

    static let recentlyPlayed: [PlayedTrack] = [
        PlayedTrack(title: "So What", artist: "Miles Davis", time: "11:42"),
        PlayedTrack(title: "A Love Supreme, Pt. 1", artist: "John Coltrane", time: "11:31"),
        PlayedTrack(title: "Take Five", artist: "Dave Brubeck", time: "11:24"),
        PlayedTrack(title: "Blue in Green", artist: "Bill Evans", time: "11:18"),
        PlayedTrack(title: "Naima", artist: "John Coltrane", time: "11:09"),
        PlayedTrack(title: "Round Midnight", artist: "Thelonious Monk", time: "11:01"),
    ]

    static let radioSchedule: [ScheduleSlot] = [
        ScheduleSlot(title: "The Midday Show", when: "Now – 1:00", onAir: true),
        ScheduleSlot(title: "Afternoon Sound", when: "1:00 – 4:00", onAir: false),
        ScheduleSlot(title: "Drive w/ Kora", when: "4:00 – 7:00", onAir: false),
    ]

    // MARK: Books, For You, Subtitles (4a, 10a)

    static let storeBooks: [StoreBook] = [
        StoreBook(title: "The Salt Road", author: "K. Amara", isNew: true, hue: 25),
        StoreBook(title: "Ninth Harbor", author: "R. Vale", isNew: false, hue: 300),
        StoreBook(title: "Understory", author: "P. Lund", isNew: true, hue: 150),
        StoreBook(title: "The Tin Almanac", author: "J. Reyes", isNew: false, hue: 45),
        StoreBook(title: "Winter Count", author: "S. Okoro", isNew: false, hue: 265),
        StoreBook(title: "Driftwood", author: "M. Hale", isNew: true, hue: 200),
    ]

    static let becauseYouWatched: [Movie] = [
        Movie(title: "Paper Moons", year: 2024, runtime: "", formats: ["HDR"], synopsis: ""),
        Movie(title: "The Undertow", year: 2023, runtime: "", formats: [], synopsis: ""),
        Movie(title: "Glasshouse", year: 2025, runtime: "", formats: ["4K"], synopsis: ""),
        Movie(title: "Long Way North", year: 2024, runtime: "", formats: [], synopsis: ""),
        Movie(title: "Static", year: 2025, runtime: "", formats: ["4K"], synopsis: ""),
        Movie(title: "Cinder & Ash", year: 2022, runtime: "", formats: [], synopsis: ""),
    ]

    static let podcastPicks: [Album] = [
        Album(title: "The Long Cut", artist: "On filmmaking", hue: 200),
        Album(title: "Signal / Noise", artist: "Tech & culture", hue: 285),
        Album(title: "Nightshift", artist: "True stories", hue: 25),
        Album(title: "Field Notes", artist: "Nature & travel", hue: 150),
    ]

    static let embeddedSubtitles: [SubtitleTrack] = [
        SubtitleTrack(language: "English", detail: "PGS · Full"),
        SubtitleTrack(language: "English (SDH)", detail: "SRT · Hearing"),
        SubtitleTrack(language: "Français", detail: "PGS · Full"),
        SubtitleTrack(language: "Español", detail: "SRT · Forced"),
    ]

    static let onlineSubtitles: [OnlineSubtitle] = [
        OnlineSubtitle(language: "English", uploader: "os_user_92", downloads: "48k", sync: "Perfect match"),
        OnlineSubtitle(language: "English (SDH)", uploader: "subcrew", downloads: "31k", sync: "Perfect match"),
        OnlineSubtitle(language: "Português", uploader: "legendas_br", downloads: "12k", sync: "Good"),
    ]

    static let audioTracks = ["English · Dolby Atmos", "English · Stereo", "Français · 5.1", "Commentary"]

    // MARK: Themes, profiles, devices (11a–14a)

    static let retroRows: [RetroRow] = [
        RetroRow(number: "208", callSign: "CBC-O", programmes: [.init(title: "NHL-Philad…", weight: 1), .init(title: "NHL-Colorado at Vancouver", weight: 2)]),
        RetroRow(number: "206", callSign: "CBC-M", programmes: [.init(title: "NHL-Philad…", weight: 1), .init(title: "NHL-Colorado at Vancouver", weight: 2)]),
        RetroRow(number: "205", callSign: "CTV-M", programmes: [.init(title: "Nip/Tuck", weight: 1), .init(title: "The Sopranos", weight: 2)], isSelected: true),
        RetroRow(number: "204", callSign: "GLB-H", programmes: [.init(title: "Code Name: Eternity", weight: 1), .init(title: "Global National with Kevin Ne…", weight: 1), .init(title: "Inside Entertainment", weight: 1)]),
        RetroRow(number: "203", callSign: "TSN-H", programmes: [.init(title: "SportsCentre", weight: 1.4), .init(title: "Boxing Tonight", weight: 1.6)]),
        RetroRow(number: "201", callSign: "CITY-T", programmes: [.init(title: "CityNews", weight: 1), .init(title: "Movie: The Undertow", weight: 2)]),
    ]

    static let surfList: [(number: String, callSign: String, now: String)] = [
        ("203", "TSN-H", "SportsCentre"), ("205", "CTV-M", "The Sopranos"), ("206", "CBC-M", "NHL — COL @ VAN"),
        ("208", "CBC-O", "NHL — COL @ VAN"), ("211", "DISC", "Wildlands"),
    ]

    static let devices: [Device] = [
        Device(name: "Siri Remote", kindLabel: "Apple TV Remote", kind: .remote, battery: 0.78, charging: false),
        Device(name: "DualSense", kindLabel: "Game Controller", kind: .controller, battery: 0.92, charging: true),
        Device(name: "Xbox Wireless", kindLabel: "Game Controller", kind: .controller, battery: 0.34, charging: false),
        Device(name: "AirPods Pro", kindLabel: "Headphones", kind: .earbuds, battery: 0.61, charging: false),
        Device(name: "WH-1000XM5", kindLabel: "Headphones", kind: .headphones, battery: 0.15, charging: false),
    ]

    static let profiles: [Profile] = [
        Profile(name: "Alex", role: "Admin", hue: 170, isKid: false, hasPIN: true),
        Profile(name: "Jordan", role: "Standard", hue: 210, isKid: false, hasPIN: false),
        Profile(name: "Sam", role: "Standard", hue: 150, isKid: false, hasPIN: false),
        Profile(name: "Riley", role: "Kids", hue: 40, isKid: true, hasPIN: false),
    ]

    static let kidsShows: [KidsShow] = [
        KidsShow(title: "Comet & the Cloud Kingdom", subtitle: "S1 · E3", emoji: "☄️", progress: 0.6, hue: 30),
        KidsShow(title: "Bramble Woods", subtitle: "S2 · E1", emoji: "🦊", progress: 0.25, hue: 150),
        KidsShow(title: "Robo Rascals", subtitle: "S1 · E7", emoji: "🤖", progress: 0.8, hue: 250),
        KidsShow(title: "Ocean Pals", subtitle: "S3 · E2", emoji: "🐳", progress: 0.4, hue: 210),
        KidsShow(title: "Dino Diggers", subtitle: "S1 · E4", emoji: "🦕", progress: 0.15, hue: 120),
        KidsShow(title: "Starlight Songs", subtitle: "Sing-along", emoji: "🎵", progress: 0.55, hue: 315),
    ]

    // MARK: Remote (14a–16a)

    static let vodChapters: [Chapter] = [
        Chapter(title: "Cold Open", time: "0:00", fraction: 0),
        Chapter(title: "The Harvest", time: "6:12", fraction: 0.08),
        Chapter(title: "Borrowed Light", time: "24:40", fraction: 0.33),
        Chapter(title: "The Chase", time: "58:20", fraction: 0.62),
        Chapter(title: "Dawn", time: "1:44:10", fraction: 0.88),
    ]
}
