import AVKit
import SwiftUI

/// Smooth TikTok-style multi-layer animated streak flame rendered in SwiftUI `TimelineView` + `Canvas`:
/// - Outer crimson-orange tongue swaying organically
/// - Middle amber-gold inner flame flickering out-of-phase
/// - Bright white-gold core + drifting rising ember sparks
struct TikTokStreakFlameView: View {
    let isActive: Bool
    let isLitToday: Bool

    private let isStaticPreview = ProcessInfo.processInfo.arguments.contains("--preview-demo")

    var body: some View {
        if isActive && !isStaticPreview {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                flameCanvas(time: t)
            }
        } else {
            flameCanvas(time: 0.42)
        }
    }

    private func flameCanvas(time t: Double) -> some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let cx = w * 0.5
            let baseY = h * 0.86

            if !isActive {
                // Dormant matte flame when streak == 0
                let dormantOuter = flameTeardropPath(
                    cx: cx,
                    baseY: baseY,
                    width: w * 0.52,
                    height: h * 0.62,
                    tipSwayX: 0,
                    midSwayX: 0
                )
                context.fill(
                    dormantOuter,
                    with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0.14)]),
                        startPoint: CGPoint(x: cx, y: baseY - h * 0.62),
                        endPoint: CGPoint(x: cx, y: baseY)
                    )
                )
                let dormantCore = flameTeardropPath(
                    cx: cx,
                    baseY: baseY - h * 0.05,
                    width: w * 0.24,
                    height: h * 0.28,
                    tipSwayX: 0,
                    midSwayX: 0
                )
                context.fill(dormantCore, with: .color(Color.white.opacity(0.16)))
                return
            }

            let vigor: Double = isLitToday ? 1.0 : 0.62
            let pulse = 0.5 + 0.5 * sin(t * 4.6)

            // 0. Pulsing radial ember halo
            let haloRadius = w * CGFloat(0.46 + 0.07 * pulse * vigor)
            let haloRect = CGRect(
                x: cx - haloRadius,
                y: h * 0.56 - haloRadius,
                width: haloRadius * 2,
                height: haloRadius * 2
            )
            context.fill(
                Path(ellipseIn: haloRect),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.38, blue: 0.12).opacity(0.42 * vigor),
                        Color(red: 1.0, green: 0.55, blue: 0.10).opacity(0.14 * vigor),
                        .clear
                    ]),
                    center: CGPoint(x: cx, y: h * 0.56),
                    startRadius: 2,
                    endRadius: haloRadius
                )
            )

            // 1. Outer Crimson-Orange Flame Tongue
            let outerSway = CGFloat(sin(t * 5.2) * 2.6 + sin(t * 8.4) * 1.1) * CGFloat(vigor)
            let outerStretch = CGFloat(1.0 + 0.06 * sin(t * 6.4) * vigor)
            let outerH = h * 0.66 * outerStretch
            let outerW = w * 0.56 * CGFloat(1.0 - 0.03 * sin(t * 6.4) * vigor)
            let outerPath = flameTeardropPath(
                cx: cx,
                baseY: baseY,
                width: outerW,
                height: outerH,
                tipSwayX: outerSway,
                midSwayX: -outerSway * 0.35
            )
            context.fill(
                outerPath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.22, blue: 0.16),
                        Color(red: 1.0, green: 0.45, blue: 0.12),
                        Color(red: 0.96, green: 0.26, blue: 0.10)
                    ]),
                    startPoint: CGPoint(x: cx, y: baseY - outerH),
                    endPoint: CGPoint(x: cx, y: baseY)
                )
            )

            // 2. Middle Amber Flame
            let midSway = CGFloat(sin(t * 6.8 + 0.9) * 2.1 + cos(t * 10.2) * 0.7) * CGFloat(vigor)
            let midStretch = CGFloat(1.0 + 0.07 * sin(t * 7.8 + 0.7) * vigor)
            let midH = h * 0.48 * midStretch
            let midW = w * 0.39
            let midPath = flameTeardropPath(
                cx: cx + midSway * 0.16,
                baseY: baseY - h * 0.03,
                width: midW,
                height: midH,
                tipSwayX: midSway,
                midSwayX: -midSway * 0.25
            )
            context.fill(
                midPath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.86, blue: 0.22),
                        Color(red: 1.0, green: 0.62, blue: 0.12)
                    ]),
                    startPoint: CGPoint(x: cx, y: baseY - midH),
                    endPoint: CGPoint(x: cx, y: baseY)
                )
            )

            // 3. Bright White-Gold Core
            let coreSway = CGFloat(sin(t * 9.2 + 1.8) * 1.2) * CGFloat(vigor)
            let coreH = h * 0.27 * CGFloat(1.0 + 0.06 * cos(t * 8.6) * vigor)
            let coreW = w * 0.22
            let corePath = flameTeardropPath(
                cx: cx + coreSway * 0.15,
                baseY: baseY - h * 0.055,
                width: coreW,
                height: coreH,
                tipSwayX: coreSway,
                midSwayX: 0
            )
            context.fill(
                corePath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color.white,
                        Color(red: 1.0, green: 0.96, blue: 0.72)
                    ]),
                    startPoint: CGPoint(x: cx, y: baseY - coreH),
                    endPoint: CGPoint(x: cx, y: baseY - h * 0.05)
                )
            )

            // 4. Drifting Ember Sparks rising gently above flame tip
            if isLitToday {
                let seeds: [(speed: Double, phase: Double, xBias: CGFloat, radius: CGFloat)] = [
                    (0.72, 0.00, -0.14, 1.8),
                    (0.90, 0.34, 0.16, 1.5),
                    (0.64, 0.68, -0.04, 1.3),
                    (0.82, 0.51, 0.09, 1.4)
                ]
                for spark in seeds {
                    let frac = (t * spark.speed + spark.phase).truncatingRemainder(dividingBy: 1.0)
                    let progress = frac < 0 ? frac + 1.0 : frac
                    let sx = cx + w * spark.xBias + CGFloat(sin(progress * 6.2 + spark.phase * 9.0) * 3.2)
                    let sy = (baseY - h * 0.42) - CGFloat(progress) * (h * 0.38)
                    let alpha = sin(progress * Double.pi) * 0.92
                    let r = spark.radius * CGFloat(1.0 - progress * 0.45)
                    let dotRect = CGRect(x: sx - r, y: sy - r, width: r * 2, height: r * 2)
                    context.fill(
                        Path(ellipseIn: dotRect),
                        with: .color(Color(red: 1.0, green: 0.84, blue: 0.32).opacity(alpha))
                    )
                }
            }
        }
    }

    private func flameTeardropPath(
        cx: CGFloat,
        baseY: CGFloat,
        width: CGFloat,
        height: CGFloat,
        tipSwayX: CGFloat,
        midSwayX: CGFloat
    ) -> Path {
        let hw = width * 0.5
        let tip = CGPoint(x: cx + tipSwayX, y: baseY - height)
        let bottom = CGPoint(x: cx, y: baseY)
        var p = Path()
        p.move(to: bottom)
        // Left belly sweeping gracefully up to flame tip
        p.addCurve(
            to: tip,
            control1: CGPoint(x: cx - hw * 1.15, y: baseY - height * 0.14),
            control2: CGPoint(x: cx - hw * 0.82 + midSwayX, y: baseY - height * 0.66)
        )
        // Right belly sweeping back down to rounded base
        p.addCurve(
            to: bottom,
            control1: CGPoint(x: cx + hw * 0.88 + midSwayX * 0.6, y: baseY - height * 0.62),
            control2: CGPoint(x: cx + hw * 1.15, y: baseY - height * 0.14)
        )
        p.closeSubpath()
        return p
    }
}

struct StreakBannerCard: View {
    let streakDays: Int
    let listenedToday: Bool

    var body: some View {
        let safeDays = max(streakDays, 0)
        let isLit = safeDays > 0 && listenedToday

        HStack(spacing: 14) {
            TikTokStreakFlameView(isActive: safeDays > 0, isLitToday: isLit)
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(safeDays)")
                        .font(.system(size: 20, weight: .bold, design: .default))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("hari berturut-turut")
                        .font(AuroraTypography.subhead)
                        .foregroundStyle(AuralysTheme.textSecondary)
                }

                Text(streakSubtitle(days: safeDays, litToday: isLit))
                    .font(AuroraTypography.caption)
                    .foregroundStyle(AuralysTheme.textTertiary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AuralysTheme.cardSurface)
        )
    }

    private func streakSubtitle(days: Int, litToday: Bool) -> String {
        if litToday {
            return "Berkobar! Terus dengarkan setiap hari"
        }
        if days > 0 {
            return "Apimu menunggu hari ini. Putar satu lagu agar tetap menyala"
        }
        return "Putar satu lagu hari ini untuk mulai menyalakan streak"
    }
}

/// Auto 4-album cover collage for local & smart playlists (2x2 when >= 4 unique artworks, clean fallback otherwise).
struct PlaylistCollageArtworkView: View {
    let tracks: [Track]
    var cornerRadius: CGFloat = 14
    var maxPixelSize: CGFloat = 240

    private var distinctArtworkURLs: [URL] {
        var urls: [URL] = []
        var seen = Set<String>()
        for track in tracks {
            if let url = track.highResArtworkURL ?? track.thumbnailURL,
               seen.insert(url.absoluteString).inserted {
                urls.append(url)
                if urls.count == 4 { break }
            }
        }
        return urls
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let urls = distinctArtworkURLs

        Group {
            if urls.count >= 4 {
                Color.clear
                    .overlay {
                        GeometryReader { geo in
                            let halfW = geo.size.width / 2
                            let halfH = geo.size.height / 2
                            VStack(spacing: 0) {
                                HStack(spacing: 0) {
                                    CachedArtworkView(url: urls[0], cornerRadius: 0, maxPixelSize: maxPixelSize)
                                        .frame(width: halfW, height: halfH)
                                    CachedArtworkView(url: urls[1], cornerRadius: 0, maxPixelSize: maxPixelSize)
                                        .frame(width: halfW, height: halfH)
                                }
                                HStack(spacing: 0) {
                                    CachedArtworkView(url: urls[2], cornerRadius: 0, maxPixelSize: maxPixelSize)
                                        .frame(width: halfW, height: halfH)
                                    CachedArtworkView(url: urls[3], cornerRadius: 0, maxPixelSize: maxPixelSize)
                                        .frame(width: halfW, height: halfH)
                                }
                            }
                        }
                    }
                    .clipped()
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6))
            } else {
                CachedArtworkView(
                    url: urls.first,
                    cornerRadius: cornerRadius,
                    fallbackIcon: "music.note.list",
                    maxPixelSize: maxPixelSize
                )
            }
        }
    }
}

/// Reusable modal sheet to add any track to an existing local playlist OR create a new playlist in 1 flow.
struct AddToPlaylistSheet: View {
    let track: Track

    @Environment(ListeningStatsManager.self) private var statsManager
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(\.dismiss) private var dismiss

    @State private var newPlaylistTitle = ""
    @State private var isCreating = false
    @State private var addedPlaylistIDs: Set<String> = []

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    // Track Preview Header
                    HStack(spacing: 12) {
                        CachedArtworkView(url: track.thumbnailURL, cornerRadius: 10, maxPixelSize: 160)
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // Inline Create New Playlist + Immediately Add Track
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Buat playlist baru")
                            .font(AuroraTypography.subhead.weight(.semibold))
                            .foregroundStyle(AuralysTheme.textSecondary)

                        HStack(spacing: 8) {
                            TextField("Nama playlist baru...", text: $newPlaylistTitle)
                                .foregroundStyle(.white)
                                .tint(AuralysTheme.accentCyan)

                            Button {
                                guard !isCreating else { return }
                                isCreating = true
                                Haptics.medium()
                                Task {
                                    let created = await statsManager.createPlaylist(
                                        title: newPlaylistTitle,
                                        syncWithYTMusic: authManager.isSignedIn,
                                        session: authManager.session
                                    )
                                    await statsManager.addTrack(track, to: created, session: authManager.session)
                                    addedPlaylistIDs.insert(created.id)
                                    newPlaylistTitle = ""
                                    isCreating = false
                                }
                            } label: {
                                Text(isCreating ? "..." : "Buat & Tambah")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color.white, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreating)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(AuralysTheme.hairlineBorder, lineWidth: 0.7)
                        )
                    }

                    // Existing Local Playlists
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Playlist kamu")
                            .font(AuroraTypography.subhead.weight(.semibold))
                            .foregroundStyle(AuralysTheme.textSecondary)

                        if statsManager.localPlaylists.isEmpty {
                            Text("Belum ada playlist kustom. Buat di atas untuk langsung menyimpan lagu ini.")
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textSecondary)
                                .padding(.vertical, 14)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(statsManager.localPlaylists) { pl in
                                    let alreadyIn = addedPlaylistIDs.contains(pl.id)
                                        || pl.tracks.contains(where: { $0.id == track.id })
                                    Button {
                                        guard !alreadyIn else { return }
                                        Haptics.medium()
                                        addedPlaylistIDs.insert(pl.id)
                                        Task {
                                            await statsManager.addTrack(track, to: pl, session: authManager.session)
                                        }
                                    } label: {
                                        HStack(spacing: 12) {
                                            PlaylistCollageArtworkView(tracks: pl.tracks, cornerRadius: 8, maxPixelSize: 120)
                                                .frame(width: 46, height: 46)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(pl.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                Text("\(pl.tracks.count) lagu")
                                                    .font(.caption)
                                                    .foregroundStyle(AuralysTheme.textSecondary)
                                            }
                                            Spacer()
                                            Image(systemName: alreadyIn ? "checkmark.circle.fill" : "plus.circle")
                                                .font(.title3)
                                                .foregroundStyle(alreadyIn ? AuralysTheme.accentMint : AuralysTheme.accentCyan)
                                        }
                                        .padding(10)
                                        .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(AuralysTheme.obsidianBase.ignoresSafeArea())
            .navigationTitle("Tambah ke Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Selesai") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct TrackRowView: View {
    let track: Track
    var indexNumber: Int? = nil
    var onRemoveFromPlaylist: (() -> Void)? = nil
    let onTap: () -> Void

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(OfflineDownloadManager.self) private var downloadManager
    @Environment(ListeningStatsManager.self) private var statsManager

    @State private var showAddToPlaylistSheet = false
    @State private var swipeOffset: CGFloat = 0
    @State private var isTrailingActionsOpen = false
    @State private var isHorizontalSwipeLocked = false
    @State private var swipeFeedbackText: String?
    @GestureState private var isSwiping = false

    private var isCurrent: Bool {
        player.currentTrack?.id == track.id
    }

    var body: some View {
        ZStack {
            // Swipe Action Backdrop (rendered only while swiping to keep idle scrolling 120fps)
            if swipeOffset != 0 {
                HStack(spacing: 0) {
                    if swipeOffset > 0 {
                        HStack(spacing: 6) {
                            Image(systemName: "text.insert")
                                .font(.caption.weight(.bold))
                            Text("Putar Berikutnya")
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .frame(maxHeight: .infinity)
                        .background(AuralysTheme.accentCyan, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .opacity(min(1.0, Double(swipeOffset) / 48.0))
                        Spacer(minLength: 0)
                    } else {
                        Spacer(minLength: 0)
                        HStack(spacing: 6) {
                            Button {
                                Haptics.medium()
                                closeSwipeActions()
                                Task { await player.toggleLike(for: track) }
                            } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: player.isLiked(track.id) ? "heart.fill" : "heart")
                                        .font(.caption.weight(.bold))
                                    Text("Suka")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .frame(width: 54, height: 50)
                                .background(AuralysTheme.accentRose, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Button {
                                Haptics.light()
                                closeSwipeActions()
                                showAddToPlaylistSheet = true
                            } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: "text.badge.plus")
                                        .font(.caption.weight(.bold))
                                    Text("Playlist")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .frame(width: 54, height: 50)
                                .background(AuralysTheme.accentIndigo, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        .opacity(min(1.0, Double(-swipeOffset) / 48.0))
                    }
                }
                .padding(.vertical, 4)
            }

            rowContent
                .background(AuralysTheme.obsidianBase.opacity(swipeOffset == 0 ? 0.001 : 0.96))
                .offset(x: swipeOffset)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18, coordinateSpace: .local)
                        .updating($isSwiping) { _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            let dx = value.translation.width
                            let dy = value.translation.height
                            if !isHorizontalSwipeLocked {
                                guard abs(dx) > 16, abs(dx) > abs(dy) * 1.8, abs(dy) < 18 else { return }
                                isHorizontalSwipeLocked = true
                            }
                            let base: CGFloat = isTrailingActionsOpen ? -118 : 0
                            let raw = base + dx
                            swipeOffset = max(-144, min(104, raw))
                        }
                        .onEnded { _ in
                            guard isHorizontalSwipeLocked else { return }
                            isHorizontalSwipeLocked = false
                            if swipeOffset >= 64 {
                                Haptics.medium()
                                player.enqueueNext(track)
                                triggerSwipeFeedback("Putar Berikutnya")
                                closeSwipeActions()
                            } else if swipeOffset <= -124 {
                                Haptics.medium()
                                closeSwipeActions()
                                let willLike = !player.isLiked(track.id)
                                triggerSwipeFeedback(willLike ? "Disukai" : "Batal Suka")
                                Task { await player.toggleLike(for: track) }
                            } else if swipeOffset <= -52 {
                                Haptics.light()
                                withAnimation(AuralysTheme.glassSpring) {
                                    swipeOffset = -118
                                    isTrailingActionsOpen = true
                                }
                            } else {
                                closeSwipeActions()
                            }
                        }
                )
                .onChange(of: isSwiping) { _, active in
                    // Recover cleanly whenever vertical ScrollView or NavigationStack back-swipe cancels drag mid-flight
                    guard !active else { return }
                    if isHorizontalSwipeLocked {
                        isHorizontalSwipeLocked = false
                        if isTrailingActionsOpen {
                            withAnimation(AuralysTheme.glassSpring) {
                                swipeOffset = -118
                            }
                        } else {
                            closeSwipeActions()
                        }
                    } else if !isTrailingActionsOpen && swipeOffset != 0 {
                        closeSwipeActions()
                    }
                }
        }
        .clipped()
        .overlay(alignment: .trailing) {
            if let badge = swipeFeedbackText {
                Text(badge)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AuralysTheme.accentMint, in: Capsule())
                    .padding(.trailing, 42)
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $showAddToPlaylistSheet) {
            AddToPlaylistSheet(track: track)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func closeSwipeActions() {
        withAnimation(AuralysTheme.glassSpring) {
            swipeOffset = 0
            isTrailingActionsOpen = false
        }
    }

    private func triggerSwipeFeedback(_ text: String) {
        withAnimation(.easeOut(duration: 0.16)) {
            swipeFeedbackText = text
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            withAnimation(.easeOut(duration: 0.22)) {
                if swipeFeedbackText == text {
                    swipeFeedbackText = nil
                }
            }
        }
    }

    private var rowContent: some View {
        Button {
            if isTrailingActionsOpen {
                closeSwipeActions()
                return
            }
            if isHorizontalSwipeLocked || abs(swipeOffset) > 4 {
                return
            }
            Haptics.light()
            onTap()
        } label: {
            HStack(spacing: 12) {
                if let indexNumber {
                    Text("\(indexNumber)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isCurrent ? AuralysTheme.accentCyan : AuralysTheme.textTertiary)
                        .frame(width: 24, alignment: .center)
                }

                ZStack {
                    CachedArtworkView(url: track.thumbnailURL, cornerRadius: 10, maxPixelSize: 160)
                        .frame(width: 50, height: 50)

                    if isCurrent {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.black.opacity(0.52))
                            .frame(width: 50, height: 50)
                        if player.isPlaying {
                            LiveAudioVisualizerBars(
                                isPlaying: true,
                                energy: player.audioEnergyLevel,
                                tint: AuralysTheme.accentCyan,
                                barWidth: 3.0,
                                maxHeight: 16
                            )
                        } else {
                            Image(systemName: "pause.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AuralysTheme.accentCyan)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(track.title)
                            .font(.subheadline.weight(isCurrent ? .bold : .semibold))
                            .foregroundStyle(isCurrent ? AuralysTheme.accentCyan : AuralysTheme.textPrimary)
                            .lineLimit(1)

                        if track.isExplicit {
                            Image(systemName: "e.square.fill")
                                .font(.caption2)
                                .foregroundStyle(AuralysTheme.textTertiary)
                        }
                    }

                    HStack(spacing: 5) {
                        if downloadManager.isDownloaded(track.id) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(AuralysTheme.accentMint)
                        }
                        Text(track.artist)
                            .font(.caption)
                            .foregroundStyle(AuralysTheme.textSecondary)
                            .lineLimit(1)

                        if !track.formattedDuration.isEmpty {
                            Text("• \(track.formattedDuration)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AuralysTheme.textTertiary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Menu {
                    Button {
                        player.enqueueNext(track)
                    } label: {
                        Label("Putar Berikutnya", systemImage: "text.insert")
                    }

                    Button {
                        player.appendToQueue(track)
                    } label: {
                        Label("Tambahkan ke Antrean", systemImage: "text.append")
                    }

                    Button {
                        Task { await player.toggleLike(for: track) }
                    } label: {
                        Label(
                            player.isLiked(track.id) ? "Hapus dari Disukai" : "Sukai di YT Music",
                            systemImage: player.isLiked(track.id) ? "heart.slash" : "heart"
                        )
                    }

                    Button {
                        showAddToPlaylistSheet = true
                    } label: {
                        Label("Tambahkan ke Playlist...", systemImage: "text.badge.plus")
                    }

                    if let onRemoveFromPlaylist {
                        Button(role: .destructive) {
                            onRemoveFromPlaylist()
                        } label: {
                            Label("Hapus dari Playlist", systemImage: "minus.circle")
                        }
                    }

                    if downloadManager.isDownloaded(track.id) {
                        Button(role: .destructive) {
                            Task { await downloadManager.delete(trackID: track.id) }
                        } label: {
                            Label("Hapus Unduhan Offline", systemImage: "trash")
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
                            Label("Unduh Offline", systemImage: "arrow.down.circle")
                        }
                    }
                } label: {
                    Group {
                        if downloadManager.isDownloading(track.id) {
                            ProgressView()
                                .tint(AuralysTheme.accentCyan)
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "ellipsis")
                                .font(.body.weight(.medium))
                                .foregroundStyle(AuralysTheme.textSecondary)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Opsi untuk \(track.title)")
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileGlassPressStyle(pressedScale: 0.975, cornerRadius: 12))
    }
}

struct CollectionCardView: View {
    let item: MusicCollectionItem
    var width: CGFloat? = 152
    var showPlayBadge: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let width {
                    CachedArtworkView(
                        url: item.highResArtworkURL,
                        cornerRadius: item.kind == .artist ? width / 2 : 14,
                        fallbackIcon: item.kind == .likedSongs ? "heart.fill" : "music.note.list",
                        maxPixelSize: 320,
                        showPlayBadge: showPlayBadge
                    )
                    .frame(width: width, height: width)
                } else {
                    CachedArtworkView(
                        url: item.highResArtworkURL,
                        cornerRadius: 14,
                        fallbackIcon: item.kind == .likedSongs ? "heart.fill" : "music.note.list",
                        maxPixelSize: 320,
                        showPlayBadge: showPlayBadge
                    )
                    .aspectRatio(1, contentMode: .fit)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AuralysTheme.textPrimary)
                    .lineLimit(1)

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(AuralysTheme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

struct AirPlayRoutePickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.activeTintColor = UIColor(AuralysTheme.accentCyan)
        picker.tintColor = UIColor.white.withAlphaComponent(0.86)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
