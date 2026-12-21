import Foundation

/// Pure LRC & Enhanced LRC (ELRC) parser + strict anti-hallucination validator:
/// - Supports `[offset:+/-ms]`, `[mm:ss.xx]`, `[mm:ss.xxx]`, `[mm:ss:xx]` colon centiseconds,
///   multi-timestamp lines, and Enhanced LRC `<mm:ss.xx>` word-level timestamps.
/// - Strips inline `<...>` tags cleanly so raw tags NEVER appear in UI text.
/// - Suppresses trailing / short blank timestamps (emits `"•••"` ONLY for instrumental gaps >= 5.0s).
/// - Scales timestamps ONLY when `isSpeedModifiedTrackTitle(title) == true` (never stretches normal music videos).
/// - NEVER synthesizes fake timestamps for plain unsynced lyrics.
enum LRCParser {
    private static let instrumentalRegexes: [NSRegularExpression] = [
        #"\binstrumental\b"#,
        #"\bkaraoke\b"#,
        #"\bno\s+vocals?\b"#,
        #"\bwithout\s+vocals?\b"#,
        #"\bbacking\s+track\b"#,
        #"\bminus\s+one\b"#,
        #"\btype\s+beat\b"#,
        #"\bbeat\s+only\b"#,
        #"\bofficial\s+beat\b"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static let speedModRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\b(slowed|super\s*slowed|ultra\s*slowed|sped\s*up|speed\s*up|nightcore|daycore)\b"#,
        options: [.caseInsensitive]
    )

    private static let offsetHeaderRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\[offset\s*:\s*([+-]?\d+)\s*\]"#,
        options: [.caseInsensitive]
    )

    private static let lineTagRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]"#
    )

    private static let elrcWordTagRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"<(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?>"#
    )

    static func isInstrumentalTrackTitle(_ rawTitle: String) -> Bool {
        let range = NSRange(rawTitle.startIndex..., in: rawTitle)
        return instrumentalRegexes.contains { $0.firstMatch(in: rawTitle, range: range) != nil }
    }

    static func isSpeedModifiedTrackTitle(_ rawTitle: String) -> Bool {
        guard let regex = speedModRegex else { return false }
        let range = NSRange(rawTitle.startIndex..., in: rawTitle)
        return regex.firstMatch(in: rawTitle, range: range) != nil
    }

    static func parse(_ rawLRC: String) -> [LyricLine] {
        guard let regex = lineTagRegex else { return [] }

        // Parse optional LRC [offset:+/-ms] header tag (+ shifts lyrics earlier, - shifts later)
        var offsetSeconds: Double = 0
        if let offsetRegex = offsetHeaderRegex {
            let fullNS = rawLRC as NSString
            let fullRange = NSRange(location: 0, length: fullNS.length)
            if let match = offsetRegex.firstMatch(in: rawLRC, range: fullRange),
               match.numberOfRanges >= 2,
               let ms = Double(fullNS.substring(with: match.range(at: 1))) {
                offsetSeconds = ms / 1000.0
            }
        }

        struct RawEntry {
            let time: Double
            let text: String
            let wordCues: [LyricWordCue]?
        }

        var rawEntries: [RawEntry] = []

        for rawLine in rawLRC.components(separatedBy: .newlines) {
            let nsLine = rawLine as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            let matches = regex.matches(in: rawLine, range: fullRange)
            guard !matches.isEmpty else { continue }

            let lastEnd = matches.last?.range.upperBound ?? 0
            let rawTextSegment = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            let firstParsedTime = extractTimestampSeconds(from: nsLine, match: matches[0])

            for match in matches {
                guard let parsedTime = extractTimestampSeconds(from: nsLine, match: match) else { continue }
                let adjustedLineTime = max(0.0, parsedTime - offsetSeconds)
                let multiTimestampDelta = (matches.count > 1 && firstParsedTime != nil)
                    ? (parsedTime - (firstParsedTime ?? parsedTime))
                    : 0.0
                let (cleanText, wordCues) = parseEnhancedWordCues(
                    rawSegment: rawTextSegment,
                    lineStartTime: adjustedLineTime,
                    offsetSeconds: offsetSeconds,
                    cueShiftSeconds: multiTimestampDelta
                )
                rawEntries.append(RawEntry(time: adjustedLineTime, text: cleanText, wordCues: wordCues))
            }
        }

        rawEntries.sort { $0.time < $1.time }

        // Suppress leading, trailing, and short (< 5.0s) blank timestamps;
        // only keep `"•••"` as an instrumental breather when gap to the next lyric line >= 5.0s.
        var finalEntries: [RawEntry] = []
        var hasSeenNonEmpty = false

        for idx in rawEntries.indices {
            let entry = rawEntries[idx]
            if !entry.text.isEmpty {
                hasSeenNonEmpty = true
                finalEntries.append(entry)
            } else {
                guard hasSeenNonEmpty else { continue }
                // Find next non-empty line
                guard let nextNonEmpty = rawEntries[(idx + 1)...].first(where: { !$0.text.isEmpty }) else {
                    continue // Trailing blank timestamp -> drop!
                }
                let gap = nextNonEmpty.time - entry.time
                if gap >= 5.0 && finalEntries.last?.text != "•••" {
                    finalEntries.append(RawEntry(time: entry.time, text: "•••", wordCues: nil))
                }
            }
        }

        return finalEntries.enumerated().map { idx, item in
            LyricLine(id: idx, timeSeconds: item.time, text: item.text, wordCues: item.wordCues)
        }
    }

    private static func extractTimestampSeconds(from nsText: NSString, match: NSTextCheckingResult) -> Double? {
        guard match.numberOfRanges >= 3 else { return nil }
        let minStr = nsText.substring(with: match.range(at: 1))
        let secStr = nsText.substring(with: match.range(at: 2))
        var fracSeconds: Double = 0

        if match.numberOfRanges >= 4, match.range(at: 3).location != NSNotFound {
            let fracStr = nsText.substring(with: match.range(at: 3))
            if let val = Double(fracStr) {
                switch fracStr.count {
                case 1: fracSeconds = val / 10.0
                case 2: fracSeconds = val / 100.0
                default: fracSeconds = val / 1000.0
                }
            }
        }

        guard let mins = Double(minStr), let secs = Double(secStr) else { return nil }
        return mins * 60.0 + secs + fracSeconds
    }

    /// Parses Enhanced LRC `<mm:ss.xx>` / `<mm:ss:xx>` word cues and always strips raw inline `<...>` tags.
    private static func parseEnhancedWordCues(
        rawSegment: String,
        lineStartTime: Double,
        offsetSeconds: Double,
        cueShiftSeconds: Double = 0.0
    ) -> (cleanText: String, cues: [LyricWordCue]?) {
        guard !rawSegment.isEmpty,
              rawSegment.contains("<"),
              let wordRegex = elrcWordTagRegex else {
            return (rawSegment, nil)
        }

        let nsSeg = rawSegment as NSString
        let fullRange = NSRange(location: 0, length: nsSeg.length)
        let matches = wordRegex.matches(in: rawSegment, range: fullRange)
        guard !matches.isEmpty else {
            return (rawSegment, nil)
        }

        var cues: [LyricWordCue] = []
        var cursor = 0
        var activeTime = lineStartTime

        for match in matches {
            let tagStart = match.range.location
            if tagStart > cursor {
                let piece = nsSeg.substring(with: NSRange(location: cursor, length: tagStart - cursor))
                if !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cues.append(LyricWordCue(timeSeconds: activeTime, text: piece))
                }
            }
            if let ts = extractTimestampSeconds(from: nsSeg, match: match) {
                activeTime = max(0.0, ts + cueShiftSeconds - offsetSeconds)
            }
            cursor = match.range.upperBound
        }

        if cursor < nsSeg.length {
            let tail = nsSeg.substring(from: cursor)
            if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cues.append(LyricWordCue(timeSeconds: activeTime, text: tail))
            }
        }

        let stripped = wordRegex.stringByReplacingMatches(
            in: rawSegment,
            options: [],
            range: fullRange,
            withTemplate: ""
        )
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)

        return (stripped, cues.isEmpty ? nil : cues)
    }

    /// Proportionally scales timestamps (used ONLY for slowed/sped-up/nightcore tracks).
    static func scaleSyncedLines(
        _ lines: [LyricLine],
        lrcDuration: Double?,
        trackDuration: Double
    ) -> [LyricLine] {
        guard let refDur = lrcDuration, refDur > 20, trackDuration > 20 else { return lines }
        let ratio = trackDuration / refDur
        guard abs(ratio - 1.0) >= 0.10, ratio >= 0.62, ratio <= 1.55 else { return lines }
        return lines.map { line in
            let scaledCues = line.wordCues?.map { cue in
                LyricWordCue(
                    timeSeconds: (cue.timeSeconds * ratio * 100).rounded() / 100,
                    text: cue.text
                )
            }
            return LyricLine(
                id: line.id,
                timeSeconds: line.timeSeconds.map { ($0 * ratio * 100).rounded() / 100 },
                text: line.text,
                wordCues: scaledCues
            )
        }
    }

    /// Guarded scaler: strictly skips scaling for normal (non-speed-modified) tracks so music videos
    /// with intro/outro differences NEVER get their synced lyrics stretched out of sync!
    static func scaleSyncedLinesIfNeeded(
        _ lines: [LyricLine],
        trackTitle: String,
        lrcDuration: Double?,
        trackDuration: Double
    ) -> [LyricLine] {
        guard isSpeedModifiedTrackTitle(trackTitle) else { return lines }
        return scaleSyncedLines(lines, lrcDuration: lrcDuration, trackDuration: trackDuration)
    }

    static func cleanTrackTitle(_ title: String) -> String {
        let patterns = [
            #"\s*\((?:Official|Lyrics?|Audio|Music Video|HD|4K|Visualizer|Remastered|Live|Slowed|Super Slowed|Ultra Slowed|Sped Up|Speed Up|Reverb|Instrumental|Nightcore|8D|Remix|Edit|TikTok|Explicit|Clean)[^)]*\)"#,
            #"\s*\[(?:Official|Lyrics?|Audio|Music Video|HD|4K|Visualizer|Slowed|Super Slowed|Ultra Slowed|Sped Up|Speed Up|Reverb|Instrumental|Remix|Edit|Explicit|Clean)[^\]]*\]"#,
            #"\s*\(feat\.[^)]*\)"#,
            #"\s*(?:ft\.|feat\.)\s+.*$"#,
            #"\s*[-–—|]\s*(?:slowed|super slowed|ultra slowed|sped up|speed up|reverb|nightcore|instrumental|official|lyric|audio|music video).*$"#
        ]
        var cleaned = title
        for p in patterns {
            cleaned = cleaned.replacingOccurrences(
                of: p,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Cleans channel suffixes (`- Topic`, `VEVO`, trailing `Official`/`Records`) while preserving `&` duet/band names!
    static func cleanArtist(_ raw: String) -> String {
        var working = raw
            .replacingOccurrences(of: #"\s*-\s*Topic\b"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"VEVO\b"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"(?:\s+\b(?:Official\s+Channel|Official\s+Music|Official|Records|Recordings|Entertainment)\b)+\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s*(?:feat\.|ft\.)\s+.*$"#, with: "", options: [.regularExpression, .caseInsensitive])

        // Split only on multi-artist separators (comma, bullet, multiplication sign) — NEVER split `&` duet/band names!
        if let first = working.components(separatedBy: CharacterSet(charactersIn: ",•×")).first {
            working = first
        }
        return working
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits `"Artist - Song Title"` YouTube upload format cleanly while ignoring hyphenated titles like `"Hati-Hati di Jalan"`.
    static func splitArtistAndTitle(rawTitle: String, rawArtist: String) -> (title: String, artist: String) {
        let cleanedTitle = cleanTrackTitle(rawTitle)
        let effectiveTitle = cleanedTitle.isEmpty ? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) : cleanedTitle
        let cleanedArtist = cleanArtist(rawArtist)

        let separators = [" - ", " – ", " — "]
        for sep in separators {
            let parts = effectiveTitle.components(separatedBy: sep)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if parts.count == 2 {
                let lhs = cleanArtist(parts[0])
                let rhs = cleanTrackTitle(parts[1])
                if lhs.count >= 2 && rhs.count >= 2 {
                    return (title: rhs, artist: lhs)
                }
            }
        }
        return (title: effectiveTitle, artist: cleanedArtist)
    }

    /// Builds a deterministic, ordered, deduplicated list of LRCLIB search queries (never `Array(Set(...))`).
    static func buildSearchQueries(rawTitle: String, rawArtist: String) -> [String] {
        let baseTitle = cleanTrackTitle(rawTitle).isEmpty ? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) : cleanTrackTitle(rawTitle)
        let primaryArtist = cleanArtist(rawArtist)
        let split = splitArtistAndTitle(rawTitle: rawTitle, rawArtist: rawArtist)

        var ordered: [String] = []
        var seen = Set<String>()
        func add(_ q: String) {
            let trimmed = q.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 else { return }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                ordered.append(trimmed)
            }
        }

        // 1. Split "Artist - Title" first if rawTitle used upload format
        if split.title.caseInsensitiveCompare(baseTitle) != .orderedSame {
            add("\(split.title) \(split.artist)")
        }

        // 2. Primary clean title + clean artist (preserving `&` duet/band names)
        if !primaryArtist.isEmpty {
            add("\(baseTitle) \(primaryArtist)")
        }

        // 3. If duet/band contains `&`, also try lead artist before `&`
        if primaryArtist.contains("&"),
           let lead = primaryArtist.components(separatedBy: "&").first?.trimmingCharacters(in: .whitespacesAndNewlines),
           lead.count >= 2 {
            add("\(split.title) \(lead)")
        }

        // 4. Clean title fallback
        add(split.title)
        add(baseTitle)

        return ordered
    }

    static func normalizeForCompare(_ text: String) -> String {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: #"[^\p{L}\p{N}\s]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func computeTextSimilarity(_ a: String, _ b: String) -> Double {
        let normA = normalizeForCompare(a)
        let normB = normalizeForCompare(b)
        guard !normA.isEmpty, !normB.isEmpty else { return 0 }
        if normA == normB { return 1.0 }
        if normA.contains(normB) || normB.contains(normA) {
            let shorter = Double(min(normA.count, normB.count))
            let longer = Double(max(normA.count, normB.count))
            if shorter >= 3 && (shorter / longer) >= 0.55 { return 0.88 }
        }
        let tokensA = Set(normA.split(separator: " ").map(String.init))
        let tokensB = Set(normB.split(separator: " ").map(String.init))
        guard !tokensA.isEmpty, !tokensB.isEmpty else { return 0 }
        let overlap = Double(tokensA.intersection(tokensB).count)
        return (2.0 * overlap) / Double(tokensA.count + tokensB.count)
    }

    static func evaluateCandidate(
        rawTitle: String,
        rawArtist: String,
        trackDuration: Double,
        candidateTitle: String?,
        candidateArtist: String?,
        candidateDuration: Double?,
        candidateInstrumental: Bool?,
        syncedLyrics: String?
    ) -> (valid: Bool, score: Double) {
        if isInstrumentalTrackTitle(rawTitle) { return (false, 0) }
        if candidateInstrumental == true { return (false, 0) }
        guard let synced = syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines),
              !synced.isEmpty else { return (false, 0) }

        let parsed = parse(synced)
        guard parsed.count >= 4 else { return (false, 0) }

        let split = splitArtistAndTitle(rawTitle: rawTitle, rawArtist: rawArtist)
        let cleanTitle = cleanTrackTitle(rawTitle).isEmpty ? rawTitle : cleanTrackTitle(rawTitle)
        let cleanedArtist = cleanArtist(rawArtist)
        let candTitle = cleanTrackTitle(candidateTitle ?? "")
        let candArtist = cleanArtist(candidateArtist ?? "")

        let isSpeedMod = isSpeedModifiedTrackTitle(rawTitle)
        let titleSim = max(
            computeTextSimilarity(cleanTitle, candTitle),
            computeTextSimilarity(split.title, candTitle)
        )
        let minTitleSim = isSpeedMod ? 0.72 : 0.62
        guard titleSim >= minTitleSim else { return (false, 0) }

        let normRawTitle = normalizeForCompare(rawTitle)
        let normCandArtist = normalizeForCompare(candArtist)
        let artistSim = max(
            computeTextSimilarity(cleanedArtist, candArtist),
            computeTextSimilarity(split.artist, candArtist)
        )
        let artistMentioned = normCandArtist.count >= 3 &&
            (normRawTitle.contains(normCandArtist) || normalizeForCompare(rawArtist).contains(normCandArtist))
        guard artistSim >= 0.50 || artistMentioned else { return (false, 0) }

        var durationScore = 0.5
        if trackDuration > 15, let candDur = candidateDuration, candDur > 15 {
            if isSpeedMod {
                let ratio = trackDuration / candDur
                guard ratio >= 0.62 && ratio <= 1.55 else { return (false, 0) }
                durationScore = max(0.2, 1.0 - abs(ratio - 1.0) * 0.9)
            } else {
                let diff = abs(candDur - trackDuration)
                guard diff <= 14.0 else { return (false, 0) }
                durationScore = max(0.2, 1.0 - diff / 16.0)
            }
        } else if titleSim < 0.85 || artistSim < 0.65 {
            return (false, 0)
        }

        let score = titleSim * 0.5 + max(artistSim, artistMentioned ? 0.78 : 0) * 0.3 + durationScore * 0.2
        return (true, score)
    }

    /// Tier 2 relaxed fuzzy validator: loosens duration & artist matching for remixes, uploader channels,
    /// and regional title variants while STILL rejecting explicit instrumentals and unrelated songs.
    static func evaluateRelaxedCandidate(
        rawTitle: String,
        rawArtist: String,
        trackDuration: Double,
        candidateTitle: String?,
        candidateArtist: String?,
        candidateDuration: Double?,
        candidateInstrumental: Bool?,
        syncedLyrics: String?,
        plainLyrics: String?
    ) -> (valid: Bool, isSynced: Bool, score: Double) {
        if isInstrumentalTrackTitle(rawTitle) { return (false, false, 0) }
        if candidateInstrumental == true { return (false, false, 0) }

        let syncedTrim = syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let plainTrim = plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasSynced = !syncedTrim.isEmpty && parse(syncedTrim).count >= 4
        let hasPlain = !plainTrim.isEmpty && parsePlainLines(plainTrim).count >= 4
        guard hasSynced || hasPlain else { return (false, false, 0) }

        let split = splitArtistAndTitle(rawTitle: rawTitle, rawArtist: rawArtist)
        let cleanTitle = cleanTrackTitle(rawTitle).isEmpty ? rawTitle : cleanTrackTitle(rawTitle)
        let cleanedArtist = cleanArtist(rawArtist)
        let candTitle = cleanTrackTitle(candidateTitle ?? "")
        let candArtist = cleanArtist(candidateArtist ?? "")

        let titleSim = max(
            computeTextSimilarity(cleanTitle, candTitle),
            computeTextSimilarity(split.title, candTitle)
        )
        guard titleSim >= 0.50 else { return (false, false, 0) }

        let normRawTitle = normalizeForCompare(rawTitle)
        let normRawArtist = normalizeForCompare(rawArtist)
        let normCandArtist = normalizeForCompare(candArtist)
        let artistSim = max(
            computeTextSimilarity(cleanedArtist, candArtist),
            computeTextSimilarity(split.artist, candArtist)
        )
        let artistMentioned = normCandArtist.count >= 3 &&
            (normRawTitle.contains(normCandArtist) || normRawArtist.contains(normCandArtist))

        // Require either a loose artist connection OR a very strong title match when uploader != official artist
        guard artistSim >= 0.25 || artistMentioned || titleSim >= 0.80 else {
            return (false, false, 0)
        }

        var durationScore = 0.5
        if trackDuration > 15, let candDur = candidateDuration, candDur > 15 {
            if isSpeedModifiedTrackTitle(rawTitle) {
                let ratio = trackDuration / candDur
                guard ratio >= 0.55 && ratio <= 1.68 else { return (false, false, 0) }
                durationScore = max(0.2, 1.0 - abs(ratio - 1.0) * 0.7)
            } else {
                let diff = abs(candDur - trackDuration)
                guard diff <= 35.0 else { return (false, false, 0) }
                durationScore = max(0.2, 1.0 - diff / 40.0)
            }
        }

        let syncedBonus = hasSynced ? 0.18 : 0.0
        let score = titleSim * 0.52 + max(artistSim, artistMentioned ? 0.72 : 0) * 0.28 + durationScore * 0.20 + syncedBonus
        return (true, hasSynced, score)
    }

    /// Parses plain unsynced lyrics cleanly without ever synthesizing fake timestamps.
    static func parsePlainLines(_ rawPlain: String) -> [LyricLine] {
        var result: [LyricLine] = []
        var prevWasBlank = true
        for rawLine in rawPlain.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if !prevWasBlank && !result.isEmpty {
                    prevWasBlank = true
                }
                continue
            }
            prevWasBlank = false
            result.append(LyricLine(id: result.count, timeSeconds: nil, text: trimmed))
        }
        return result
    }
}

private struct PersistedLyricsCacheBlob: Codable, Sendable {
    var order: [String]
    var entries: [String: TrackLyrics]
}

actor LyricsService {
    static let shared = LyricsService()

    private static let maxMemoryEntries = 120
    private static let maxDiskEntries = 80

    private let diskFileURL: URL
    private var cache: [String: TrackLyrics] = [:]
    private var cacheOrder: [String] = []
    private var diskWriteTask: Task<Void, Never>?

    private init() {
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = cachesDir.appendingPathComponent("AuroraLyricsCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.diskFileURL = folder.appendingPathComponent("lyrics_lru_v1.json")

        if let data = try? Data(contentsOf: self.diskFileURL),
           let decoded = try? JSONDecoder().decode(PersistedLyricsCacheBlob.self, from: data) {
            let validOrder = Array(decoded.order.filter { decoded.entries[$0] != nil }.suffix(Self.maxMemoryEntries))
            var cappedEntries: [String: TrackLyrics] = [:]
            cappedEntries.reserveCapacity(validOrder.count)
            for key in validOrder {
                if let entry = decoded.entries[key] {
                    cappedEntries[key] = entry
                }
            }
            self.cacheOrder = validOrder
            self.cache = cappedEntries
        }
    }

    private var userAgent: String {
        "AuroraMusic/\(AuroraUpdateChecker.resolvedCurrentVersion) (iOS)"
    }

    /// 3-Tier Multi-Source Lyrics Pipeline with instant in-memory + disk LRU cache:
    /// 1) LRCLIB strict synced
    /// 2) LRCLIB relaxed fuzzy match (synced preferred, plain fallback; still rejects instrumentals)
    /// 3) YouTube Music official plain lyrics explicitly badged as `"Lirik YT Music"`
    func fetchLyrics(
        for track: Track,
        session: YTMusicSession?,
        forceRefresh: Bool = false
    ) async -> TrackLyrics? {
        if LRCParser.isInstrumentalTrackTitle(track.title) {
            return nil
        }

        if !forceRefresh, let cached = cache[track.id] {
            touchCacheKey(track.id)
            return cached
        }

        // Only cache results verified against a known duration (> 15s) so duration-blind Tier-2 matches never poison cache
        let canCache = track.durationSeconds > 15

        // Tier 1 (strict synced) -> Tier 2 (relaxed fuzzy) on LRCLIB
        if let lrclib = await fetchFromLRCLIB(track: track) {
            if canCache {
                storeInCache(lrclib, forKey: track.id)
            }
            return lrclib
        }

        // Tier 3: YouTube Music official plain lyrics fallback (explicitly badged, zero fake timestamps!)
        if let ytPlain = await fetchFromYTMusic(track: track, session: session) {
            if canCache {
                storeInCache(ytPlain, forKey: track.id)
            }
            return ytPlain
        }

        return nil
    }

    private func touchCacheKey(_ key: String) {
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
            cacheOrder.append(key)
        }
    }

    private func storeInCache(_ lyrics: TrackLyrics, forKey key: String) {
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
        }
        cache[key] = lyrics
        cacheOrder.append(key)
        while cacheOrder.count > Self.maxMemoryEntries {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        persistDiskCache()
    }

    private func persistDiskCache() {
        let keptOrder = Array(cacheOrder.suffix(Self.maxDiskEntries))
        var keptEntries: [String: TrackLyrics] = [:]
        keptEntries.reserveCapacity(keptOrder.count)
        for key in keptOrder {
            if let entry = cache[key] {
                keptEntries[key] = entry
            }
        }
        let snapshot = PersistedLyricsCacheBlob(order: keptOrder, entries: keptEntries)
        let targetURL = diskFileURL
        let previousWrite = diskWriteTask
        diskWriteTask = Task.detached(priority: .utility) {
            _ = await previousWrite?.value
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }

    private func fetchFromLRCLIB(track: Track) async -> TrackLyrics? {
        let split = LRCParser.splitArtistAndTitle(rawTitle: track.title, rawArtist: track.artist)
        let effectiveTitle = split.title.isEmpty ? track.title : split.title
        let primaryArtist = split.artist
        var collectedPayloads: [LRCLIBPayload] = []

        // Tier 1a: Direct /api/get for unmodified tracks
        if !primaryArtist.isEmpty && !LRCParser.isSpeedModifiedTrackTitle(track.title) {
            var components = URLComponents(string: "https://lrclib.net/api/get")
            var queryItems = [
                URLQueryItem(name: "track_name", value: effectiveTitle),
                URLQueryItem(name: "artist_name", value: primaryArtist)
            ]
            if track.durationSeconds > 15 {
                queryItems.append(URLQueryItem(name: "duration", value: String(Int(track.durationSeconds.rounded()))))
            }
            components?.queryItems = queryItems

            if let url = components?.url, let payload = await fetchLRCLIBPayload(url: url) {
                collectedPayloads.append(payload)
                let eval = LRCParser.evaluateCandidate(
                    rawTitle: track.title,
                    rawArtist: track.artist,
                    trackDuration: track.durationSeconds,
                    candidateTitle: payload.trackName ?? effectiveTitle,
                    candidateArtist: payload.artistName ?? primaryArtist,
                    candidateDuration: payload.duration,
                    candidateInstrumental: payload.instrumental,
                    syncedLyrics: payload.syncedLyrics
                )
                if eval.valid, let synced = payload.syncedLyrics {
                    let parsed = LRCParser.scaleSyncedLinesIfNeeded(
                        LRCParser.parse(synced),
                        trackTitle: track.title,
                        lrcDuration: payload.duration,
                        trackDuration: track.durationSeconds
                    )
                    if parsed.count >= 4 {
                        return TrackLyrics(lines: parsed, isSynced: true, source: "LRCLIB Synced")
                    }
                }
            }
        }

        // Tier 1b: Deterministic ordered search on LRCLIB and strict evaluation first
        var bestStrict: (payload: LRCLIBPayload, score: Double)?
        let queries = LRCParser.buildSearchQueries(rawTitle: track.title, rawArtist: track.artist)

        for query in queries {
            if Task.isCancelled { return nil }
            var searchComp = URLComponents(string: "https://lrclib.net/api/search")
            searchComp?.queryItems = [URLQueryItem(name: "q", value: query)]
            guard let searchURL = searchComp?.url else { continue }
            var req = URLRequest(url: searchURL)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 10

            guard let (data, response) = try? await URLSession.shared.data(for: req),
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let list = try? JSONDecoder().decode([LRCLIBPayload].self, from: data) else {
                continue
            }

            collectedPayloads.append(contentsOf: list)

            for item in list {
                let eval = LRCParser.evaluateCandidate(
                    rawTitle: track.title,
                    rawArtist: track.artist,
                    trackDuration: track.durationSeconds,
                    candidateTitle: item.trackName,
                    candidateArtist: item.artistName,
                    candidateDuration: item.duration,
                    candidateInstrumental: item.instrumental,
                    syncedLyrics: item.syncedLyrics
                )
                if eval.valid {
                    if bestStrict == nil || eval.score > (bestStrict?.score ?? 0) {
                        bestStrict = (item, eval.score)
                    }
                }
            }
            if let best = bestStrict, best.score >= 0.84 { break }
        }

        if let best = bestStrict, let synced = best.payload.syncedLyrics {
            let parsed = LRCParser.scaleSyncedLinesIfNeeded(
                LRCParser.parse(synced),
                trackTitle: track.title,
                lrcDuration: best.payload.duration,
                trackDuration: track.durationSeconds
            )
            if parsed.count >= 4 {
                return TrackLyrics(lines: parsed, isSynced: true, source: "LRCLIB Synced")
            }
        }

        // Tier 2: Relaxed fuzzy match over collected LRCLIB candidates (synced preferred, plain fallback)
        var bestRelaxed: (payload: LRCLIBPayload, isSynced: Bool, score: Double)?
        for item in collectedPayloads {
            let eval = LRCParser.evaluateRelaxedCandidate(
                rawTitle: track.title,
                rawArtist: track.artist,
                trackDuration: track.durationSeconds,
                candidateTitle: item.trackName,
                candidateArtist: item.artistName,
                candidateDuration: item.duration,
                candidateInstrumental: item.instrumental,
                syncedLyrics: item.syncedLyrics,
                plainLyrics: item.plainLyrics
            )
            if eval.valid {
                if bestRelaxed == nil || eval.score > (bestRelaxed?.score ?? 0) {
                    bestRelaxed = (item, eval.isSynced, eval.score)
                }
            }
        }

        if let best = bestRelaxed {
            if best.isSynced, let synced = best.payload.syncedLyrics {
                let parsed = LRCParser.scaleSyncedLinesIfNeeded(
                    LRCParser.parse(synced),
                    trackTitle: track.title,
                    lrcDuration: best.payload.duration,
                    trackDuration: track.durationSeconds
                )
                if parsed.count >= 4 {
                    return TrackLyrics(lines: parsed, isSynced: true, source: "LRCLIB Synced")
                }
            }
            if let plain = best.payload.plainLyrics {
                let lines = LRCParser.parsePlainLines(plain)
                if lines.count >= 4 {
                    return TrackLyrics(lines: lines, isSynced: false, source: "Lirik LRCLIB")
                }
            }
        }

        return nil
    }

    private func fetchFromYTMusic(track: Track, session: YTMusicSession?) async -> TrackLyrics? {
        guard let rawText = try? await YTMusicClient.shared.fetchYTMusicPlainLyrics(
            videoId: track.id,
            session: session
        ) else {
            return nil
        }
        let lines = LRCParser.parsePlainLines(rawText)
        guard lines.count >= 3 else { return nil }
        return TrackLyrics(lines: lines, isSynced: false, source: "Lirik YT Music")
    }

    private func fetchLRCLIBPayload(url: URL) async -> LRCLIBPayload? {
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let payload = try? JSONDecoder().decode(LRCLIBPayload.self, from: data) else {
            return nil
        }
        return payload
    }
}

private struct LRCLIBPayload: Decodable, Sendable {
    let trackName: String?
    let artistName: String?
    let instrumental: Bool?
    let syncedLyrics: String?
    let plainLyrics: String?
    let duration: Double?
}
