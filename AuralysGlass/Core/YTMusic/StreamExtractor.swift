import Foundation

struct ResolvedAudioStream: Sendable {
    let url: URL
    let mimeType: String
    let bitrate: Int
    let expiresAt: Date
    let userAgent: String
    let isHLS: Bool
    let isProgressiveFallback: Bool
    let clientLabel: String

    init(
        url: URL,
        mimeType: String,
        bitrate: Int,
        expiresAt: Date,
        userAgent: String,
        isHLS: Bool,
        isProgressiveFallback: Bool = false,
        clientLabel: String = "VISIONOS"
    ) {
        self.url = url
        self.mimeType = mimeType
        self.bitrate = bitrate
        self.expiresAt = expiresAt
        self.userAgent = userAgent
        self.isHLS = isHLS
        self.isProgressiveFallback = isProgressiveFallback
        self.clientLabel = clientLabel
    }

    var isExpired: Bool {
        Date() >= expiresAt.addingTimeInterval(-300)
    }
}

struct ResolvedPlaybackPlan: Sendable {
    let candidates: [ResolvedAudioStream]
    let durationSeconds: Double?

    var primary: ResolvedAudioStream? { candidates.first }
    var isExpired: Bool { candidates.isEmpty || candidates.allSatisfy(\.isExpired) }
}

enum StreamExtractionError: LocalizedError {
    case unplayable(String)
    case noCompatibleAudioFormat

    var errorDescription: String? {
        switch self {
        case .unplayable(let reason):
            return "Lagu tidak tersedia: \(reason)"
        case .noCompatibleAudioFormat:
            return "Stream audio iOS tidak ditemukan untuk lagu ini."
        }
    }
}

enum AudioStreamSelector {
    struct AdaptiveFormatCandidate: Sendable {
        let itag: Int
        let url: URL
        let mimeType: String
        let bitrate: Int
    }

    static func selectBestCandidate(
        from candidates: [AdaptiveFormatCandidate],
        quality: AudioQuality
    ) -> AdaptiveFormatCandidate? {
        let mp4Audio = candidates.filter { candidate in
            candidate.mimeType.lowercased().hasPrefix("audio/mp4")
        }
        guard !mp4Audio.isEmpty else { return nil }

        let sortedAsc = mp4Audio.sorted { $0.bitrate < $1.bitrate }

        switch quality {
        case .dataSaver:
            return sortedAsc.first
        case .balanced:
            if let itag140 = sortedAsc.first(where: { $0.itag == 140 }) {
                return itag140
            }
            return sortedAsc.first(where: { $0.bitrate >= 96_000 }) ?? sortedAsc.last
        case .high:
            return sortedAsc.last
        }
    }

    static func selectProgressiveMP4(
        from candidates: [AdaptiveFormatCandidate]
    ) -> AdaptiveFormatCandidate? {
        if let itag18 = candidates.first(where: { $0.itag == 18 && $0.mimeType.lowercased().contains("mp4") }) {
            return itag18
        }
        return candidates.first(where: { $0.mimeType.lowercased().contains("mp4") })
    }

    /// Extracts the audio-only HLS playlist URI from a YouTube master `.m3u8` manifest,
    /// respecting `DEFAULT=YES` language tracks first and supporting relative URIs,
    /// guaranteeing exact 1.0x duration in Apple CoreMedia (zero fMP4 2x duration bug!).
    static func extractAudioOnlyHLSURL(
        fromManifest manifest: String,
        quality: AudioQuality = .high,
        baseURL: URL? = nil
    ) -> URL? {
        let lines = manifest.components(separatedBy: .newlines)
        var candidates: [(isDefault: Bool, isHigherBitrate: Bool, url: URL)] = []

        for line in lines where line.contains("TYPE=AUDIO") && line.contains("URI=\"") {
            guard let uriRangeStart = line.range(of: "URI=\""),
                  let uriRangeEnd = line[uriRangeStart.upperBound...].firstIndex(of: "\"") else {
                continue
            }
            let rawURI = String(line[uriRangeStart.upperBound..<uriRangeEnd])
            guard let url = URL(string: rawURI, relativeTo: baseURL)?.absoluteURL else { continue }
            let isDefault = line.contains("DEFAULT=YES")
            // YouTube audio HLS groups tag itag 234/140 (~128k AAC-LC) higher than 233/139 (~48k HE-AAC)
            let isHigher = rawURI.contains("/itag/140/") || rawURI.contains("/itag/234/") || line.contains("GROUP-ID=\"234\"")
            candidates.append((isDefault: isDefault, isHigherBitrate: isHigher, url: url))
        }

        // Prefer DEFAULT=YES (original language) pool when present so dubbed tracks aren't chosen accidentally
        let defaultPool = candidates.filter(\.isDefault)
        let activePool = defaultPool.isEmpty ? candidates : defaultPool

        if quality == .dataSaver, let low = activePool.first(where: { !$0.isHigherBitrate }) {
            return low.url
        }
        if let best = activePool.first(where: { $0.isHigherBitrate }) {
            return best.url
        }
        return activePool.last?.url
    }

    /// Deduplicates and ranks verified stream candidates:
    /// - Default (`preferDirectForDSP == false`): Audio-only HLS first, then direct adaptive `audio/mp4`, then progressive MP4.
    /// - DSP Active (`preferDirectForDSP == true`): Direct adaptive `audio/mp4` (`itag 140`/`139`) FIRST so Apple's
    ///   `MTAudioProcessingTap` attaches and processes live streaming audio (5-band EQ, 8D, Reverb, Lo-Fi, Underwater),
    ///   followed by progressive MP4, keeping HLS as resilient fallback.
    static func orderedCandidates(
        _ candidates: [ResolvedAudioStream],
        preferDirectForDSP: Bool
    ) -> [ResolvedAudioStream] {
        var seen = Set<String>()
        let unique = candidates.filter { seen.insert($0.url.absoluteString).inserted }

        let hls = unique.filter { $0.isHLS }
        let directAdaptive = unique.filter { !$0.isHLS && !$0.isProgressiveFallback }
        let progressive = unique.filter { !$0.isHLS && $0.isProgressiveFallback }

        if preferDirectForDSP {
            return directAdaptive + progressive + hls
        } else {
            return hls + directAdaptive + progressive
        }
    }

    static func parseExpiryDate(from url: URL) -> Date {
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let expireItem = components.queryItems?.first(where: { $0.name == "expire" }),
           let raw = expireItem.value,
           let epoch = TimeInterval(raw) {
            return Date(timeIntervalSince1970: epoch)
        }
        return Date().addingTimeInterval(3 * 3600)
    }
}

/// Fast multi-client ad-free stream extractor with task coalescing, concurrent probes, and immediate fast return.
/// Cascade order:
/// 1) VISIONOS 0.1 (cached visitor) -> 2) VISIONOS 0.1 (fresh visitor) -> 3) IOS
/// 4) ANDROID_VR (Quest 3) -> 5) VISIONOS 1.02 -> 6) IOS_PRODUCER -> 7) WEB_REMIX (when signed-in)
actor StreamExtractor {
    static let shared = StreamExtractor()

    private var planCache: [String: ResolvedPlaybackPlan] = [:]
    private var inFlightPlans: [String: Task<ResolvedPlaybackPlan, Error>] = [:]
    private var inFlightTokens: [String: UInt64] = [:]
    private var keyRefreshEpoch: [String: UInt64] = [:]
    private var cacheEpoch: UInt64 = 0
    private var nextInFlightToken: UInt64 = 0
    nonisolated private let probeSession: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.5
        config.timeoutIntervalForResource = 5.0
        self.probeSession = URLSession(configuration: config)
    }

    func clearCache() {
        cacheEpoch &+= 1
        planCache.removeAll()
        keyRefreshEpoch.removeAll()
        for task in inFlightPlans.values {
            task.cancel()
        }
        inFlightPlans.removeAll()
        inFlightTokens.removeAll()
    }

    func cachedTrackCount() -> Int {
        planCache.count
    }

    func prefetch(
        videoId: String,
        quality: AudioQuality,
        session: YTMusicSession?,
        preferDirectForDSP: Bool = false
    ) async {
        _ = try? await resolvePlaybackPlan(
            videoId: videoId,
            quality: quality,
            session: session,
            forceRefresh: false,
            preferDirectForDSP: preferDirectForDSP
        )
    }

    func resolveStream(
        videoId: String,
        quality: AudioQuality,
        session: YTMusicSession?,
        forceRefresh: Bool = false
    ) async throws -> ResolvedAudioStream {
        let plan = try await resolvePlaybackPlan(
            videoId: videoId,
            quality: quality,
            session: session,
            forceRefresh: forceRefresh,
            preferDirectForDSP: true
        )
        // Prefer downloadable direct audio/mp4 first
        if let direct = plan.candidates.first(where: { !$0.isHLS }) {
            return direct
        }
        if let first = plan.primary {
            return first
        }
        throw StreamExtractionError.noCompatibleAudioFormat
    }

    func resolvePlaybackPlan(
        videoId: String,
        quality: AudioQuality,
        session: YTMusicSession?,
        forceRefresh: Bool = false,
        preferDirectForDSP: Bool = false
    ) async throws -> ResolvedPlaybackPlan {
        let cacheKey = "\(videoId)_\(quality.rawValue)"
        let inFlightKey = "\(cacheKey)_\(preferDirectForDSP ? "dsp" : "std")"

        if forceRefresh {
            // Strictly evict stale URLs and supersede any stale in-flight resolution for this key
            planCache.removeValue(forKey: cacheKey)
            keyRefreshEpoch[cacheKey, default: 0] &+= 1
            inFlightPlans[inFlightKey]?.cancel()
            inFlightPlans.removeValue(forKey: inFlightKey)
            inFlightTokens.removeValue(forKey: inFlightKey)
        } else if let cached = planCache[cacheKey], !cached.isExpired {
            let cacheSatisfiesRequest = !preferDirectForDSP || cached.candidates.contains(where: { !$0.isHLS })
            if cacheSatisfiesRequest {
                let ordered = AudioStreamSelector.orderedCandidates(
                    cached.candidates,
                    preferDirectForDSP: preferDirectForDSP
                )
                return ResolvedPlaybackPlan(candidates: ordered, durationSeconds: cached.durationSeconds)
            }
        }

        if !forceRefresh {
            if let existing = inFlightPlans[inFlightKey] {
                let plan = try await existing.value
                let ordered = AudioStreamSelector.orderedCandidates(
                    plan.candidates,
                    preferDirectForDSP: preferDirectForDSP
                )
                return ResolvedPlaybackPlan(candidates: ordered, durationSeconds: plan.durationSeconds)
            }
            if !preferDirectForDSP, let existingDSP = inFlightPlans["\(cacheKey)_dsp"] {
                let plan = try await existingDSP.value
                let ordered = AudioStreamSelector.orderedCandidates(
                    plan.candidates,
                    preferDirectForDSP: false
                )
                return ResolvedPlaybackPlan(candidates: ordered, durationSeconds: plan.durationSeconds)
            }
        }

        nextInFlightToken &+= 1
        let token = nextInFlightToken
        let startCacheEpoch = cacheEpoch
        let startKeyEpoch = keyRefreshEpoch[cacheKey] ?? 0
        let task = Task<ResolvedPlaybackPlan, Error> {
            try await self.executeResolvePlaybackPlan(
                videoId: videoId,
                quality: quality,
                session: session,
                forceRefresh: forceRefresh,
                preferDirectForDSP: preferDirectForDSP,
                cacheKey: cacheKey,
                startCacheEpoch: startCacheEpoch,
                startKeyEpoch: startKeyEpoch
            )
        }
        inFlightPlans[inFlightKey] = task
        inFlightTokens[inFlightKey] = token

        defer {
            if inFlightTokens[inFlightKey] == token {
                inFlightPlans.removeValue(forKey: inFlightKey)
                inFlightTokens.removeValue(forKey: inFlightKey)
            }
        }

        return try await task.value
    }

    private func executeResolvePlaybackPlan(
        videoId: String,
        quality: AudioQuality,
        session: YTMusicSession?,
        forceRefresh: Bool,
        preferDirectForDSP: Bool,
        cacheKey: String,
        startCacheEpoch: UInt64,
        startKeyEpoch: UInt64
    ) async throws -> ResolvedPlaybackPlan {
        var attempts: [(profile: InnerTubeClientProfile, label: String, refreshVisitor: Bool, useSession: Bool)] = [
            (.visionOS01, "VISIONOS", false, false),
            (.visionOS01, "VISIONOS", true, false),
            (.ios, "IOS", false, false),
            (.androidVR, "ANDROID_VR", false, false),
            (.visionOS102, "VISIONOS2", false, false),
            (.iosProducer, "PRODUCER", false, false)
        ]
        if let session, session.isValid {
            attempts.append((.webRemix, "WEB_REMIX", false, true))
        }

        var collected: [ResolvedAudioStream] = []
        var detectedDuration: Double?
        var lastReason = "Gagal memuat stream audio."
        var triedVisionOSFresh = false

        func isSatisfied(_ items: [ResolvedAudioStream]) -> Bool {
            preferDirectForDSP ? items.contains(where: { !$0.isHLS }) : !items.isEmpty
        }

        for attempt in attempts {
            try Task.checkCancellation()

            if attempt.refreshVisitor && (isSatisfied(collected) || triedVisionOSFresh) {
                continue
            }
            if attempt.refreshVisitor {
                triedVisionOSFresh = true
            }

            do {
                let json = try await YTMusicClient.shared.post(
                    endpoint: "player",
                    body: [
                        "videoId": videoId,
                        "contentCheckOk": true,
                        "racyCheckOk": true
                    ],
                    profile: attempt.profile,
                    session: attempt.useSession ? session : nil,
                    forceVisitorRefresh: attempt.refreshVisitor
                )

                try Task.checkCancellation()

                if let details = json["videoDetails"] as? [String: Any],
                   let lenStr = details["lengthSeconds"] as? String,
                   let secs = Double(lenStr), secs > 0 {
                    detectedDuration = detectedDuration ?? secs
                }

                if let playability = json["playabilityStatus"] as? [String: Any],
                   let status = playability["status"] as? String,
                   status != "OK" {
                    lastReason = (playability["reason"] as? String) ?? status
                    continue
                }

                guard let streamingData = json["streamingData"] as? [String: Any] else {
                    continue
                }

                let masterHLS: URL? = (streamingData["hlsManifestUrl"] as? String).flatMap(URL.init(string:))

                var bestAdaptive: AudioStreamSelector.AdaptiveFormatCandidate?
                if let adaptive = streamingData["adaptiveFormats"] as? [[String: Any]] {
                    for fmt in adaptive {
                        if detectedDuration == nil,
                           let msStr = fmt["approxDurationMs"] as? String,
                           let ms = Double(msStr), ms > 1000 {
                            detectedDuration = ms / 1000.0
                        }
                    }

                    let candidates: [AudioStreamSelector.AdaptiveFormatCandidate] = adaptive.compactMap { fmt in
                        guard let rawURL = fmt["url"] as? String,
                              let url = URL(string: rawURL),
                              let mime = fmt["mimeType"] as? String else {
                            return nil
                        }
                        return AudioStreamSelector.AdaptiveFormatCandidate(
                            itag: fmt["itag"] as? Int ?? 0,
                            url: url,
                            mimeType: mime,
                            bitrate: fmt["bitrate"] as? Int ?? 0
                        )
                    }
                    bestAdaptive = AudioStreamSelector.selectBestCandidate(from: candidates, quality: quality)
                }

                var bestProgressive: AudioStreamSelector.AdaptiveFormatCandidate?
                if let progressive = streamingData["formats"] as? [[String: Any]] {
                    let candidates: [AudioStreamSelector.AdaptiveFormatCandidate] = progressive.compactMap { fmt in
                        guard let rawURL = fmt["url"] as? String,
                              let url = URL(string: rawURL),
                              let mime = fmt["mimeType"] as? String else {
                            return nil
                        }
                        return AudioStreamSelector.AdaptiveFormatCandidate(
                            itag: fmt["itag"] as? Int ?? 0,
                            url: url,
                            mimeType: mime,
                            bitrate: fmt["bitrate"] as? Int ?? 128_000
                        )
                    }
                    bestProgressive = AudioStreamSelector.selectProgressiveMP4(from: candidates)
                }

                // Probe HLS, direct adaptive MP4, and progressive MP4 concurrently with early-exit cancellation!
                let ua = attempt.profile.userAgent
                let label = attempt.label
                let capturedAdaptive = bestAdaptive
                let capturedProgressive = bestProgressive

                let attemptResults: [ResolvedAudioStream] = await withTaskGroup(of: ResolvedAudioStream?.self) { group in
                    if let masterHLS {
                        group.addTask {
                            await self.probeHLSCandidate(
                                masterURL: masterHLS,
                                quality: quality,
                                userAgent: ua,
                                label: label
                            )
                        }
                    }
                    if let capturedAdaptive {
                        group.addTask {
                            await self.probeAdaptiveCandidate(
                                capturedAdaptive,
                                userAgent: ua,
                                label: label
                            )
                        }
                    }
                    if let capturedProgressive {
                        group.addTask {
                            await self.probeProgressiveCandidate(
                                capturedProgressive,
                                userAgent: ua,
                                label: label
                            )
                        }
                    }

                    var verified: [ResolvedAudioStream] = []
                    for await result in group {
                        if let stream = result {
                            verified.append(stream)
                            let ready = preferDirectForDSP
                                ? verified.contains(where: { !$0.isHLS })
                                : !verified.isEmpty
                            if ready {
                                group.cancelAll()
                                break
                            }
                        }
                    }
                    return verified
                }

                collected.append(contentsOf: attemptResults)
                if isSatisfied(collected) {
                    break
                }
            } catch {
                if error is CancellationError {
                    throw error
                }
                lastReason = error.localizedDescription
            }
        }

        try Task.checkCancellation()

        // Only merge non-expired cached candidates when NOT force-refreshing (never re-inject stale/broken URLs!)
        if !forceRefresh, let existing = planCache[cacheKey], !existing.isExpired {
            collected.append(contentsOf: existing.candidates)
            detectedDuration = detectedDuration ?? existing.durationSeconds
        }

        let uniqueCandidates = AudioStreamSelector.orderedCandidates(
            collected,
            preferDirectForDSP: preferDirectForDSP
        )

        guard !uniqueCandidates.isEmpty else {
            throw StreamExtractionError.unplayable(lastReason)
        }

        let plan = ResolvedPlaybackPlan(candidates: uniqueCandidates, durationSeconds: detectedDuration)
        // Guard cache write against clearCache() or a newer forceRefresh superseding this task
        if !Task.isCancelled,
           cacheEpoch == startCacheEpoch,
           (keyRefreshEpoch[cacheKey] ?? 0) == startKeyEpoch {
            planCache[cacheKey] = plan
        }
        return plan
    }

    nonisolated private func probeHLSCandidate(
        masterURL: URL?,
        quality: AudioQuality,
        userAgent: String,
        label: String
    ) async -> ResolvedAudioStream? {
        guard let masterURL,
              let audioHLS = await resolveAudioOnlyHLS(
                  masterURL: masterURL,
                  quality: quality,
                  userAgent: userAgent
              ) else {
            return nil
        }
        return ResolvedAudioStream(
            url: audioHLS,
            mimeType: "application/x-mpegURL",
            bitrate: quality == .dataSaver ? 48_000 : 128_000,
            expiresAt: Date().addingTimeInterval(2 * 3600),
            userAgent: userAgent,
            isHLS: true,
            isProgressiveFallback: false,
            clientLabel: "\(label)-HLS"
        )
    }

    nonisolated private func probeAdaptiveCandidate(
        _ best: AudioStreamSelector.AdaptiveFormatCandidate?,
        userAgent: String,
        label: String
    ) async -> ResolvedAudioStream? {
        guard let best,
              await verifyDirectStreamReachable(url: best.url, userAgent: userAgent) else {
            return nil
        }
        return ResolvedAudioStream(
            url: best.url,
            mimeType: best.mimeType,
            bitrate: best.bitrate,
            expiresAt: AudioStreamSelector.parseExpiryDate(from: best.url),
            userAgent: userAgent,
            isHLS: false,
            isProgressiveFallback: false,
            clientLabel: label
        )
    }

    nonisolated private func probeProgressiveCandidate(
        _ prog: AudioStreamSelector.AdaptiveFormatCandidate?,
        userAgent: String,
        label: String
    ) async -> ResolvedAudioStream? {
        guard let prog,
              await verifyDirectStreamReachable(url: prog.url, userAgent: userAgent) else {
            return nil
        }
        return ResolvedAudioStream(
            url: prog.url,
            mimeType: prog.mimeType,
            bitrate: prog.bitrate,
            expiresAt: AudioStreamSelector.parseExpiryDate(from: prog.url),
            userAgent: userAgent,
            isHLS: false,
            isProgressiveFallback: true,
            clientLabel: label
        )
    }

    /// Fast 2-byte Range probe (`bytes=0-1`) identical to AppleCoreMedia's initial handshake.
    /// Rejects any HTTP 403 / GVS-gated URL immediately before it can freeze AVPlayer.
    nonisolated private func verifyDirectStreamReachable(url: URL, userAgent: String) async -> Bool {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        do {
            let (data, response) = try await probeSession.data(for: req)
            guard let http = response as? HTTPURLResponse else { return false }
            return (http.statusCode == 206 || http.statusCode == 200) && !data.isEmpty
        } catch {
            return false
        }
    }

    nonisolated private func resolveAudioOnlyHLS(masterURL: URL, quality: AudioQuality, userAgent: String) async -> URL? {
        var req = URLRequest(url: masterURL)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await probeSession.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let text = String(data: data, encoding: .utf8) else {
                return nil
            }
            return AudioStreamSelector.extractAudioOnlyHLSURL(fromManifest: text, quality: quality, baseURL: masterURL)
        } catch {
            return nil
        }
    }
}
