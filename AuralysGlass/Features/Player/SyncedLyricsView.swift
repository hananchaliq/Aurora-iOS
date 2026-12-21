import SwiftUI

/// Apple Music-grade Synced Karaoke Lyrics (Aurora v1.6.0):
/// - Zero layout reflow jitter: consistent `22pt .bold` metrics with GPU `scaleEffect(1.0 / 0.90)` emphasis
/// - Respects Enhanced LRC (`<mm:ss.xx>`) word cues when present, with vocal-paced CJK-safe fallback fill
/// - Sleek inline timing calibration (`-0.2s` / `0.0s` tap-to-reset / `+0.2s`) persisted per user
/// - Smooth spring auto-scroll (`0.42 / 0.86`) to upper-third (`y: 0.35`) + delayed initial mid-song snap
struct SyncedLyricsView: View {
    let onOpenStoryCard: () -> Void

    @Environment(AudioPlayerEngine.self) private var player

    @State private var translationLanguage: LyricsTranslationLanguage = .off
    @State private var translations: [Int: String] = [:]
    @State private var isTranslating = false
    @State private var userScrollPaused = false
    @State private var resumeScrollTask: Task<Void, Never>?
    @State private var initialSnapTask: Task<Void, Never>?

    private static let scrollAnchor = UnitPoint(x: 0.5, y: 0.35)
    private static let scrollSpring = Animation.spring(response: 0.42, dampingFraction: 0.86)

    private var currentSyncedTime: Double {
        let rateLead = 0.15 * Double(max(0.5, player.playbackRate))
        return player.currentTime + rateLead + player.lyricsTimingOffsetSeconds
    }

    private var activeLineIndex: Int? {
        guard let lyrics = player.currentLyrics, lyrics.isSynced else { return nil }
        let now = currentSyncedTime
        var matchedIdx: Int?
        for (idx, line) in lyrics.lines.enumerated() {
            if let t = line.timeSeconds, t <= now {
                matchedIdx = idx
            } else {
                break
            }
        }
        return matchedIdx
    }

    private var activeLineID: Int? {
        guard let idx = activeLineIndex,
              let lines = player.currentLyrics?.lines,
              lines.indices.contains(idx) else { return nil }
        return lines[idx].id
    }

    var body: some View {
        Group {
            if player.isLoadingLyrics {
                VStack(spacing: 14) {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.1)
                    Text("Mencari lirik lagu...")
                        .font(AuroraTypography.subhead)
                        .foregroundStyle(AuralysTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let lyrics = player.currentLyrics, !lyrics.lines.isEmpty {
                VStack(spacing: 0) {
                    lyricsToolbar(lyrics: lyrics)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 6)

                    if lyrics.isSynced {
                        syncedLyricsScroller(lyrics: lyrics)
                    } else {
                        plainLyricsScroller(lyrics: lyrics)
                    }
                }
                .task(id: "\(player.currentTrack?.id ?? "")_\(translationLanguage.rawValue)") {
                    await refreshTranslations(lyrics: lyrics)
                }
                .onDisappear {
                    resumeScrollTask?.cancel()
                    resumeScrollTask = nil
                    initialSnapTask?.cancel()
                    initialSnapTask = nil
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 38, weight: .light))
                        .foregroundStyle(AuralysTheme.textTertiary)
                    Text("Lirik belum tersedia")
                        .font(AuroraTypography.cardTitle)
                        .foregroundStyle(AuralysTheme.textPrimary)
                    Text("Lirik untuk lagu ini belum ditemukan atau lagu bersifat instrumental.")
                        .font(AuroraTypography.subhead)
                        .foregroundStyle(AuralysTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func syncedLyricsScroller(lyrics: TrackLyrics) -> some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { idx, line in
                            let isActive = idx == activeLineIndex
                            let isPast = activeLineIndex.map { idx < $0 } ?? false
                            let nextLineTime = (idx + 1 < lyrics.lines.count) ? lyrics.lines[idx + 1].timeSeconds : nil

                            Button {
                                if let seekTime = line.timeSeconds {
                                    Haptics.light()
                                    resumeScrollTask?.cancel()
                                    userScrollPaused = false
                                    let adjustedSeek = max(0, seekTime - player.lyricsTimingOffsetSeconds)
                                    player.seek(to: adjustedSeek, forceResume: true)
                                    withAnimation(Self.scrollSpring) {
                                        proxy.scrollTo(line.id, anchor: Self.scrollAnchor)
                                    }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    if isActive {
                                        wordByWordKaraokeText(
                                            line: line,
                                            lineStart: line.timeSeconds ?? 0,
                                            lineEnd: nextLineTime ?? ((line.timeSeconds ?? 0) + 4.2)
                                        )
                                    } else {
                                        Text(line.text)
                                            .font(.system(size: 22, weight: .bold, design: .default))
                                            .tracking(-0.35)
                                            .foregroundStyle(
                                                isPast ? Color.white.opacity(0.30) : Color.white.opacity(0.48)
                                            )
                                    }

                                    if translationLanguage != .off,
                                       let translated = translations[line.id] {
                                        Text(translated)
                                            .font(.system(size: 14.5, weight: .medium, design: .default))
                                            .foregroundStyle(
                                                isActive
                                                    ? AuralysTheme.accentCyan.opacity(0.95)
                                                    : Color.white.opacity(0.38)
                                            )
                                            .transition(.opacity)
                                    }
                                }
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .scaleEffect(isActive ? 1.0 : 0.90, anchor: .leading)
                                .blur(radius: (!isActive && !isPast) ? 0.35 : 0)
                                .animation(AuralysTheme.lyricSpring, value: activeLineID)
                            }
                            .buttonStyle(.plain)
                            .id(line.id)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 36)
                    .padding(.bottom, 96)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8).onChanged { _ in
                        pauseAutoScrollTemporarily()
                    }
                )
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.07),
                            .init(color: .black, location: 0.88),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .onAppear {
                    if let id = activeLineID {
                        proxy.scrollTo(id, anchor: Self.scrollAnchor)
                        // Delayed second snap after LazyVStack finishes initial layout when opening mid-song
                        initialSnapTask?.cancel()
                        initialSnapTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 85_000_000)
                            guard !Task.isCancelled else { return }
                            if !userScrollPaused, let currentID = activeLineID {
                                proxy.scrollTo(currentID, anchor: Self.scrollAnchor)
                            }
                        }
                    }
                }
                .onChange(of: activeLineID) { _, newID in
                    guard let newID, !userScrollPaused else { return }
                    withAnimation(Self.scrollSpring) {
                        proxy.scrollTo(newID, anchor: Self.scrollAnchor)
                    }
                }
                .onChange(of: player.currentTrack?.id) { _, _ in
                    userScrollPaused = false
                    resumeScrollTask?.cancel()
                    initialSnapTask?.cancel()
                }

                if userScrollPaused, let id = activeLineID {
                    Button {
                        Haptics.light()
                        userScrollPaused = false
                        resumeScrollTask?.cancel()
                        withAnimation(Self.scrollSpring) {
                            proxy.scrollTo(id, anchor: Self.scrollAnchor)
                        }
                    } label: {
                        Text("Ikuti lirik")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.white, in: Capsule())
                            .shadow(color: .black.opacity(0.42), radius: 10, y: 4)
                    }
                    .buttonStyle(TactileBounceButtonStyle())
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
    }

    @ViewBuilder
    private func plainLyricsScroller(lyrics: TrackLyrics) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(lyrics.lines) { line in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(line.text)
                            .font(.system(size: 20, weight: .semibold, design: .default))
                            .tracking(-0.25)
                            .foregroundStyle(.white.opacity(0.88))

                        if translationLanguage != .off,
                           let translated = translations[line.id] {
                            Text(translated)
                                .font(.system(size: 14, weight: .medium, design: .default))
                                .foregroundStyle(AuralysTheme.accentCyan.opacity(0.88))
                                .transition(.opacity)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Text("Lirik teks tanpa sinkronisasi waktu • Sumber: \(lyrics.source)")
                    .font(AuroraTypography.micro)
                    .foregroundStyle(AuralysTheme.textTertiary)
                    .padding(.top, 12)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
        }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: 0.06),
                    .init(color: .black, location: 0.90),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func pauseAutoScrollTemporarily() {
        userScrollPaused = true
        resumeScrollTask?.cancel()
        resumeScrollTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled {
                userScrollPaused = false
            }
        }
    }

    // MARK: - Vocal-Paced ELRC / Word-by-Word / CJK-Safe Karaoke Highlight

    private func wordByWordKaraokeText(line: LyricLine, lineStart: Double, lineEnd: Double) -> Text {
        let baseFont = Font.system(size: 22, weight: .bold, design: .default)

        // 1) Enhanced LRC word-level cues when available
        if let cues = line.wordCues, cues.count > 1 {
            let now = currentSyncedTime
            var combined = Text("")
            for (idx, cue) in cues.enumerated() {
                let nextCueTime = (idx + 1 < cues.count) ? cues[idx + 1].timeSeconds : lineEnd
                let cueDur = max(0.18, nextCueTime - cue.timeSeconds)
                let color: Color
                if now >= cue.timeSeconds + cueDur * 0.45 {
                    color = .white
                } else if now >= cue.timeSeconds {
                    let frac = min(1.0, max(0.0, (now - cue.timeSeconds) / (cueDur * 0.45)))
                    color = Color.white.opacity(0.42 + 0.58 * frac)
                } else {
                    color = Color.white.opacity(0.36)
                }
                combined = combined + Text(cue.text)
                    .font(baseFont)
                    .tracking(-0.35)
                    .foregroundColor(color)
            }
            return combined
        }

        // 2) Vocal-paced char-weighted karaoke fill (supports both space-delimited & CJK lyrics!)
        let text = line.text
        let rawWords = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let tokens: [String]
        let joinWithSpace: Bool
        if rawWords.count > 1 {
            tokens = rawWords
            joinWithSpace = true
        } else if text.count > 1 {
            tokens = text.map(String.init)
            joinWithSpace = false
        } else {
            return Text(text)
                .font(baseFont)
                .tracking(-0.35)
                .foregroundColor(.white)
        }

        let lineSpan = max(0.8, lineEnd - lineStart)
        let estimatedVocalSpan = max(1.4, Double(text.count) * 0.085)
        let vocalSpan = min(lineSpan, min(5.5, estimatedVocalSpan))
        let elapsed = max(0.0, currentSyncedTime - lineStart)
        let progress = min(1.0, elapsed / max(0.5, vocalSpan))

        let separatorWeight = joinWithSpace ? 1 : 0
        let totalWeight = max(1, tokens.reduce(0) { $0 + max(1, $1.count) + separatorWeight })

        var offset = 0
        var combined = Text("")
        for (idx, token) in tokens.enumerated() {
            let weight = max(1, token.count)
            let startFrac = Double(offset) / Double(totalWeight)
            let endFrac = Double(offset + weight) / Double(totalWeight)
            offset += weight + separatorWeight

            let alpha: Double
            if progress >= endFrac {
                alpha = 1.0
            } else if progress <= startFrac {
                alpha = 0.36
            } else {
                let local = (progress - startFrac) / max(0.001, endFrac - startFrac)
                alpha = 0.36 + 0.64 * local
            }

            let suffix = (joinWithSpace && idx < tokens.count - 1) ? " " : ""
            combined = combined + Text(token + suffix)
                .font(baseFont)
                .tracking(-0.35)
                .foregroundColor(Color.white.opacity(alpha))
        }
        return combined
    }

    // MARK: - Toolbar (Compact Timing Calibration + Translate + Poster)

    private var formattedTimingOffset: String {
        let val = player.lyricsTimingOffsetSeconds
        if abs(val) < 0.05 { return "0.0s" }
        return String(format: "%+.1fs", val)
    }

    private func adjustTimingOffset(by delta: Double) {
        Haptics.selection()
        let next = ((player.lyricsTimingOffsetSeconds + delta) * 10).rounded() / 10
        player.lyricsTimingOffsetSeconds = max(-2.5, min(2.5, next))
    }

    private func lyricsToolbar(lyrics: TrackLyrics) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if lyrics.isSynced {
                    // Sleek compact timing calibration control (-0.2s / 0.0s tap-to-reset / +0.2s)
                    HStack(spacing: 2) {
                        Button {
                            adjustTimingOffset(by: -0.2)
                        } label: {
                            Text("-0.2s")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.white.opacity(0.86))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Mundurkan sinkronisasi lirik 0.2 detik")

                        Button {
                            Haptics.light()
                            player.lyricsTimingOffsetSeconds = 0.0
                        } label: {
                            Text(formattedTimingOffset)
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(abs(player.lyricsTimingOffsetSeconds) >= 0.05 ? AuralysTheme.accentCyan : .white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Reset offset sinkronisasi lirik")

                        Button {
                            adjustTimingOffset(by: 0.2)
                        } label: {
                            Text("+0.2s")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.white.opacity(0.86))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Majukan sinkronisasi lirik 0.2 detik")
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .liquidGlass(.capsule)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "text.quote")
                            .font(.caption2.weight(.semibold))
                        Text(lyrics.source)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .liquidGlass(.capsule)
                }

                Button {
                    Haptics.selection()
                    let all = LyricsTranslationLanguage.allCases
                    if let idx = all.firstIndex(of: translationLanguage) {
                        translationLanguage = all[(idx + 1) % all.count]
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isTranslating {
                            ProgressView()
                                .scaleEffect(0.62)
                                .tint(.white)
                        } else {
                            Image(systemName: "translate")
                                .font(.caption2.weight(.bold))
                        }
                        Text(translationLanguage == .off ? "Terjemahkan" : "Terjemahan: \(translationLanguage.rawValue)")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(translationLanguage == .off ? .white : .black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        translationLanguage == .off ? Color.white.opacity(0.12) : Color.white,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.medium()
                    onOpenStoryCard()
                } label: {
                    Label("Poster 3D", systemImage: "square.and.arrow.up")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .liquidGlass(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func refreshTranslations(lyrics: TrackLyrics) async {
        translations = [:]
        guard translationLanguage != .off, let trackID = player.currentTrack?.id else {
            return
        }
        isTranslating = true
        defer { isTranslating = false }
        let fetched = await LyricsTranslationService.shared.translate(
            trackID: trackID,
            lines: lyrics.lines,
            targetLanguage: translationLanguage
        )
        if !Task.isCancelled && player.currentTrack?.id == trackID {
            translations = fetched
        }
    }
}
