import SwiftUI

struct HomeView: View {
    let onSelectCollection: (MusicCollectionItem) -> Void
    let onQuickSearchMood: (String) -> Void
    let onOpenStats: () -> Void

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(ListeningStatsManager.self) private var statsManager
    @Environment(AuroraUpdateChecker.self) private var updateChecker

    @State private var shelves: [HomeShelf] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let moodChips = [
        "Santai", "Semangat", "Fokus", "Galau", "Olahraga", "Perjalanan", "Nostalgia", "Podcast"
    ]

    private enum GreetingDayPart {
        case morning
        case noon
        case afternoon
        case night

        static func current(date: Date = Date()) -> GreetingDayPart {
            let hour = Calendar.current.component(.hour, from: date)
            switch hour {
            case 4..<11: return .morning
            case 11..<15: return .noon
            case 15..<19: return .afternoon
            default: return .night
            }
        }

        var greetingPrefix: String {
            switch self {
            case .morning: return "Selamat Pagi"
            case .noon: return "Selamat Siang"
            case .afternoon: return "Selamat Sore"
            case .night: return "Selamat Malam"
            }
        }
    }

    private var currentDayPart: GreetingDayPart {
        GreetingDayPart.current()
    }

    private var greetingText: String {
        let base = currentDayPart.greetingPrefix
        guard authManager.isSignedIn,
              let rawName = authManager.session?.profile?.displayName
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawName.isEmpty,
              rawName != "YouTube Music Account",
              rawName != "Guest Mode" else {
            return base
        }
        let firstName = rawName.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? rawName
        return firstName.isEmpty ? base : "\(base), \(firstName)"
    }

    /// 6 Speed Dial tracks (Recent -> Top Stats -> Live YT Music Home feed)
    private var speedDialTracks: [Track] {
        var combined: [Track] = []
        var seen = Set<String>()

        for t in player.recentlyPlayed {
            if seen.insert(t.id).inserted { combined.append(t) }
        }
        for stat in statsManager.topTracks {
            if seen.insert(stat.track.id).inserted { combined.append(stat.track) }
        }
        for shelf in shelves {
            for t in shelf.tracks {
                if seen.insert(t.id).inserted { combined.append(t) }
            }
        }
        return Array(combined.prefix(6))
    }

    private var continueListeningTracks: [Track] {
        if !player.recentlyPlayed.isEmpty {
            return Array(player.recentlyPlayed.prefix(10))
        }
        return Array(shelves.flatMap(\.tracks).prefix(10))
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 18) {
                // Clean Header: Greeting + Animated Greeting Emoji (no redundant "Beranda" eyebrow)
                HStack(alignment: .center, spacing: 8) {
                    Text(greetingText)
                        .font(AuroraTypography.screenTitle)
                        .tracking(AuroraTypography.screenTitleTracking)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)

                    TelegramGreetingEmojiView(dayPart: currentDayPart)
                        .frame(width: 32, height: 32)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                // Sleek Dismissible In-App Update Banner (24h throttled check to aurora.naan.my.id/api/releases)
                if updateChecker.shouldShowBanner {
                    AuroraUpdateBannerView()
                        .padding(.horizontal, 16)
                }

                // 2x3 Speed Dial Grid (Exact Screenshot Layout)
                if !speedDialTracks.isEmpty {
                    speedDialGrid(tracks: speedDialTracks)
                        .padding(.horizontal, 16)
                }

                // Listening Streak Banner Card (Exact Screenshot Layout)
                Button {
                    Haptics.light()
                    onOpenStats()
                } label: {
                    StreakBannerCard(
                        streakDays: statsManager.streakDays,
                        listenedToday: statsManager.listenedToday
                    )
                }
                .buttonStyle(TactileGlassPressStyle(pressedScale: 0.97, cornerRadius: 18))
                .padding(.horizontal, 16)

                // Horizontal Mood Chips Row (Exact Screenshot Layout)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(moodChips, id: \.self) { mood in
                            Button {
                                Haptics.selection()
                                onQuickSearchMood(mood)
                            } label: {
                                Text(mood)
                                    .font(AuroraTypography.subhead)
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 15)
                                    .padding(.vertical, 9)
                                    .background(AuralysTheme.cardSurface, in: Capsule())
                            }
                            .buttonStyle(TactileGlassPressStyle(pressedScale: 0.93, isCapsule: true))
                        }
                    }
                    .padding(.horizontal, 16)
                }

                // "Lanjutkan" Horizontal Square Cards with White Play Badge
                if !continueListeningTracks.isEmpty {
                    continueSection(tracks: continueListeningTracks)
                }

                // Live YouTube Music Shelves
                if isLoading && shelves.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView().tint(AuralysTheme.accentCyan)
                        Text("Memuat rekomendasi YouTube Music...")
                            .font(.caption)
                            .foregroundStyle(AuralysTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                } else if let errorMessage, shelves.isEmpty {
                    VStack(spacing: 12) {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(AuralysTheme.textSecondary)
                            .multilineTextAlignment(.center)
                        Button("Coba Lagi") {
                            Task { await loadHomeFeed(force: true) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Color.white, in: Capsule())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    ForEach(shelves) { shelf in
                        shelfSection(shelf)
                    }
                }
            }
            .padding(
                .bottom,
                player.currentTrack == nil
                    ? AuralysTheme.bottomContentInsetTabOnly
                    : AuralysTheme.bottomContentInsetWithMiniPlayer
            )
        }
        .background(AuralysTheme.obsidianBase)
        .refreshable {
            await loadHomeFeed(force: true)
        }
        .task(id: authManager.session?.updatedAt) {
            await loadHomeFeed(force: false)
        }
    }

    // MARK: - 2-Column Compact Speed Dial Grid

    private func speedDialGrid(tracks: [Track]) -> some View {
        let columns = [
            GridItem(.flexible(minimum: 0), spacing: 10),
            GridItem(.flexible(minimum: 0), spacing: 10)
        ]

        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(tracks) { track in
                Button {
                    Haptics.light()
                    player.play(track: track, inQueue: tracks)
                } label: {
                    HStack(spacing: 10) {
                        CachedArtworkView(url: track.thumbnailURL, cornerRadius: 8, maxPixelSize: 160)
                            .frame(width: 48, height: 48)

                        Text(track.title)
                            .font(.system(size: 13.5, weight: .semibold, design: .default))
                            .tracking(-0.15)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AuralysTheme.cardSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                player.currentTrack?.id == track.id
                                    ? AuralysTheme.accentCyan.opacity(0.60)
                                    : Color.clear,
                                lineWidth: 1.0
                            )
                    )
                }
                .buttonStyle(TactileGlassPressStyle(pressedScale: 0.955, cornerRadius: 12))
            }
        }
    }

    // MARK: - "Lanjutkan" Horizontal Cards

    private func continueSection(tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lanjutkan")
                .font(AuroraTypography.sectionTitle)
                .tracking(AuroraTypography.sectionTitleTracking)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(tracks) { track in
                        Button {
                            Haptics.light()
                            player.play(track: track, inQueue: tracks)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                CachedArtworkView(
                                    url: track.highResArtworkURL,
                                    cornerRadius: 14,
                                    maxPixelSize: 340,
                                    showPlayBadge: true
                                )
                                .frame(width: 154, height: 154)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)

                                    HStack(spacing: 4) {
                                        Text(track.artist)
                                            .lineLimit(1)
                                        if !track.formattedDuration.isEmpty {
                                            Text("• \(track.formattedDuration)")
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(AuralysTheme.textSecondary)
                                }
                            }
                            .frame(width: 154, alignment: .leading)
                        }
                        .buttonStyle(TactileGlassPressStyle(pressedScale: 0.955, cornerRadius: 14))
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Dynamic YT Music Shelves

    @ViewBuilder
    private func shelfSection(_ shelf: HomeShelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let subtitle = shelf.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AuroraTypography.caption)
                        .foregroundStyle(AuralysTheme.textSecondary)
                }
                Text(shelf.title)
                    .font(AuroraTypography.sectionTitle)
                    .tracking(AuroraTypography.sectionTitleTracking)
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)

            if shelf.layout == .quickPicksTracks && !shelf.tracks.isEmpty {
                VStack(spacing: 2) {
                    ForEach(shelf.tracks.prefix(5)) { track in
                        TrackRowView(track: track) {
                            player.play(track: track, inQueue: shelf.tracks)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(AuralysTheme.cardSurface)
                )
                .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(shelf.tracks) { track in
                            Button {
                                Haptics.light()
                                player.play(track: track, inQueue: shelf.tracks)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    CachedArtworkView(
                                        url: track.highResArtworkURL,
                                        cornerRadius: 14,
                                        maxPixelSize: 320,
                                        showPlayBadge: true
                                    )
                                    .frame(width: 150, height: 150)
                                    Text(track.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(track.artist)
                                        .font(.caption)
                                        .foregroundStyle(AuralysTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 150, alignment: .leading)
                            }
                            .buttonStyle(TactileGlassPressStyle(pressedScale: 0.955, cornerRadius: 14))
                        }

                        ForEach(shelf.collections) { col in
                            Button {
                                Haptics.light()
                                onSelectCollection(col)
                            } label: {
                                CollectionCardView(item: col, width: 150, showPlayBadge: false)
                            }
                            .buttonStyle(TactileGlassPressStyle(pressedScale: 0.955, cornerRadius: 14))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func loadHomeFeed(force: Bool) async {
        if !force && !shelves.isEmpty { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            shelves = try await YTMusicClient.shared.fetchHome(session: authManager.session)
            player.absorbPersonalizedHomeShelves(shelves)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Telegram-Style Animated Greeting Emoji (Sun / Sunset Cloud / Crescent Moon + Stars)

    private struct TelegramGreetingEmojiView: View {
        let dayPart: GreetingDayPart
        private let isStaticPreview = ProcessInfo.processInfo.arguments.contains("--preview-demo")

        var body: some View {
            if isStaticPreview {
                emojiCanvas(time: 0.5)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    emojiCanvas(time: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }

        private func emojiCanvas(time t: Double) -> some View {
            Canvas { context, size in
                switch dayPart {
                case .morning, .noon:
                    drawRadiantSun(in: &context, size: size, t: t, isNoon: dayPart == .noon)
                case .afternoon:
                    drawSunsetCloudSun(in: &context, size: size, t: t)
                case .night:
                    drawNightMoonStars(in: &context, size: size, t: t)
                }
            }
            .allowsHitTesting(false)
        }

        private func drawRadiantSun(in context: inout GraphicsContext, size: CGSize, t: Double, isNoon: Bool) {
            let cx = size.width * 0.5
            let cy = size.height * 0.5
            let minSide = min(size.width, size.height)
            let pulse = 1.0 + 0.06 * sin(t * 2.4)

            // Soft golden solar halo
            let haloR = minSide * CGFloat(0.49 * pulse)
            context.fill(
                Path(ellipseIn: CGRect(x: cx - haloR, y: cy - haloR, width: haloR * 2, height: haloR * 2)),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.82, blue: 0.26).opacity(isNoon ? 0.45 : 0.36),
                        .clear
                    ]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: 2,
                    endRadius: haloR
                )
            )

            // 8 smoothly spinning sun rays
            let spin = t * (isNoon ? 0.52 : 0.40)
            let rayCount = 8
            for i in 0..<rayCount {
                let angle = spin + Double(i) * (Double.pi * 2.0 / Double(rayCount))
                let rIn = minSide * 0.30
                let rOut = minSide * CGFloat(isNoon ? 0.45 : 0.42)
                let p0 = CGPoint(x: cx + CGFloat(cos(angle)) * rIn, y: cy + CGFloat(sin(angle)) * rIn)
                let p1 = CGPoint(x: cx + CGFloat(cos(angle)) * rOut, y: cy + CGFloat(sin(angle)) * rOut)
                var ray = Path()
                ray.move(to: p0)
                ray.addLine(to: p1)
                context.stroke(
                    ray,
                    with: .color(Color(red: 1.0, green: 0.80, blue: 0.24).opacity(0.95)),
                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round)
                )
            }

            // Glossy golden sun orb
            let orbR = minSide * 0.23
            let orbRect = CGRect(x: cx - orbR, y: cy - orbR, width: orbR * 2, height: orbR * 2)
            context.fill(
                Path(ellipseIn: orbRect),
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.94, blue: 0.48),
                        Color(red: 1.0, green: 0.68, blue: 0.14)
                    ]),
                    startPoint: CGPoint(x: cx - orbR, y: cy - orbR),
                    endPoint: CGPoint(x: cx + orbR, y: cy + orbR)
                )
            )

            // Subtle specular gloss highlight
            let specR = orbR * 0.34
            context.fill(
                Path(ellipseIn: CGRect(x: cx - orbR * 0.48, y: cy - orbR * 0.52, width: specR * 1.3, height: specR)),
                with: .color(Color.white.opacity(0.45))
            )
        }

        private func drawSunsetCloudSun(in context: inout GraphicsContext, size: CGSize, t: Double) {
            let w = size.width
            let h = size.height
            let sunCenter = CGPoint(x: w * 0.58, y: h * 0.38)
            let sunR = min(w, h) * 0.25

            // Warm afternoon sunset aura
            let auraR = min(w, h) * 0.46
            context.fill(
                Path(ellipseIn: CGRect(x: sunCenter.x - auraR, y: sunCenter.y - auraR, width: auraR * 2, height: auraR * 2)),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.56, blue: 0.26).opacity(0.40),
                        .clear
                    ]),
                    center: sunCenter,
                    startRadius: 2,
                    endRadius: auraR
                )
            )

            // Gently rotating sunset rays
            let spin = t * 0.28
            for i in 0..<7 {
                let a = spin + Double(i) * (Double.pi * 2.0 / 7.0)
                let p0 = CGPoint(x: sunCenter.x + CGFloat(cos(a)) * (sunR * 1.15), y: sunCenter.y + CGFloat(sin(a)) * (sunR * 1.15))
                let p1 = CGPoint(x: sunCenter.x + CGFloat(cos(a)) * (sunR * 1.52), y: sunCenter.y + CGFloat(sin(a)) * (sunR * 1.52))
                var ray = Path()
                ray.move(to: p0)
                ray.addLine(to: p1)
                context.stroke(
                    ray,
                    with: .color(Color(red: 1.0, green: 0.72, blue: 0.30).opacity(0.85)),
                    style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                )
            }

            // Warm coral-amber afternoon sun
            context.fill(
                Path(ellipseIn: CGRect(x: sunCenter.x - sunR, y: sunCenter.y - sunR, width: sunR * 2, height: sunR * 2)),
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.85, blue: 0.36),
                        Color(red: 1.0, green: 0.44, blue: 0.24)
                    ]),
                    startPoint: CGPoint(x: sunCenter.x, y: sunCenter.y - sunR),
                    endPoint: CGPoint(x: sunCenter.x, y: sunCenter.y + sunR)
                )
            )

            // Soft drifting fluffy cloud gliding gently across lower sun
            let driftX = CGFloat(sin(t * 1.15) * 2.4)
            let baseY = h * 0.74
            let cx = w * 0.44 + driftX
            var cloud = Path()
            cloud.addRoundedRect(
                in: CGRect(x: cx - w * 0.32, y: baseY - h * 0.18, width: w * 0.64, height: h * 0.22),
                cornerSize: CGSize(width: h * 0.11, height: h * 0.11)
            )
            cloud.addEllipse(in: CGRect(x: cx - w * 0.22, y: baseY - h * 0.32, width: w * 0.28, height: w * 0.28))
            cloud.addEllipse(in: CGRect(x: cx - w * 0.04, y: baseY - h * 0.36, width: w * 0.32, height: w * 0.32))

            context.fill(
                cloud,
                with: .linearGradient(
                    Gradient(colors: [
                        Color.white.opacity(0.96),
                        Color(red: 1.0, green: 0.90, blue: 0.84).opacity(0.92)
                    ]),
                    startPoint: CGPoint(x: cx, y: baseY - h * 0.36),
                    endPoint: CGPoint(x: cx, y: baseY + h * 0.04)
                )
            )
        }

        private func drawNightMoonStars(in context: inout GraphicsContext, size: CGSize, t: Double) {
            let w = size.width
            let h = size.height
            let cx = w * 0.46
            let cy = h * 0.52
            let moonR = min(w, h) * 0.31

            // Soft moonlight glow
            let glowR = min(w, h) * 0.48
            context.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR, width: glowR * 2, height: glowR * 2)),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.88, blue: 0.46).opacity(0.28),
                        Color(red: 0.46, green: 0.58, blue: 1.0).opacity(0.10),
                        .clear
                    ]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: 2,
                    endRadius: glowR
                )
            )

            // Gently rocking golden crescent moon using crisp destinationOut layer mask
            let rockAngle = Angle.degrees(sin(t * 1.35) * 9.0)
            context.drawLayer { layerCtx in
                layerCtx.translateBy(x: cx, y: cy)
                layerCtx.rotate(by: rockAngle)
                let outerRect = CGRect(x: -moonR, y: -moonR, width: moonR * 2, height: moonR * 2)
                layerCtx.fill(
                    Path(ellipseIn: outerRect),
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 1.0, green: 0.95, blue: 0.66),
                            Color(red: 0.96, green: 0.72, blue: 0.22)
                        ]),
                        startPoint: CGPoint(x: -moonR, y: -moonR),
                        endPoint: CGPoint(x: moonR, y: moonR)
                    )
                )
                layerCtx.blendMode = .destinationOut
                let cutR = moonR * 0.86
                let cutRect = CGRect(
                    x: moonR * 0.36 - cutR,
                    y: -moonR * 0.24 - cutR,
                    width: cutR * 2,
                    height: cutR * 2
                )
                layerCtx.fill(Path(ellipseIn: cutRect), with: .color(.black))
            }

            // 3 twinkling 4-point stars
            let stars: [(x: CGFloat, y: CGFloat, r: CGFloat, freq: Double, phase: Double)] = [
                (w * 0.78, h * 0.24, 4.2, 2.8, 0.0),
                (w * 0.84, h * 0.52, 2.9, 3.6, 1.9),
                (w * 0.62, h * 0.16, 2.4, 3.1, 3.7)
            ]
            for s in stars {
                let tw = 0.45 + 0.55 * (0.5 + 0.5 * sin(t * s.freq + s.phase))
                let starPath = fourPointStarPath(center: CGPoint(x: s.x, y: s.y), radius: s.r * CGFloat(0.75 + 0.35 * tw))
                context.fill(starPath, with: .color(Color(red: 1.0, green: 0.96, blue: 0.78).opacity(tw)))
            }
        }

        private func fourPointStarPath(center: CGPoint, radius r: CGFloat) -> Path {
            let inner = r * 0.28
            var p = Path()
            p.move(to: CGPoint(x: center.x, y: center.y - r))
            p.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + inner, y: center.y - inner))
            p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x + inner, y: center.y + inner))
            p.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - inner, y: center.y + inner))
            p.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x - inner, y: center.y - inner))
            p.closeSubpath()
            return p
        }
    }
}
