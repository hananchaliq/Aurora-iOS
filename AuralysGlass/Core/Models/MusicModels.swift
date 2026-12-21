import Foundation

// MARK: - Navigation & Tabs (Pixel-matched to Aurora Liquid Glass 4-Tab Dock)

enum AppTab: String, CaseIterable, Identifiable, Hashable {
    case beranda
    case cari
    case pustaka
    case kamu

    var id: String { rawValue }

    var title: String {
        switch self {
        case .beranda: return "Beranda"
        case .cari: return "Cari"
        case .pustaka: return "Pustaka"
        case .kamu: return "Kamu"
        }
    }

    var iconName: String {
        switch self {
        case .beranda: return "house.fill"
        case .cari: return "magnifyingglass"
        case .pustaka: return "music.note"
        case .kamu: return "person.fill"
        }
    }

    var unselectedIconName: String {
        switch self {
        case .beranda: return "house"
        case .cari: return "magnifyingglass"
        case .pustaka: return "music.note"
        case .kamu: return "person"
        }
    }
}

enum AppRoute: Hashable {
    case collection(MusicCollectionItem)
    case localPlaylist(LocalPlaylist)
    case history
    case stats
    case audioFX
    case settings
    case liquidGlassSettings
}

// MARK: - Core Music Entities

struct Track: Identifiable, Codable, Hashable, Sendable {
    let id: String // YouTube videoId
    let title: String
    let artist: String
    let album: String?
    let durationSeconds: Double
    let thumbnailURL: URL?
    let browseId: String?
    let playlistId: String?
    let isExplicit: Bool
    let playCountEstimate: Int64?

    init(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        durationSeconds: Double = 0,
        thumbnailURL: URL? = nil,
        browseId: String? = nil,
        playlistId: String? = nil,
        isExplicit: Bool = false,
        playCountEstimate: Int64? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
        self.browseId = browseId
        self.playlistId = playlistId
        self.isExplicit = isExplicit
        self.playCountEstimate = playCountEstimate
    }

    var highResArtworkURL: URL? {
        guard let url = thumbnailURL else {
            return URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
        }
        let raw = url.absoluteString
        if raw.contains("googleusercontent.com") {
            let upgraded = raw.replacingOccurrences(
                of: #"=w\d+-h\d+[^&]*"#,
                with: "=w800-h800-l90-rj",
                options: .regularExpression
            )
            return URL(string: upgraded) ?? url
        }
        return url
    }

    var formattedDuration: String {
        guard durationSeconds > 0 else { return "" }
        let total = Int(durationSeconds.rounded())
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

enum CollectionKind: String, Codable, Hashable, Sendable {
    case playlist
    case album
    case artist
    case likedSongs
}

struct MusicCollectionItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let thumbnailURL: URL?
    let kind: CollectionKind
    let browseId: String

    var highResArtworkURL: URL? {
        guard let url = thumbnailURL else { return nil }
        let raw = url.absoluteString
        if raw.contains("googleusercontent.com") {
            let upgraded = raw.replacingOccurrences(
                of: #"=w\d+-h\d+[^&]*"#,
                with: "=w720-h720-l90-rj",
                options: .regularExpression
            )
            return URL(string: upgraded) ?? url
        }
        return url
    }
}

struct LocalPlaylist: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var title: String
    var tracks: [Track]
    var isSyncedWithYTMusic: Bool
    var remotePlaylistId: String?
    let createdAt: Date
    var updatedAt: Date?

    init(
        id: String,
        title: String,
        tracks: [Track],
        isSyncedWithYTMusic: Bool,
        remotePlaylistId: String?,
        createdAt: Date,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.tracks = tracks
        self.isSyncedWithYTMusic = isSyncedWithYTMusic
        self.remotePlaylistId = remotePlaylistId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

enum ShelfLayout: String, Sendable {
    case horizontalCards
    case quickPicksTracks
}

struct HomeShelf: Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let layout: ShelfLayout
    let tracks: [Track]
    let collections: [MusicCollectionItem]

    var isEmpty: Bool {
        tracks.isEmpty && collections.isEmpty
    }
}

struct CollectionDetail: Sendable {
    let item: MusicCollectionItem
    let description: String?
    let year: String?
    let tracks: [Track]
}

// MARK: - Search

enum SearchScope: String, CaseIterable, Identifiable {
    case youtube = "Online"
    case perangkat = "Perangkat"

    var id: String { rawValue }
}

enum SearchSource: String, CaseIterable, Identifiable, Sendable {
    case all = "Semua"
    case ytMusic = "YT Music"
    case spotify = "Spotify"

    var id: String { rawValue }
}

enum CacheStorageLimit: Int, CaseIterable, Identifiable, Codable, Sendable {
    case mb50 = 50
    case mb100 = 100
    case mb200 = 200
    case unlimited = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .mb50: return "50 MB"
        case .mb100: return "100 MB"
        case .mb200: return "200 MB"
        case .unlimited: return "Tanpa Batas"
        }
    }

    var maxBytes: Int64? {
        guard rawValue > 0 else { return nil }
        return Int64(rawValue) * 1024 * 1024
    }
}

enum SearchFilter: String, CaseIterable, Identifiable, Sendable {
    case songs = "Lagu"
    case playlists = "Playlist"
    case albums = "Album"
    case artists = "Artis"

    var id: String { rawValue }

    var innerTubeParams: String {
        switch self {
        case .songs: return "EgWKAQIIAWoMEAMQBBAJEAoQBRAV"
        case .albums: return "EgWKAQIYAWoMEAMQBBAJEAoQBRAV"
        case .artists: return "EgWKAQIgAWoMEAMQBBAJEAoQBRAV"
        case .playlists: return "EgeKAQQoAEABagwQAxAEEAkQChAFEBU="
        }
    }
}

struct SearchResults: Sendable {
    let tracks: [Track]
    let collections: [MusicCollectionItem]
}

// MARK: - Lyrics

struct LyricWordCue: Codable, Equatable, Sendable {
    let timeSeconds: Double
    let text: String
}

struct LyricLine: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let timeSeconds: Double?
    let text: String
    let wordCues: [LyricWordCue]?

    init(
        id: Int,
        timeSeconds: Double?,
        text: String,
        wordCues: [LyricWordCue]? = nil
    ) {
        self.id = id
        self.timeSeconds = timeSeconds
        self.text = text
        self.wordCues = wordCues
    }
}

struct TrackLyrics: Codable, Equatable, Sendable {
    let lines: [LyricLine]
    let isSynced: Bool
    let source: String
}

// MARK: - Playback, Tempo/Pitch & Metrolist Audio Settings

enum AudioQuality: String, CaseIterable, Identifiable, Codable, Sendable {
    case high = "Tinggi (AAC 128-256k)"
    case balanced = "Seimbang (AAC 128k)"
    case dataSaver = "Hemat Kuota (HE-AAC 48k)"

    var id: String { rawValue }

    var shortBadge: String {
        switch self {
        case .high: return "HI-RES AAC"
        case .balanced: return "AAC 128K"
        case .dataSaver: return "HE-AAC"
        }
    }
}

enum PlaybackMoodPreset: String, CaseIterable, Identifiable, Sendable {
    case ultraSlowed = "Ultra Slowed"
    case slowed = "Slowed"
    case normal = "Normal"
    case spedUp = "Sped Up"
    case nightcore = "Nightcore"

    var id: String { rawValue }

    var rate: Float {
        switch self {
        case .ultraSlowed: return 0.78
        case .slowed: return 0.87
        case .normal: return 1.00
        case .spedUp: return 1.15
        case .nightcore: return 1.24
        }
    }

    var pitchShiftEnabled: Bool {
        self != .normal
    }
}

/// Auvalys-inspired 5-Band EQ & Headphone Acoustic Profiles (`60Hz, 230Hz, 910Hz, 3.6kHz, 14kHz`)
enum AudioEQPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case flat = "Flat (Original)"
    case bassBoost = "Bass Boost"
    case phonkClub = "Phonk / Club"
    case vocalClarity = "Vokal Jernih"
    case airPodsIEM = "AirPods / IEM"
    case acoustic = "Akustik"
    case lateNight = "Late Night"
    case custom = "Kustom"

    var id: String { rawValue }

    var bandsDB: [Double] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0]
        case .bassBoost: return [6.5, 4.0, 0.5, 1.0, 2.0]
        case .phonkClub: return [7.5, 5.0, -1.0, 2.5, 4.5]
        case .vocalClarity: return [-1.5, 1.5, 4.5, 3.5, 1.0]
        case .airPodsIEM: return [3.0, 1.5, 0.5, 2.5, 3.5]
        case .acoustic: return [2.5, 1.0, 1.5, 3.0, 2.5]
        case .lateNight: return [4.0, 2.0, -1.5, 1.0, -2.0]
        case .custom: return [0, 0, 0, 0, 0]
        }
    }
}

enum AudioToneFilterMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off = "Jernih"
    case lofi = "Lo-Fi"
    case underwater = "Underwater"

    var id: String { rawValue }
}

enum AudioEffectTemplate: String, CaseIterable, Identifiable, Codable, Sendable {
    case original = "Original"
    case audio8D = "8D Audio"
    case slowedReverb = "Slowed + Reverb"
    case ultraSlowed = "Ultra Slowed"
    case spedUp = "Sped Up"
    case nightcore = "Nightcore"
    case bassBoost = "Bass Boost"
    case phonkClub = "Phonk / Club"
    case concertHall = "Concert Hall"
    case lofiRadio = "Lo-Fi Nostalgia"
    case underwater = "Underwater"
    case vocalStudio = "Vokal Studio"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .original: return "Suara murni studio"
        case .audio8D: return "Putar ruang 360° L↔R"
        case .slowedReverb: return "0.86x pitch + gema luas"
        case .ultraSlowed: return "0.76x dalam + sub-bass"
        case .spedUp: return "1.16x cepat & enerjik"
        case .nightcore: return "1.24x tinggi & cerah"
        case .bassBoost: return "Dentuman sub-bass kuat"
        case .phonkClub: return "Sub-bass + punch ruang"
        case .concertHall: return "Gema panggung live luas"
        case .lofiRadio: return "Hangat ala kaset retro"
        case .underwater: return "Teredam lembut & dalam"
        case .vocalStudio: return "Vokal jernih & fokus"
        }
    }

    var eqPreset: AudioEQPreset {
        switch self {
        case .original, .spedUp: return .flat
        case .audio8D: return .airPodsIEM
        case .slowedReverb, .lofiRadio: return .lateNight
        case .ultraSlowed, .bassBoost: return .bassBoost
        case .nightcore, .vocalStudio: return .vocalClarity
        case .phonkClub: return .phonkClub
        case .concertHall: return .acoustic
        case .underwater: return .custom
        }
    }

    var bandsDB: [Double] {
        switch self {
        case .original: return [0, 0, 0, 0, 0]
        case .audio8D: return [2.5, 1.5, 0.5, 2.5, 3.5]
        case .slowedReverb: return [4.5, 2.5, -1.0, 0.5, -1.0]
        case .ultraSlowed: return [6.5, 4.0, -1.5, 0.0, -2.0]
        case .spedUp: return [1.5, 0.5, 1.0, 2.0, 2.5]
        case .nightcore: return [2.0, 1.0, 2.0, 3.5, 4.0]
        case .bassBoost: return [8.0, 5.0, 0.5, 1.0, 2.0]
        case .phonkClub: return [7.5, 5.0, -1.0, 2.5, 4.5]
        case .concertHall: return [3.0, 1.5, 1.5, 3.0, 3.5]
        case .lofiRadio: return [2.0, 3.0, 1.5, -3.5, -6.5]
        case .underwater: return [5.5, 2.0, -4.0, -8.0, -10.0]
        case .vocalStudio: return [-1.5, 1.5, 5.0, 4.0, 1.5]
        }
    }

    var rate: Float {
        switch self {
        case .slowedReverb: return 0.86
        case .ultraSlowed: return 0.76
        case .spedUp: return 1.16
        case .nightcore: return 1.24
        case .lofiRadio: return 0.96
        case .underwater: return 0.94
        default: return 1.0
        }
    }

    var pitchShift: Bool {
        switch self {
        case .slowedReverb, .ultraSlowed, .spedUp, .nightcore, .lofiRadio, .underwater:
            return true
        default:
            return false
        }
    }

    var spatial8D: Bool { self == .audio8D }

    var reverbWet: Double {
        switch self {
        case .original: return 0.0
        case .audio8D: return 0.32
        case .slowedReverb: return 0.52
        case .ultraSlowed: return 0.58
        case .spedUp: return 0.08
        case .nightcore: return 0.14
        case .bassBoost: return 0.05
        case .phonkClub: return 0.22
        case .concertHall: return 0.65
        case .lofiRadio: return 0.25
        case .underwater: return 0.45
        case .vocalStudio: return 0.12
        }
    }

    var toneFilter: AudioToneFilterMode {
        switch self {
        case .lofiRadio: return .lofi
        case .underwater: return .underwater
        default: return .off
        }
    }
}

enum LyricsTranslationLanguage: String, CaseIterable, Identifiable, Sendable {
    case off = "Asli"
    case indonesian = "Indonesia"
    case english = "English"

    var id: String { rawValue }

    var targetCode: String? {
        switch self {
        case .off: return nil
        case .indonesian: return "id"
        case .english: return "en"
        }
    }
}

enum ShuffleMode: Int, CaseIterable, Codable, Sendable {
    case off = 0
    case standard = 1
    case smart = 2

    var next: ShuffleMode {
        switch self {
        case .off: return .standard
        case .standard: return .smart
        case .smart: return .off
        }
    }

    var title: String {
        switch self {
        case .off: return "Acak Nonaktif"
        case .standard: return "Acak Aktif"
        case .smart: return "Acak Pintar ✨"
        }
    }

    var toastSubtitle: String {
        switch self {
        case .off: return "Acak dimatikan • Urutan normal"
        case .standard: return "Acak aktif • Mengacak antrean"
        case .smart: return "Acak Pintar ✨ • Lagu senada & riwayat YT Music"
        }
    }
}

enum QueueSource: String, Sendable {
    case home
    case search
    case playlist
    case library
}

enum RepeatMode: Int, CaseIterable, Codable, Sendable {
    case off = 0
    case all = 1
    case one = 2

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var iconName: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

enum LikeStatus: String, Sendable {
    case like = "LIKE"
    case indifferent = "INDIFFERENT"
    case dislike = "DISLIKE"
}

// MARK: - Metrolist SponsorBlock & Stats Models

struct SponsorBlockSegment: Equatable, Sendable {
    let startSeconds: Double
    let endSeconds: Double
    let category: String
}

struct PlayHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let track: Track
    let playedAt: Date
    let listenedSeconds: Double
}

struct TrackPlayStat: Identifiable, Codable, Hashable, Sendable {
    var id: String { track.id }
    let track: Track
    var playCount: Int
    var totalSeconds: Double
    var lastPlayedAt: Date
}

// MARK: - Authentication Session

struct YTMusicAccountProfile: Codable, Equatable, Sendable {
    let displayName: String
    let handle: String?
    let avatarURL: URL?
}

struct YTMusicSession: Codable, Equatable, Sendable {
    let cookies: [String: String]
    let updatedAt: Date
    var profile: YTMusicAccountProfile?

    var sapisid: String? {
        cookies["SAPISID"] ?? cookies["__Secure-3PAPISID"]
    }

    var cookieHeaderValue: String {
        cookies
            .sorted(by: { $0.key < $1.key })
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "; ")
    }

    var isValid: Bool {
        sapisid != nil && !cookies.isEmpty
    }
}

// MARK: - Offline Track Record

struct OfflineTrackRecord: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let track: Track
    let localFilename: String
    let fileSizeBytes: Int64
    let downloadedAt: Date
}
