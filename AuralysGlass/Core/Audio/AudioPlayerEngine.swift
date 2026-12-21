import AVFoundation
import Foundation
import MediaPlayer
import Observation
import os
import SwiftUI
import UIKit

@Observable
@MainActor
final class AudioPlayerEngine {
    // MARK: - Playback State
    private(set) var currentTrack: Track? {
        didSet {
            let hasTrack = (currentTrack != nil)
            actionableTrackLock.withLock { $0 = hasTrack }
            if !hasTrack {
                dominantArtworkColor = nil
            }
        }
    }
    private(set) var dominantArtworkColor: Color?
    private(set) var queue: [Track] = []
    private(set) var currentIndex: Int = 0
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var playbackError: String?
    private(set) var activeStreamBadge: String = "AAC"
    private(set) var isPlayingOffline = false
    private(set) var sponsorBlockNotice: String?
    /// Real-time smoothed RMS beat energy (`0.0...1.0`) fed from `AudioEQTapProcessor`.
    private(set) var audioEnergyLevel: Double = 0.0
    private(set) var bassEnergyLevel: Double = 0.0

    // MARK: - Lyrics, Like & Full YT Music Account Sync State
    private(set) var currentLyrics: TrackLyrics?
    private(set) var isLoadingLyrics = false
    private(set) var likedTrackIDs: Set<String> = []
    private(set) var recentlyPlayed: [Track] = []
    private(set) var ytMusicHistory: [Track] = []
    private(set) var syncedPlaylists: [MusicCollectionItem] = []
    private(set) var syncedAlbums: [MusicCollectionItem] = []
    private(set) var syncedLikedSongs: [Track] = []
    private(set) var isSyncingAccountLibrary = false

    // MARK: - Metrolist & Spotify-Level Smart Shuffle Controls
    var shuffleMode: ShuffleMode = .off {
        didSet { UserDefaults.standard.set(shuffleMode.rawValue, forKey: "aurora_shuffle_mode") }
    }
    var isShuffleEnabled: Bool {
        get { shuffleMode != .off }
        set { setShuffleMode(newValue ? .smart : .off) }
    }
    private(set) var smartInjectedTrackIDs: Set<String> = []
    private(set) var shuffleToastMessage: String?
    private var shuffleToastTask: Task<Void, Never>?
    var repeatMode: RepeatMode = .off {
        didSet {
            UserDefaults.standard.set(repeatMode.rawValue, forKey: "aurora_repeat_mode")
            schedulePrewarmNextTracks()
        }
    }
    var autoplayEnabled = true
    var mixAudioInBackground: Bool = true {
        didSet {
            UserDefaults.standard.set(mixAudioInBackground, forKey: "aurora_mix_audio_in_background")
            configureAudioSession(force: true)
        }
    }
    var autoSyncAccount = true {
        didSet { UserDefaults.standard.set(autoSyncAccount, forKey: "aurora_auto_sync") }
    }
    var sponsorBlockEnabled = true {
        didSet { UserDefaults.standard.set(sponsorBlockEnabled, forKey: "aurora_sponsorblock") }
    }
    var playbackRate: Float = 1.0 {
        didSet {
            UserDefaults.standard.set(playbackRate, forKey: "aurora_playback_rate")
            applyRateAndPitch()
        }
    }
    /// Transient micro-nudge multiplier (`0.985...1.015`) used solely by Listen Together zero-gap drift correction.
    private(set) var syncRateMultiplier: Float = 1.0
    private var effectivePlaybackRate: Float {
        max(0.5, min(2.0, playbackRate * syncRateMultiplier))
    }
    /// When true, changing speed also shifts pitch (authentic Slowed / Sped Up sound via `.varispeed`)!
    var pitchShiftWithSpeed: Bool = false {
        didSet {
            UserDefaults.standard.set(pitchShiftWithSpeed, forKey: "aurora_pitch_shift")
            applyRateAndPitch()
        }
    }
    var lyricsTimingOffsetSeconds: Double = 0.0 {
        didSet {
            let clamped = max(-2.5, min(2.5, lyricsTimingOffsetSeconds))
            if abs(clamped - lyricsTimingOffsetSeconds) > 0.0001 {
                lyricsTimingOffsetSeconds = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: "aurora_lyrics_timing_offset")
        }
    }
    var crossfadeSeconds: Double = 0.0 {
        didSet { UserDefaults.standard.set(crossfadeSeconds, forKey: "aurora_crossfade_sec") }
    }
    var eqPreset: AudioEQPreset = .flat {
        didSet {
            UserDefaults.standard.set(eqPreset.rawValue, forKey: "aurora_eq_preset")
            if !isApplyingEffectTemplate && eqPreset != .custom {
                eqBandsDB = eqPreset.bandsDB
            }
        }
    }
    var eqBandsDB: [Double] = [0, 0, 0, 0, 0] {
        didSet {
            UserDefaults.standard.set(eqBandsDB, forKey: "aurora_eq_bands")
            guard !isApplyingEffectTemplate else { return }
            AudioEQTapProcessor.shared.updateGains(eqBandsDB)
            handleDSPParametersChanged()
        }
    }
    var effectTemplate: AudioEffectTemplate = .original {
        didSet { UserDefaults.standard.set(effectTemplate.rawValue, forKey: "aurora_effect_template") }
    }
    var spatial8DEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(spatial8DEnabled, forKey: "aurora_spatial_8d")
            guard !isApplyingEffectTemplate else { return }
            AudioEQTapProcessor.shared.updateDSP(spatial8DEnabled: spatial8DEnabled)
            handleDSPParametersChanged()
        }
    }
    var reverbWet: Double = 0.0 {
        didSet {
            UserDefaults.standard.set(reverbWet, forKey: "aurora_reverb_wet")
            guard !isApplyingEffectTemplate else { return }
            AudioEQTapProcessor.shared.updateDSP(reverbWet: reverbWet)
            handleDSPParametersChanged()
        }
    }
    var toneFilterMode: AudioToneFilterMode = .off {
        didSet {
            UserDefaults.standard.set(toneFilterMode.rawValue, forKey: "aurora_tone_filter")
            guard !isApplyingEffectTemplate else { return }
            AudioEQTapProcessor.shared.updateDSP(toneFilterMode: toneFilterMode)
            handleDSPParametersChanged()
        }
    }
    var isDSPActive: Bool {
        AudioEQTapProcessor.shared.isDSPActive
    }
    var preferredQuality: AudioQuality = .high {
        didSet {
            UserDefaults.standard.set(preferredQuality.rawValue, forKey: "aurora_audio_quality")
            invalidatePrewarmedNext()
        }
    }
    var isPlayerExpanded = false

    /// Combined YouTube Music account history (`FEmusic_history` + "Dengarkan lagi / Listen again" + Liked).
    /// Intentionally decoupled from `statsManager.topTracks` so hyper-played local songs never hijack unrelated themes.
    var combinedYTMusicHistory: [Track] {
        var merged: [Track] = []
        var seen = Set<String>()
        for t in ytMusicHistory where seen.insert(t.id).inserted { merged.append(t) }
        for t in syncedLikedSongs where seen.insert(t.id).inserted { merged.append(t) }
        return merged
    }

    private var localPlayCountMap: [String: Int] {
        guard let stats = statsManager?.trackStats else { return [:] }
        return Dictionary(stats.map { ($0.track.id, $0.playCount) }, uniquingKeysWith: max)
    }

    var activeQueueContextLabel: String {
        if isPlayingOffline {
            return "Koleksi Offline"
        }
        switch queueSource {
        case .playlist: return "Dari Playlist"
        case .library: return "Dari Pustaka"
        case .search: return "Dari Pencarian"
        case .home: return "Memutar Sekarang"
        }
    }

    // MARK: - Sleep Timer
    private(set) var sleepTimerRemainingSeconds: Int?
    private var sleepTimerTask: Task<Void, Never>?

    // MARK: - Internal AVPlayer + Zero-Gap Pre-Buffer + Smooth Volume Fade Plumbing
    private let player = AVPlayer()
    private let webKitFallback = WebKitAudioFallbackPlayer()
    nonisolated private let actionableTrackLock = OSAllocatedUnfairLock(initialState: false)
    private var isUsingWebKitFallback = false
    private var timeObserver: Any?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failedToEndObserver: NSObjectProtocol?
    private var stalledObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var mediaServicesResetObserver: NSObjectProtocol?
    private var loadTask: Task<Void, Never>?
    private var startupWatchdogTask: Task<Void, Never>?
    private var stallRecoveryTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var shuffleEnrichTask: Task<Void, Never>?
    private var activeSyncTask: Task<Void, Never>?
    private var cloudSyncDebounceTask: Task<Void, Never>?
    private var userRequestedPause = false

    // Smooth Spotify-style pause fade-out / resume fade-in / track transition state
    private var volumeFadeToken: UInt64 = 0
    private var isVolumeFading = false
    private var volumeFadeTask: Task<Void, Never>?
    private var trackSwapTask: Task<Void, Never>?
    private var pendingSwapIndex: Int?
    private var shouldFadeInCurrentItem = false

    // Background audio session & interruption resilience
    private var isAudioSessionConfigured = false
    private var lastAppliedMixOption: Bool?
    private var wasPlayingBeforeInterruption = false

    // Lyrics duration-race guard
    private var lyricsFetchedDurationSeconds: Double = 0
    private var hasRetriedLyricsWithResolvedDuration = false

    // Instant Zero-Gap pre-buffered next track
    private var prewarmedTrackID: String?
    private var prewarmedItem: AVPlayerItem?
    private var prewarmedPlan: ResolvedPlaybackPlan?

    // Smart Shuffle session memory (never repeats recent 50 tracks)
    private var playedSessionHistory: [String] = []
    private var manuallyEnqueuedTrackIDs: Set<String> = []

    private var activeCandidates: [ResolvedAudioStream] = []
    private var activeCandidateIndex: Int = 0
    private var activeCandidate: ResolvedAudioStream? {
        guard activeCandidates.indices.contains(activeCandidateIndex) else { return nil }
        return activeCandidates[activeCandidateIndex]
    }
    private var activeLoadGeneration: Int = 0
    private var activeItemGeneration: Int = 0
    private var activeInitialSeekIssuedForGen: Int = -1
    private var dspSwitchDebounceTask: Task<Void, Never>?
    private var pendingInitialSeekSeconds: Double?
    private var awaitingInitialSeekCompletion: Bool = false
    private var pendingStartPaused: Bool = false
    private var directMP4FailedForCurrentTrack: Bool = false
    private var isApplyingEffectTemplate: Bool = false
    private var knownTrackDuration: Double?
    private var hasTriggeredCrossfadeEnd = false
    private var isPlaylistContext = false
    private var queueSource: QueueSource = .home
    private var originalPlaylistOrder: [Track] = []
    private var isSeeking = false
    private var activeSeekID = 0
    private var seekRecoveryTask: Task<Void, Never>?

    // Accurate listening-stats session accumulator (records play only after real playback threshold)
    private var trackedPlaybackTrack: Track?
    private var accumulatedPlaySeconds: Double = 0
    private var lastPlaybackTickDate: Date?
    private var hasRecordedPlayThreshold: Bool = false
    private var reportedListenedSeconds: Double = 0

    private var sponsorSegments: [SponsorBlockSegment] = []
    private var lastSkippedSegmentEnd: Double = -1
    private var artworkImageCache: UIImage?

    private weak var authManager: YTMusicAuthManager?
    private weak var downloadManager: OfflineDownloadManager?
    private weak var statsManager: ListeningStatsManager?

    init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: "aurora_audio_quality"),
           let parsed = AudioQuality(rawValue: saved) {
            self.preferredQuality = parsed
        }
        if defaults.object(forKey: "aurora_sponsorblock") != nil {
            self.sponsorBlockEnabled = defaults.bool(forKey: "aurora_sponsorblock")
        }
        if defaults.object(forKey: "aurora_auto_sync") != nil {
            self.autoSyncAccount = defaults.bool(forKey: "aurora_auto_sync")
        }
        let savedRate = defaults.float(forKey: "aurora_playback_rate")
        if savedRate >= 0.5 && savedRate <= 2.0 {
            self.playbackRate = savedRate
        }
        self.pitchShiftWithSpeed = defaults.bool(forKey: "aurora_pitch_shift")
        self.crossfadeSeconds = max(0, min(8, defaults.double(forKey: "aurora_crossfade_sec")))
        if let savedEQ = defaults.string(forKey: "aurora_eq_preset"),
           let parsedEQ = AudioEQPreset(rawValue: savedEQ) {
            self.eqPreset = parsedEQ
        }
        if let savedBands = defaults.array(forKey: "aurora_eq_bands") as? [Double], savedBands.count == 5 {
            self.eqBandsDB = savedBands
        }
        if let savedTpl = defaults.string(forKey: "aurora_effect_template"),
           let parsedTpl = AudioEffectTemplate(rawValue: savedTpl) {
            self.effectTemplate = parsedTpl
        }
        self.spatial8DEnabled = defaults.bool(forKey: "aurora_spatial_8d")
        self.reverbWet = max(0, min(1, defaults.double(forKey: "aurora_reverb_wet")))
        if let savedFilter = defaults.string(forKey: "aurora_tone_filter"),
           let parsedFilter = AudioToneFilterMode(rawValue: savedFilter) {
            self.toneFilterMode = parsedFilter
        }
        AudioEQTapProcessor.shared.updateDSP(
            gainsDB: self.eqBandsDB,
            spatial8DEnabled: self.spatial8DEnabled,
            reverbWet: self.reverbWet,
            toneFilterMode: self.toneFilterMode
        )
        if defaults.object(forKey: "aurora_shuffle_mode") != nil,
           let savedShuffle = ShuffleMode(rawValue: defaults.integer(forKey: "aurora_shuffle_mode")) {
            self.shuffleMode = savedShuffle
        }
        if defaults.object(forKey: "aurora_repeat_mode") != nil,
           let savedRepeat = RepeatMode(rawValue: defaults.integer(forKey: "aurora_repeat_mode")) {
            self.repeatMode = savedRepeat
        }
        if defaults.object(forKey: "aurora_mix_audio_in_background") != nil {
            self.mixAudioInBackground = defaults.bool(forKey: "aurora_mix_audio_in_background")
        }
        if defaults.object(forKey: "aurora_lyrics_timing_offset") != nil {
            let savedOffset = defaults.double(forKey: "aurora_lyrics_timing_offset")
            self.lyricsTimingOffsetSeconds = max(-2.5, min(2.5, savedOffset))
        }

        configureAudioSession(force: true)
        configureTimeObserver()
        configureRemoteCommands()
        configureNotifications()
        configureWebKitFallbackCallbacks()
        loadRecentlyPlayed()
    }

    func attach(
        authManager: YTMusicAuthManager,
        downloadManager: OfflineDownloadManager,
        statsManager: ListeningStatsManager
    ) {
        self.authManager = authManager
        self.downloadManager = downloadManager
        self.statsManager = statsManager
        statsManager.onLocalStatsMutated = { [weak self] in
            guard let self, self.autoSyncAccount, self.authManager?.session?.isValid == true else { return }
            self.cloudSyncDebounceTask?.cancel()
            self.cloudSyncDebounceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, let self, self.autoSyncAccount else { return }
                await self.statsManager?.syncWithCloudVault(session: self.authManager?.session)
            }
        }
    }

    // MARK: - Full YouTube Music Account Sync (History + Liked + Playlists + Albums)

    func syncYTMusicAccountData() async {
        guard autoSyncAccount, let session = authManager?.session, session.isValid else { return }
        if let existingTask = activeSyncTask {
            await existingTask.value
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            self.isSyncingAccountLibrary = true
            defer {
                self.isSyncingAccountLibrary = false
                self.activeSyncTask = nil
            }

            async let fetchedHistory = try? YTMusicClient.shared.fetchHistory(session: session)
            async let fetchedLiked = try? YTMusicClient.shared.fetchLikedSongs(session: session)
            async let fetchedPlaylists = try? YTMusicClient.shared.fetchLibraryPlaylists(session: session)
            async let fetchedAlbums = try? YTMusicClient.shared.fetchLibraryAlbums(session: session)

            let history = await fetchedHistory ?? []
            let liked = await fetchedLiked ?? []
            let playlists = await fetchedPlaylists ?? []
            let albums = await fetchedAlbums ?? []

            guard self.authManager?.isSignedIn == true else { return }

            if !history.isEmpty {
                self.ytMusicHistory = history
                var merged: [Track] = self.recentlyPlayed
                var seen = Set(merged.map(\.id))
                for track in history where seen.insert(track.id).inserted {
                    merged.append(track)
                }
                self.recentlyPlayed = Array(merged.prefix(35))
            }

            if !liked.isEmpty {
                self.syncedLikedSongs = liked
                self.likedTrackIDs = Set(liked.map(\.id))
            }
            if !playlists.isEmpty {
                self.syncedPlaylists = playlists
            }
            if !albums.isEmpty {
                self.syncedAlbums = albums
            }
            await self.statsManager?.syncWithCloudVault(session: session)
        }
        activeSyncTask = task
        await task.value
    }

    func clearSyncedAccountData() {
        activeSyncTask?.cancel()
        activeSyncTask = nil
        statsManager?.clearCloudSyncSessionState()
        ytMusicHistory = []
        syncedLikedSongs = []
        syncedPlaylists = []
        syncedAlbums = []
        likedTrackIDs = []
    }

    /// Absorbs personalized replay shelves ("Dengarkan lagi", "Listen again", "Pilihan cepat")
    /// loaded on Beranda so Smart Shuffle always mirrors the user's real YouTube Music watch/listen tastes.
    func absorbPersonalizedHomeShelves(_ shelves: [HomeShelf]) {
        let replayKeywords = [
            "dengarkan lagi", "listen again", "putar lagi", "pilihan cepat",
            "quick picks", "dari perpustakaan", "from your library",
            "favorit", "forgotten favorites", "sering diputar", "replay"
        ]
        var merged = ytMusicHistory
        var seen = Set(merged.map(\.id))
        var addedAny = false
        for shelf in shelves {
            let lower = shelf.title.lowercased()
            guard replayKeywords.contains(where: { lower.contains($0) }) else { continue }
            for track in shelf.tracks where seen.insert(track.id).inserted {
                merged.append(track)
                addedAny = true
            }
        }
        if addedAny {
            ytMusicHistory = Array(merged.prefix(80))
        }
    }

    // MARK: - Public Controls

    func applyMoodPreset(_ preset: PlaybackMoodPreset) {
        pitchShiftWithSpeed = preset.pitchShiftEnabled
        playbackRate = preset.rate
    }

    func applyEffectTemplate(_ template: AudioEffectTemplate) {
        isApplyingEffectTemplate = true
        effectTemplate = template
        eqPreset = template.eqPreset
        eqBandsDB = template.bandsDB
        pitchShiftWithSpeed = template.pitchShift
        playbackRate = template.rate
        spatial8DEnabled = template.spatial8D
        reverbWet = template.reverbWet
        toneFilterMode = template.toneFilter
        isApplyingEffectTemplate = false
        AudioEQTapProcessor.shared.updateDSP(
            gainsDB: template.bandsDB,
            spatial8DEnabled: template.spatial8D,
            reverbWet: template.reverbWet,
            toneFilterMode: template.toneFilter
        )
        handleDSPParametersChanged()
    }

    func play(
        track: Track,
        inQueue newQueue: [Track]? = nil,
        fromPlaylist: Bool = false,
        source: QueueSource? = nil,
        startPaused: Bool = false
    ) {
        // Search playback MUST NEVER trap the user in raw unrelated search results:
        // seed purely from the tapped song so Radio / Smart Shuffle weaves vibe-matched tracks!
        if source == .search {
            transitionToTrack(
                track,
                forceRefresh: false,
                startPaused: startPaused,
                fadeOutCurrent: !startPaused,
                targetIndex: nil
            ) {
                self.invalidatePrewarmedNext()
                self.shuffleEnrichTask?.cancel()
                self.shuffleEnrichTask = nil
                self.manuallyEnqueuedTrackIDs.removeAll()
                self.queueSource = .search
                self.isPlaylistContext = false
                self.smartInjectedTrackIDs = []
                self.originalPlaylistOrder = [track]
                self.queue = [track]
                self.currentIndex = 0
            }
            return
        }

        if let newQueue, !newQueue.isEmpty {
            let cleanQueue = deduplicatedTracks(newQueue)
            let resolvedSource: QueueSource = source ?? (fromPlaylist ? .playlist : .home)
            let nextQueue: [Track]
            let nextIndex: Int

            switch shuffleMode {
            case .off:
                if cleanQueue.contains(where: { $0.id == track.id }) {
                    nextQueue = cleanQueue
                    nextIndex = cleanQueue.firstIndex(where: { $0.id == track.id }) ?? 0
                } else {
                    nextQueue = [track] + cleanQueue
                    nextIndex = 0
                }
            case .standard:
                let remaining = cleanQueue.filter { $0.id != track.id }.shuffled()
                nextQueue = [track] + remaining
                nextIndex = 0
            case .smart:
                nextQueue = SmartQueueCurator.smartShuffleQueue(
                    tracks: cleanQueue.contains(where: { $0.id == track.id }) ? cleanQueue : ([track] + cleanQueue),
                    currentTrack: track,
                    ytMusicHistory: combinedYTMusicHistory,
                    likedTrackIDs: likedTrackIDs,
                    recentlyPlayedSessionIDs: Set(playedSessionHistory),
                    localPlayCounts: localPlayCountMap
                )
                nextIndex = 0
            }

            transitionToTrack(
                track,
                forceRefresh: false,
                startPaused: startPaused,
                fadeOutCurrent: !startPaused,
                targetIndex: nil
            ) {
                self.invalidatePrewarmedNext()
                self.shuffleEnrichTask?.cancel()
                self.shuffleEnrichTask = nil
                self.manuallyEnqueuedTrackIDs.removeAll()
                self.queueSource = resolvedSource
                self.isPlaylistContext = (resolvedSource == .playlist)
                self.smartInjectedTrackIDs = []
                // Always preserve clean original order for EVERY multi-track context (Home, Library, Liked, Offline, History, Playlist)
                self.originalPlaylistOrder = cleanQueue
                self.queue = nextQueue
                self.currentIndex = nextIndex
            }
            return
        }

        if let existingIdx = queue.firstIndex(where: { $0.id == track.id }) {
            // Preserve existing playlist / smart-shuffle context when jumping inside current queue
            transitionToTrack(
                track,
                forceRefresh: false,
                startPaused: startPaused,
                fadeOutCurrent: !startPaused,
                targetIndex: existingIdx
            ) {
                self.invalidatePrewarmedNext()
                self.shuffleEnrichTask?.cancel()
                self.shuffleEnrichTask = nil
                if let resolvedIdx = self.queue.firstIndex(where: { $0.id == track.id }) {
                    self.currentIndex = resolvedIdx
                }
            }
            return
        }

        let resolvedSource = source ?? .home
        transitionToTrack(
            track,
            forceRefresh: false,
            startPaused: startPaused,
            fadeOutCurrent: !startPaused,
            targetIndex: nil
        ) {
            self.invalidatePrewarmedNext()
            self.shuffleEnrichTask?.cancel()
            self.shuffleEnrichTask = nil
            self.manuallyEnqueuedTrackIDs.removeAll()
            self.queueSource = resolvedSource
            self.isPlaylistContext = false
            self.smartInjectedTrackIDs = []
            self.originalPlaylistOrder = [track]
            self.queue = [track]
            self.currentIndex = 0
        }
    }

    /// Jumps directly to an existing item in `queue` (used by QueueSheetView) without resetting playlist or Smart Shuffle state!
    func playQueueItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        let targetTrack = queue[index]
        transitionToTrack(targetTrack, forceRefresh: false, fadeOutCurrent: true, targetIndex: index) {
            self.invalidatePrewarmedNext()
            if self.queue.indices.contains(index), self.queue[index].id == targetTrack.id {
                self.currentIndex = index
            } else if let idx = self.queue.firstIndex(where: { $0.id == targetTrack.id }) {
                self.currentIndex = idx
            }
        }
    }

    func retryCurrentTrack() {
        guard let track = currentTrack else { return }
        invalidatePrewarmedNext()
        startLoadingTrack(track, forceRefresh: true)
    }

    /// Mood/Theme-Aware Smart Shuffle: picks a fresh random seed and preserves full original order!
    func playShuffled(tracks: [Track], fromPlaylist: Bool = true, smart: Bool = true) {
        let cleanTracks = deduplicatedTracks(tracks)
        guard !cleanTracks.isEmpty else { return }

        let targetMode: ShuffleMode = smart ? .smart : .standard
        // Pick a fresh non-recent random seed instead of deterministically always picking index 0
        let recentSet = Set(playedSessionHistory)
        let freshPool = cleanTracks.filter { !recentSet.contains($0.id) }
        let seed = (freshPool.isEmpty ? cleanTracks : freshPool).randomElement() ?? cleanTracks[0]

        let nextQueue: [Track]
        if smart {
            nextQueue = SmartQueueCurator.smartShuffleQueue(
                tracks: cleanTracks,
                currentTrack: seed,
                ytMusicHistory: combinedYTMusicHistory,
                likedTrackIDs: likedTrackIDs,
                recentlyPlayedSessionIDs: recentSet,
                localPlayCounts: localPlayCountMap
            )
        } else {
            let tail = cleanTracks.filter { $0.id != seed.id }.shuffled()
            nextQueue = [seed] + tail
        }

        showShuffleToast(targetMode.toastSubtitle)
        transitionToTrack(nextQueue[0], forceRefresh: false, fadeOutCurrent: true, targetIndex: nil) {
            self.shuffleEnrichTask?.cancel()
            self.shuffleEnrichTask = nil
            self.manuallyEnqueuedTrackIDs.removeAll()
            self.shuffleMode = targetMode
            self.queueSource = fromPlaylist ? .playlist : .library
            self.isPlaylistContext = fromPlaylist
            self.originalPlaylistOrder = cleanTracks
            self.smartInjectedTrackIDs = []
            self.invalidatePrewarmedNext()
            self.queue = nextQueue
            self.currentIndex = 0
        }
    }

    // MARK: - Spotify-Style Smooth Pause / Resume & Track Transition Fades

    private func cancelVolumeFade(restoreVolume: Bool = false) {
        volumeFadeToken &+= 1
        volumeFadeTask?.cancel()
        volumeFadeTask = nil
        isVolumeFading = false
        if restoreVolume {
            player.volume = 1.0
        }
    }

    private func performVolumeFadeIn(durationMs: Int = 180, steps: Int = 9) {
        guard !isUsingWebKitFallback else { return }
        volumeFadeToken &+= 1
        volumeFadeTask?.cancel()
        let token = volumeFadeToken
        isVolumeFading = true
        player.volume = 0.0
        let stepNs = UInt64(max(10, durationMs / max(1, steps))) * 1_000_000

        volumeFadeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for step in 1...steps {
                try? await Task.sleep(nanoseconds: stepNs)
                guard !Task.isCancelled, self.volumeFadeToken == token else { return }
                let t = Double(step) / Double(steps)
                let eased = 1.0 - (1.0 - t) * (1.0 - t)
                self.player.volume = Float(eased)
            }
            guard !Task.isCancelled, self.volumeFadeToken == token else { return }
            self.player.volume = 1.0
            self.isVolumeFading = false
        }
    }

    func smoothPause() {
        guard currentTrack != nil else { return }
        trackSwapTask?.cancel()
        trackSwapTask = nil
        pendingSwapIndex = nil
        userRequestedPause = true
        wasPlayingBeforeInterruption = false
        syncRateMultiplier = 1.0
        lastPlaybackTickDate = nil
        stallRecoveryTask?.cancel()
        flushTrackedListeningSeconds(resetForNewPlay: false)
        isPlaying = false
        updateNowPlayingPlaybackInfo()

        if isUsingWebKitFallback {
            webKitFallback.pause()
            AudioEQTapProcessor.shared.resetEnergyMeter()
            audioEnergyLevel = 0.0
            bassEnergyLevel = 0.0
            return
        }

        volumeFadeToken &+= 1
        volumeFadeTask?.cancel()
        let token = volumeFadeToken
        let startVol = player.volume
        if startVol <= 0.02 || player.timeControlStatus == .paused {
            player.pause()
            player.volume = 1.0
            isVolumeFading = false
            AudioEQTapProcessor.shared.resetEnergyMeter()
            audioEnergyLevel = 0.0
            bassEnergyLevel = 0.0
            return
        }

        isVolumeFading = true
        let steps = 11
        let stepNs: UInt64 = 20_000_000 // 11 * 20ms = 220ms eased quadratic ramp out

        volumeFadeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for step in 1...steps {
                guard !Task.isCancelled, self.volumeFadeToken == token, self.userRequestedPause else { return }
                let t = Double(step) / Double(steps)
                let eased = (1.0 - t) * (1.0 - t)
                self.player.volume = Float(Double(startVol) * eased)
                try? await Task.sleep(nanoseconds: stepNs)
                guard !Task.isCancelled, self.volumeFadeToken == token, self.userRequestedPause else { return }
            }
            guard !Task.isCancelled, self.volumeFadeToken == token, self.userRequestedPause else { return }
            self.player.pause()
            self.player.volume = 1.0
            self.isVolumeFading = false
            AudioEQTapProcessor.shared.resetEnergyMeter()
            self.audioEnergyLevel = 0.0
            self.bassEnergyLevel = 0.0
            self.updateNowPlayingPlaybackInfo()
        }
    }

    func smoothResume() {
        guard let track = currentTrack else { return }
        trackSwapTask?.cancel()
        trackSwapTask = nil
        pendingSwapIndex = nil
        userRequestedPause = false
        pendingStartPaused = false
        wasPlayingBeforeInterruption = false

        if isUsingWebKitFallback {
            configureAudioSession()
            webKitFallback.resume()
            isPlaying = true
            updateNowPlayingPlaybackInfo()
            return
        }

        // Auto-recover expired or failed streams cleanly at the paused position instead of failing silently
        if !isPlayingOffline && (activeCandidate?.isExpired == true || player.currentItem?.status == .failed || player.currentItem == nil) {
            let resumePos = currentTime
            startLoadingTrack(
                track,
                forceRefresh: true,
                startPaused: false,
                initialSeekSeconds: resumePos > 0.5 ? resumePos : nil,
                fadeInOnReady: true
            )
            return
        }

        configureAudioSession()
        cancelVolumeFade(restoreVolume: false)
        isVolumeFading = true
        player.volume = 0.0
        player.automaticallyWaitsToMinimizeStalling = true
        player.currentItem?.audioTimePitchAlgorithm = pitchShiftWithSpeed ? .varispeed : .spectral
        player.rate = effectivePlaybackRate
        isPlaying = true
        updateNowPlayingPlaybackInfo()
        performVolumeFadeIn(durationMs: 180, steps: 9)
    }

    private func transitionToTrack(
        _ track: Track,
        forceRefresh: Bool = false,
        startPaused: Bool = false,
        initialSeekSeconds: Double? = nil,
        fadeOutCurrent: Bool = true,
        targetIndex: Int? = nil,
        onCommitState: (() -> Void)? = nil
    ) {
        trackSwapTask?.cancel()
        trackSwapTask = nil
        pendingSwapIndex = targetIndex

        let shouldFadeOut = fadeOutCurrent
            && !startPaused
            && isPlaying
            && !isUsingWebKitFallback
            && player.currentItem != nil
            && player.volume > 0.05

        guard shouldFadeOut else {
            pendingSwapIndex = nil
            onCommitState?()
            startLoadingTrack(
                track,
                forceRefresh: forceRefresh,
                startPaused: startPaused,
                initialSeekSeconds: initialSeekSeconds,
                fadeInOnReady: fadeOutCurrent && !startPaused
            )
            return
        }

        volumeFadeToken &+= 1
        volumeFadeTask?.cancel()
        let token = volumeFadeToken
        isVolumeFading = true
        let startVol = player.volume
        let steps = 6
        let stepNs: UInt64 = 20_000_000 // 6 * 20ms = 120ms silky fade-out before swap

        trackSwapTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                let eased = (1.0 - t) * (1.0 - t)
                self.player.volume = Float(Double(startVol) * eased)
                try? await Task.sleep(nanoseconds: stepNs)
                guard !Task.isCancelled, self.volumeFadeToken == token else { return }
            }
            guard !Task.isCancelled, self.volumeFadeToken == token else { return }
            self.trackSwapTask = nil
            self.pendingSwapIndex = nil
            onCommitState?()
            self.startLoadingTrack(
                track,
                forceRefresh: forceRefresh,
                startPaused: startPaused,
                initialSeekSeconds: initialSeekSeconds,
                fadeInOnReady: true
            )
        }
    }

    func togglePlayPause() {
        guard currentTrack != nil else { return }
        if playbackError != nil && !isPlaying {
            retryCurrentTrack()
            return
        }

        if isPlaying {
            smoothPause()
        } else {
            smoothResume()
        }
    }

    /// Deterministically sets playing or paused state (used by Listen Together sync without accidental inversion).
    func setPlayingState(_ shouldPlay: Bool) {
        guard currentTrack != nil else { return }
        if isPlaying != shouldPlay {
            togglePlayPause()
        }
    }

    /// Applies a subtle micro playback-rate nudge (`0.985x...1.015x`) for zero-gap Listen Together alignment
    /// without altering or persisting the user's `playbackRate`.
    func setSyncRateMultiplier(_ multiplier: Float) {
        let clamped = max(0.985, min(1.015, multiplier))
        guard abs(syncRateMultiplier - clamped) > 0.0005 else { return }
        syncRateMultiplier = clamped
        applyRateAndPitch()
    }

    /// Restores playback rate cleanly back to the user's configured `playbackRate`.
    func resetSyncRateMultiplier() {
        guard abs(syncRateMultiplier - 1.0) > 0.0005 else { return }
        syncRateMultiplier = 1.0
        applyRateAndPitch()
    }

    func seek(to seconds: Double, forceResume: Bool = false) {
        let safeCeiling = duration > 1 ? max(0, duration - 0.35) : max(duration, 1)
        let clamped = max(0, min(seconds, safeCeiling))
        if forceResume {
            userRequestedPause = false
            shouldFadeInCurrentItem = false
            cancelVolumeFade(restoreVolume: true)
        }
        let shouldResume = forceResume || (!userRequestedPause && (isPlaying || player.timeControlStatus != .paused))
        currentTime = clamped
        hasTriggeredCrossfadeEnd = false

        if isUsingWebKitFallback {
            webKitFallback.seek(to: clamped, resume: shouldResume)
            if shouldResume {
                isPlaying = true
            }
            updateNowPlayingPlaybackInfo()
            return
        }

        if !isUsingWebKitFallback && player.currentItem == nil {
            if forceResume, let track = currentTrack {
                startLoadingTrack(track, forceRefresh: false)
            }
            return
        }

        // If the current item is still loading (e.g. during HLS->Direct DSP switch),
        // update pendingInitialSeekSeconds so .readyToPlay seeks to the user's new target instead of stale time.
        if player.currentItem?.status != .readyToPlay {
            activeSeekID += 1
            seekRecoveryTask?.cancel()
            pendingInitialSeekSeconds = clamped
            awaitingInitialSeekCompletion = true
            if forceResume {
                pendingStartPaused = false
            }
            isSeeking = true
            if !isPlayingOffline {
                isBuffering = true
            }
            updateNowPlayingPlaybackInfo()
            return
        }

        activeSeekID += 1
        let seekID = activeSeekID
        seekRecoveryTask?.cancel()
        pendingInitialSeekSeconds = nil
        awaitingInitialSeekCompletion = false
        isSeeking = true
        if !isPlayingOffline {
            isBuffering = true
        }

        player.currentItem?.cancelPendingSeeks()
        player.automaticallyWaitsToMinimizeStalling = true

        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        // Use instant non-stalling keyframe tolerance on remote HLS/MP4 streams; exact zero on local offline files
        let tolerance: CMTime = isPlayingOffline
            ? .zero
            : CMTime(seconds: 0.15, preferredTimescale: 600)

        player.seek(to: cmTime, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.activeSeekID == seekID else { return }
                self.isSeeking = false
                guard self.player.currentItem != nil else {
                    self.isBuffering = false
                    return
                }
                if !finished && !forceResume {
                    self.isBuffering = false
                    return
                }
                if shouldResume && !self.userRequestedPause {
                    self.shouldFadeInCurrentItem = false
                    self.configureAudioSession()
                    self.player.automaticallyWaitsToMinimizeStalling = true
                    self.player.currentItem?.audioTimePitchAlgorithm = self.pitchShiftWithSpeed ? .varispeed : .spectral
                    // Use `player.rate = playbackRate` (NOT playImmediately!) so AVPlayer honors
                    // `automaticallyWaitsToMinimizeStalling = true`, buffers the new HLS/MP4 segment,
                    // and resumes playback smoothly without ever stalling!
                    self.player.rate = self.effectivePlaybackRate
                    self.isPlaying = true
                    if self.isVolumeFading || self.player.volume < 0.99 {
                        if self.player.volume < 0.25 {
                            self.performVolumeFadeIn(durationMs: 120, steps: 6)
                        } else {
                            self.cancelVolumeFade(restoreVolume: true)
                        }
                    }
                    self.isBuffering = (self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)

                    // Safety kick: if CoreMedia settled in paused state right after a segment seek, nudge rate cleanly
                    self.seekRecoveryTask = Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 420_000_000)
                        guard !Task.isCancelled, let self,
                              self.activeSeekID == seekID,
                              !self.userRequestedPause,
                              !self.isUsingWebKitFallback else { return }
                        if self.player.timeControlStatus == .paused || self.player.rate == 0 {
                            self.player.automaticallyWaitsToMinimizeStalling = true
                            self.player.rate = self.effectivePlaybackRate
                            self.isPlaying = true
                        }
                        self.isBuffering = (self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                    }
                } else {
                    self.isBuffering = false
                }
                self.updateNowPlayingPlaybackInfo()
            }
        }
    }

    func skipNext() {
        advanceToNextTrack(isAutoEnd: false)
    }

    private func advanceToNextTrack(isAutoEnd: Bool) {
        guard !queue.isEmpty else { return }
        let rawBase = pendingSwapIndex ?? currentIndex
        let baseIndex = min(max(0, rawBase), queue.count - 1)

        if baseIndex + 1 < queue.count {
            let nextIndex = baseIndex + 1
            let nextTrack = queue[nextIndex]
            if isAutoEnd {
                currentIndex = nextIndex
                startLoadingTrack(nextTrack, forceRefresh: false, fadeInOnReady: false)
            } else {
                transitionToTrack(nextTrack, forceRefresh: false, fadeOutCurrent: true, targetIndex: nextIndex) {
                    if self.queue.indices.contains(nextIndex), self.queue[nextIndex].id == nextTrack.id {
                        self.currentIndex = nextIndex
                    } else if let idx = self.queue.firstIndex(where: { $0.id == nextTrack.id }) {
                        self.currentIndex = idx
                    }
                }
            }
        } else if repeatMode == .all {
            let nextQueue: [Track]
            let nextIndex: Int
            if shuffleMode == .smart, let seed = currentTrack {
                let reshuffled = SmartQueueCurator.smartShuffleQueue(
                    tracks: queue,
                    currentTrack: seed,
                    ytMusicHistory: combinedYTMusicHistory,
                    likedTrackIDs: likedTrackIDs,
                    recentlyPlayedSessionIDs: Set(playedSessionHistory),
                    localPlayCounts: localPlayCountMap
                )
                nextQueue = reshuffled
                nextIndex = reshuffled.count > 1 ? 1 : 0
            } else if shuffleMode == .standard, let seed = currentTrack {
                // True uniform Fisher-Yates wrap-around without repeating seed immediately
                let others = queue.filter { $0.id != seed.id }.shuffled()
                nextQueue = others.isEmpty ? [seed] : (others + [seed])
                nextIndex = 0
            } else {
                nextQueue = queue
                nextIndex = 0
            }
            guard nextQueue.indices.contains(nextIndex) else { return }
            let nextTrack = nextQueue[nextIndex]
            if isAutoEnd {
                queue = nextQueue
                currentIndex = nextIndex
                startLoadingTrack(nextTrack, forceRefresh: false, fadeInOnReady: false)
            } else {
                transitionToTrack(nextTrack, forceRefresh: false, fadeOutCurrent: true, targetIndex: nil) {
                    self.queue = nextQueue
                    self.currentIndex = nextIndex
                }
            }
        } else if autoplayEnabled, let lastTrack = currentTrack {
            Task {
                await loadAutoplayRadio(from: lastTrack)
            }
        } else {
            lastPlaybackTickDate = nil
            flushTrackedListeningSeconds(resetForNewPlay: false)
            pauseActiveBackend()
            isPlaying = false
            updateNowPlayingPlaybackInfo()
        }
    }

    func skipPrevious() {
        if currentTime > 3.5 && pendingSwapIndex == nil {
            seek(to: 0)
            return
        }
        guard !queue.isEmpty else { return }
        let rawBase = pendingSwapIndex ?? currentIndex
        let baseIndex = min(max(0, rawBase), queue.count - 1)
        if baseIndex > 0 {
            let prevIndex = baseIndex - 1
            guard queue.indices.contains(prevIndex) else { return }
            let prevTrack = queue[prevIndex]
            transitionToTrack(prevTrack, forceRefresh: false, fadeOutCurrent: true, targetIndex: prevIndex) {
                if self.queue.indices.contains(prevIndex), self.queue[prevIndex].id == prevTrack.id {
                    self.currentIndex = prevIndex
                } else if let idx = self.queue.firstIndex(where: { $0.id == prevTrack.id }) {
                    self.currentIndex = idx
                }
            }
        } else if repeatMode == .all {
            let prevIndex = queue.count - 1
            let prevTrack = queue[prevIndex]
            transitionToTrack(prevTrack, forceRefresh: false, fadeOutCurrent: true, targetIndex: prevIndex) {
                if self.queue.indices.contains(prevIndex), self.queue[prevIndex].id == prevTrack.id {
                    self.currentIndex = prevIndex
                } else if let idx = self.queue.firstIndex(where: { $0.id == prevTrack.id }) {
                    self.currentIndex = idx
                }
            }
        } else {
            seek(to: 0)
        }
    }

    /// Cycles Spotify-style 3-State Shuffle: Off -> Standard Shuffle -> Smart Shuffle ✨ (Theme-Aware + YT Music History)
    func toggleShuffle() {
        cycleShuffleMode()
    }

    func cycleShuffleMode() {
        setShuffleMode(shuffleMode.next)
    }

    func setShuffleMode(_ newMode: ShuffleMode) {
        shuffleEnrichTask?.cancel()
        shuffleEnrichTask = nil
        trackSwapTask?.cancel()
        trackSwapTask = nil
        pendingSwapIndex = nil
        shuffleMode = newMode
        showShuffleToast(newMode.toastSubtitle)
        guard let current = currentTrack else { return }

        // Preserve manually enqueued ("Putar Berikutnya") items across shuffle toggles
        let upcomingSlice = currentIndex + 1 < queue.count ? Array(queue[(currentIndex + 1)...]) : []
        let manualUpNext = upcomingSlice.filter { manuallyEnqueuedTrackIDs.contains($0.id) && $0.id != current.id }
        let manualIDs = Set(manualUpNext.map(\.id))

        switch newMode {
        case .off:
            let previouslyInjected = smartInjectedTrackIDs
            smartInjectedTrackIDs = []

            if !originalPlaylistOrder.isEmpty && queueSource != .search {
                if let idx = originalPlaylistOrder.firstIndex(where: { $0.id == current.id }) {
                    let beforeAndCurrent = Array(originalPlaylistOrder[...idx])
                    let afterOriginal = originalPlaylistOrder[(idx + 1)...].filter { !manualIDs.contains($0.id) }
                    queue = deduplicatedTracks(beforeAndCurrent + manualUpNext + afterOriginal)
                    currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
                } else {
                    // Current track was smart-injected and absent from originalPlaylistOrder:
                    // anchor right after the last original track in Back history so queue[currentIndex].id == current.id ALWAYS!
                    let prevOriginalIdx = queue.prefix(currentIndex)
                        .reversed()
                        .compactMap { played in originalPlaylistOrder.firstIndex(where: { $0.id == played.id }) }
                        .first
                    let insertAt = prevOriginalIdx.map { min($0 + 1, originalPlaylistOrder.count) } ?? 0
                    var rebuilt = originalPlaylistOrder
                    rebuilt.insert(current, at: insertAt)
                    if !manualUpNext.isEmpty {
                        let cleanTail = rebuilt[(insertAt + 1)...].filter { !manualIDs.contains($0.id) }
                        rebuilt = Array(rebuilt[...insertAt]) + manualUpNext + cleanTail
                    }
                    queue = deduplicatedTracks(rebuilt)
                    currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
                }
            } else if !previouslyInjected.isEmpty {
                let filtered = queue.filter { $0.id == current.id || manualIDs.contains($0.id) || !previouslyInjected.contains($0.id) }
                if !filtered.isEmpty {
                    queue = deduplicatedTracks(filtered)
                    currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
                }
            }
            invalidatePrewarmedNext()
            schedulePrewarmNextTracks()

        case .standard:
            smartInjectedTrackIDs = []
            // Preserve Back history (`queue[0...currentIndex]`) when toggling shuffle mid-session!
            let historyPrefix = queue.indices.contains(currentIndex) ? Array(queue[...currentIndex]) : [current]
            let prefixIDs = Set(historyPrefix.map(\.id))

            if queueSource == .search {
                queue = deduplicatedTracks(historyPrefix + manualUpNext)
                currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? max(0, historyPrefix.count - 1)
                invalidatePrewarmedNext()
                shuffleEnrichTask = Task { [weak self] in
                    await self?.enrichSmartShuffleQueue(from: current, mode: .standard, replaceTail: false)
                }
            } else {
                let baseList = !originalPlaylistOrder.isEmpty ? originalPlaylistOrder : queue
                let remaining = baseList.filter { !prefixIDs.contains($0.id) && !manualIDs.contains($0.id) }.shuffled()
                queue = deduplicatedTracks(historyPrefix + manualUpNext + remaining)
                currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? max(0, historyPrefix.count - 1)
                invalidatePrewarmedNext()
                schedulePrewarmNextTracks()
            }

        case .smart:
            let historyPool = combinedYTMusicHistory
            // Preserve Back history (`queue[0...currentIndex]`) when toggling Smart Shuffle mid-session!
            let historyPrefix = queue.indices.contains(currentIndex) ? Array(queue[...currentIndex]) : [current]
            let prefixIDs = Set(historyPrefix.map(\.id))

            if queueSource == .search {
                queue = deduplicatedTracks(historyPrefix + manualUpNext)
                currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? max(0, historyPrefix.count - 1)
                invalidatePrewarmedNext()
                shuffleEnrichTask = Task { [weak self] in
                    await self?.enrichSmartShuffleQueue(from: current, mode: .smart, replaceTail: true)
                }
            } else {
                let baseList = !originalPlaylistOrder.isEmpty ? originalPlaylistOrder : queue
                let remaining = baseList.filter {
                    !prefixIDs.contains($0.id)
                        && !manualIDs.contains($0.id)
                        && !smartInjectedTrackIDs.contains($0.id)
                }
                if !remaining.isEmpty {
                    let smartOrdered = SmartQueueCurator.smartShuffleQueue(
                        tracks: [current] + remaining,
                        currentTrack: current,
                        ytMusicHistory: historyPool,
                        likedTrackIDs: likedTrackIDs,
                        recentlyPlayedSessionIDs: Set(playedSessionHistory),
                        localPlayCounts: localPlayCountMap
                    )
                    let smartTail = Array(smartOrdered.dropFirst())
                    queue = deduplicatedTracks(historyPrefix + manualUpNext + smartTail)
                    currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? max(0, historyPrefix.count - 1)
                }
                invalidatePrewarmedNext()
                schedulePrewarmNextTracks()
                shuffleEnrichTask = Task { [weak self] in
                    await self?.enrichSmartShuffleQueue(from: current, mode: .smart, replaceTail: true)
                }
            }
        }
    }

    private func showShuffleToast(_ message: String) {
        shuffleToastTask?.cancel()
        shuffleToastMessage = message
        shuffleToastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.shuffleToastMessage = nil
        }
    }

    private func deduplicatedTracks(_ list: [Track]) -> [Track] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.id).inserted }
    }

    /// Rebuilds or appends upcoming tracks (`currentIndex + 1 ...`) using true mood/theme-aware curation
    /// while strictly preserving any manually enqueued (`enqueueNext`) tracks at the front of the upcoming tail!
    private func enrichSmartShuffleQueue(from track: Track, mode: ShuffleMode? = nil, replaceTail: Bool = true) async {
        let generation = activeLoadGeneration
        let activeMode = mode ?? shuffleMode
        if ytMusicHistory.isEmpty && authManager?.isSignedIn == true {
            await syncYTMusicAccountData()
        }
        guard !Task.isCancelled, activeLoadGeneration == generation, currentTrack?.id == track.id, shuffleMode == activeMode else { return }

        let nextInfo = try? await YTMusicClient.shared.fetchNextInfo(
            videoId: track.id,
            playlistId: nil,
            preferPopularFamiliarMix: false,
            session: authManager?.session
        )
        guard !Task.isCancelled, activeLoadGeneration == generation, currentTrack?.id == track.id, shuffleMode == activeMode else { return }

        let rawRadio = nextInfo?.upNext ?? []
        let curated = SmartQueueCurator.curateNextTracks(
            context: SmartQueueCurator.Context(
                seed: track,
                radioCandidates: rawRadio,
                ytMusicHistory: combinedYTMusicHistory,
                likedTrackIDs: likedTrackIDs,
                localRecent: recentlyPlayed,
                recentlyPlayedSessionIDs: Set(playedSessionHistory),
                localPlayCounts: localPlayCountMap
            ),
            limit: 25
        )
        guard !curated.isEmpty else {
            schedulePrewarmNextTracks()
            return
        }

        let prefix = queue.indices.contains(currentIndex) ? Array(queue.prefix(currentIndex + 1)) : [track]
        let upcoming = currentIndex + 1 < queue.count ? Array(queue.dropFirst(currentIndex + 1)) : []
        let manualUpNext = upcoming.filter { manuallyEnqueuedTrackIDs.contains($0.id) }
        let protectedIDs = Set(prefix.map(\.id)).union(manualUpNext.map(\.id))

        if isPlaylistContext && activeMode == .smart {
            // Interleave ✨ Smart tracks into the shuffled playlist tail while keeping manual Up Next items untouched upfront!
            let existingPlaylistTail = upcoming.filter {
                !smartInjectedTrackIDs.contains($0.id) && !manuallyEnqueuedTrackIDs.contains($0.id)
            }
            let cleanRecs = curated.filter { !protectedIDs.contains($0.id) }
            let interleaved = SmartQueueCurator.interleaveSmartRecommendations(
                playlistTail: existingPlaylistTail,
                recommendations: cleanRecs,
                every: 2
            )
            queue = deduplicatedTracks(prefix + manualUpNext + interleaved.tracks)
            currentIndex = queue.firstIndex(where: { $0.id == track.id }) ?? max(0, prefix.count - 1)
            smartInjectedTrackIDs = interleaved.injectedIDs
        } else if replaceTail {
            let freshTail = curated.filter { !protectedIDs.contains($0.id) }
            guard !freshTail.isEmpty else {
                schedulePrewarmNextTracks()
                return
            }
            queue = deduplicatedTracks(prefix + manualUpNext + freshTail)
            currentIndex = queue.firstIndex(where: { $0.id == track.id }) ?? max(0, prefix.count - 1)
            smartInjectedTrackIDs = (activeMode == .smart) ? Set(freshTail.map(\.id)) : []
        } else {
            // Append seamlessly without ever wiping manually enqueued/reordered upcoming tracks!
            let existingIDs = Set(queue.map(\.id))
            let additions = curated.filter { !existingIDs.contains($0.id) }
            if !additions.isEmpty {
                queue.append(contentsOf: additions)
                if activeMode == .smart {
                    smartInjectedTrackIDs.formUnion(additions.map(\.id))
                }
            }
        }

        invalidatePrewarmedNext()
        schedulePrewarmNextTracks()
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next
    }

    // MARK: - Queue Operations

    func enqueueNext(_ track: Track) {
        if queue.isEmpty {
            play(track: track, inQueue: [track])
            return
        }
        guard track.id != currentTrack?.id else { return }
        if let existingIdx = queue.firstIndex(where: { $0.id == track.id }) {
            queue.remove(at: existingIdx)
            if existingIdx < currentIndex {
                currentIndex = max(0, currentIndex - 1)
            }
        }
        let insertIdx = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertIdx)
        manuallyEnqueuedTrackIDs.insert(track.id)
        invalidatePrewarmedNext()
        schedulePrewarmNextTracks()
    }

    func appendToQueue(_ track: Track) {
        if queue.isEmpty {
            play(track: track, inQueue: [track])
            return
        }
        guard track.id != currentTrack?.id else { return }
        if let existingIdx = queue.firstIndex(where: { $0.id == track.id }) {
            queue.remove(at: existingIdx)
            if existingIdx < currentIndex {
                currentIndex = max(0, currentIndex - 1)
            }
        }
        queue.append(track)
        schedulePrewarmNextTracks()
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        var tagged = queue.enumerated().map { (isCurrent: $0.offset == currentIndex, track: $0.element) }
        tagged.move(fromOffsets: source, toOffset: destination)
        queue = tagged.map(\.track)
        if let newIdx = tagged.firstIndex(where: \.isCurrent) {
            currentIndex = newIdx
        }
        invalidatePrewarmedNext()
        schedulePrewarmNextTracks()
    }

    func removeQueueItem(at offsets: IndexSet) {
        shuffleEnrichTask?.cancel()
        shuffleEnrichTask = nil
        trackSwapTask?.cancel()
        trackSwapTask = nil
        pendingSwapIndex = nil

        let removedBeforeCurrent = offsets.filter { $0 < currentIndex }.count
        var tagged = queue.enumerated().map { (isCurrent: $0.offset == currentIndex, track: $0.element) }
        let removedIDs = offsets.compactMap { tagged.indices.contains($0) ? tagged[$0].track.id : nil }
        for id in removedIDs {
            manuallyEnqueuedTrackIDs.remove(id)
            smartInjectedTrackIDs.remove(id)
        }
        tagged.remove(atOffsets: offsets)
        queue = tagged.map(\.track)
        if queue.isEmpty {
            cancelVolumeFade(restoreVolume: true)
            loadTask?.cancel()
            startupWatchdogTask?.cancel()
            stallRecoveryTask?.cancel()
            lyricsTask?.cancel()
            flushTrackedListeningSeconds(resetForNewPlay: true)
            pauseActiveBackend()
            webKitFallback.stop()
            isUsingWebKitFallback = false
            player.replaceCurrentItem(with: nil)
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            isPlaying = false
            isBuffering = false
            currentTrack = nil
            currentTime = 0
            duration = 0
            currentLyrics = nil
            currentIndex = 0
            originalPlaylistOrder = []
            manuallyEnqueuedTrackIDs.removeAll()
            smartInjectedTrackIDs.removeAll()
            invalidatePrewarmedNext()
            return
        }
        if let idx = tagged.firstIndex(where: \.isCurrent) {
            currentIndex = idx
            invalidatePrewarmedNext()
            schedulePrewarmNextTracks()
        } else {
            currentIndex = min(max(0, currentIndex - removedBeforeCurrent), queue.count - 1)
            invalidatePrewarmedNext()
            startLoadingTrack(queue[currentIndex], forceRefresh: false, startPaused: userRequestedPause)
        }
    }

    // MARK: - Like Sync with YouTube Music

    func isLiked(_ trackID: String) -> Bool {
        likedTrackIDs.contains(trackID)
    }

    func registerLikedTrackIDs(_ ids: [String]) {
        likedTrackIDs.formUnion(ids)
    }

    func toggleLike(for track: Track) async {
        let currentlyLiked = likedTrackIDs.contains(track.id)
        if currentlyLiked {
            likedTrackIDs.remove(track.id)
        } else {
            likedTrackIDs.insert(track.id)
        }

        guard autoSyncAccount, let session = authManager?.session, session.isValid else { return }
        do {
            try await YTMusicClient.shared.setLikeStatus(
                videoId: track.id,
                status: currentlyLiked ? .indifferent : .like,
                session: session
            )
        } catch {
            if case YTMusicError.notAuthenticated = error {
                if currentlyLiked { likedTrackIDs.insert(track.id) }
                else { likedTrackIDs.remove(track.id) }
            }
        }
    }

    // MARK: - Sleep Timer

    func setSleepTimer(minutes: Int?) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil

        guard let minutes, minutes > 0 else {
            sleepTimerRemainingSeconds = nil
            return
        }

        sleepTimerRemainingSeconds = minutes * 60
        sleepTimerTask = Task { [weak self] in
            while let self, let remaining = self.sleepTimerRemainingSeconds, remaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                self.sleepTimerRemainingSeconds = remaining - 1
            }
            if !Task.isCancelled {
                self?.sleepTimerRemainingSeconds = nil
                self?.smoothPause()
            }
        }
    }

    // MARK: - Internal Track Loader & Instant Zero-Gap Handoff

    /// Minimum real listening time before crediting a play: `>= 15s`, or `>= 40%` for tracks shorter than 38s.
    nonisolated static func playCountThresholdSeconds(forTrackDuration duration: Double) -> Double {
        if duration > 0 && duration < 38.0 {
            return max(1.0, duration * 0.40)
        }
        return 15.0
    }

    private func beginTrackingPlayback(for track: Track) {
        trackedPlaybackTrack = track
        accumulatedPlaySeconds = 0
        lastPlaybackTickDate = nil
        hasRecordedPlayThreshold = false
        reportedListenedSeconds = 0
    }

    private func accumulateListeningProgress(isActivelyPlaying: Bool) {
        guard isActivelyPlaying, let track = trackedPlaybackTrack ?? currentTrack else {
            lastPlaybackTickDate = nil
            return
        }
        let now = Date()
        defer { lastPlaybackTickDate = now }
        guard let prev = lastPlaybackTickDate else { return }

        let dt = now.timeIntervalSince(prev)
        guard dt > 0, dt <= 2.0 else { return }
        accumulatedPlaySeconds += dt

        let effectiveDuration = duration > 0 ? duration : track.durationSeconds
        let threshold = Self.playCountThresholdSeconds(forTrackDuration: effectiveDuration)

        if !hasRecordedPlayThreshold && accumulatedPlaySeconds >= threshold {
            hasRecordedPlayThreshold = true
            reportedListenedSeconds = accumulatedPlaySeconds
            statsManager?.recordTrackPlay(track, listenedSeconds: accumulatedPlaySeconds)
        } else if hasRecordedPlayThreshold && (accumulatedPlaySeconds - reportedListenedSeconds) >= 30.0 {
            let delta = accumulatedPlaySeconds - reportedListenedSeconds
            reportedListenedSeconds = accumulatedPlaySeconds
            statsManager?.addListenedSeconds(delta, forTrackID: track.id)
        }
    }

    private func flushTrackedListeningSeconds(resetForNewPlay: Bool) {
        lastPlaybackTickDate = nil
        if hasRecordedPlayThreshold, let track = trackedPlaybackTrack {
            let extra = accumulatedPlaySeconds - reportedListenedSeconds
            if extra >= 1.0 {
                reportedListenedSeconds = accumulatedPlaySeconds
                statsManager?.addListenedSeconds(extra, forTrackID: track.id)
            }
        }
        if resetForNewPlay {
            accumulatedPlaySeconds = 0
            hasRecordedPlayThreshold = false
            reportedListenedSeconds = 0
        }
    }

    private func handleDSPParametersChanged() {
        let dspNowActive = isDSPActive
        if let warmPrimary = prewarmedPlan?.primary, dspNowActive && warmPrimary.isHLS {
            invalidatePrewarmedNext()
            schedulePrewarmNextTracks()
        }
        guard dspNowActive else {
            dspSwitchDebounceTask?.cancel()
            dspSwitchDebounceTask = nil
            return
        }
        guard let track = currentTrack,
              !isPlayingOffline,
              !isUsingWebKitFallback,
              !directMP4FailedForCurrentTrack,
              activeCandidate?.isHLS == true else {
            return
        }

        dspSwitchDebounceTask?.cancel()
        let targetTrackID = track.id
        let loadGen = activeLoadGeneration
        dspSwitchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.isDSPActive,
                  self.activeLoadGeneration == loadGen,
                  self.currentTrack?.id == targetTrackID,
                  !self.isPlayingOffline,
                  !self.isUsingWebKitFallback,
                  !self.directMP4FailedForCurrentTrack,
                  self.activeCandidate?.isHLS == true else {
                return
            }
            await self.seamlesslySwitchCurrentHLSToDirectForDSP(track: track, expectedLoadGeneration: loadGen)
        }
    }

    /// Seamlessly transitions a live HLS stream to direct `audio/mp4` when the user enables EQ/8D/Reverb/Tone FX,
    /// preserving exact playback position, play/pause state, lyrics, and accumulated listening stats.
    private func seamlesslySwitchCurrentHLSToDirectForDSP(track: Track, expectedLoadGeneration: Int) async {
        guard !directMP4FailedForCurrentTrack else { return }
        guard let plan = try? await StreamExtractor.shared.resolvePlaybackPlan(
            videoId: track.id,
            quality: preferredQuality,
            session: authManager?.session,
            forceRefresh: false,
            preferDirectForDSP: true
        ) else {
            return
        }
        guard !Task.isCancelled,
              activeLoadGeneration == expectedLoadGeneration,
              currentTrack?.id == track.id,
              isDSPActive,
              !isPlayingOffline,
              !isUsingWebKitFallback,
              !directMP4FailedForCurrentTrack,
              activeCandidate?.isHLS == true,
              let directPrimary = plan.primary,
              !directPrimary.isHLS else {
            return
        }

        let asset = AVURLAsset(
            url: directPrimary.url,
            options: [
                AVURLAssetHTTPUserAgentKey: directPrimary.userAgent
            ]
        )
        let audioMix: AVAudioMix?
        if let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
           let firstAudio = audioTracks.first {
            audioMix = AudioEQTapProcessor.shared.makeAudioMix(for: firstAudio)
        } else {
            audioMix = nil
        }

        guard !Task.isCancelled,
              activeLoadGeneration == expectedLoadGeneration,
              currentTrack?.id == track.id,
              isDSPActive,
              !isPlayingOffline,
              !isUsingWebKitFallback,
              !directMP4FailedForCurrentTrack,
              activeCandidate?.isHLS == true else {
            return
        }

        let liveSec = player.currentTime().seconds
        let resumeTime = (liveSec.isFinite && liveSec >= 0) ? liveSec : currentTime
        let wasPaused = !isPlaying || userRequestedPause

        activeItemGeneration += 1
        let itemGen = activeItemGeneration
        trackSwapTask?.cancel()
        trackSwapTask = nil
        pendingSwapIndex = nil
        cancelVolumeFade(restoreVolume: true)
        seekRecoveryTask?.cancel()
        lastPlaybackTickDate = nil
        isBuffering = true

        if let resolvedDur = plan.durationSeconds, resolvedDur > 5 {
            knownTrackDuration = resolvedDur
            duration = resolvedDur
        }
        activeCandidates = plan.candidates
        activeCandidateIndex = 0
        applyBadge(for: directPrimary)

        let item = AVPlayerItem(asset: asset)
        if let audioMix {
            item.audioMix = audioMix
        }
        mountNativePlayerItem(
            item,
            isProgressive: directPrimary.isProgressiveFallback,
            isHLS: false,
            track: track,
            itemGeneration: itemGen,
            initialSeekSeconds: resumeTime > 0.2 ? resumeTime : nil,
            startPaused: wasPaused
        )
    }

    private func startLoadingTrack(
        _ track: Track,
        forceRefresh: Bool,
        startPaused: Bool = false,
        initialSeekSeconds: Double? = nil,
        fadeInOnReady: Bool = false,
        recordHistory: Bool = true
    ) {
        flushTrackedListeningSeconds(resetForNewPlay: false)
        cancelVolumeFade(restoreVolume: !fadeInOnReady)
        trackSwapTask?.cancel()
        trackSwapTask = nil
        pendingSwapIndex = nil

        activeLoadGeneration += 1
        activeItemGeneration += 1
        let generation = activeLoadGeneration
        let itemGeneration = activeItemGeneration
        userRequestedPause = startPaused
        wasPlayingBeforeInterruption = false
        syncRateMultiplier = 1.0
        isSeeking = false
        pendingInitialSeekSeconds = (initialSeekSeconds ?? 0) > 0.2 ? initialSeekSeconds : nil
        awaitingInitialSeekCompletion = (pendingInitialSeekSeconds != nil)
        pendingStartPaused = startPaused
        shouldFadeInCurrentItem = fadeInOnReady && !startPaused
        directMP4FailedForCurrentTrack = false
        activeSeekID += 1
        seekRecoveryTask?.cancel()
        stallRecoveryTask?.cancel()
        stallRecoveryTask = nil
        dspSwitchDebounceTask?.cancel()
        dspSwitchDebounceTask = nil
        shuffleEnrichTask?.cancel()
        shuffleEnrichTask = nil

        loadTask?.cancel()
        startupWatchdogTask?.cancel()
        lyricsTask?.cancel()
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil

        player.pause()
        webKitFallback.stop()
        isUsingWebKitFallback = false
        activeCandidates = []
        activeCandidateIndex = 0
        manuallyEnqueuedTrackIDs.remove(track.id)

        currentTrack = track
        playbackError = nil
        sponsorBlockNotice = nil
        sponsorSegments = []
        lastSkippedSegmentEnd = -1
        hasTriggeredCrossfadeEnd = false
        currentTime = initialSeekSeconds ?? 0
        knownTrackDuration = track.durationSeconds > 5 ? track.durationSeconds : nil
        duration = max(track.durationSeconds, 0)
        player.volume = shouldFadeInCurrentItem ? 0.0 : 1.0
        isVolumeFading = shouldFadeInCurrentItem
        currentLyrics = nil
        artworkImageCache = nil
        lyricsFetchedDurationSeconds = track.durationSeconds
        hasRetriedLyricsWithResolvedDuration = false
        if recordHistory {
            recordSessionPlay(track.id)
            recordRecentlyPlayed(track)
            beginTrackingPlayback(for: track)
        }
        updateNowPlayingMetadata(track: track, artworkImage: nil)

        // Fetch lyrics concurrently
        lyricsTask = Task { [weak self] in
            guard let self else { return }
            self.isLoadingLyrics = true
            let session = self.authManager?.session
            let fetched = await LyricsService.shared.fetchLyrics(for: track, session: session)
            if !Task.isCancelled, self.activeLoadGeneration == generation {
                self.currentLyrics = fetched
                self.isLoadingLyrics = false
                if let known = self.knownTrackDuration, known > 15 {
                    self.maybeRefetchLyricsWithResolvedDuration(known, expectedGeneration: generation)
                }
            }
        }

        // Fetch SponsorBlock non-music segments concurrently
        if sponsorBlockEnabled {
            Task { [weak self] in
                let segs = await SponsorBlockService.shared.segments(for: track.id)
                guard let self, self.activeLoadGeneration == generation else { return }
                self.sponsorSegments = segs
            }
        }

        // Fetch Lock Screen artwork & extract Mini-Player ambient tint concurrently
        Task { [weak self] in
            guard let self, let artURL = track.highResArtworkURL else { return }
            async let imgTask = ImageCacheStore.shared.image(for: artURL, maxPixelSize: 600)
            async let paletteTask = ArtworkColorExtractor.shared.palette(for: artURL)
            let (img, palette) = await (imgTask, paletteTask)
            guard self.activeLoadGeneration == generation else { return }
            self.dominantArtworkColor = palette.primary
            if let img {
                self.artworkImageCache = img
                self.updateNowPlayingMetadata(track: track, artworkImage: img)
            }
        }

        // ZERO-GAP FAST PATH: If the next track was already pre-buffered in memory, play INSTANTLY (~0ms)!
        // Skip prewarmed HLS item if DSP was activated after prewarm so MTAudioProcessingTap attaches cleanly.
        if !forceRefresh,
           initialSeekSeconds == nil,
           prewarmedTrackID == track.id,
           let warmItem = prewarmedItem,
           warmItem.status != .failed,
           let warmPlan = prewarmedPlan,
           !warmPlan.isExpired,
           let primary = warmPlan.primary,
           !(isDSPActive && primary.isHLS) {
            prewarmedTrackID = nil
            prewarmedItem = nil
            prewarmedPlan = nil

            isPlayingOffline = false
            isBuffering = (warmItem.status != .readyToPlay)
            activeCandidates = warmPlan.candidates
            activeCandidateIndex = 0
            if let dur = warmPlan.durationSeconds, dur > 5 {
                knownTrackDuration = dur
                duration = dur
                maybeRefetchLyricsWithResolvedDuration(dur, expectedGeneration: generation)
            }
            applyBadge(for: primary)
            mountNativePlayerItem(
                warmItem,
                isProgressive: primary.isProgressiveFallback,
                isHLS: primary.isHLS,
                track: track,
                itemGeneration: itemGeneration,
                initialSeekSeconds: nil,
                startPaused: startPaused
            )
            schedulePostLoadQueueAndPrewarm(from: track)
            return
        }

        // Standard fast path (clear stale prewarm so skipPrevious doesn't race old next item)
        invalidatePrewarmedNext()
        player.replaceCurrentItem(with: nil)
        isBuffering = true
        isPlaying = false

        let preferDirectForDSP = isDSPActive
        loadTask = Task { [weak self] in
            guard let self else { return }
            if let localURL = await self.downloadManager?.localURL(for: track.id) {
                guard !Task.isCancelled, self.activeLoadGeneration == generation, self.activeItemGeneration == itemGeneration else { return }
                self.isPlayingOffline = true
                self.activeStreamBadge = "OFFLINE M4A"
                let item = AVPlayerItem(url: localURL)
                self.mountNativePlayerItem(
                    item,
                    isProgressive: false,
                    isHLS: false,
                    track: track,
                    itemGeneration: itemGeneration,
                    initialSeekSeconds: initialSeekSeconds,
                    startPaused: startPaused
                )
                self.schedulePostLoadQueueAndPrewarm(from: track)
                return
            }

            self.isPlayingOffline = false
            do {
                let plan = try await StreamExtractor.shared.resolvePlaybackPlan(
                    videoId: track.id,
                    quality: self.preferredQuality,
                    session: self.authManager?.session,
                    forceRefresh: forceRefresh,
                    preferDirectForDSP: preferDirectForDSP
                )
                guard !Task.isCancelled, self.activeLoadGeneration == generation, self.activeItemGeneration == itemGeneration else { return }

                if let resolvedDuration = plan.durationSeconds, resolvedDuration > 5 {
                    self.knownTrackDuration = resolvedDuration
                    self.duration = resolvedDuration
                    self.maybeRefetchLyricsWithResolvedDuration(resolvedDuration, expectedGeneration: generation)
                }

                // Re-apply latest DSP ordering in case DSP was toggled while resolvePlaybackPlan was in flight
                self.activeCandidates = AudioStreamSelector.orderedCandidates(
                    plan.candidates,
                    preferDirectForDSP: self.isDSPActive
                )
                self.activeCandidateIndex = 0
                self.playCandidate(
                    at: 0,
                    track: track,
                    itemGeneration: itemGeneration,
                    initialSeekSeconds: initialSeekSeconds,
                    startPaused: startPaused
                )
                self.schedulePostLoadQueueAndPrewarm(from: track)
            } catch {
                guard !Task.isCancelled, self.activeLoadGeneration == generation, self.activeItemGeneration == itemGeneration else { return }
                self.activateWebKitFallback(
                    track: track,
                    itemGeneration: itemGeneration,
                    initialSeekSeconds: initialSeekSeconds,
                    startPaused: startPaused
                )
            }
        }
    }

    /// Resolves the `durationSeconds == 0` lyrics race: once the stream or AVPlayerItem reports
    /// true track duration > 15s, re-run lyrics matching cleanly if the initial fetch had unknown duration
    /// and returned empty or unsynced lyrics.
    private func maybeRefetchLyricsWithResolvedDuration(_ resolvedDuration: Double, expectedGeneration: Int) {
        guard resolvedDuration > 15,
              activeLoadGeneration == expectedGeneration,
              lyricsFetchedDurationSeconds <= 15,
              !hasRetriedLyricsWithResolvedDuration,
              let track = currentTrack else {
            return
        }
        // If initial lyrics fetch already returned verified synced lyrics, keep them!
        if currentLyrics?.isSynced == true {
            return
        }
        hasRetriedLyricsWithResolvedDuration = true
        lyricsFetchedDurationSeconds = resolvedDuration
        let enrichedTrack = Track(
            id: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationSeconds: resolvedDuration,
            thumbnailURL: track.thumbnailURL,
            browseId: track.browseId,
            playlistId: track.playlistId,
            isExplicit: track.isExplicit,
            playCountEstimate: track.playCountEstimate
        )
        lyricsTask?.cancel()
        lyricsTask = Task { [weak self] in
            guard let self else { return }
            if self.currentLyrics == nil {
                self.isLoadingLyrics = true
            }
            let session = self.authManager?.session
            let refetched = await LyricsService.shared.fetchLyrics(
                for: enrichedTrack,
                session: session,
                forceRefresh: true
            )
            if !Task.isCancelled, self.activeLoadGeneration == expectedGeneration {
                if let refetched, (refetched.isSynced || self.currentLyrics == nil) {
                    self.currentLyrics = refetched
                }
                self.isLoadingLyrics = false
            }
        }
    }

    private func schedulePostLoadQueueAndPrewarm(from track: Track) {
        if shuffleMode == .smart {
            if isPlaylistContext && smartInjectedTrackIDs.isEmpty {
                shuffleEnrichTask?.cancel()
                shuffleEnrichTask = Task { [weak self] in
                    await self?.enrichSmartShuffleQueue(from: track, mode: .smart, replaceTail: true)
                }
                return
            }
            if !isPlaylistContext && (queue.count - currentIndex <= 3 || (queueSource == .search && queue.count <= 1)) {
                let shouldReplace = (queueSource == .search && queue.count <= 1)
                shuffleEnrichTask?.cancel()
                shuffleEnrichTask = Task { [weak self] in
                    await self?.enrichSmartShuffleQueue(from: track, mode: .smart, replaceTail: shouldReplace)
                }
                return
            }
        }
        if queueSource == .search && queue.count <= 2 {
            shuffleEnrichTask?.cancel()
            shuffleEnrichTask = Task { [weak self] in
                if self?.shuffleMode != .off {
                    await self?.enrichSmartShuffleQueue(from: track, replaceTail: false)
                } else {
                    await self?.prefetchSmartRadioQueue(from: track)
                    self?.schedulePrewarmNextTracks()
                }
            }
            return
        }
        if queue.count - currentIndex <= 2 && autoplayEnabled {
            if shuffleMode != .off && !isPlaylistContext {
                shuffleEnrichTask?.cancel()
                shuffleEnrichTask = Task { [weak self] in
                    await self?.enrichSmartShuffleQueue(from: track, replaceTail: false)
                }
            } else {
                shuffleEnrichTask?.cancel()
                shuffleEnrichTask = Task { [weak self] in
                    await self?.prefetchSmartRadioQueue(from: track)
                    self?.schedulePrewarmNextTracks()
                }
            }
        } else {
            schedulePrewarmNextTracks()
        }
    }

    /// Defense-in-depth duration guard: prevents Apple CoreMedia's YouTube fMP4 2x duration bug
    /// from ever stretching the scrubber or playing half-track silence.
    private func sanitizedDuration(reported: Double) -> Double {
        if let known = knownTrackDuration, known > 10 {
            if reported > known * 1.18 {
                return known
            }
        }
        return reported
    }

    /// Immediately pre-resolves the next 2 tracks (including wrap-around `queue[0]` when `repeatMode == .all`)
    /// AND pre-buffers an AVPlayerItem for the immediate next track for zero-gap transitions!
    private func schedulePrewarmNextTracks() {
        prewarmTask?.cancel()
        guard !queue.isEmpty else { return }

        let nextIdx: Int
        if currentIndex + 1 < queue.count {
            nextIdx = currentIndex + 1
        } else if repeatMode == .all {
            nextIdx = 0
        } else {
            return
        }

        let nextTrack = queue[nextIdx]
        if nextTrack.id == currentTrack?.id && queue.count == 1 {
            return
        }
        if prewarmedTrackID == nextTrack.id && prewarmedItem != nil {
            return
        }

        var upcomingTwo: [Track] = [nextTrack]
        if nextIdx + 1 < queue.count {
            upcomingTwo.append(queue[nextIdx + 1])
        } else if repeatMode == .all && queue.count > 1 && nextIdx != 0 {
            upcomingTwo.append(queue[0])
        }

        let quality = preferredQuality
        let session = authManager?.session
        let preferDirect = isDSPActive

        prewarmTask = Task { [weak self] in
            // Tiny yield so the currently starting song gets full network priority first
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self else { return }

            // 1) Resolve next track plan & pre-warm its AVURLAsset + AVPlayerItem in memory
            if await self.downloadManager?.localURL(for: nextTrack.id) == nil {
                if let plan = try? await StreamExtractor.shared.resolvePlaybackPlan(
                    videoId: nextTrack.id,
                    quality: quality,
                    session: session,
                    forceRefresh: false,
                    preferDirectForDSP: preferDirect
                ), !Task.isCancelled, let primary = plan.primary, !(self.isDSPActive && primary.isHLS) {
                    let asset = AVURLAsset(
                        url: primary.url,
                        options: [
                            AVURLAssetHTTPUserAgentKey: primary.userAgent
                        ]
                    )
                    _ = try? await asset.load(.isPlayable, .duration)
                    guard !Task.isCancelled, !(self.isDSPActive && primary.isHLS) else { return }

                    let item = AVPlayerItem(asset: asset)
                    item.preferredForwardBufferDuration = 4.0
                    item.audioTimePitchAlgorithm = self.pitchShiftWithSpeed ? .varispeed : .spectral

                    let expectedNextID: String?
                    if self.queue.indices.contains(self.currentIndex + 1) {
                        expectedNextID = self.queue[self.currentIndex + 1].id
                    } else if self.repeatMode == .all {
                        expectedNextID = self.queue.first?.id
                    } else {
                        expectedNextID = nil
                    }

                    if expectedNextID == nextTrack.id {
                        self.prewarmedTrackID = nextTrack.id
                        self.prewarmedItem = item
                        self.prewarmedPlan = plan
                    }
                }
            }

            // 2) Also pre-resolve the track after next in StreamExtractor cache
            if upcomingTwo.count > 1, !Task.isCancelled {
                await StreamExtractor.shared.prefetch(
                    videoId: upcomingTwo[1].id,
                    quality: quality,
                    session: session,
                    preferDirectForDSP: preferDirect
                )
            }
        }
    }

    private func invalidatePrewarmedNext() {
        prewarmTask?.cancel()
        prewarmTask = nil
        prewarmedTrackID = nil
        prewarmedItem = nil
        prewarmedPlan = nil
    }

    private func applyBadge(for stream: ResolvedAudioStream) {
        let kbps = max(48, stream.bitrate / 1000)
        if stream.isHLS {
            activeStreamBadge = "HLS AAC"
        } else if stream.isProgressiveFallback {
            activeStreamBadge = "MP4 AUDIO"
        } else {
            activeStreamBadge = "AAC \(kbps)K"
        }
    }

    private func playCandidate(
        at index: Int,
        track: Track,
        itemGeneration: Int,
        initialSeekSeconds: Double? = nil,
        startPaused: Bool = false
    ) {
        guard activeItemGeneration == itemGeneration else { return }
        guard index < activeCandidates.count else {
            activateWebKitFallback(track: track, itemGeneration: itemGeneration)
            return
        }

        activeCandidateIndex = index
        let stream = activeCandidates[index]
        applyBadge(for: stream)

        let asset = AVURLAsset(
            url: stream.url,
            options: [
                AVURLAssetHTTPUserAgentKey: stream.userAgent
            ]
        )
        let item = AVPlayerItem(asset: asset)
        mountNativePlayerItem(
            item,
            isProgressive: stream.isProgressiveFallback,
            isHLS: stream.isHLS,
            track: track,
            itemGeneration: itemGeneration,
            initialSeekSeconds: initialSeekSeconds,
            startPaused: startPaused
        )
    }

    private func mountNativePlayerItem(
        _ item: AVPlayerItem,
        isProgressive: Bool,
        isHLS: Bool,
        track: Track,
        itemGeneration: Int,
        initialSeekSeconds: Double? = nil,
        startPaused: Bool = false
    ) {
        guard activeItemGeneration == itemGeneration else { return }

        itemStatusObservation?.invalidate()
        startupWatchdogTask?.cancel()
        stallRecoveryTask?.cancel()
        stallRecoveryTask = nil

        item.audioTimePitchAlgorithm = pitchShiftWithSpeed ? .varispeed : .spectral
        // Fast startup on remote streams (4.0s), then ramps up to 14.0s once actively playing
        item.preferredForwardBufferDuration = isPlayingOffline ? 0 : 4.0

        let targetInitialSeek = (initialSeekSeconds ?? 0) > 0.2 ? initialSeekSeconds : nil
        activeInitialSeekIssuedForGen = -1
        pendingInitialSeekSeconds = targetInitialSeek
        awaitingInitialSeekCompletion = (targetInitialSeek != nil)
        pendingStartPaused = startPaused
        if targetInitialSeek != nil {
            isSeeking = true
            isBuffering = true
        }

        let loadGeneration = activeLoadGeneration
        itemStatusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            let status = observedItem.status
            let itemDuration = observedItem.duration.seconds
            Task { @MainActor [weak self] in
                guard let self, self.activeItemGeneration == itemGeneration else { return }
                switch status {
                case .readyToPlay:
                    if isProgressive, let currentItem = self.player.currentItem {
                        for itemTrack in currentItem.tracks where itemTrack.assetTrack?.mediaType == .video {
                            itemTrack.isEnabled = false
                        }
                    }
                    if itemDuration.isFinite && itemDuration > 0 {
                        let cleanDuration = self.sanitizedDuration(reported: itemDuration)
                        self.duration = cleanDuration
                        if self.knownTrackDuration == nil && cleanDuration > 10 {
                            self.knownTrackDuration = cleanDuration
                        }
                        self.maybeRefetchLyricsWithResolvedDuration(cleanDuration, expectedGeneration: loadGeneration)
                        // Clamp AVPlayerItem end time whenever CoreMedia doubled an fMP4 container
                        if let known = self.knownTrackDuration, known > 10, itemDuration > known * 1.18,
                           let currentItem = self.player.currentItem {
                            currentItem.forwardPlaybackEndTime = CMTime(seconds: known, preferredTimescale: 600)
                        }
                    }
                    // Attach genuine 5-band real-time biquad EQ & DSP tap strictly on non-HLS assets (offline M4A & direct MP4)
                    if !isHLS, let currentItem = self.player.currentItem, currentItem.audioMix == nil {
                        let asset = currentItem.asset
                        Task { [weak self] in
                            guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
                                  let firstAudioTrack = tracks.first else { return }
                            let mix = AudioEQTapProcessor.shared.makeAudioMix(for: firstAudioTrack)
                            await MainActor.run {
                                guard let self, self.activeItemGeneration == itemGeneration,
                                      let liveItem = self.player.currentItem,
                                      liveItem.audioMix == nil else { return }
                                liveItem.audioMix = mix
                            }
                        }
                    }
                    self.playbackError = nil

                    if let seekSeconds = self.pendingInitialSeekSeconds,
                       self.activeInitialSeekIssuedForGen != itemGeneration {
                        self.activeInitialSeekIssuedForGen = itemGeneration
                        self.awaitingInitialSeekCompletion = true
                        let safeCeiling = self.duration > 1 ? max(0, self.duration - 0.35) : max(seekSeconds, 1)
                        let clamped = max(0, min(seekSeconds, safeCeiling))
                        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
                        let tol = CMTime(seconds: 0.15, preferredTimescale: 600)
                        let keepPaused = self.pendingStartPaused || self.userRequestedPause
                        let initialSeekToken = self.activeSeekID
                        self.player.seek(to: cmTime, toleranceBefore: tol, toleranceAfter: tol) { [weak self] finished in
                            Task { @MainActor [weak self] in
                                guard let self,
                                      self.activeItemGeneration == itemGeneration,
                                      self.activeSeekID == initialSeekToken else { return }
                                guard finished else {
                                    self.pendingInitialSeekSeconds = nil
                                    self.awaitingInitialSeekCompletion = false
                                    self.isSeeking = false
                                    self.isBuffering = false
                                    self.shouldFadeInCurrentItem = false
                                    self.cancelVolumeFade(restoreVolume: true)
                                    return
                                }
                                self.pendingInitialSeekSeconds = nil
                                self.awaitingInitialSeekCompletion = false
                                self.startupWatchdogTask?.cancel()
                                self.isSeeking = false
                                self.isBuffering = false
                                self.currentTime = clamped
                                if !keepPaused && !self.userRequestedPause {
                                    self.player.automaticallyWaitsToMinimizeStalling = true
                                    self.player.rate = self.effectivePlaybackRate
                                    self.isPlaying = true
                                    if self.shouldFadeInCurrentItem {
                                        self.shouldFadeInCurrentItem = false
                                        self.performVolumeFadeIn(durationMs: 180, steps: 9)
                                    }
                                } else {
                                    self.shouldFadeInCurrentItem = false
                                    self.cancelVolumeFade(restoreVolume: true)
                                    self.player.pause()
                                    self.isPlaying = false
                                }
                                self.updateNowPlayingPlaybackInfo()
                            }
                        }
                    } else if !self.awaitingInitialSeekCompletion {
                        self.startupWatchdogTask?.cancel()
                        self.isSeeking = false
                        self.isBuffering = false
                        if !self.userRequestedPause && !self.pendingStartPaused {
                            self.player.automaticallyWaitsToMinimizeStalling = true
                            self.player.rate = self.effectivePlaybackRate
                            self.isPlaying = true
                            if self.shouldFadeInCurrentItem {
                                self.shouldFadeInCurrentItem = false
                                self.performVolumeFadeIn(durationMs: 180, steps: 9)
                            }
                        } else {
                            self.shouldFadeInCurrentItem = false
                            self.cancelVolumeFade(restoreVolume: true)
                            self.player.pause()
                            self.isPlaying = false
                        }
                        self.updateNowPlayingPlaybackInfo()
                    }

                case .failed:
                    self.startupWatchdogTask?.cancel()
                    self.stallRecoveryTask?.cancel()
                    self.advanceToNextFallbackCandidate(track: track, itemGeneration: itemGeneration)

                case .unknown:
                    break

                @unknown default:
                    break
                }
            }
        }

        configureAudioSession()
        player.automaticallyWaitsToMinimizeStalling = true
        if shouldFadeInCurrentItem && !startPaused {
            isVolumeFading = true
            player.volume = 0.0
        }
        player.replaceCurrentItem(with: item)
        if targetInitialSeek != nil || startPaused {
            player.pause()
        } else {
            player.rate = effectivePlaybackRate
        }

        if !isPlayingOffline {
            let startItemTime = player.currentTime().seconds
            startupWatchdogTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard !Task.isCancelled else { return }
                guard let self, self.activeItemGeneration == itemGeneration else { return }
                let ready = self.player.currentItem?.status == .readyToPlay
                let isPausedIntentionally = self.userRequestedPause || self.pendingStartPaused
                let liveItemTime = self.player.currentTime().seconds
                let itemProgressed = liveItemTime.isFinite && liveItemTime > 0.2
                    && (!startItemTime.isFinite || abs(liveItemTime - startItemTime) > 0.15)
                let flowing = !self.awaitingInitialSeekCompletion
                    && (isPausedIntentionally || self.player.timeControlStatus == .playing || itemProgressed)
                if !ready || !flowing {
                    self.advanceToNextFallbackCandidate(track: track, itemGeneration: itemGeneration)
                }
            }
        }
    }

    private func advanceToNextFallbackCandidate(track: Track, itemGeneration: Int) {
        guard activeItemGeneration == itemGeneration else { return }
        stallRecoveryTask?.cancel()
        stallRecoveryTask = nil
        if isPlayingOffline {
            isSeeking = false
            pendingInitialSeekSeconds = nil
            awaitingInitialSeekCompletion = false
            isBuffering = false
            isPlaying = false
            playbackError = "File offline rusak. Hapus lalu unduh ulang lagu ini."
            return
        }
        let nextIndex = activeCandidateIndex + 1
        if activeCandidate?.isHLS == false && (nextIndex >= activeCandidates.count || activeCandidates[nextIndex].isHLS) {
            directMP4FailedForCurrentTrack = true
        }
        let carrySeek: Double? = pendingInitialSeekSeconds ?? (currentTime > 1.0 ? currentTime : nil)
        let carryPaused = pendingStartPaused || userRequestedPause
        if nextIndex < activeCandidates.count {
            playCandidate(
                at: nextIndex,
                track: track,
                itemGeneration: itemGeneration,
                initialSeekSeconds: carrySeek,
                startPaused: carryPaused
            )
        } else {
            activateWebKitFallback(
                track: track,
                itemGeneration: itemGeneration,
                initialSeekSeconds: carrySeek,
                startPaused: carryPaused
            )
        }
    }

    private func activateWebKitFallback(
        track: Track,
        itemGeneration: Int,
        initialSeekSeconds: Double? = nil,
        startPaused: Bool = false
    ) {
        guard activeItemGeneration == itemGeneration else { return }
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        startupWatchdogTask?.cancel()
        stallRecoveryTask?.cancel()
        stallRecoveryTask = nil
        cancelVolumeFade(restoreVolume: true)

        player.pause()
        player.replaceCurrentItem(with: nil)

        // Preserve pending initial seek & paused state for WebKit fallback handoff
        let targetSeek = (initialSeekSeconds ?? pendingInitialSeekSeconds)
        pendingInitialSeekSeconds = (targetSeek ?? 0) > 0.2 ? targetSeek : nil
        awaitingInitialSeekCompletion = (pendingInitialSeekSeconds != nil)
        pendingStartPaused = startPaused
        isSeeking = (pendingInitialSeekSeconds != nil)

        isUsingWebKitFallback = true
        activeStreamBadge = "YT WEB AUDIO"
        isBuffering = true
        configureAudioSession()
        webKitFallback.play(videoId: track.id, playbackRate: effectivePlaybackRate)

        startupWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 14_000_000_000)
            guard !Task.isCancelled else { return }
            guard let self, self.activeItemGeneration == itemGeneration, self.isUsingWebKitFallback else { return }
            if self.isBuffering && self.currentTime < 0.2 {
                self.isBuffering = false
                self.isPlaying = false
                self.playbackError = "Gagal memutar lagu. Cek koneksi internet lalu ketuk Putar untuk coba lagi."
            }
        }
    }

    private func configureWebKitFallbackCallbacks() {
        webKitFallback.onReady = { [weak self] in
            guard let self, self.isUsingWebKitFallback else { return }
            self.startupWatchdogTask?.cancel()
            self.isBuffering = false
            let keepPaused = self.userRequestedPause || self.pendingStartPaused
            if let seekSec = self.pendingInitialSeekSeconds, seekSec > 0.2 {
                self.pendingInitialSeekSeconds = nil
                self.awaitingInitialSeekCompletion = false
                self.isSeeking = false
                self.currentTime = seekSec
                self.webKitFallback.seek(to: seekSec, resume: !keepPaused)
                self.isPlaying = !keepPaused
            } else if keepPaused {
                self.webKitFallback.pause()
                self.isPlaying = false
            } else {
                self.isPlaying = true
            }
            self.playbackError = nil
            self.updateNowPlayingPlaybackInfo()
        }

        webKitFallback.onTimeUpdate = { [weak self] cur, dur, playing in
            guard let self, self.isUsingWebKitFallback else { return }
            if cur.isFinite && cur >= 0 {
                self.currentTime = cur
                self.checkSponsorBlockSkip(at: cur)
            }
            if dur.isFinite && dur > 0 {
                self.duration = dur
            }
            if playing && self.userRequestedPause {
                self.webKitFallback.pause()
            }
            let effectivePlaying = playing && !self.userRequestedPause
            let playingChanged = self.isPlaying != effectivePlaying
            self.isPlaying = effectivePlaying
            if effectivePlaying {
                self.isBuffering = false
            }
            self.accumulateListeningProgress(isActivelyPlaying: effectivePlaying && !self.isBuffering)
            self.updateBeatEnergyMeter(isActivelyPlaying: effectivePlaying && !self.isBuffering)
            if playingChanged {
                self.updateNowPlayingPlaybackInfo()
            }
        }

        webKitFallback.onEnded = { [weak self] in
            guard let self, self.isUsingWebKitFallback else { return }
            self.handleTrackEnded()
        }

        webKitFallback.onFailure = { [weak self] message in
            guard let self, self.isUsingWebKitFallback else { return }
            self.isBuffering = false
            self.isPlaying = false
            self.playbackError = "Gagal memuat audio: \(message)"
        }
    }

    private func pauseActiveBackend() {
        if isUsingWebKitFallback {
            webKitFallback.pause()
        } else {
            player.pause()
        }
        AudioEQTapProcessor.shared.resetEnergyMeter()
        audioEnergyLevel = 0.0
        bassEnergyLevel = 0.0
    }

    private func updateBeatEnergyMeter(isActivelyPlaying: Bool) {
        guard isActivelyPlaying else {
            if audioEnergyLevel > 0.005 || bassEnergyLevel > 0.005 {
                audioEnergyLevel *= 0.55
                bassEnergyLevel *= 0.55
                if audioEnergyLevel < 0.01 { audioEnergyLevel = 0 }
                if bassEnergyLevel < 0.01 { bassEnergyLevel = 0 }
            }
            return
        }

        if let tap = AudioEQTapProcessor.shared.liveBeatEnergy() {
            audioEnergyLevel = tap.overall
            bassEnergyLevel = tap.bass
        } else {
            // Graceful playback-synced cadence fallback only when CoreMedia HLS/WebKit blocks MTAudioProcessingTap
            let t = currentTime * Double(max(0.5, playbackRate))
            let pulse = 0.5 + 0.5 * sin(t * 7.8) * cos(t * 3.1)
            let accent = pow(max(0, sin(t * 4.2)), 4.0) * 0.35
            let target = min(0.88, max(0.18, 0.28 + pulse * 0.34 + accent))
            audioEnergyLevel += (target - audioEnergyLevel) * 0.35
            bassEnergyLevel += (min(1.0, target * 1.1) - bassEnergyLevel) * 0.35
        }
    }

    private func applyRateAndPitch() {
        let rate = effectivePlaybackRate
        if isUsingWebKitFallback {
            webKitFallback.setRate(rate)
            updateNowPlayingPlaybackInfo()
            return
        }
        player.currentItem?.audioTimePitchAlgorithm = pitchShiftWithSpeed ? .varispeed : .spectral
        if isPlaying {
            player.rate = rate
        }
        updateNowPlayingPlaybackInfo()
    }

    // MARK: - Smart YouTube Music Radio Autoplay (Theme-Coherent Radio + Gated Familiarity)

    private func prefetchSmartRadioQueue(from track: Track) async {
        let generation = activeLoadGeneration
        do {
            let nextInfo = try await YTMusicClient.shared.fetchNextInfo(
                videoId: track.id,
                playlistId: track.playlistId,
                preferPopularFamiliarMix: false,
                session: authManager?.session
            )
            guard activeLoadGeneration == generation, currentTrack?.id == track.id else { return }

            let curated = SmartQueueCurator.curateNextTracks(
                context: SmartQueueCurator.Context(
                    seed: track,
                    radioCandidates: nextInfo.upNext,
                    ytMusicHistory: combinedYTMusicHistory,
                    likedTrackIDs: likedTrackIDs,
                    localRecent: recentlyPlayed,
                    recentlyPlayedSessionIDs: Set(playedSessionHistory),
                    localPlayCounts: localPlayCountMap
                ),
                limit: 20
            )
            let additions = curated.filter { candidate in
                !queue.contains(where: { $0.id == candidate.id })
            }
            if !additions.isEmpty {
                queue.append(contentsOf: additions)
            }
        } catch {
            // Best-effort smart radio prefetch
        }
    }

    private func loadAutoplayRadio(from track: Track) async {
        let generation = activeLoadGeneration
        do {
            // Always pass playlistId: nil so autoplay transitions into YT Music's pure RDAMVM AutoMix
            let nextInfo = try await YTMusicClient.shared.fetchNextInfo(
                videoId: track.id,
                playlistId: nil,
                preferPopularFamiliarMix: false,
                session: authManager?.session
            )
            guard activeLoadGeneration == generation, currentTrack?.id == track.id else { return }

            let curated = SmartQueueCurator.curateNextTracks(
                context: SmartQueueCurator.Context(
                    seed: track,
                    radioCandidates: nextInfo.upNext,
                    ytMusicHistory: combinedYTMusicHistory,
                    likedTrackIDs: likedTrackIDs,
                    localRecent: recentlyPlayed,
                    recentlyPlayedSessionIDs: Set(playedSessionHistory),
                    localPlayCounts: localPlayCountMap
                ),
                limit: 20
            )
            let additions = curated.filter { candidate in
                !queue.contains(where: { $0.id == candidate.id })
            }
            guard let firstNew = additions.first else {
                isPlaying = false
                updateNowPlayingPlaybackInfo()
                return
            }
            let startIdx = queue.count
            queue.append(contentsOf: additions)
            currentIndex = startIdx
            startLoadingTrack(firstNew, forceRefresh: false)
        } catch {
            if activeLoadGeneration == generation {
                isPlaying = false
            }
        }
    }

    // MARK: - System Audio, Uninterrupted Background Mix, Lock Screen & Dynamic Island Integration

    func configureAudioSession(force: Bool = false) {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = mixAudioInBackground
            ? [.mixWithOthers, .allowBluetoothA2DP, .allowAirPlay]
            : [.allowBluetoothA2DP, .allowAirPlay]

        let needsCategoryUpdate = force || !isAudioSessionConfigured || lastAppliedMixOption != mixAudioInBackground
        if needsCategoryUpdate {
            do {
                try session.setCategory(.playback, mode: .default, options: options)
                lastAppliedMixOption = mixAudioInBackground
                isAudioSessionConfigured = true
            } catch {
                #if DEBUG
                print("[Aurora AudioSession] setCategory error: \(error.localizedDescription)")
                #endif
            }
        }

        do {
            try session.setActive(true)
        } catch {
            #if DEBUG
            print("[Aurora AudioSession] setActive error: \(error.localizedDescription)")
            #endif
        }
    }

    func refreshForegroundAudioHealth() {
        if currentTrack != nil && isPlaying && !userRequestedPause {
            configureAudioSession(force: false)
        }
        if currentTrack != nil {
            updateNowPlayingPlaybackInfo()
        }
    }

    private func configureTimeObserver() {
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isUsingWebKitFallback, let currentItem = self.player.currentItem else { return }
                let sec = time.seconds
                if !self.isSeeking, sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                    self.checkSponsorBlockSkip(at: sec)
                }
                let itemDuration = currentItem.duration.seconds
                if itemDuration.isFinite && itemDuration > 0 {
                    let cleanDuration = self.sanitizedDuration(reported: itemDuration)
                    self.duration = cleanDuration
                    // Belt-and-suspenders guard: if an fMP4 container reported 2x duration, end right at 1.0x!
                    if !self.isSeeking,
                       let known = self.knownTrackDuration, known > 10, itemDuration > known * 1.18,
                       sec >= known - 0.20, !self.hasTriggeredCrossfadeEnd {
                        self.hasTriggeredCrossfadeEnd = true
                        self.player.pause()
                        self.handleTrackEnded()
                        return
                    }
                }

                // NEVER fight smoothPause / smoothResume / track-swap volume fades!
                if !self.isVolumeFading {
                    // Smooth Crossfade ramp near track end
                    if !self.isSeeking,
                       self.crossfadeSeconds >= 1.0,
                       self.duration > self.crossfadeSeconds + 8.0,
                       self.isPlaying,
                       self.repeatMode != .one {
                        let remaining = self.duration - sec
                        if remaining <= self.crossfadeSeconds && remaining > 0.25 {
                            let fade = max(0.05, min(1.0, Float(remaining / self.crossfadeSeconds)))
                            self.player.volume = fade
                        } else if remaining <= 0.25 && !self.hasTriggeredCrossfadeEnd {
                            self.hasTriggeredCrossfadeEnd = true
                            self.player.pause()
                            self.handleTrackEnded()
                            return
                        } else if sec < min(1.5, self.crossfadeSeconds * 0.4) {
                            let fadeIn = max(0.25, min(1.0, Float(sec / max(0.4, min(1.5, self.crossfadeSeconds * 0.4)))))
                            self.player.volume = fadeIn
                        } else if self.player.volume < 0.99 {
                            self.player.volume = 1.0
                        }
                    } else if self.player.volume < 0.99 {
                        self.player.volume = 1.0
                    }
                }

                let status = self.player.timeControlStatus
                self.isBuffering = (status == .waitingToPlayAtSpecifiedRate)
                if status == .playing {
                    if !self.userRequestedPause {
                        self.isPlaying = true
                    }
                    self.isBuffering = false
                    // Ramp remote forward buffer from 4.0s startup to 14.0s steady-state once playing
                    if !self.isPlayingOffline && currentItem.preferredForwardBufferDuration < 14.0 {
                        currentItem.preferredForwardBufferDuration = 14.0
                    }
                }
                let activelyPlaying = (status == .playing && !self.isSeeking && !self.isBuffering && !self.userRequestedPause)
                self.accumulateListeningProgress(isActivelyPlaying: activelyPlaying)
                self.updateBeatEnergyMeter(isActivelyPlaying: activelyPlaying)
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] avPlayer, _ in
            let status = avPlayer.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self, !self.isUsingWebKitFallback else { return }
                switch status {
                case .playing:
                    self.stallRecoveryTask?.cancel()
                    self.stallRecoveryTask = nil
                    self.isBuffering = false
                    if !self.userRequestedPause {
                        self.isPlaying = true
                    }
                    if !self.isPlayingOffline,
                       let liveItem = self.player.currentItem,
                       liveItem.preferredForwardBufferDuration < 14.0 {
                        liveItem.preferredForwardBufferDuration = 14.0
                    }
                case .waitingToPlayAtSpecifiedRate:
                    self.isBuffering = true
                    if !self.isPlayingOffline,
                       !self.userRequestedPause,
                       !self.pendingStartPaused,
                       !self.isSeeking,
                       !self.awaitingInitialSeekCompletion,
                       self.player.currentItem?.status == .readyToPlay,
                       let track = self.currentTrack {
                        let itemGen = self.activeItemGeneration
                        let stalledAtTime = self.player.currentTime().seconds
                        self.stallRecoveryTask?.cancel()
                        self.stallRecoveryTask = Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 6_000_000_000)
                            guard !Task.isCancelled, let self,
                                  self.activeItemGeneration == itemGen,
                                  !self.userRequestedPause,
                                  !self.pendingStartPaused,
                                  !self.isSeeking,
                                  !self.awaitingInitialSeekCompletion,
                                  !self.isUsingWebKitFallback,
                                  self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate else {
                                return
                            }
                            let nowTime = self.player.currentTime().seconds
                            let progressed = nowTime.isFinite && stalledAtTime.isFinite && abs(nowTime - stalledAtTime) > 0.25
                            if !progressed {
                                self.advanceToNextFallbackCandidate(track: track, itemGeneration: itemGen)
                            }
                        }
                    }
                case .paused:
                    self.stallRecoveryTask?.cancel()
                    self.stallRecoveryTask = nil
                    if self.player.currentItem?.status == .readyToPlay {
                        self.isBuffering = false
                    }
                @unknown default:
                    break
                }
                self.updateNowPlayingPlaybackInfo()
            }
        }
    }

    private func checkSponsorBlockSkip(at seconds: Double) {
        guard sponsorBlockEnabled, !sponsorSegments.isEmpty else { return }
        for seg in sponsorSegments {
            if seconds >= seg.startSeconds && seconds < seg.endSeconds - 0.5 && abs(lastSkippedSegmentEnd - seg.endSeconds) > 0.5 {
                lastSkippedSegmentEnd = seg.endSeconds
                seek(to: seg.endSeconds)
                sponsorBlockNotice = "Melewati segmen \(seg.category)"
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_600_000_000)
                    self?.sponsorBlockNotice = nil
                }
                break
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            guard let self, self.actionableTrackLock.withLock({ $0 }) else {
                return .noActionableNowPlayingItem
            }
            Task { @MainActor in
                if !self.isPlaying { self.smoothResume() }
            }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self, self.actionableTrackLock.withLock({ $0 }) else {
                return .noActionableNowPlayingItem
            }
            Task { @MainActor in
                if self.isPlaying { self.smoothPause() }
            }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, self.actionableTrackLock.withLock({ $0 }) else {
                return .noActionableNowPlayingItem
            }
            Task { @MainActor in self.togglePlayPause() }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self, self.actionableTrackLock.withLock({ $0 }) else {
                return .noActionableNowPlayingItem
            }
            Task { @MainActor in self.skipNext() }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self, self.actionableTrackLock.withLock({ $0 }) else {
                return .noActionableNowPlayingItem
            }
            Task { @MainActor in self.skipPrevious() }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, self.actionableTrackLock.withLock({ $0 }) else {
                return .noActionableNowPlayingItem
            }
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetTime = posEvent.positionTime
            Task { @MainActor in
                self.seek(to: targetTime)
            }
            return .success
        }
    }

    private func configureNotifications() {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            Task { @MainActor in
                guard let self, !self.isUsingWebKitFallback, item === self.player.currentItem else { return }
                self.handleTrackEnded()
            }
        }

        failedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            Task { @MainActor in
                guard let self, !self.isUsingWebKitFallback, item === self.player.currentItem, let track = self.currentTrack else { return }
                let itemGen = self.activeItemGeneration
                self.advanceToNextFallbackCandidate(track: track, itemGeneration: itemGen)
            }
        }

        stalledObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            Task { @MainActor in
                guard let self,
                      !self.isUsingWebKitFallback,
                      let item,
                      item === self.player.currentItem,
                      self.isPlaying,
                      !self.userRequestedPause else { return }
                // Never spam playImmediately when buffer is empty; let AVPlayer buffer naturally
                // (stallRecoveryTask handles >6s stalls cleanly).
                if item.isPlaybackLikelyToKeepUp || !item.isPlaybackBufferEmpty {
                    self.player.automaticallyWaitsToMinimizeStalling = true
                    self.player.rate = self.effectivePlaybackRate
                }
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let typeRaw = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
            let optionsRaw = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let systemShouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
            Task { @MainActor in
                guard let self else { return }
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.isPlaying && !self.userRequestedPause
                    self.cancelVolumeFade(restoreVolume: true)
                    self.stallRecoveryTask?.cancel()
                    self.lastPlaybackTickDate = nil
                    self.flushTrackedListeningSeconds(resetForNewPlay: false)
                    self.pauseActiveBackend()
                    self.isPlaying = false
                    self.updateNowPlayingPlaybackInfo()
                case .ended:
                    let allowResume = self.mixAudioInBackground ? true : systemShouldResume
                    let shouldAutoResume = self.wasPlayingBeforeInterruption && !self.userRequestedPause && allowResume
                    self.wasPlayingBeforeInterruption = false
                    guard shouldAutoResume, self.currentTrack != nil else { return }

                    let session = AVAudioSession.sharedInstance()
                    var activated = false
                    do {
                        try session.setActive(true)
                        activated = true
                    } catch {
                        // Retry once after 180ms while call/game audio hardware finishes releasing
                        try? await Task.sleep(nanoseconds: 180_000_000)
                        guard !Task.isCancelled, !self.userRequestedPause, self.currentTrack != nil else { return }
                        self.configureAudioSession(force: true)
                        activated = (try? session.setActive(true)) != nil
                    }
                    if activated && !self.userRequestedPause && self.currentTrack != nil {
                        self.smoothResume()
                    }
                @unknown default:
                    break
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let reasonRaw = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
                  reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                guard let self else { return }
                self.userRequestedPause = true
                self.wasPlayingBeforeInterruption = false
                self.cancelVolumeFade(restoreVolume: true)
                self.stallRecoveryTask?.cancel()
                self.lastPlaybackTickDate = nil
                self.flushTrackedListeningSeconds(resetForNewPlay: false)
                self.pauseActiveBackend()
                self.isPlaying = false
                self.updateNowPlayingPlaybackInfo()
            }
        }

        mediaServicesResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isAudioSessionConfigured = false
                self.configureAudioSession(force: true)
                if let track = self.currentTrack {
                    let resumePos = self.currentTime
                    let keepPaused = !self.isPlaying || self.userRequestedPause
                    self.startLoadingTrack(
                        track,
                        forceRefresh: false,
                        startPaused: keepPaused,
                        initialSeekSeconds: resumePos > 0.5 ? resumePos : nil,
                        fadeInOnReady: !keepPaused,
                        recordHistory: false
                    )
                }
            }
        }
    }

    private func handleTrackEnded() {
        if repeatMode == .one {
            flushTrackedListeningSeconds(resetForNewPlay: true)
            hasTriggeredCrossfadeEnd = false
            cancelVolumeFade(restoreVolume: true)
            seek(to: 0, forceResume: true)
        } else {
            flushTrackedListeningSeconds(resetForNewPlay: false)
            advanceToNextTrack(isAutoEnd: true)
        }
    }

    private func updateNowPlayingMetadata(track: Track, artworkImage: UIImage?) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: max(duration, track.durationSeconds),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(effectivePlaybackRate) : 0.0
        ]
        if let album = track.album {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if let artworkImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artworkImage.size) { _ in
                artworkImage
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func updateNowPlayingPlaybackInfo() {
        guard let track = currentTrack else { return }
        updateNowPlayingMetadata(track: track, artworkImage: artworkImageCache)
    }

    private func recordSessionPlay(_ trackID: String) {
        playedSessionHistory.removeAll { $0 == trackID }
        playedSessionHistory.append(trackID)
        if playedSessionHistory.count > 50 {
            playedSessionHistory.removeFirst(playedSessionHistory.count - 50)
        }
    }

    // MARK: - Local Recent History & Preview Mode

    func loadDemoPreviewStateIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--preview-demo") else { return }

        let demoTracks: [Track] = [
            Track(id: "5F28ye50-Kc", title: "Teh Hijau", artist: "Tulus", album: "Monokrom", durationSeconds: 213, thumbnailURL: URL(string: "https://i.ytimg.com/vi/5F28ye50-Kc/hqdefault.jpg"), playCountEstimate: 267_000_000),
            Track(id: "khnokW3Mw24", title: "Instant Crush (feat. Julian Casablancas)", artist: "Daft Punk", album: "Random Access Memories", durationSeconds: 337, thumbnailURL: URL(string: "https://i.ytimg.com/vi/khnokW3Mw24/hqdefault.jpg"), playCountEstimate: 720_000_000),
            Track(id: "4NRXx6U8ABQ", title: "Blinding Lights (Slowed)", artist: "The Weeknd", durationSeconds: 200, thumbnailURL: URL(string: "https://i.ytimg.com/vi/4NRXx6U8ABQ/hqdefault.jpg"), playCountEstimate: 940_000_000),
            Track(id: "DyDfgMOUjCI", title: "bad guy (Sped Up)", artist: "Billie Eilish", durationSeconds: 194, thumbnailURL: URL(string: "https://i.ytimg.com/vi/DyDfgMOUjCI/hqdefault.jpg"), playCountEstimate: 1_300_000_000),
            Track(id: "kJQP7kiw5Fk", title: "Despacito", artist: "Luis Fonsi", durationSeconds: 282, thumbnailURL: URL(string: "https://i.ytimg.com/vi/kJQP7kiw5Fk/hqdefault.jpg"), playCountEstimate: 8_400_000_000),
            Track(id: "eVTXPUF4Oz4", title: "In The End", artist: "Linkin Park", durationSeconds: 216, thumbnailURL: URL(string: "https://i.ytimg.com/vi/eVTXPUF4Oz4/hqdefault.jpg"), playCountEstimate: 1_800_000_000)
        ]
        recentlyPlayed = demoTracks
        currentTrack = demoTracks[0]
        dominantArtworkColor = AuralysTheme.accentCyan
        queue = demoTracks
        originalPlaylistOrder = demoTracks
        currentIndex = 0
        duration = 213
        currentTime = 72
        isPlaying = true
        isBuffering = false
        audioEnergyLevel = 0.58
        bassEnergyLevel = 0.62
        activeStreamBadge = "AAC 131K"
        likedTrackIDs.insert(demoTracks[0].id)
        currentLyrics = TrackLyrics(
            lines: [
                LyricLine(id: 0, timeSeconds: 58, text: "Seperti teh hijau di pagi hari"),
                LyricLine(id: 1, timeSeconds: 65, text: "Hangatnya menenangkan seluruh hati"),
                LyricLine(id: 2, timeSeconds: 72, text: "Langkah tenang di bawah cahaya fajar"),
                LyricLine(id: 3, timeSeconds: 79, text: "Semua nada mengalir tanpa jeda"),
                LyricLine(id: 4, timeSeconds: 86, text: "Aurora memutar musik bebas iklan")
            ],
            isSynced: true,
            source: "LRCLIB Synced"
        )
        if args.contains("--preview-player") || args.contains("--preview-lyrics") {
            isPlayerExpanded = true
        }
    }

    private func recordRecentlyPlayed(_ track: Track) {
        recentlyPlayed.removeAll { $0.id == track.id }
        recentlyPlayed.insert(track, at: 0)
        if recentlyPlayed.count > 35 {
            recentlyPlayed = Array(recentlyPlayed.prefix(35))
        }
        if let data = try? JSONEncoder().encode(recentlyPlayed) {
            UserDefaults.standard.set(data, forKey: "aurora_recent_tracks")
        }
    }

    private func loadRecentlyPlayed() {
        guard let data = UserDefaults.standard.data(forKey: "aurora_recent_tracks"),
              let decoded = try? JSONDecoder().decode([Track].self, from: data) else {
            return
        }
        recentlyPlayed = decoded
    }
}
