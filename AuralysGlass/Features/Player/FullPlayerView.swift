import SwiftUI

private enum PlayerCenterMode: String, CaseIterable, Identifiable {
    case cover = "Cover"
    case lyrics = "Lirik"
    case chords = "Chord"

    var id: String { rawValue }
}

struct FullPlayerView: View {
    @Environment(AudioPlayerEngine.self) private var player
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(OfflineDownloadManager.self) private var downloadManager
    @Environment(ListenTogetherManager.self) private var listenTogether
    @Environment(ListeningStatsManager.self) private var statsManager
    @Environment(\.dismiss) private var dismiss

    @State private var centerMode: PlayerCenterMode = ProcessInfo.processInfo.arguments.contains("--preview-lyrics") ? .lyrics : .cover
    @State private var showQueueSheet = false
    @State private var showAudioFXSheet = false
    @State private var showStoryCardSheet = false
    @State private var showListenTogetherSheet = false
    @State private var showAddToPlaylistSheet = false
    @State private var isDraggingScrubber = false
    @GestureState private var isScrubGestureActive = false
    @State private var dragProgress: Double = 0
    @State private var artworkDragOffsetX: CGFloat = 0
    @State private var heartBurstCounter: Int = 0
    @Namespace private var centerModeNS

    private var hasActiveModalSheet: Bool {
        showQueueSheet || showAudioFXSheet || showStoryCardSheet || showListenTogetherSheet || showAddToPlaylistSheet
    }

    private var displayedTime: Double {
        isDraggingScrubber ? dragProgress * max(player.duration, 1) : player.currentTime
    }

    private var progressRatio: Double {
        guard player.duration > 0 else { return 0 }
        return isDraggingScrubber ? dragProgress : min(max(player.currentTime / player.duration, 0), 1)
    }

    var body: some View {
        ZStack {
            AmbientMeshBackground(
                artworkURL: player.currentTrack?.highResArtworkURL,
                intensity: 1.0,
                isBreathing: player.isPlaying && !hasActiveModalSheet,
                beatEnergy: (player.isPlaying && !hasActiveModalSheet) ? player.audioEnergyLevel : 0
            )

            if let track = player.currentTrack {
                VStack(spacing: 0) {
                    topBar(track: track)

                    if let toast = player.shuffleToastMessage {
                        HStack(spacing: 6) {
                            Image(systemName: player.shuffleMode == .smart ? "sparkles" : "shuffle")
                                .font(.caption.weight(.bold))
                            Text(toast)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(player.shuffleMode == .smart ? .black : .white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            player.shuffleMode == .smart
                                ? AnyShapeStyle(LinearGradient(colors: [AuralysTheme.accentMint, AuralysTheme.accentCyan], startPoint: .leading, endPoint: .trailing))
                                : AnyShapeStyle(AuralysTheme.cardSurfaceElevated),
                            in: Capsule()
                        )
                        .shadow(color: (player.shuffleMode == .smart ? AuralysTheme.accentMint : .black).opacity(0.35), radius: 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .padding(.bottom, 6)
                    } else if let notice = player.sponsorBlockNotice {
                        Label(notice, systemImage: "forward.end.alt.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(AuralysTheme.accentMint, in: Capsule())
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .padding(.bottom, 6)
                    }

                    // Auvalys 3-Mode Fluid Pill Switcher: Cover | Lirik Per-Kata | Chord Gitar
                    HStack(spacing: 4) {
                        ForEach(PlayerCenterMode.allCases) { mode in
                            let active = centerMode == mode
                            Button {
                                Haptics.selection()
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                                    centerMode = mode
                                }
                            } label: {
                                Text(mode.rawValue)
                                    .font(.caption.weight(active ? .bold : .semibold))
                                    .foregroundStyle(active ? .black : .white.opacity(0.76))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background {
                                        if active {
                                            Capsule()
                                                .fill(Color.white)
                                                .matchedGeometryEffect(id: "centerModePill", in: centerModeNS)
                                        }
                                    }
                            }
                            .buttonStyle(TactileBounceButtonStyle(pressedScale: 0.93))
                        }
                    }
                    .padding(3)
                    .liquidGlass(.capsule, interactive: true)
                    .padding(.bottom, 6)

                    switch centerMode {
                    case .cover:
                        artworkHeroSection(track: track)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    case .lyrics:
                        SyncedLyricsView(onOpenStoryCard: {
                            showStoryCardSheet = true
                        })
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    case .chords:
                        GuitarChordsView(track: track)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }

                    Spacer(minLength: 8)

                    VStack(spacing: 16) {
                        trackMetaHeader(track: track)
                        liquidGlassScrubber
                        primaryTransportControls
                        bottomUtilityGlassBar(track: track)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "music.note")
                        .font(.largeTitle)
                        .foregroundStyle(AuralysTheme.textTertiary)
                    Text("Tidak ada lagu diputar")
                        .font(.headline)
                    Button("Tutup") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .animation(AuralysTheme.glassSpring, value: centerMode)
        .animation(AuralysTheme.glassSpring, value: player.sponsorBlockNotice)
        .animation(AuralysTheme.glassSpring, value: player.shuffleToastMessage)
        .sheet(isPresented: $showQueueSheet) {
            QueueSheetView()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showStoryCardSheet) {
            if let track = player.currentTrack {
                LyricStoryCardSheet(track: track, lyrics: player.currentLyrics)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showListenTogetherSheet) {
            ListenTogetherSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAddToPlaylistSheet) {
            if let track = player.currentTrack {
                AddToPlaylistSheet(track: track)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showAudioFXSheet) {
            NavigationStack {
                AudioFXControlView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Selesai") { showAudioFXSheet = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Top Bar

    private func topBar(track: Track) -> some View {
        HStack {
            Button {
                Haptics.light()
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .liquidGlass(.circle, interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tutup pemutar")

            Spacer()

            // Clean minimal playback context label (no vanity brand pill)
            VStack(spacing: 2) {
                HStack(spacing: 6) {
                    if player.isPlaying {
                        LiveAudioVisualizerBars(
                            isPlaying: true,
                            energy: player.audioEnergyLevel,
                            barCount: 3,
                            tint: player.isPlayingOffline ? AuralysTheme.accentMint : .white.opacity(0.80),
                            barWidth: 2.0,
                            maxHeight: 9
                        )
                    }
                    Text(player.activeQueueContextLabel)
                        .font(AuroraTypography.micro.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }
                if let album = track.album, !album.isEmpty {
                    Text(album)
                        .font(.system(size: 12, weight: .semibold, design: .default))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 200)

            Spacer()

            Menu {
                Button {
                    showAddToPlaylistSheet = true
                } label: {
                    Label("Tambahkan ke Playlist...", systemImage: "text.badge.plus")
                }

                Button {
                    showStoryCardSheet = true
                } label: {
                    Label("Buat Poster 3D", systemImage: "photo.on.rectangle.angled")
                }

                Button {
                    showListenTogetherSheet = true
                } label: {
                    Label(
                        listenTogether.isActive ? "Dengar Bersama (\(listenTogether.roomCode))" : "Dengar Bersama",
                        systemImage: "person.2.wave.2"
                    )
                }

                Button {
                    showAudioFXSheet = true
                } label: {
                    Label("Efek Suara & Tempo", systemImage: "slider.vertical.3")
                }

                Menu("Timer Tidur") {
                    Button("15 Menit") { player.setSleepTimer(minutes: 15) }
                    Button("30 Menit") { player.setSleepTimer(minutes: 30) }
                    Button("45 Menit") { player.setSleepTimer(minutes: 45) }
                    Button("60 Menit") { player.setSleepTimer(minutes: 60) }
                    if player.sleepTimerRemainingSeconds != nil {
                        Button("Matikan Timer", role: .destructive) {
                            player.setSleepTimer(minutes: nil)
                        }
                    }
                }

                if downloadManager.isDownloaded(track.id) {
                    Button(role: .destructive) {
                        Task { await downloadManager.delete(trackID: track.id) }
                    } label: {
                        Label("Hapus dari Offline", systemImage: "trash")
                    }
                } else {
                    Button {
                        Task {
                            await downloadManager.download(
                                track: track,
                                session: authManager.session,
                                quality: player.preferredQuality
                            )
                        }
                    } label: {
                        Label("Simpan Offline", systemImage: "arrow.down.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .liquidGlass(.circle, interactive: true)
            }
            .accessibilityLabel("Opsi pemutar")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    // MARK: - Interactive 3D Swipeable Artwork Hero (Swipe to Skip + Double-Tap to Like!)

    private func artworkHeroSection(track: Track) -> some View {
        GeometryReader { geo in
            let side = max(140, min(geo.size.width - 48, geo.size.height - 16, 356))
            let tiltAngle = Double(max(-16, min(16, artworkDragOffsetX / 16.0)))
            let dragScale: CGFloat = 1.0 - min(0.06, abs(artworkDragOffsetX) / 1400.0)

            VStack {
                Spacer(minLength: 0)
                ZStack {
                    // Subtle beat-reactive ambient halo behind album artwork
                    if player.isPlaying && player.audioEnergyLevel > 0.04 {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color.white.opacity(0.06 + player.audioEnergyLevel * 0.10))
                            .frame(width: side * (0.98 + CGFloat(player.audioEnergyLevel * 0.04)),
                                   height: side * (0.98 + CGFloat(player.audioEnergyLevel * 0.04)))
                            .blur(radius: 26 + CGFloat(player.audioEnergyLevel * 14))
                            .animation(.easeOut(duration: 0.12), value: player.audioEnergyLevel)
                            .allowsHitTesting(false)
                    }

                    CachedArtworkView(url: track.highResArtworkURL, cornerRadius: 24, maxPixelSize: 800)
                        .frame(width: side, height: side)
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                        )
                        .scaleEffect((player.isPlaying ? 1.0 : 0.89) * dragScale)
                        .offset(x: artworkDragOffsetX)
                        .rotation3DEffect(.degrees(tiltAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                        .shadow(color: .black.opacity(player.isPlaying ? 0.54 : 0.28), radius: player.isPlaying ? 32 : 16, y: 14)
                        .animation(AuralysTheme.artworkSpring, value: player.isPlaying)
                        .onTapGesture(count: 2) {
                            Haptics.medium()
                            heartBurstCounter += 1
                            if !player.isLiked(track.id) {
                                Task { await player.toggleLike(for: track) }
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 18)
                                .onChanged { value in
                                    if abs(value.translation.width) > abs(value.translation.height) {
                                        artworkDragOffsetX = value.translation.width * 0.65
                                    } else if artworkDragOffsetX != 0 {
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                            artworkDragOffsetX = 0
                                        }
                                    }
                                }
                                .onEnded { value in
                                    let dx = value.translation.width
                                    if dx < -76 {
                                        Haptics.medium()
                                        player.skipNext()
                                    } else if dx > 76 {
                                        Haptics.medium()
                                        player.skipPrevious()
                                    }
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                                        artworkDragOffsetX = 0
                                    }
                                }
                        )

                    DoubleTapHeartBurst(triggerCount: heartBurstCounter)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Title (Marquee), Artist & Like Button

    private func trackMetaHeader(track: Track) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                MarqueeText(
                    text: track.title,
                    font: .system(size: 22, weight: .bold, design: .default),
                    color: .white
                )
                .frame(height: 28)

                Text(track.artist)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(AuralysTheme.textSecondary)
                    .lineLimit(1)

                if let error = player.playbackError {
                    Button {
                        Haptics.medium()
                        player.retryCurrentTrack()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2.weight(.bold))
                            Text("\(error) • Ketuk untuk coba lagi")
                                .font(.caption)
                                .lineLimit(2)
                        }
                        .foregroundStyle(AuralysTheme.accentRose)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 8)

            Button {
                Haptics.medium()
                Task { await player.toggleLike(for: track) }
            } label: {
                Image(systemName: player.isLiked(track.id) ? "heart.fill" : "heart")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(player.isLiked(track.id) ? AuralysTheme.accentRose : .white)
                    .symbolEffect(.bounce, value: player.isLiked(track.id))
                    .frame(width: 46, height: 46)
                    .liquidGlass(.circle, interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isLiked(track.id) ? "Batal sukai lagu" : "Sukai lagu di YouTube Music")
        }
    }

    // MARK: - Interactive Living Glass Scrubber (Zero-Stall Seek + Floating Time Bubble!)

    private var liquidGlassScrubber: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let barHeight: CGFloat = isDraggingScrubber ? 10 : 5.5
                let knobSize: CGFloat = isDraggingScrubber ? 18 : 0.01
                let activeWidth = max(barHeight, geo.size.width * progressRatio)
                let bubbleX = min(max(activeWidth, 28), max(28, geo.size.width - 28))

                ZStack(alignment: .leading) {
                    // Floating Glass Time Bubble right above finger while dragging
                    if isDraggingScrubber {
                        Text(formatTime(displayedTime))
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .liquidGlass(.capsule)
                            .position(x: bubbleX, y: -14)
                            .transition(.scale(scale: 0.7).combined(with: .opacity))
                    }

                    Capsule()
                        .fill(Color.white.opacity(0.20))
                        .frame(height: barHeight)

                    Capsule()
                        .fill(Color.white)
                        .frame(width: activeWidth, height: barHeight)

                    Circle()
                        .fill(Color.white)
                        .frame(width: knobSize, height: knobSize)
                        .shadow(color: Color.black.opacity(0.45), radius: 5, y: 2)
                        .offset(x: min(max(0, activeWidth - knobSize * 0.5), max(0, geo.size.width - knobSize)))
                        .opacity(isDraggingScrubber ? 1 : 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isScrubGestureActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            guard player.duration > 0 else { return }
                            if !isDraggingScrubber {
                                Haptics.light()
                                isDraggingScrubber = true
                            }
                            let ratio = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            dragProgress = ratio
                        }
                        .onEnded { value in
                            guard player.duration > 0 else {
                                isDraggingScrubber = false
                                return
                            }
                            let ratio = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            dragProgress = ratio
                            isDraggingScrubber = false
                            Haptics.selection()
                            player.seek(to: ratio * player.duration)
                        }
                )
                .onChange(of: isScrubGestureActive) { _, active in
                    if !active && isDraggingScrubber {
                        isDraggingScrubber = false
                    }
                }
            }
            .frame(height: 28)
            .animation(.spring(response: 0.22, dampingFraction: 0.76), value: isDraggingScrubber)

            HStack {
                Text(formatTime(displayedTime))
                Spacer()
                if let sleep = player.sleepTimerRemainingSeconds {
                    Label(formatTime(Double(sleep)), systemImage: "moon.zzz.fill")
                        .foregroundStyle(AuralysTheme.accentCyan)
                    Spacer()
                }
                Text("-\(formatTime(max(player.duration - displayedTime, 0)))")
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(AuralysTheme.textSecondary)
        }
    }

    // MARK: - Primary Transport Controls (Spotify 3-Mode Smart Shuffle + Living Elastic Bounce!)

    private var primaryTransportControls: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.selection()
                player.cycleShuffleMode()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(
                            player.shuffleMode == .smart
                                ? AuralysTheme.accentMint
                                : (player.shuffleMode == .standard ? AuralysTheme.accentCyan : AuralysTheme.textSecondary)
                        )
                        .symbolEffect(.bounce, value: player.shuffleMode)

                    Capsule()
                        .fill(player.shuffleMode == .smart ? AuralysTheme.accentMint : AuralysTheme.accentCyan)
                        .frame(width: player.shuffleMode == .smart ? 10 : 4, height: 4)
                        .opacity(player.shuffleMode == .off ? 0 : 1)
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(TactileBounceButtonStyle())
            .accessibilityLabel(player.shuffleMode.title)

            Spacer()

            Button {
                Haptics.light()
                player.skipPrevious()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(TactileBounceButtonStyle())
            .accessibilityLabel("Lagu sebelumnya")

            Spacer()

            Button {
                Haptics.medium()
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 72, height: 72)

                    if player.isBuffering {
                        ProgressView()
                            .tint(.black)
                            .scaleEffect(1.1)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.black)
                            .offset(x: player.isPlaying ? 0 : 2)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .shadow(color: .black.opacity(0.38), radius: 14, y: 6)
            }
            .buttonStyle(TactileBounceButtonStyle(pressedScale: 0.89))
            .accessibilityLabel(player.isPlaying ? "Jeda" : "Putar")

            Spacer()

            Button {
                Haptics.light()
                player.skipNext()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(TactileBounceButtonStyle())
            .accessibilityLabel("Lagu berikutnya")

            Spacer()

            Button {
                Haptics.selection()
                player.cycleRepeatMode()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: player.repeatMode.iconName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(player.repeatMode != .off ? AuralysTheme.accentCyan : AuralysTheme.textSecondary)
                        .symbolEffect(.bounce, value: player.repeatMode)
                    Circle()
                        .fill(AuralysTheme.accentCyan)
                        .frame(width: 4, height: 4)
                        .opacity(player.repeatMode == .off ? 0 : 1)
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(TactileBounceButtonStyle())
            .accessibilityLabel("Mode ulangi")
        }
    }

    // MARK: - Bottom Liquid Glass Utility Pill

    private func bottomUtilityGlassBar(track: Track) -> some View {
        AdaptiveGlassContainer(spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    Haptics.selection()
                    withAnimation(AuralysTheme.glassSpring) {
                        centerMode = (centerMode == .lyrics) ? .cover : .lyrics
                    }
                } label: {
                    Image(systemName: centerMode == .lyrics ? "quote.bubble.fill" : "quote.bubble")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(centerMode == .lyrics ? AuralysTheme.accentCyan : .white.opacity(0.88))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
            .buttonStyle(TactileBounceButtonStyle())
            .accessibilityLabel("Lirik")

                Button {
                    Haptics.light()
                    showStoryCardSheet = true
                } label: {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 17.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(TactileBounceButtonStyle())
                .accessibilityLabel("Poster 3D")

                Button {
                    Haptics.light()
                    showListenTogetherSheet = true
                } label: {
                    Image(systemName: listenTogether.isActive ? "person.2.wave.2.fill" : "person.2.wave.2")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(listenTogether.isActive ? AuralysTheme.accentMint : .white.opacity(0.88))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(TactileBounceButtonStyle())
                .accessibilityLabel("Dengar Bersama")

                Button {
                    Haptics.light()
                    showAudioFXSheet = true
                } label: {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle((player.playbackRate != 1.0 || player.eqPreset != .flat || player.spatial8DEnabled || player.reverbWet > 0.01 || player.toneFilterMode != .off) ? AuralysTheme.accentCyan : .white.opacity(0.88))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(TactileBounceButtonStyle())
                .accessibilityLabel("Efek Suara")

                Button {
                    Haptics.light()
                    Task {
                        if downloadManager.isDownloaded(track.id) {
                            await downloadManager.delete(trackID: track.id)
                        } else {
                            await downloadManager.download(
                                track: track,
                                session: authManager.session,
                                quality: player.preferredQuality
                            )
                        }
                    }
                } label: {
                    Group {
                        if downloadManager.isDownloading(track.id) {
                            ProgressView()
                                .tint(AuralysTheme.accentCyan)
                                .scaleEffect(0.85)
                        } else {
                            Image(systemName: downloadManager.isDownloaded(track.id) ? "arrow.down.circle.fill" : "arrow.down.circle")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(downloadManager.isDownloaded(track.id) ? AuralysTheme.accentMint : .white.opacity(0.88))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                }
                .buttonStyle(TactileBounceButtonStyle())
                .accessibilityLabel("Simpan Offline")

                Button {
                    Haptics.light()
                    showQueueSheet = true
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(TactileBounceButtonStyle())
                .accessibilityLabel("Antrean")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .liquidGlass(.capsule, interactive: true)
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
