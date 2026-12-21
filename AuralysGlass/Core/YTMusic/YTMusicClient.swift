import Foundation

enum YTMusicError: LocalizedError {
    case invalidURL
    case networkFailure(Int)
    case invalidResponse
    case notAuthenticated

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "URL endpoint YouTube Music tidak valid."
        case .networkFailure(let code):
            return "Permintaan YouTube Music gagal (HTTP \(code))."
        case .invalidResponse:
            return "Respons YouTube Music tidak dapat dibaca."
        case .notAuthenticated:
            return "Silakan masuk ke akun Google / YouTube Music terlebih dahulu."
        }
    }
}

/// Thread-safe VisitorData cache & auto-bootstrapper (Metrolist pattern).
/// Guarantees VISIONOS playback always has a fresh watch-config visitorData even on cold start.
actor VisitorDataStore {
    static let shared = VisitorDataStore()

    private static let valueDefaultsKey = "aurora_cached_visitor_data_v2"
    private static let timestampDefaultsKey = "aurora_cached_visitor_data_ts_v2"
    private static let maxAgeSeconds: TimeInterval = 6 * 3600

    private var value: String?
    private var updatedAt: Date?
    private var inFlightBootstrap: Task<String?, Never>?

    private init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: Self.valueDefaultsKey),
           !saved.isEmpty {
            let ts = defaults.double(forKey: Self.timestampDefaultsKey)
            if ts > 0 {
                let savedDate = Date(timeIntervalSince1970: ts)
                if Date().timeIntervalSince(savedDate) < Self.maxAgeSeconds {
                    self.value = saved
                    self.updatedAt = savedDate
                }
            }
        }
    }

    func get() -> String? { value }

    func updateIfPresent(from json: [String: Any]) {
        if let ctx = json["responseContext"] as? [String: Any],
           let vd = ctx["visitorData"] as? String,
           !vd.isEmpty {
            store(vd)
        }
    }

    func ensureVisitorData(forceRefresh: Bool = false) async -> String? {
        if !forceRefresh,
           let current = value, !current.isEmpty,
           let ts = updatedAt, Date().timeIntervalSince(ts) < Self.maxAgeSeconds {
            return current
        }

        if let existing = inFlightBootstrap {
            return await existing.value
        }

        let task = Task<String?, Never> {
            let fetched = await Self.fetchFreshVisitorData()
            return fetched
        }
        inFlightBootstrap = task
        let result = await task.value
        inFlightBootstrap = nil

        if let result, !result.isEmpty {
            store(result)
            return result
        }
        return value
    }

    private func store(_ vd: String) {
        value = vd
        updatedAt = Date()
        UserDefaults.standard.set(vd, forKey: Self.valueDefaultsKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.timestampDefaultsKey)
    }

    private static func fetchFreshVisitorData() async -> String? {
        let ua = InnerTubeClientProfile.visionOS01.userAgent

        // 1) Fast path (~0.4s): music.youtube.com/sw.js_data
        if let swURL = URL(string: "https://music.youtube.com/sw.js_data") {
            var req = URLRequest(url: swURL)
            req.timeoutInterval = 12
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let body = String(data: data, encoding: .utf8),
               let extracted = extractVisitorData(from: body) {
                return extracted
            }
        }

        // 2) Fallback: music.youtube.com HTML watch config
        if let homeURL = URL(string: "https://music.youtube.com/") {
            var req = URLRequest(url: homeURL)
            req.timeoutInterval = 12
            req.setValue(InnerTubeClientProfile.webRemix.userAgent, forHTTPHeaderField: "User-Agent")
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let html = String(data: data, encoding: .utf8),
               let extracted = extractVisitorData(from: html) {
                return extracted
            }
        }

        return nil
    }

    nonisolated static func extractVisitorData(from raw: String) -> String? {
        let patterns = [
            #""VISITOR_DATA"\s*:\s*"([^"]+)""#,
            #""(Cg[A-Za-z0-9_%-]{20,})""#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(raw.startIndex..., in: raw)
            if let match = regex.firstMatch(in: raw, range: range),
               match.numberOfRanges > 1,
               let captureRange = Range(match.range(at: 1), in: raw) {
                let candidate = String(raw[captureRange])
                if candidate.count >= 16 {
                    return candidate
                }
            }
        }
        return nil
    }
}

final class YTMusicClient: Sendable {
    static let shared = YTMusicClient()

    private let urlSession: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 16
        config.timeoutIntervalForResource = 28
        config.httpMaximumConnectionsPerHost = 6
        self.urlSession = URLSession(configuration: config)
    }

    // MARK: - Core InnerTube Request

    func post(
        endpoint: String,
        body: [String: Any],
        profile: InnerTubeClientProfile = .webRemix,
        session: YTMusicSession?,
        forceVisitorRefresh: Bool = false
    ) async throws -> [String: Any] {
        guard let url = URL(string: "\(profile.baseURL)/\(endpoint)?prettyPrint=false") else {
            throw YTMusicError.invalidURL
        }

        let visitorData: String?
        if profile.requiresVisitorData || forceVisitorRefresh {
            visitorData = await VisitorDataStore.shared.ensureVisitorData(forceRefresh: forceVisitorRefresh)
        } else if profile == .webRemix {
            visitorData = await VisitorDataStore.shared.get()
        } else {
            visitorData = nil
        }

        var payload = body
        payload["context"] = [
            "client": profile.clientContext(visitorData: visitorData)
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let effectiveSession = profile.loginSupported ? session : nil
        for (key, value) in profile.defaultHeaders(session: effectiveSession, visitorData: visitorData) {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw YTMusicError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw YTMusicError.networkFailure(http.statusCode)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YTMusicError.invalidResponse
        }
        await VisitorDataStore.shared.updateIfPresent(from: json)
        return json
    }

    // MARK: - Home & Explore

    func fetchHome(session: YTMusicSession?) async throws -> [HomeShelf] {
        let json = try await post(
            endpoint: "browse",
            body: ["browseId": "FEmusic_home"],
            session: session
        )
        return InnerTubeParser.parseBrowseShelves(from: json)
    }

    func fetchExplore(session: YTMusicSession?) async throws -> [HomeShelf] {
        let json = try await post(
            endpoint: "browse",
            body: ["browseId": "FEmusic_explore"],
            session: session
        )
        return InnerTubeParser.parseBrowseShelves(from: json)
    }

    // MARK: - Search

    func search(
        query: String,
        filter: SearchFilter,
        session: YTMusicSession?
    ) async throws -> SearchResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SearchResults(tracks: [], collections: [])
        }
        let json = try await post(
            endpoint: "search",
            body: [
                "query": trimmed,
                "params": filter.innerTubeParams
            ],
            session: session
        )
        return InnerTubeParser.parseSearchResults(from: json)
    }

    // MARK: - Library Sync (Requires Google / YT Music Session)

    func fetchLibraryPlaylists(session: YTMusicSession?) async throws -> [MusicCollectionItem] {
        guard let session, session.isValid else {
            throw YTMusicError.notAuthenticated
        }
        let json = try await post(
            endpoint: "browse",
            body: ["browseId": "FEmusic_liked_playlists"],
            session: session
        )
        return InnerTubeParser.parseLibraryCollections(from: json)
            .filter { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) != AuroraCloudSync.vaultPlaylistTitle }
    }

    // MARK: - Cross-Device 1-Account Sync Vault ("Aurora Sync Vault")

    func readAuroraSyncVault(session: YTMusicSession?) async -> (playlistId: String?, rawBlob: String?) {
        guard let session, session.isValid else { return (nil, nil) }
        guard let libJson = try? await post(
            endpoint: "browse",
            body: ["browseId": "FEmusic_liked_playlists"],
            session: session
        ) else { return (nil, nil) }

        let all = InnerTubeParser.parseLibraryCollections(from: libJson)
        guard let vaultItem = all.first(where: {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == AuroraCloudSync.vaultPlaylistTitle
        }) else {
            return (nil, nil)
        }
        let cleanId = vaultItem.browseId.hasPrefix("VL") ? String(vaultItem.browseId.dropFirst(2)) : vaultItem.browseId
        let browseId = vaultItem.browseId.hasPrefix("VL") ? vaultItem.browseId : "VL\(vaultItem.browseId)"

        guard let detailJson = try? await post(
            endpoint: "browse",
            body: ["browseId": browseId],
            session: session
        ) else {
            return (cleanId, nil)
        }

        let foundBlob = Self.findSyncBlob(in: detailJson)
        return (cleanId, foundBlob)
    }

    func writeAuroraSyncVault(
        encodedBlob: String,
        knownPlaylistId: String?,
        session: YTMusicSession?
    ) async -> (ok: Bool, playlistId: String?) {
        guard let session, session.isValid else { return (false, knownPlaylistId) }
        var targetId = knownPlaylistId
        if targetId == nil {
            let existing = await readAuroraSyncVault(session: session)
            targetId = existing.playlistId
        }

        if let targetId {
            let cleanId = targetId.hasPrefix("VL") ? String(targetId.dropFirst(2)) : targetId
            do {
                _ = try await post(
                    endpoint: "browse/edit_playlist",
                    body: [
                        "playlistId": cleanId,
                        "actions": [
                            [
                                "action": "ACTION_SET_PLAYLIST_DESCRIPTION",
                                "playlistDescription": encodedBlob
                            ]
                        ]
                    ],
                    session: session
                )
                return (true, cleanId)
            } catch {
                // Self-heal stale playlist ID if remote Aurora Sync Vault was deleted externally
                return (false, nil)
            }
        } else {
            do {
                let created = try await post(
                    endpoint: "playlist/create",
                    body: [
                        "title": AuroraCloudSync.vaultPlaylistTitle,
                        "description": encodedBlob,
                        "privacyStatus": "PRIVATE"
                    ],
                    session: session
                )
                if let newId = created["playlistId"] as? String, !newId.isEmpty {
                    return (true, newId)
                }
            } catch {
                return (false, nil)
            }
            return (false, nil)
        }
    }

    private static func findSyncBlob(in node: Any) -> String? {
        var bestV2: String?
        var bestV1: String?
        func consider(_ candidate: String) {
            if candidate.contains(AuroraCloudSync.prefixV2) {
                if bestV2 == nil || candidate.count > (bestV2?.count ?? 0) {
                    bestV2 = candidate
                }
            } else if candidate.contains(AuroraCloudSync.prefixV1) {
                if bestV1 == nil || candidate.count > (bestV1?.count ?? 0) {
                    bestV1 = candidate
                }
            }
        }
        func walk(_ current: Any) {
            if let str = current as? String {
                consider(str)
                return
            }
            if let arr = current as? [Any] {
                for item in arr { walk(item) }
                return
            }
            if let dict = current as? [String: Any] {
                if let runs = dict["runs"] as? [[String: Any]] {
                    let joined = runs.compactMap { $0["text"] as? String }.joined()
                    consider(joined)
                }
                for value in dict.values {
                    walk(value)
                }
            }
        }
        walk(node)
        return bestV2 ?? bestV1
    }

    func fetchLibraryAlbums(session: YTMusicSession?) async throws -> [MusicCollectionItem] {
        guard let session, session.isValid else {
            throw YTMusicError.notAuthenticated
        }
        let json = try await post(
            endpoint: "browse",
            body: ["browseId": "FEmusic_liked_albums"],
            session: session
        )
        return InnerTubeParser.parseLibraryCollections(from: json)
    }

    func fetchLikedSongs(session: YTMusicSession?) async throws -> [Track] {
        guard let session, session.isValid else {
            throw YTMusicError.notAuthenticated
        }
        let likedItem = MusicCollectionItem(
            id: "VLLM",
            title: "Disukai",
            subtitle: "Tersinkron dengan YouTube Music",
            thumbnailURL: nil,
            kind: .likedSongs,
            browseId: "VLLM"
        )
        let detail = try await fetchCollectionDetail(item: likedItem, session: session)
        return detail.tracks
    }

    /// Fetches the signed-in user's YouTube Music listening history (`FEmusic_history`).
    /// Falls back to personalized "Dengarkan lagi / Listen again" shelves on `FEmusic_home` only if `FEmusic_history` is empty
    /// (avoiding duplicate `FEmusic_home` network calls on launch since `HomeView` also absorbs home shelves).
    func fetchHistory(session: YTMusicSession?) async throws -> [Track] {
        guard let session, session.isValid else {
            throw YTMusicError.notAuthenticated
        }

        var combined: [Track] = []
        var seen = Set<String>()

        if let json = try? await post(
            endpoint: "browse",
            body: ["browseId": "FEmusic_history"],
            session: session
        ) {
            for track in InnerTubeParser.parseHistoryTracks(from: json) {
                if seen.insert(track.id).inserted {
                    combined.append(track)
                }
            }
        }

        if combined.isEmpty, let shelves = try? await fetchHome(session: session) {
            let replayKeywords = [
                "dengarkan lagi", "listen again", "putar lagi", "pilihan cepat",
                "quick picks", "dari perpustakaan", "from your library",
                "favorit", "forgotten favorites", "sering diputar", "replay"
            ]
            for shelf in shelves {
                let lowerTitle = shelf.title.lowercased()
                if replayKeywords.contains(where: { lowerTitle.contains($0) }) {
                    for track in shelf.tracks where seen.insert(track.id).inserted {
                        combined.append(track)
                    }
                }
            }
        }

        return combined
    }

    func fetchCollectionDetail(
        item: MusicCollectionItem,
        session: YTMusicSession?
    ) async throws -> CollectionDetail {
        var browseId = item.browseId
        if item.kind == .playlist && !browseId.hasPrefix("VL") && !browseId.hasPrefix("FE") && !browseId.hasPrefix("MPRE") {
            browseId = "VL\(browseId)"
        }
        let json = try await post(
            endpoint: "browse",
            body: ["browseId": browseId],
            session: session
        )
        return InnerTubeParser.parseCollectionDetail(from: json, baseItem: item)
    }

    // MARK: - Metrolist Playlist Creation & Editing Sync

    func createPlaylist(
        title: String,
        privacyStatus: String = "PRIVATE",
        session: YTMusicSession?
    ) async throws -> String? {
        guard let session, session.isValid else {
            throw YTMusicError.notAuthenticated
        }
        let json = try await post(
            endpoint: "playlist/create",
            body: [
                "title": title,
                "privacyStatus": privacyStatus
            ],
            session: session
        )
        return json["playlistId"] as? String
    }

    func addTrackToPlaylist(
        playlistId: String,
        videoId: String,
        session: YTMusicSession?
    ) async throws {
        guard let session, session.isValid else {
            throw YTMusicError.notAuthenticated
        }
        let cleanId = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        _ = try await post(
            endpoint: "browse/edit_playlist",
            body: [
                "playlistId": cleanId,
                "actions": [
                    [
                        "action": "ACTION_ADD_VIDEO",
                        "addedVideoId": videoId
                    ]
                ]
            ],
            session: session
        )
    }

    func renamePlaylist(
        playlistId: String,
        title: String,
        session: YTMusicSession?
    ) async throws {
        guard let session, session.isValid else {
            throw YTMusicError.notAuthenticated
        }
        let cleanId = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        _ = try await post(
            endpoint: "browse/edit_playlist",
            body: [
                "playlistId": cleanId,
                "actions": [
                    [
                        "action": "ACTION_SET_PLAYLIST_NAME",
                        "playlistName": title
                    ]
                ]
            ],
            session: session
        )
    }

    // MARK: - Radio / Up Next & Lyrics Browse

    func fetchNextInfo(
        videoId: String,
        playlistId: String? = nil,
        preferPopularFamiliarMix: Bool = true,
        session: YTMusicSession?
    ) async throws -> (upNext: [Track], lyricsBrowseId: String?) {
        _ = preferPopularFamiliarMix
        let resolvedPlaylistId: String
        if let playlistId, !playlistId.isEmpty {
            resolvedPlaylistId = playlistId
        } else {
            // Pure YouTube Music AutoMix Radio (`RDAMVM<videoId>`) without familiar-bias params
            // returns genuine seed-matched mood/vibe tracks instead of repetitive frequent songs.
            resolvedPlaylistId = "RDAMVM\(videoId)"
        }

        let body: [String: Any] = [
            "videoId": videoId,
            "playlistId": resolvedPlaylistId,
            "enablePersistentPlaylistPanel": true,
            "isAudioOnly": true
        ]

        let json = try await post(endpoint: "next", body: body, session: session)
        return InnerTubeParser.parseNextResponse(from: json)
    }

    func fetchYTMusicPlainLyrics(browseId: String, session: YTMusicSession?) async throws -> String? {
        let json = try await post(
            endpoint: "browse",
            body: ["browseId": browseId],
            session: session
        )
        return InnerTubeParser.parseBrowseLyricsText(from: json)
    }

    /// Resolves the YouTube Music lyrics browse tab for `videoId` and fetches official plain lyrics text.
    func fetchYTMusicPlainLyrics(videoId: String, session: YTMusicSession?) async throws -> String? {
        let nextInfo = try await fetchNextInfo(
            videoId: videoId,
            playlistId: nil,
            preferPopularFamiliarMix: false,
            session: session
        )
        guard let browseId = nextInfo.lyricsBrowseId, !browseId.isEmpty else {
            return nil
        }
        return try await fetchYTMusicPlainLyrics(browseId: browseId, session: session)
    }

    // MARK: - Account Actions (Sync Like / Profile)

    func setLikeStatus(
        videoId: String,
        status: LikeStatus,
        session: YTMusicSession?
    ) async throws {
        guard let session, session.isValid else {
            throw YTMusicError.notAuthenticated
        }
        let endpoint: String
        switch status {
        case .like: endpoint = "like/like"
        case .indifferent: endpoint = "like/removelike"
        case .dislike: endpoint = "like/dislike"
        }

        _ = try await post(
            endpoint: endpoint,
            body: ["target": ["videoId": videoId]],
            session: session
        )
    }

    func fetchAccountProfile(session: YTMusicSession) async -> YTMusicAccountProfile? {
        guard session.isValid else { return nil }
        do {
            let json = try await post(
                endpoint: "account/account_menu",
                body: [:],
                session: session
            )
            return InnerTubeParser.parseAccountProfile(from: json)
        } catch {
            return nil
        }
    }
}
