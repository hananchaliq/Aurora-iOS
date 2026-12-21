import Foundation
import Observation
import UIKit

enum ListenTogetherRole: String, Sendable {
    case idle
    case host
    case guest
}

enum ListenTogetherMode: String, CaseIterable, Identifiable, Sendable {
    case internet = "Internet (Semua OS)"
    case lanWebSocket = "LAN WebSocket"

    var id: String { rawValue }
}

/// Cross-OS track wire DTO shared across Android, iOS, and Windows Listen Together.
struct ListenTrackDTO: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let album: String?
    let durationSeconds: Double
    let thumbnailUrl: String?

    init(from track: Track) {
        self.id = track.id
        self.title = track.title
        self.artist = track.artist
        self.album = track.album
        self.durationSeconds = track.durationSeconds
        self.thumbnailUrl = track.thumbnailURL?.absoluteString
    }

    init(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        durationSeconds: Double = 0,
        thumbnailUrl: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.thumbnailUrl = thumbnailUrl
    }

    enum CodingKeys: String, CodingKey {
        case id, title, artist, album, durationSeconds, thumbnailUrl, thumbnailURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Lagu Bersama"
        self.artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? "YouTube Music"
        self.album = try c.decodeIfPresent(String.self, forKey: .album)
        self.durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        self.thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl)
            ?? c.decodeIfPresent(String.self, forKey: .thumbnailURL)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(artist, forKey: .artist)
        try c.encodeIfPresent(album, forKey: .album)
        try c.encode(durationSeconds, forKey: .durationSeconds)
        try c.encodeIfPresent(thumbnailUrl, forKey: .thumbnailUrl)
    }

    func toTrack() -> Track {
        Track(
            id: id,
            title: title,
            artist: artist,
            album: album,
            durationSeconds: durationSeconds,
            thumbnailURL: thumbnailUrl.flatMap(URL.init(string:))
                ?? URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
        )
    }
}

struct ListenRoomState: Codable, Sendable {
    let roomCode: String?
    let hostName: String?
    let track: ListenTrackDTO?
    let positionSeconds: Double?
    let isPlaying: Bool?
    let updatedAtMs: Int64?
    let peersCount: Int?
}

struct ListenRelayResponse: Decodable, Sendable {
    let ok: Bool?
    let roomCode: String?
    let hostToken: String?
    let serverNowMs: Int64?
    let state: ListenRoomState?
    let error: String?
}

struct LANWebSocketMessage: Codable, Sendable {
    let type: String // "join" | "sync"
    let roomCode: String?
    let track: ListenTrackDTO?
    let positionSeconds: Double?
    let isPlaying: Bool?
    let updatedAtMs: Int64?
}

enum ListenInviteDestination: Equatable, Sendable {
    case internetRoom(String)
    case lanWebSocket(URL)
    case legacySnapshot(videoId: String, positionSeconds: Double, title: String, artist: String)
}

/// Pure, unit-testable Zero-Gap NTP Clock Offset & Drift Alignment Engine shared across Internet & LAN modes.
enum ListenTogetherSyncEngine {
    enum CorrectionAction: Equatable, Sendable {
        case aligned
        case nudgeRate(Float)
        case hardSeek(Double)
    }

    static let minNudgeDriftSeconds: Double = 0.20
    static let maxNudgeDriftSeconds: Double = 1.40
    static let hardSeekThresholdSeconds: Double = 1.50
    static let minRateMultiplier: Float = 0.985
    static let maxRateMultiplier: Float = 1.015

    /// NTP midpoint offset: `offsetMs = serverNowMs - (reqStartMs + reqEndMs) / 2`.
    static func computeNTPOffsetMs(serverNowMs: Int64, reqStartMs: Int64, reqEndMs: Int64) -> Double {
        let midpoint = Double(reqStartMs + reqEndMs) / 2.0
        return Double(serverNowMs) - midpoint
    }

    /// Computes exact target playback position compensated for NTP clock skew and in-flight elapsed time.
    static func predictedTargetPosition(
        positionSeconds: Double,
        isPlaying: Bool,
        updatedAtMs: Int64,
        localNowMs: Int64,
        clockOffsetMs: Double
    ) -> Double {
        guard isPlaying else { return max(0, positionSeconds) }
        let elapsedSeconds = max(0, (Double(localNowMs) + clockOffsetMs - Double(updatedAtMs)) / 1000.0)
        return max(0, positionSeconds + min(elapsedSeconds, 1800.0))
    }

    /// Evaluates silky micro playback-rate nudge (`0.985x...1.015x`) for `0.20s..1.40s` drift,
    /// hard seek only when `|drift| > 1.50s`, and clean reset when aligned (`|drift| < 0.20s`).
    static func evaluateDriftCorrection(
        localPosition: Double,
        targetPosition: Double,
        isPlaying: Bool
    ) -> CorrectionAction {
        let drift = targetPosition - localPosition
        let absDrift = abs(drift)

        guard isPlaying else {
            return absDrift > 0.35 ? .hardSeek(max(0, targetPosition)) : .aligned
        }

        if absDrift > hardSeekThresholdSeconds {
            return .hardSeek(max(0, targetPosition))
        }
        if absDrift >= minNudgeDriftSeconds {
            let normalized = min(1.0, max(0.0, (absDrift - minNudgeDriftSeconds) / (maxNudgeDriftSeconds - minNudgeDriftSeconds)))
            let delta = Float(0.005 + 0.010 * normalized)
            let multiplier = drift > 0 ? (1.0 + delta) : (1.0 - delta)
            let clamped = max(minRateMultiplier, min(maxRateMultiplier, multiplier))
            return .nudgeRate(clamped)
        }
        return .aligned
    }

    /// Normalizes a LAN host input (`192.168.1.12`, `192.168.1.12:41729`, `ws://192.168.1.12`, or `ws://...`) to include default port `:41729`.
    static func normalizedLANWebSocketURL(from rawInput: String) -> URL? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }

        let rawCandidate: String
        if trimmed.lowercased().hasPrefix("ws://") || trimmed.lowercased().hasPrefix("wss://") {
            rawCandidate = trimmed
        } else {
            let cleanedHost = trimmed
                .replacingOccurrences(of: "http://", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "https://", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !cleanedHost.isEmpty else { return nil }
            rawCandidate = "ws://\(cleanedHost)"
        }

        guard var comps = URLComponents(string: rawCandidate),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "ws" || scheme == "wss"),
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        if comps.port == nil {
            comps.port = 41729
        }
        return comps.url
    }

    /// Parses deep links (`aurora-sync://listen?room=AUR-XXXX` or `aurora-sync://listen/AUR-XXXX`),
    /// web invite URLs (`https://aurora.naan.my.id/listen/AUR-XXXX`), LAN WebSocket URLs (`ws://<ip>:41729`),
    /// legacy `aurora-sync://join?...`, and raw room codes (`AUR-XXXX`).
    static func parseIncomingInvite(_ raw: String) -> ListenInviteDestination? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("ws://") || trimmed.lowercased().hasPrefix("wss://") {
            if let wsURL = normalizedLANWebSocketURL(from: trimmed) {
                return .lanWebSocket(wsURL)
            }
            return nil
        }

        if let comps = URLComponents(string: trimmed) {
            let scheme = comps.scheme?.lowercased() ?? ""
            let host = comps.host?.lowercased() ?? ""

            if scheme == "aurora-sync" {
                let items = comps.queryItems ?? []
                if host == "listen" || host == "room" {
                    if let room = items.first(where: { $0.name == "room" })?.value,
                       let cleanRoom = sanitizeRoomCode(room) {
                        return .internetRoom(cleanRoom)
                    }
                    let pathRoom = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if !pathRoom.isEmpty, let cleanRoom = sanitizeRoomCode(pathRoom) {
                        return .internetRoom(cleanRoom)
                    }
                }
                if let videoId = items.first(where: { $0.name == "v" })?.value, !videoId.isEmpty {
                    let sec = Double(items.first(where: { $0.name == "t" })?.value ?? "0") ?? 0
                    let title = items.first(where: { $0.name == "title" })?.value ?? "Lagu Bersama"
                    let artist = items.first(where: { $0.name == "artist" })?.value ?? "YouTube Music"
                    return .legacySnapshot(videoId: videoId, positionSeconds: sec, title: title, artist: artist)
                }
                if let room = items.first(where: { $0.name == "room" })?.value,
                   let cleanRoom = sanitizeRoomCode(room) {
                    return .internetRoom(cleanRoom)
                }
                return nil
            }

            if (scheme == "https" || scheme == "http"), host == "aurora.naan.my.id" {
                if let roomParam = comps.queryItems?.first(where: { $0.name == "room" })?.value,
                   let cleanRoom = sanitizeRoomCode(roomParam) {
                    return .internetRoom(cleanRoom)
                }
                let pathSegments = comps.path.split(separator: "/").map(String.init)
                if let listenIdx = pathSegments.firstIndex(where: { $0.lowercased() == "listen" }),
                   listenIdx + 1 < pathSegments.count,
                   let cleanRoom = sanitizeRoomCode(pathSegments[listenIdx + 1]) {
                    return .internetRoom(cleanRoom)
                }
                return nil
            }
        }

        // Never treat URLs or path-like strings as raw room codes
        guard !trimmed.contains("://"), !trimmed.contains("/") else {
            return nil
        }
        if let cleanRoom = sanitizeRoomCode(trimmed) {
            return .internetRoom(cleanRoom)
        }
        return nil
    }

    /// Strict ASCII validation: accepts exact `AUR-[A-Z0-9]{4,6}` or bare `[A-Z0-9]{4,6}` (never strips disallowed chars).
    static func sanitizeRoomCode(_ raw: String) -> String? {
        let upper = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !upper.isEmpty, upper.unicodeScalars.allSatisfy({ $0.isASCII }) else {
            return nil
        }

        let suffix: Substring
        let prefix: String
        if upper.hasPrefix("AUR-") {
            prefix = "AUR-"
            suffix = upper.dropFirst(4)
        } else {
            prefix = ""
            suffix = upper[...]
        }

        guard suffix.count >= 4, suffix.count <= 6 else { return nil }
        let isStrictAlnum = suffix.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 65 && scalar.value <= 90)
        }
        guard isStrictAlnum else { return nil }
        return prefix + String(suffix)
    }
}

/// Cross-OS Zero-Gap *Dengar Bersama (Listen Together)* engine across Android, iOS & Windows:
/// - **Mode 1 (Default)**: Internet Relay Room (`https://aurora.naan.my.id/api/listen`) with `AUR-XXXX` code,
///   shareable link `https://aurora.naan.my.id/listen/AUR-XXXX`, NTP clock offset compensation, and micro speed-nudge (`0.985x–1.015x`).
/// - **Mode 2**: Unified LAN WebSocket (`ws://<ip>:41729`) via `URLSessionWebSocketTask` compatible with Windows & Android LAN hosts.
@Observable
@MainActor
final class ListenTogetherManager {
    static let relayEndpoint = "https://aurora.naan.my.id/api/listen"
    static let webInviteBase = "https://aurora.naan.my.id/listen/"

    private(set) var mode: ListenTogetherMode = .internet
    private(set) var role: ListenTogetherRole = .idle
    private(set) var roomCode: String = ""
    private(set) var hostDisplayName: String = ""
    private(set) var peersCount: Int = 0
    private(set) var clockOffsetMs: Double = 0
    private(set) var lastDriftSeconds: Double = 0
    private(set) var isConnecting: Bool = false
    private(set) var statusText: String = "Siap membuat atau bergabung ke ruang dengar bersama lintas OS"
    private(set) var lastSyncNotice: String?

    @ObservationIgnored private weak var player: AudioPlayerEngine?
    @ObservationIgnored private let urlSession: URLSession
    @ObservationIgnored private let guestId: String
    @ObservationIgnored private var hostToken: String?
    @ObservationIgnored private var activeLoopTask: Task<Void, Never>?
    @ObservationIgnored private var webSocketTask: URLSessionWebSocketTask?
    @ObservationIgnored private var pendingSyncLink: String?
    @ObservationIgnored private var lastSentTrackId: String?
    @ObservationIgnored private var lastSentIsPlaying: Bool?
    @ObservationIgnored private var lastSentPosition: Double = -1
    @ObservationIgnored private var lastPushDate: Date = .distantPast
    @ObservationIgnored private var hasClockSample: Bool = false

    var isActive: Bool {
        role != .idle
    }

    var shareableWebURLString: String? {
        guard !roomCode.isEmpty, mode == .internet else { return nil }
        return "\(Self.webInviteBase)\(roomCode)"
    }

    var shareableDeepLinkString: String? {
        guard !roomCode.isEmpty, mode == .internet else { return nil }
        return "aurora-sync://listen?room=\(roomCode)"
    }

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 16
        self.urlSession = URLSession(configuration: config)

        let defaultsKey = "aurora_listen_guest_id_v1"
        if let saved = UserDefaults.standard.string(forKey: defaultsKey), !saved.isEmpty {
            self.guestId = saved
        } else {
            let created = UUID().uuidString
            UserDefaults.standard.set(created, forKey: defaultsKey)
            self.guestId = created
        }
    }

    func attach(player: AudioPlayerEngine) {
        self.player = player
        if let pending = pendingSyncLink {
            pendingSyncLink = nil
            _ = joinFromSyncLink(pending)
        }
    }

    // MARK: - Mode 1: Internet Relay (Default — Android <-> iOS <-> Windows)

    func startHosting(displayName: String) {
        stopRoom()
        mode = .internet
        role = .host
        isConnecting = true
        hostDisplayName = sanitizePeerName(displayName)
        statusText = "Membuat ruang Internet di aurora.naan.my.id..."
        lastSyncNotice = nil

        activeLoopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let trackDTO = self.player?.currentTrack.map(ListenTrackDTO.init(from:))
            let pos = self.player?.currentTime ?? 0
            let playing = self.player?.isPlaying ?? false

            let body: [String: Any] = Self.buildRelayPostBody(
                action: "create",
                roomCode: nil,
                hostToken: nil,
                guestId: nil,
                hostName: self.hostDisplayName,
                track: trackDTO,
                positionSeconds: pos,
                isPlaying: playing
            )

            guard let response = await self.postRelay(body: body),
                  !Task.isCancelled,
                  self.role == .host else {
                self.isConnecting = false
                if self.role == .host {
                    self.role = .idle
                    self.statusText = "Gagal terhubung ke server Listen Together. Cek koneksi internet kamu."
                }
                return
            }

            let createdCode = response.roomCode ?? response.state?.roomCode ?? ""
            guard !createdCode.isEmpty else {
                self.isConnecting = false
                self.role = .idle
                self.statusText = response.error ?? "Server tidak mengembalikan kode ruang."
                return
            }

            self.isConnecting = false
            self.roomCode = createdCode
            self.hostToken = response.hostToken
            self.peersCount = max(1, response.state?.peersCount ?? 1)
            self.statusText = "Ruang aktif (\(createdCode)) • Bagikan link ke Android, iOS & Windows"
            self.lastSentTrackId = trackDTO?.id
            self.lastSentIsPlaying = playing
            self.lastSentPosition = pos
            self.lastPushDate = Date()

            await self.runInternetHostLoop()
        }
    }

    func joinRoom(code rawCode: String, displayName: String) {
        guard let cleanCode = ListenTogetherSyncEngine.sanitizeRoomCode(rawCode) else {
            statusText = "Masukkan kode ruang yang valid (contoh: AUR-7421)"
            return
        }

        stopRoom()
        mode = .internet
        role = .guest
        roomCode = cleanCode
        isConnecting = true
        hasClockSample = false
        clockOffsetMs = 0
        statusText = "Menghubungkan ke ruang \(cleanCode)..."
        lastSyncNotice = nil

        activeLoopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runInternetGuestLoop(roomCode: cleanCode)
        }
    }

    // MARK: - Mode 2: Unified LAN WebSocket (`ws://<ip>:41729`)

    func joinLANWebSocket(hostInput: String, roomCode rawRoomCode: String = "") {
        guard let wsURL = ListenTogetherSyncEngine.normalizedLANWebSocketURL(from: hostInput) else {
            statusText = "Masukkan IP host LAN yang valid (contoh: 192.168.1.5 atau ws://192.168.1.5:41729)"
            return
        }

        stopRoom()
        mode = .lanWebSocket
        role = .guest
        roomCode = ListenTogetherSyncEngine.sanitizeRoomCode(rawRoomCode) ?? "LAN"
        isConnecting = true
        clockOffsetMs = 0
        hasClockSample = false
        statusText = "Menghubungkan LAN WebSocket \(wsURL.absoluteString)..."
        lastSyncNotice = nil

        let task = urlSession.webSocketTask(with: wsURL)
        webSocketTask = task
        task.resume()

        activeLoopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runLANWebSocketLoop(task: task, wsURL: wsURL)
        }
    }

    func stopRoom() {
        let prevRole = role
        let prevMode = mode
        let prevRoom = roomCode
        let prevToken = hostToken
        let prevGuest = guestId

        activeLoopTask?.cancel()
        activeLoopTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil

        player?.resetSyncRateMultiplier()

        role = .idle
        roomCode = ""
        hostToken = nil
        hostDisplayName = ""
        peersCount = 0
        clockOffsetMs = 0
        lastDriftSeconds = 0
        isConnecting = false
        hasClockSample = false
        lastSentTrackId = nil
        lastSentIsPlaying = nil
        lastSentPosition = -1
        statusText = "Ruang Dengar Bersama nonaktif"

        if prevMode == .internet && prevRole != .idle && !prevRoom.isEmpty {
            let body = Self.buildRelayPostBody(
                action: "leave",
                roomCode: prevRoom,
                hostToken: prevRole == .host ? prevToken : nil,
                guestId: prevRole == .guest ? prevGuest : nil,
                hostName: nil,
                track: nil,
                positionSeconds: nil,
                isPlaying: nil
            )
            Task {
                _ = await self.postRelay(body: body)
            }
        }
    }

    func broadcastCurrentState() {
        guard role == .host, mode == .internet, !roomCode.isEmpty else { return }
        Task { @MainActor [weak self] in
            await self?.pushHostSyncState()
        }
    }

    /// Returns the preferred shareable invite URL (`https://aurora.naan.my.id/listen/AUR-XXXX` when in an active room,
    /// falling back to a portable `aurora-sync://join?...` song snapshot if no room is active).
    func shareableInviteCode() -> String? {
        if let webLink = shareableWebURLString {
            return webLink
        }
        guard let player, let track = player.currentTrack else { return nil }
        let sec = Int(player.currentTime.rounded())
        var comps = URLComponents()
        comps.scheme = "aurora-sync"
        comps.host = "join"
        comps.queryItems = [
            URLQueryItem(name: "v", value: track.id),
            URLQueryItem(name: "t", value: String(sec)),
            URLQueryItem(name: "title", value: track.title),
            URLQueryItem(name: "artist", value: track.artist)
        ]
        return comps.url?.absoluteString
    }

    /// Joins from deep links (`aurora-sync://listen?room=AUR-XXXX`), web URLs (`https://aurora.naan.my.id/listen/AUR-XXXX`),
    /// LAN `ws://...`, legacy snapshot links, or direct room codes (`AUR-XXXX`).
    func joinFromSyncLink(_ raw: String, displayName: String? = nil) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let destination = ListenTogetherSyncEngine.parseIncomingInvite(trimmed) else {
            return false
        }
        guard let player else {
            pendingSyncLink = trimmed
            return true
        }

        switch destination {
        case .internetRoom(let code):
            joinRoom(code: code, displayName: displayName ?? UIDevice.current.name)
            return true

        case .lanWebSocket(let url):
            joinLANWebSocket(hostInput: url.absoluteString)
            return true

        case .legacySnapshot(let videoId, let sec, let title, let artist):
            let track = Track(
                id: videoId,
                title: title,
                artist: artist,
                thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")
            )
            player.play(track: track, inQueue: [track])
            if sec > 1 {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    self?.player?.seek(to: sec)
                }
            }
            lastSyncNotice = "Tersinkron ke \"\(title)\" pada detik \(Int(sec))s"
            return true
        }
    }

    // MARK: - Host & Guest Sync Loops

    private func runInternetHostLoop() async {
        while !Task.isCancelled && role == .host && mode == .internet {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled, role == .host, mode == .internet else { break }

            let trackId = player?.currentTrack?.id
            let playing = player?.isPlaying ?? false
            let curPos = player?.currentTime ?? 0
            let elapsedSincePush = Date().timeIntervalSince(lastPushDate)

            let expectedPos = (lastSentIsPlaying == true) ? (lastSentPosition + elapsedSincePush) : lastSentPosition
            let seekJumped = lastSentPosition >= 0 && abs(curPos - expectedPos) > 1.2
            let stateChanged = (trackId != lastSentTrackId) || (playing != lastSentIsPlaying) || seekJumped

            if stateChanged || elapsedSincePush >= 3.8 {
                await pushHostSyncState()
            }
        }
    }

    private func pushHostSyncState() async {
        guard role == .host, mode == .internet, !roomCode.isEmpty else { return }
        let trackDTO = player?.currentTrack.map(ListenTrackDTO.init(from:))
        let pos = player?.currentTime ?? 0
        let playing = player?.isPlaying ?? false

        let body = Self.buildRelayPostBody(
            action: "sync",
            roomCode: roomCode,
            hostToken: hostToken,
            guestId: nil,
            hostName: hostDisplayName,
            track: trackDTO,
            positionSeconds: pos,
            isPlaying: playing
        )
        if let resp = await postRelay(body: body), role == .host {
            lastSentTrackId = trackDTO?.id
            lastSentIsPlaying = playing
            lastSentPosition = pos
            lastPushDate = Date()
            if let peers = resp.state?.peersCount {
                peersCount = max(1, peers)
            }
            if let track = trackDTO {
                lastSyncNotice = "Menyiarkan: \(track.title) (\(peersCount) pendengar)"
            }
        }
    }

    private func runInternetGuestLoop(roomCode code: String) async {
        var consecutiveFailures = 0
        while !Task.isCancelled && role == .guest && mode == .internet {
            if let resp = await fetchRelayRoom(roomCode: code) {
                guard !Task.isCancelled, role == .guest else { break }
                isConnecting = false
                if resp.ok == false || resp.state == nil {
                    consecutiveFailures += 1
                    statusText = resp.error ?? "Ruang \(code) tidak ditemukan atau sudah berakhir"
                    if consecutiveFailures >= 4 {
                        player?.resetSyncRateMultiplier()
                    }
                } else if let state = resp.state {
                    consecutiveFailures = 0
                    peersCount = max(1, state.peersCount ?? 1)
                    if let name = state.hostName, !name.isEmpty {
                        hostDisplayName = name
                        statusText = "Terhubung ke \(name) (\(code)) • \(peersCount) pendengar"
                    } else {
                        statusText = "Terhubung ke ruang \(code) • \(peersCount) pendengar"
                    }
                    applyRemoteSyncState(
                        track: state.track,
                        positionSeconds: state.positionSeconds ?? 0,
                        isPlaying: state.isPlaying ?? false,
                        updatedAtMs: state.updatedAtMs ?? Self.nowEpochMs(),
                        clockOffsetMs: clockOffsetMs
                    )
                }
            } else {
                consecutiveFailures += 1
                isConnecting = false
                statusText = "Koneksi ke ruang \(code) terganggu, mencoba ulang..."
                if consecutiveFailures >= 3 {
                    player?.resetSyncRateMultiplier()
                }
            }

            try? await Task.sleep(nanoseconds: 1_250_000_000)
        }
    }

    private func runLANWebSocketLoop(task: URLSessionWebSocketTask, wsURL: URL) async {
        func cleanupLANDisconnect(message: String) {
            webSocketTask?.cancel(with: .normalClosure, reason: nil)
            webSocketTask = nil
            player?.resetSyncRateMultiplier()
            roomCode = ""
            isConnecting = false
            lastDriftSeconds = 0
            lastSyncNotice = nil
            role = .idle
            statusText = message
        }

        let joinMsg = LANWebSocketMessage(
            type: "join",
            roomCode: roomCode,
            track: nil,
            positionSeconds: nil,
            isPlaying: nil,
            updatedAtMs: Self.nowEpochMs()
        )
        do {
            let joinData = try JSONEncoder().encode(joinMsg)
            guard let joinText = String(data: joinData, encoding: .utf8) else {
                cleanupLANDisconnect(message: "Gagal menyiapkan paket gabung LAN WebSocket.")
                return
            }
            try await task.send(.string(joinText))
        } catch {
            guard !Task.isCancelled, role == .guest, mode == .lanWebSocket else { return }
            cleanupLANDisconnect(message: "Gagal terhubung ke host LAN (\(wsURL.host ?? wsURL.absoluteString)). Pastikan host aktif di port \(wsURL.port ?? 41729).")
            return
        }

        guard !Task.isCancelled, role == .guest, mode == .lanWebSocket else { return }
        isConnecting = false
        statusText = "Terhubung LAN (\(wsURL.host ?? wsURL.absoluteString))"

        while !Task.isCancelled && role == .guest && mode == .lanWebSocket {
            do {
                let message = try await task.receive()
                guard !Task.isCancelled, role == .guest else { break }
                let rawData: Data?
                switch message {
                case .string(let text): rawData = text.data(using: .utf8)
                case .data(let data): rawData = data
                @unknown default: rawData = nil
                }

                if let rawData,
                   let decoded = try? JSONDecoder().decode(LANWebSocketMessage.self, from: rawData),
                   decoded.type == "sync" {
                    if let rc = decoded.roomCode, !rc.isEmpty {
                        roomCode = rc
                    }
                    applyRemoteSyncState(
                        track: decoded.track,
                        positionSeconds: decoded.positionSeconds ?? 0,
                        isPlaying: decoded.isPlaying ?? false,
                        updatedAtMs: decoded.updatedAtMs ?? Self.nowEpochMs(),
                        clockOffsetMs: 0
                    )
                }
            } catch {
                guard !Task.isCancelled, role == .guest, mode == .lanWebSocket else { break }
                cleanupLANDisconnect(message: "Koneksi LAN WebSocket terputus. Pastikan host Windows/Android aktif di port \(wsURL.port ?? 41729).")
                break
            }
        }
    }

    // MARK: - Zero-Gap Playback Alignment

    private func applyRemoteSyncState(
        track dto: ListenTrackDTO?,
        positionSeconds: Double,
        isPlaying remotePlaying: Bool,
        updatedAtMs: Int64,
        clockOffsetMs: Double
    ) {
        guard role == .guest, let player, let dto else { return }

        let targetPos = ListenTogetherSyncEngine.predictedTargetPosition(
            positionSeconds: positionSeconds,
            isPlaying: remotePlaying,
            updatedAtMs: updatedAtMs,
            localNowMs: Self.nowEpochMs(),
            clockOffsetMs: clockOffsetMs
        )

        if player.currentTrack?.id != dto.id {
            player.resetSyncRateMultiplier()
            let track = dto.toTrack()
            player.play(track: track, inQueue: [track], startPaused: !remotePlaying)
            if targetPos > 1.0 || !remotePlaying {
                let capturedTrackId = dto.id
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_050_000_000)
                    guard let self, self.role == .guest,
                          self.player?.currentTrack?.id == capturedTrackId else { return }
                    let adjusted = ListenTogetherSyncEngine.predictedTargetPosition(
                        positionSeconds: positionSeconds,
                        isPlaying: remotePlaying,
                        updatedAtMs: updatedAtMs,
                        localNowMs: Self.nowEpochMs(),
                        clockOffsetMs: self.clockOffsetMs
                    )
                    self.player?.seek(to: adjusted, forceResume: remotePlaying)
                    if !remotePlaying {
                        self.player?.resetSyncRateMultiplier()
                        self.player?.setPlayingState(false)
                    }
                }
            }
            lastDriftSeconds = 0
            lastSyncNotice = "Sinkron lagu: \(dto.title)"
            return
        }

        if !remotePlaying {
            player.resetSyncRateMultiplier()
        }

        if player.isPlaying != remotePlaying && !player.isBuffering {
            player.setPlayingState(remotePlaying)
        }

        guard !player.isBuffering else { return }

        let localPos = player.currentTime
        lastDriftSeconds = targetPos - localPos

        let action = ListenTogetherSyncEngine.evaluateDriftCorrection(
            localPosition: localPos,
            targetPosition: targetPos,
            isPlaying: remotePlaying
        )

        switch action {
        case .aligned:
            player.resetSyncRateMultiplier()
            lastSyncNotice = String(format: "Sinkron mulus • %@ (Δ %.2fs)", dto.title, lastDriftSeconds)

        case .nudgeRate(let multiplier):
            player.setSyncRateMultiplier(multiplier)
            lastSyncNotice = String(format: "Penyelarasan halus %.3fx • %@", multiplier, dto.title)

        case .hardSeek(let seekTarget):
            player.resetSyncRateMultiplier()
            player.seek(to: seekTarget, forceResume: remotePlaying)
            lastSyncNotice = String(format: "Lompat sinkron ke %ds • %@", Int(seekTarget.rounded()), dto.title)
        }
    }

    // MARK: - HTTP Relay Transport with NTP Offset Measurement

    private func postRelay(body: [String: Any]) async -> ListenRelayResponse? {
        guard let url = URL(string: Self.relayEndpoint),
              let jsonData = try? JSONSerialization.data(withJSONObject: body) else {
            return nil
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = jsonData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("AuroraMusic/\(AuroraUpdateChecker.resolvedCurrentVersion) (iOS)", forHTTPHeaderField: "User-Agent")

        let reqStart = Self.nowEpochMs()
        guard let (data, resp) = try? await urlSession.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(ListenRelayResponse.self, from: data) else {
            return nil
        }
        let reqEnd = Self.nowEpochMs()
        if let serverNow = decoded.serverNowMs {
            updateClockOffset(serverNowMs: serverNow, reqStartMs: reqStart, reqEndMs: reqEnd)
        }
        return decoded
    }

    private func fetchRelayRoom(roomCode: String) async -> ListenRelayResponse? {
        var comps = URLComponents(string: Self.relayEndpoint)
        comps?.queryItems = [
            URLQueryItem(name: "room", value: roomCode),
            URLQueryItem(name: "guestId", value: guestId)
        ]
        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("AuroraMusic/\(AuroraUpdateChecker.resolvedCurrentVersion) (iOS)", forHTTPHeaderField: "User-Agent")

        let reqStart = Self.nowEpochMs()
        guard let (data, resp) = try? await urlSession.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...499).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(ListenRelayResponse.self, from: data) else {
            return nil
        }
        let reqEnd = Self.nowEpochMs()
        if let serverNow = decoded.serverNowMs {
            updateClockOffset(serverNowMs: serverNow, reqStartMs: reqStart, reqEndMs: reqEnd)
        }
        return decoded
    }

    private func updateClockOffset(serverNowMs: Int64, reqStartMs: Int64, reqEndMs: Int64) {
        let rtt = reqEndMs - reqStartMs
        guard rtt >= 0 && rtt <= 4000 else { return }
        let sample = ListenTogetherSyncEngine.computeNTPOffsetMs(
            serverNowMs: serverNowMs,
            reqStartMs: reqStartMs,
            reqEndMs: reqEndMs
        )
        if !hasClockSample {
            clockOffsetMs = sample
            hasClockSample = true
        } else {
            clockOffsetMs = clockOffsetMs * 0.72 + sample * 0.28
        }
    }

    private static func buildRelayPostBody(
        action: String,
        roomCode: String?,
        hostToken: String?,
        guestId: String?,
        hostName: String?,
        track: ListenTrackDTO?,
        positionSeconds: Double?,
        isPlaying: Bool?
    ) -> [String: Any] {
        var body: [String: Any] = ["action": action]
        if let roomCode { body["roomCode"] = roomCode }
        if let hostToken { body["hostToken"] = hostToken }
        if let guestId { body["guestId"] = guestId }
        if let hostName { body["hostName"] = hostName }
        if let positionSeconds { body["positionSeconds"] = positionSeconds }
        if let isPlaying { body["isPlaying"] = isPlaying }
        if let track {
            var trackDict: [String: Any] = [
                "id": track.id,
                "title": track.title,
                "artist": track.artist,
                "durationSeconds": track.durationSeconds
            ]
            if let album = track.album { trackDict["album"] = album }
            if let thumb = track.thumbnailUrl { trackDict["thumbnailUrl"] = thumb }
            body["track"] = trackDict
        }
        return body
    }

    private func sanitizePeerName(_ name: String) -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? UIDevice.current.name : String(cleaned.prefix(36))
    }

    private static func nowEpochMs() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1000).rounded())
    }
}
