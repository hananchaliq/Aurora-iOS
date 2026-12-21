import Foundation

/// True Mood & Theme-Aware Smart Shuffle + Queue Curator (Aurora v1.6.0):
/// - Analyzes every track across 14 mood/genre clusters, language/script, and energy tier.
/// - Strictly gates history/liked familiarity by theme coherence so playing Phonk, Rock, Anime,
///   or Chill NEVER injects unrelated frequent pop songs.
/// - Applies play-count fatigue penalty against hyper-repeated local tracks and spaces artists
///   so identical artists never clump back-to-back.
enum SmartQueueCurator {
    static let minimumPopularPlayCount: Int64 = 80_000
    static let minMusicDurationSeconds: Double = 45
    static let maxMusicDurationSeconds: Double = 660

    enum MoodCluster: String, CaseIterable, Hashable, Sendable {
        case phonkFunk = "phonk_funk"
        case slowedAmbient = "slowed_ambient"
        case galauBallad = "galau_ballad"
        case indieChill = "indie_chill"
        case popIndo = "pop_indo"
        case dangdutKoplo = "dangdut_koplo"
        case hiphopRap = "hiphop_rap"
        case rnbSoul = "rnb_soul"
        case rockMetal = "rock_metal"
        case edmClub = "edm_club"
        case kpop = "kpop"
        case jpopAnime = "jpop_anime"
        case latinReggaeton = "latin_reggaeton"
        case instrumentalOST = "instrumental_ost"
    }

    enum TrackLanguage: String, Hashable, Sendable {
        case indonesian
        case english
        case korean
        case japanese
        case portugueseBrazil = "portuguese_brazil"
        case spanishLatin = "spanish_latin"
        case other
    }

    enum EnergyTier: Int, Hashable, Sendable {
        case calm = 0
        case mid = 1
        case high = 2
    }

    struct TrackThemeProfile: Equatable, Sendable {
        let clusters: Set<MoodCluster>
        let language: TrackLanguage
        let energy: EnergyTier
        let artists: Set<String>
    }

    // MARK: - Lexicons (14 Mood/Genre Clusters)

    private static let clusterKeywords: [MoodCluster: [String]] = [
        .phonkFunk: [
            "phonk", "drift", "brazilian", "montagem", "automotivo", "krushfunk", "funk",
            "mandelao", "mandelão", "baile", "proibidao", "jedag", "kordhell", "dvrst",
            "interworld", "kslv", "playaphonk", "sxmpra", "pharmacist", "ghostface playa",
            "dxrk", "hensonn", "moondeity", "prxsxnt", "bibi fogosa"
        ],
        .slowedAmbient: [
            "slowed", "super slowed", "ultra slowed", "reverb", "ambient", "dreamcore",
            "ethereal", "lofi", "lo-fi", "chillhop", "sleep", "study", "rain", "synthwave",
            "vaporwave", "daycore", "liminal", "atmospheric"
        ],
        .galauBallad: [
            "galau", "ballad", "sad", "patah hati", "rindu", "luka", "sepi", "pergi",
            "tak segampang", "sial", "hati-hati", "bertaut", "komang", "sisa rasa",
            "tak ingin usai", "rumah singgah", "pilu", "tangis", "mahalini", "lyodra",
            "tiara andini", "fabio asher", "anggi marito", "bernadya", "keisya levronka",
            "andmesh", "mahen", "virgoun", "adele", "lewis capaldi", "olivia rodrigo",
            "sam smith", "conan gray", "billie eilish"
        ],
        .indieChill: [
            "indie", "chill", "senja", "akustik", "acoustic", "unplugged", "coffee",
            "hindia", "feast", "nadin amizah", "pamungkas", "fiersa besari", "fourtwnty",
            "payung teduh", "kunto aji", "sal priadi", "reality club", "barasuara",
            "efek rumah kaca", "danilla", "arash buana", "clairo", "laufey", "beabadoobee",
            "mac demarco", "men i trust", "rex orange county", "cigarettes after sex",
            "the 1975", "tame impala", "boy pablo", "wave to earth"
        ],
        .popIndo: [
            "tulus", "mahalini", "tiara andini", "lyodra", "rizky febian", "juicy luicy",
            "sheila on 7", "dewa 19", "noah", "peterpan", "raisa", "isyana", "afgan",
            "rossa", "budi doremi", "ghea indrawari", "ziva magnolya", "jaz", "kahitna",
            "yovie", "yura yunita", "bernadya", "salma salsabil", "nyoman paul",
            "teh hijau", "monokrom", "interaksi", "separuh aku", "kangen", "laskar pelangi"
        ],
        .dangdutKoplo: [
            "dangdut", "koplo", "campursari", "jawa", "ambyar", "denny caknan",
            "happy asmara", "guyon waton", "ndarboy", "aftershine", "gilga sahid",
            "feel koplo", "via vallen", "nella kharisma", "difarina", "om adella",
            "new pallapa", "masdddho", "kartonyono", "los dol", "rungkad", "kisinan"
        ],
        .hiphopRap: [
            "hip hop", "hip-hop", "rap", "trap", "drill", "freestyle", "cypher", "bars",
            "kendrick lamar", "drake", "travis scott", "playboi carti", "future",
            "metro boomin", "kanye west", "eminem", "21 savage", "lil uzi",
            "j. cole", "j cole", "snoop dogg", "tupac", "2pac", "50 cent", "post malone",
            "rich brian", "central cee", "don toliver", "gunna", "lil baby", "tyler, the creator"
        ],
        .rnbSoul: [
            "r&b", "rnb", "soul", "neo-soul", "the weeknd", "sza", "frank ocean",
            "daniel caesar", "brent faiyaz", "giveon", "summer walker", "khalid",
            "h.e.r.", "keshi", "joji", "niki", "bruno mars", "chris brown", "usher",
            "beyonce", "beyoncé", "alicia keys", "miguel", "kali uchis", "bryson tiller"
        ],
        .rockMetal: [
            "rock", "metal", "punk", "grunge", "metalcore", "hardcore", "alt rock",
            "linkin park", "nirvana", "metallica", "slipknot", "bring me the horizon",
            "bmth", "avenged sevenfold", "green day", "my chemical romance", "paramore",
            "radiohead", "arctic monkeys", "muse", "foo fighters", "queen", "ac/dc",
            "guns n roses", "deftones", "system of a down", "red hot chili peppers",
            "coldplay", "imagine dragons", "blink-182", "fall out boy", "evanescence",
            "rammstein", "korn", "disturbed", "in the end", "numb"
        ],
        .edmClub: [
            "edm", "house", "techno", "trance", "dubstep", "dnb", "drum and bass",
            "club", "rave", "nightcore", "sped up", "speed up", "remix", "mashup",
            "martin garrix", "calvin harris", "avicii", "alan walker", "marshmello",
            "skrillex", "david guetta", "tiesto", "tiësto", "zedd", "kygo", "daft punk",
            "fred again", "illenium", "the chainsmokers", "alesso", "hardwell", "deadmau5"
        ],
        .kpop: [
            "kpop", "k-pop", "bts", "blackpink", "newjeans", "aespa", "ive",
            "stray kids", "twice", "seventeen", "le sserafim", "txt", "enhypen",
            "exo", "red velvet", "itzy", "g-idle", "(g)i-dle", "babymonster", "illit",
            "jungkook", "jimin", "jennie", "rosé", "lalisa", "bigbang", "nct", "ateez",
            "day6", "iu", "taeyeon", "zico", "psy", "kiss of life"
        ],
        .jpopAnime: [
            "jpop", "j-pop", "anime", "opening", "ending", "yoasobi",
            "ado", "kenshi yonezu", "radwimps", "king gnu", "vaundy", "fujii kaze",
            "aimyon", "eve", "official hige", "mrs. green apple", "creepy nuts",
            "yorushika", "zutomayo", "sawano", "one ok rock", "aimer",
            "kessoku band", "yuuri", "back number", "naruto", "jujutsu", "attack on titan",
            "demon slayer", "chainsaw man", "one piece", "bleach", "suzume", "your name"
        ],
        .latinReggaeton: [
            "latin", "reggaeton", "bachata", "salsa", "perreo", "despacito",
            "bad bunny", "feid", "karol g", "j balvin", "maluma", "daddy yankee",
            "rauw alejandro", "ozuna", "shakira", "luis fonsi", "anitta", "peso pluma",
            "myke towers", "quevedo", "rosalia", "rosalía", "corazon", "corazón"
        ],
        .instrumentalOST: [
            "ost", "soundtrack", "score", "piano", "orchestra", "violin", "cello",
            "symphony", "classical", "instrumental", "hans zimmer", "joe hisaishi",
            "yiruma", "ludovico einaudi", "max richter", "john williams", "theme"
        ]
    ]

    private static let relatedClusterPairs: Set<Set<MoodCluster>> = [
        [.popIndo, .galauBallad],
        [.popIndo, .indieChill],
        [.galauBallad, .indieChill],
        [.galauBallad, .slowedAmbient],
        [.indieChill, .slowedAmbient],
        [.indieChill, .rnbSoul],
        [.rnbSoul, .slowedAmbient],
        [.rnbSoul, .hiphopRap],
        [.phonkFunk, .edmClub],
        [.phonkFunk, .hiphopRap],
        [.phonkFunk, .slowedAmbient],
        [.edmClub, .latinReggaeton],
        [.kpop, .jpopAnime],
        [.kpop, .edmClub],
        [.rockMetal, .jpopAnime],
        [.dangdutKoplo, .popIndo],
        [.instrumentalOST, .slowedAmbient]
    ]

    private static let indonesianWords: Set<String> = [
        "hati", "cinta", "rindu", "luka", "senja", "sepi", "kenangan", "janji",
        "pergi", "kembali", "malam", "pagi", "kamu", "aku", "kita", "sial",
        "monokrom", "hijau", "jalan", "bertaut", "rumah", "singgah", "rasa",
        "sisa", "usai", "ingin", "tak", "tidak", "bukan", "sampai", "selamanya",
        "untukmu", "bersama", "pelangi", "bintang", "hujan", "langit", "jiwa",
        "kekasih", "bahagia", "terakhir", "menunggu", "berpisah", "sendiri"
    ]

    private static let spanishWords: Set<String> = [
        "amor", "corazon", "corazón", "noche", "contigo", "vida", "baila",
        "despacito", "siempre", "fuego", "luna", "quiero", "dime", "perreo"
    ]

    private static let portugueseBrazilWords: Set<String> = [
        "montagem", "automotivo", "mandelao", "mandelão", "baile", "proibidao",
        "proibidão", "novinha", "toma", "soca", "favela", "brasil", "brazilian"
    ]

    struct Context: Sendable {
        let seed: Track
        let radioCandidates: [Track]
        let ytMusicHistory: [Track]
        let likedTrackIDs: Set<String>
        let localRecent: [Track]
        let recentlyPlayedSessionIDs: Set<String>
        let localPlayCounts: [String: Int]
        let allowJitter: Bool

        init(
            seed: Track,
            radioCandidates: [Track],
            ytMusicHistory: [Track],
            likedTrackIDs: Set<String>,
            localRecent: [Track],
            recentlyPlayedSessionIDs: Set<String>,
            localPlayCounts: [String: Int] = [:],
            allowJitter: Bool = true
        ) {
            self.seed = seed
            self.radioCandidates = radioCandidates
            self.ytMusicHistory = ytMusicHistory
            self.likedTrackIDs = likedTrackIDs
            self.localRecent = localRecent
            self.recentlyPlayedSessionIDs = recentlyPlayedSessionIDs
            self.localPlayCounts = localPlayCounts
            self.allowJitter = allowJitter
        }
    }

    // MARK: - Theme Profiling & Compatibility

    static func themeProfile(for track: Track) -> TrackThemeProfile {
        let combined = "\(track.title) \(track.artist) \(track.album ?? "")"
        let lower = combined.lowercased()
        let artistLower = track.artist.lowercased()
        let wordTokens = Set(
            lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        )
        let artistTokens = Set(
            artistLower.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        )

        var clusters = Set<MoodCluster>()

        // Script detection (Korean Hangul / Japanese Kana)
        let hasHangul = combined.unicodeScalars.contains { scalar in
            (0xAC00...0xD7A3).contains(scalar.value)
                || (0x1100...0x11FF).contains(scalar.value)
                || (0x3130...0x318F).contains(scalar.value)
        }
        let hasKana = combined.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(scalar.value)
        }

        if hasHangul { clusters.insert(.kpop) }
        if hasKana { clusters.insert(.jpopAnime) }

        for (cluster, keywords) in clusterKeywords {
            if matchesAnyKeyword(keywords, inLower: lower, tokens: wordTokens) {
                clusters.insert(cluster)
            }
        }

        // Strict whole-token / context-gated handling for short ambiguous tokens (prevents "slowed" -> "ed ", "pop" -> "op ")
        let hasAnimeContext = hasKana
            || !wordTokens.isDisjoint(with: ["anime", "season", "opening", "ending", "ost"])
        if hasAnimeContext && (wordTokens.contains("op") || wordTokens.contains("ed") || artistTokens.contains("lisa")) {
            clusters.insert(.jpopAnime)
        }
        if (artistTokens.contains("dj") || artistTokens.contains("mc"))
            && (!wordTokens.isDisjoint(with: ["funk", "phonk", "montagem", "automotivo", "baile", "jedag", "remix", "brazilian"])) {
            clusters.insert(.phonkFunk)
        }

        // Language classification
        let language: TrackLanguage
        if hasHangul || clusters.contains(.kpop) {
            language = .korean
        } else if hasKana || clusters.contains(.jpopAnime) {
            language = .japanese
        } else if !portugueseBrazilWords.isDisjoint(with: wordTokens)
            || lower.contains("montagem")
            || lower.contains("automotivo")
            || (clusters.contains(.phonkFunk) && (artistTokens.contains("mc") || wordTokens.contains("brazil"))) {
            language = .portugueseBrazil
        } else if clusters.contains(.popIndo)
            || clusters.contains(.dangdutKoplo)
            || !indonesianWords.isDisjoint(with: wordTokens) {
            language = .indonesian
        } else if clusters.contains(.latinReggaeton) || !spanishWords.isDisjoint(with: wordTokens) {
            language = .spanishLatin
        } else if lower.unicodeScalars.allSatisfy({ $0.value < 0x0250 }) && !wordTokens.isEmpty {
            language = .english
        } else {
            language = .other
        }

        // Energy tier classification
        let isSlowed = lower.contains("slowed") || lower.contains("daycore") || lower.contains("lofi") || lower.contains("lo-fi")
        let isSpedOrHard = lower.contains("sped up") || lower.contains("speed up") || lower.contains("nightcore")
            || lower.contains("hardstyle") || lower.contains("remix") || lower.contains("workout")

        let highEnergyClusters: Set<MoodCluster> = [.phonkFunk, .rockMetal, .edmClub, .dangdutKoplo, .latinReggaeton]
        let calmClusters: Set<MoodCluster> = [.slowedAmbient, .galauBallad, .indieChill, .instrumentalOST]

        let energy: EnergyTier
        if isSlowed && !clusters.isDisjoint(with: highEnergyClusters) {
            energy = .mid
        } else if isSlowed {
            energy = .calm
        } else if isSpedOrHard || !clusters.isDisjoint(with: highEnergyClusters) {
            energy = .high
        } else if !clusters.isDisjoint(with: calmClusters) {
            energy = .calm
        } else {
            energy = .mid
        }

        return TrackThemeProfile(
            clusters: clusters,
            language: language,
            energy: energy,
            artists: normalizedArtists(from: track.artist)
        )
    }

    static func themeCompatibility(seed: Track, candidate: Track) -> Double {
        let pSeed = themeProfile(for: seed)
        let pCand = themeProfile(for: candidate)
        return themeCompatibility(seedProfile: pSeed, candidateProfile: pCand)
    }

    private static func themeCompatibility(
        seedProfile pSeed: TrackThemeProfile,
        candidateProfile pCand: TrackThemeProfile
    ) -> Double {
        let sharesArtist = !pSeed.artists.isEmpty && !pSeed.artists.isDisjoint(with: pCand.artists)

        var score: Double = 0.0

        // 1. Cluster overlap (strongest mood/genre signal)
        if !pSeed.clusters.isEmpty && !pCand.clusters.isEmpty {
            let intersection = pSeed.clusters.intersection(pCand.clusters)
            if !intersection.isEmpty {
                let unionCount = max(1, pSeed.clusters.union(pCand.clusters).count)
                let jaccard = Double(intersection.count) / Double(unionCount)
                score += 0.56 + 0.34 * jaccard
            } else {
                let hasRelated = pSeed.clusters.contains { sc in
                    pCand.clusters.contains { cc in
                        relatedClusterPairs.contains(Set([sc, cc]))
                    }
                }
                if hasRelated {
                    score += 0.34
                } else {
                    // Explicit disjoint genres (e.g., Phonk vs Galau Ballad, Rock vs Dangdut)
                    score -= 0.12
                }
            }
        } else if pSeed.clusters.isEmpty && pCand.clusters.isEmpty {
            score += 0.42
        } else {
            score += 0.28
        }

        // 2. Energy tier compatibility (penalize calm <-> high clash sharply!)
        let energyDiff = abs(pSeed.energy.rawValue - pCand.energy.rawValue)
        switch energyDiff {
        case 0: score += 0.20
        case 1: score += 0.06
        default: score -= 0.36
        }

        // 3. Language / script compatibility
        if pSeed.language != .other && pCand.language != .other {
            if pSeed.language == pCand.language {
                score += 0.16
            } else if pSeed.clusters.isDisjoint(with: pCand.clusters) {
                score -= 0.16
            }
        }

        // 4. Shared artist bonus
        if sharesArtist {
            score += 0.30
        }

        return max(0.0, min(1.0, score))
    }

    // MARK: - Next-Track Radio & Smart Shuffle Curation

    static func curateNextTracks(context: Context, limit: Int = 25) -> [Track] {
        let seedID = context.seed.id
        let seedProfile = themeProfile(for: context.seed)
        let seedArtists = seedProfile.artists

        let historyIDs = Set(context.ytMusicHistory.map(\.id))
        let localRecentIDs = Set(context.localRecent.map(\.id))
        let radioOrder = Dictionary(
            context.radioCandidates.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let radioTopArtists: Set<String> = Set(
            context.radioCandidates.prefix(8).flatMap { normalizedArtists(from: $0.artist) }
        )

        // Merge candidate pool while preserving deterministic insertion order & richest metadata
        var poolByID: [String: Track] = [:]
        var orderedIDs: [String] = []
        func ingest(_ track: Track) {
            guard track.id != seedID, !context.recentlyPlayedSessionIDs.contains(track.id) else { return }
            if let existing = poolByID[track.id] {
                if (existing.playCountEstimate ?? 0) < (track.playCountEstimate ?? 0)
                    || (existing.durationSeconds <= 0 && track.durationSeconds > 0) {
                    poolByID[track.id] = track
                }
            } else {
                poolByID[track.id] = track
                orderedIDs.append(track.id)
            }
        }

        for t in context.radioCandidates { ingest(t) }
        for t in context.ytMusicHistory { ingest(t) }
        for t in context.localRecent { ingest(t) }

        var scored: [(track: Track, score: Double, order: Int)] = []
        for (orderIdx, id) in orderedIDs.enumerated() {
            guard let track = poolByID[id] else { continue }
            let isInYTHistory = historyIDs.contains(track.id)
            let isLiked = context.likedTrackIDs.contains(track.id)
            let isLocalRecent = localRecentIDs.contains(track.id)
            let isFamiliar = isInYTHistory || isLiked || isLocalRecent
            let radioRank = radioOrder[track.id]
            let inRadio = (radioRank != nil)

            // Filter out non-music clips or obscure low-view noise unless familiar to the user
            if !isFamiliar {
                if track.durationSeconds > 0,
                   track.durationSeconds < minMusicDurationSeconds || track.durationSeconds > maxMusicDurationSeconds {
                    continue
                }
                if let plays = track.playCountEstimate, plays < minimumPopularPlayCount {
                    continue
                }
            }

            let candProfile = themeProfile(for: track)
            let themeCompat = themeCompatibility(seedProfile: seedProfile, candidateProfile: candProfile)
            let sharesSeedArtist = !seedArtists.isEmpty && !seedArtists.isDisjoint(with: candProfile.artists)
            let sharesRadioArtist = !radioTopArtists.isDisjoint(with: candProfile.artists)
            let sharesArtist = sharesSeedArtist || sharesRadioArtist

            // CRITICAL THEME GATE:
            // Off-theme history/liked/recent songs MUST NEVER enter the curated queue!
            let isThemeCoherent = inRadio || sharesArtist || themeCompat >= 0.45
            guard isThemeCoherent else { continue }

            var score: Double = 0

            // 1. Seed-matched YouTube Music RDAMVM Radio rank (+680 down to +280)
            if let rank = radioRank {
                score += max(280.0, 680.0 - Double(rank) * 18.0)
            }

            // 2. Mood / Genre / Language / Energy compatibility (0...420)
            score += themeCompat * 420.0

            // 3. Artist coherence
            if sharesSeedArtist {
                score += 160.0
            } else if sharesRadioArtist {
                score += 95.0
            }

            // 4. Theme-gated familiarity bonus (+240...+320 ONLY when theme-coherent)
            if isThemeCoherent {
                if isInYTHistory && isLiked {
                    score += 320.0
                } else if isInYTHistory {
                    score += 290.0
                } else if isLiked {
                    score += 270.0
                } else if isLocalRecent {
                    score += 240.0
                }
            }

            // 5. Moderate popularity polish
            if let plays = track.playCountEstimate, plays > 0 {
                if plays >= 100_000_000 {
                    score += 110.0
                } else if plays >= 10_000_000 {
                    score += 80.0
                } else if plays >= 1_000_000 {
                    score += 50.0
                } else if plays >= 250_000 {
                    score += 25.0
                }
            }

            // 6. Play-count fatigue penalty for hyper-repeated tracks so queue stays fresh
            let localPlays = context.localPlayCounts[track.id] ?? 0
            if localPlays >= 8 {
                score -= min(240.0, Double(localPlays - 6) * 28.0)
            }

            // 7. Organic shuffle spread
            if context.allowJitter {
                score += Double.random(in: -95.0...95.0)
            }

            if score > 0 {
                scored.append((track, score, orderIdx))
            }
        }

        scored.sort {
            if $0.score == $1.score {
                return $0.order < $1.order
            }
            return $0.score > $1.score
        }

        let spaced = spaceByArtist(scored.map(\.track), startingAfterArtist: context.seed.artist, maxConsecutive: 2)
        return Array(spaced.prefix(limit))
    }

    /// Reorders an existing playlist/queue intelligently when the user activates Smart Shuffle:
    /// ranks tracks by theme compatibility + moderate theme-gated familiarity - play-count fatigue
    /// + wide organic jitter, followed by an artist-spacing interleave pass so same-artist tracks never clump.
    static func smartShuffleQueue(
        tracks: [Track],
        currentTrack: Track?,
        ytMusicHistory: [Track],
        likedTrackIDs: Set<String>,
        recentlyPlayedSessionIDs: Set<String>,
        localPlayCounts: [String: Int] = [:],
        allowJitter: Bool = true
    ) -> [Track] {
        var seen = Set<String>()
        let uniqueTracks = tracks.filter { seen.insert($0.id).inserted }
        guard uniqueTracks.count > 1 else { return uniqueTracks }

        let seed = currentTrack ?? uniqueTracks[0]
        let seedProfile = themeProfile(for: seed)
        let remaining = uniqueTracks.filter { $0.id != seed.id }

        let historyIDs = Set(ytMusicHistory.map(\.id))

        let freshTracks = remaining.filter { !recentlyPlayedSessionIDs.contains($0.id) }
        let recentTracks = remaining.filter { recentlyPlayedSessionIDs.contains($0.id) }

        func scoreList(_ list: [Track]) -> [Track] {
            let scored: [(track: Track, score: Double, idx: Int)] = list.enumerated().map { idx, track in
                let candProfile = themeProfile(for: track)
                let compat = themeCompatibility(seedProfile: seedProfile, candidateProfile: candProfile)

                var score = compat * 420.0

                // Moderate theme-gated familiarity (capped at +180)
                let rawFam: Double = (historyIDs.contains(track.id) ? 110.0 : 0.0)
                    + (likedTrackIDs.contains(track.id) ? 70.0 : 0.0)
                if rawFam > 0 {
                    score += (compat >= 0.45) ? min(180.0, rawFam) : min(45.0, rawFam * 0.25)
                }

                // Play-count fatigue penalty for hyper-repeated tracks
                let plays = localPlayCounts[track.id] ?? 0
                if plays >= 6 {
                    score -= min(220.0, Double(plays - 5) * 26.0)
                }

                // Wide organic jitter so every Smart Shuffle feels genuinely fresh
                if allowJitter {
                    score += Double.random(in: -220.0...220.0)
                }

                return (track, score, idx)
            }

            return scored.sorted {
                if $0.score == $1.score { return $0.idx < $1.idx }
                return $0.score > $1.score
            }.map(\.track)
        }

        let spacedFresh = spaceByArtist(scoreList(freshTracks), startingAfterArtist: seed.artist)
        let lastFreshArtist = spacedFresh.last?.artist ?? seed.artist
        let spacedRecent = spaceByArtist(scoreList(recentTracks), startingAfterArtist: lastFreshArtist)
        return [seed] + spacedFresh + spacedRecent
    }

    /// Spaces tracks so identical primary artists never exceed `maxConsecutive` back-to-back whenever an alternative exists.
    static func spaceByArtist(
        _ tracks: [Track],
        startingAfterArtist seedArtist: String?,
        maxConsecutive: Int = 1
    ) -> [Track] {
        guard tracks.count > 1 else { return tracks }
        let limit = max(1, maxConsecutive)
        var ordered: [Track] = []
        ordered.reserveCapacity(tracks.count)
        var remaining = tracks
        var lastArtist = seedArtist.map(primaryArtistKey) ?? ""
        var consecutiveCount = lastArtist.isEmpty ? 0 : 1

        while !remaining.isEmpty {
            let pickIdx = remaining.firstIndex(where: { candidate in
                let key = primaryArtistKey(candidate.artist)
                return !(key == lastArtist && consecutiveCount >= limit)
            }) ?? 0

            let chosen = remaining.remove(at: pickIdx)
            let key = primaryArtistKey(chosen.artist)
            if key == lastArtist {
                consecutiveCount += 1
            } else {
                lastArtist = key
                consecutiveCount = 1
            }
            ordered.append(chosen)
        }
        return ordered
    }

    /// Spotify-style Smart Shuffle Interleaver for Playlists:
    /// Keeps every shuffled playlist track intact and weaves vibe-matched recommendations
    /// every `interval` songs, returning both the combined queue tail and the injected track IDs.
    static func interleaveSmartRecommendations(
        playlistTail: [Track],
        recommendations: [Track],
        every interval: Int = 2
    ) -> (tracks: [Track], injectedIDs: Set<String>) {
        let step = max(1, interval)
        let existingIDs = Set(playlistTail.map(\.id))
        let freshRecs = recommendations.filter { !existingIDs.contains($0.id) }
        guard !freshRecs.isEmpty else {
            return (playlistTail, [])
        }
        guard !playlistTail.isEmpty else {
            return (freshRecs, Set(freshRecs.map(\.id)))
        }

        var combined: [Track] = []
        var injected = Set<String>()
        var recIndex = 0

        for (idx, track) in playlistTail.enumerated() {
            combined.append(track)
            if (idx + 1) % step == 0, recIndex < freshRecs.count {
                let rec = freshRecs[recIndex]
                combined.append(rec)
                injected.insert(rec.id)
                recIndex += 1
            }
        }
        // Handle 1-track tails (e.g., 2-song playlist) so Smart Shuffle still weaves at least 1 recommendation!
        if recIndex == 0, let firstRec = freshRecs.first {
            combined.append(firstRec)
            injected.insert(firstRec.id)
        }
        return (combined, injected)
    }

    // MARK: - Helpers

    private static func matchesAnyKeyword(_ keywords: [String], inLower lower: String, tokens: Set<String>) -> Bool {
        for kw in keywords {
            if kw.contains(" ") || kw.contains("-") || kw.contains("&") || kw.contains(".") || kw.contains("/") || kw.contains("(") {
                if lower.contains(kw) { return true }
            } else if tokens.contains(kw) {
                return true
            }
        }
        return false
    }

    private static func normalizedArtists(from raw: String) -> Set<String> {
        let separators = CharacterSet(charactersIn: ",&•·")
        let parts = raw
            .lowercased()
            .replacingOccurrences(of: " feat. ", with: ",")
            .replacingOccurrences(of: " ft. ", with: ",")
            .replacingOccurrences(of: " x ", with: ",")
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 && $0 != "youtube music" }
        return Set(parts)
    }

    static func primaryArtistKey(_ raw: String) -> String {
        let firstPart = raw
            .lowercased()
            .replacingOccurrences(of: " feat. ", with: ",")
            .replacingOccurrences(of: " ft. ", with: ",")
            .components(separatedBy: CharacterSet(charactersIn: ",•·"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return firstPart.isEmpty ? raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) : firstPart
    }
}
