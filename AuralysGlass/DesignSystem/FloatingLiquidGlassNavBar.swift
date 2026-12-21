import SwiftUI
import UIKit

/// Hardware-accelerated native UIKit `UIVisualEffectView` (`CABackdropLayer`) so both the
/// Mini-Player and Bottom Navbar glass backdrops track live ScrollView movement at native
/// 60/120Hz ProMotion inside QuartzCore's WindowServer with 0% CPU capture overhead and zero stutter.
/// Never applies partial `alpha < 1.0` to `UIVisualEffectView` (strict UIKit backdrop contract).
struct NativeDockBlurView: UIViewRepresentable {
    let overLight: Bool
    let barBlur: Double

    private func blurStyle() -> UIBlurEffect.Style {
        if overLight {
            if barBlur <= 10 { return .systemUltraThinMaterialLight }
            if barBlur <= 22 { return .systemThinMaterialLight }
            return .systemMaterialLight
        } else {
            if barBlur <= 10 { return .systemUltraThinMaterialDark }
            if barBlur <= 22 { return .systemThinMaterialDark }
            return .systemMaterialDark
        }
    }

    func makeUIView(context: Context) -> UIVisualEffectView {
        let style = blurStyle()
        let view = UIVisualEffectView(effect: barBlur > 0.5 ? UIBlurEffect(style: style) : nil)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.clipsToBounds = true
        view.overrideUserInterfaceStyle = overLight ? .light : .dark
        context.coordinator.lastOverLight = overLight
        context.coordinator.lastStyle = style
        context.coordinator.lastEnabled = barBlur > 0.5
        return view
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        let style = blurStyle()
        let enabled = barBlur > 0.5
        let targetUIStyle: UIUserInterfaceStyle = overLight ? .light : .dark
        if uiView.overrideUserInterfaceStyle != targetUIStyle {
            uiView.overrideUserInterfaceStyle = targetUIStyle
        }
        if context.coordinator.lastOverLight != overLight
            || context.coordinator.lastStyle != style
            || context.coordinator.lastEnabled != enabled {
            uiView.effect = enabled ? UIBlurEffect(style: style) : nil
            context.coordinator.lastOverLight = overLight
            context.coordinator.lastStyle = style
            context.coordinator.lastEnabled = enabled
        }
        uiView.isHidden = !enabled
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var lastOverLight: Bool = false
        var lastStyle: UIBlurEffect.Style = .systemUltraThinMaterialDark
        var lastEnabled: Bool = true
    }
}

/// Layer 2a Native 120Hz GPU Liquid Glass Pill Backdrops (Mini-Player + Bottom Navbar):
/// Rendered directly in SwiftUI behind `LiquidDockVisualLayer` (never inside `foregroundView`)
/// so scrolling content underneath is always silky-smooth 60/120Hz with zero CPU capture lag.
struct LiquidDockNativeGlassLayer: View {
    let physics: LiquidLoupePhysics
    let safeAreaBottom: CGFloat
    let miniSwipeOffsetX: CGFloat

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(LiquidGlassConfig.self) private var glassConfig

    var body: some View {
        GeometryReader { geo in
            let dockW = LiquidLoupePhysics.dockWidth(forContainerWidth: geo.size.width)
            let bottomM = LiquidLoupePhysics.bottomMargin(safeAreaBottom: safeAreaBottom)

            VStack(spacing: LiquidLoupePhysics.dockGap) {
                if player.currentTrack != nil {
                    glassCapsule(
                        width: dockW,
                        height: LiquidLoupePhysics.miniHeight,
                        ambientTint: player.dominantArtworkColor
                    )
                    .scaleEffect(physics.miniPressScale)
                    .offset(x: physics.miniSwipeOffsetX * 0.3)
                }

                glassCapsule(width: dockW, height: LiquidLoupePhysics.barHeight)
                    .scaleEffect(
                        x: physics.barElasticScaleX * physics.barTapScale,
                        y: physics.barElasticScaleY * physics.barTapScale,
                        anchor: .center
                    )
                    .offset(x: physics.barOverscrollX)
            }
            .padding(.bottom, bottomM)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }

    private func glassCapsule(width: CGFloat, height: CGFloat, ambientTint: Color? = nil) -> some View {
        let overLight = glassConfig.overLight
        let rawTint = min(0.82, max(0.08, glassConfig.tintOpacity / 100.0))
        // Layer subtly over UIBlurEffect so translucent colors remain vivid without muddy grey buildup
        let tintFillOpacity = overLight ? rawTint * 0.55 : rawTint * 0.72
        let tintColor = overLight
            ? Color(red: 246.0 / 255.0, green: 248.0 / 255.0, blue: 252.0 / 255.0)
            : Color(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 28.0 / 255.0)

        return ZStack {
            // Exterior-only grounded drop shadow: punches out the capsule interior via destinationOut
            // on a sibling compositingGroup so UIVisualEffectView stays un-composited & crystal clear.
            Capsule()
                .fill(Color.black)
                .frame(width: width, height: height)
                .shadow(
                    color: Color.black.opacity(overLight ? 0.16 : 0.44),
                    radius: overLight ? 12 : 16,
                    x: 0,
                    y: overLight ? 6 : 9
                )
                .overlay(
                    Capsule()
                        .frame(width: width, height: height)
                        .blendMode(.destinationOut)
                )
                .compositingGroup()

            ZStack {
                NativeDockBlurView(overLight: overLight, barBlur: glassConfig.barBlur)

                Capsule()
                    .fill(tintColor.opacity(tintFillOpacity))

                // Restrained artwork-derived ambient tint exclusively on the Mini-Player (readability >= 4.5:1)
                if let ambientTint {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    ambientTint.opacity(overLight ? 0.10 : 0.16),
                                    ambientTint.opacity(overLight ? 0.04 : 0.08),
                                    Color.clear
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                }

                // Subtle Apple glass top-to-bottom optical volume depth
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: overLight
                                ? [Color.white.opacity(0.24), Color.clear, Color.white.opacity(0.10)]
                                : [Color.white.opacity(0.09), Color.clear, Color.black.opacity(0.10), Color.white.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                // Crisp 1px 152deg diagonal Apple specular glass rim
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: overLight
                                ? [
                                    Color.white.opacity(0.92),
                                    Color.white.opacity(0.36),
                                    Color.white.opacity(0.18),
                                    Color.white.opacity(0.88)
                                ]
                                : [
                                    Color.white.opacity(0.54),
                                    Color.white.opacity(0.24),
                                    Color.white.opacity(0.18),
                                    Color.white.opacity(0.48)
                                ],
                            startPoint: UnitPoint(x: 0.12, y: 0.0),
                            endPoint: UnitPoint(x: 0.88, y: 1.0)
                        ),
                        lineWidth: 1.0
                    )
            }
            .frame(width: width, height: height)
            .clipShape(Capsule())
        }
        .frame(width: width, height: height)
    }
}

/// Layer 2b Pure Foreground Dock Controls (rendered directly at native Retina 3x & 120Hz,
/// and captured into Metal `foregroundTex` ONLY while the overflowing 114x80 Liquid Loupe is active):
/// - Renders ONLY the crisp foreground controls (Mini-Player top white progress line, artwork,
///   marquee title, artist, heart, solid white Play/Pause circle, next button, Borderless Resting Pill,
///   and 4 exact `AuroraTabIcon` vector tabs & labels).
/// - Contains ZERO glass fill, blur, or rim so Metal Loupe compositing stays 100% transparent around icons.
struct LiquidDockVisualLayer: View {
    let physics: LiquidLoupePhysics
    let safeAreaBottom: CGFloat
    let miniSwipeOffsetX: CGFloat

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(LiquidGlassConfig.self) private var glassConfig

    private let tabs = AppTab.allCases

    var body: some View {
        GeometryReader { geo in
            let dockW = LiquidLoupePhysics.dockWidth(forContainerWidth: geo.size.width)
            let bottomM = LiquidLoupePhysics.bottomMargin(safeAreaBottom: safeAreaBottom)

            VStack(spacing: LiquidLoupePhysics.dockGap) {
                if let track = player.currentTrack {
                    miniPlayerVisual(track: track, width: dockW)
                        .offset(x: physics.miniSwipeOffsetX * 0.3)
                }

                navbarVisual(dockWidth: dockW)
                    .scaleEffect(
                        x: physics.barElasticScaleX * physics.barTapScale,
                        y: physics.barElasticScaleY * physics.barTapScale,
                        anchor: .center
                    )
                    .offset(x: physics.barOverscrollX)
            }
            .padding(.bottom, bottomM)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Mini-Player Layer 2 Visuals (Matches Reference Video frame_020 & Approved Preview)

    private func miniPlayerVisual(track: Track, width: CGFloat) -> some View {
        let primaryFG: Color = glassConfig.overLight
            ? Color(red: 11.0 / 255.0, green: 13.0 / 255.0, blue: 20.0 / 255.0)
            : .white
        let secondaryFG: Color = glassConfig.overLight
            ? Color(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0).opacity(0.68)
            : Color.white.opacity(0.72)

        let progress: Double = player.duration > 0
            ? min(max(player.currentTime / player.duration, 0), 1)
            : 0

        return ZStack(alignment: .bottom) {
            // Artwork + Title/Artist + Heart + Luminous White Play/Pause + Next
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    CachedArtworkView(url: track.thumbnailURL, cornerRadius: 10, maxPixelSize: 160)
                        .frame(width: 42, height: 42)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                        )
                    if player.isPlaying {
                        LiveAudioVisualizerBars(
                            isPlaying: player.isPlaying,
                            energy: player.audioEnergyLevel,
                            tint: AuralysTheme.accentCyan,
                            barWidth: 2.0,
                            maxHeight: 9
                        )
                        .padding(.horizontal, 4)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.62), in: Capsule())
                        .padding(2)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    MarqueeText(
                        text: track.title,
                        font: .system(size: 13.5, weight: .semibold),
                        color: primaryFG
                    )

                    Text(track.artist)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(secondaryFG)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 5) {
                    Image(systemName: player.isLiked(track.id) ? "heart.fill" : "heart")
                        .font(.system(size: 17.5, weight: .medium))
                        .foregroundStyle(player.isLiked(track.id) ? AuralysTheme.accentRose : primaryFG.opacity(0.92))
                        .frame(width: 34, height: 40)

                    ZStack {
                        Circle()
                            .fill(glassConfig.overLight ? Color.black : Color.white)
                            .frame(width: 37, height: 37)

                        if player.isBuffering {
                            ProgressView()
                                .tint(glassConfig.overLight ? .white : .black)
                                .scaleEffect(0.72)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 15.5, weight: .bold))
                                .foregroundStyle(glassConfig.overLight ? .white : .black)
                                .offset(x: player.isPlaying ? 0 : 1)
                        }
                    }
                    .frame(width: 40, height: 40)

                    Image(systemName: "forward.fill")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(primaryFG)
                        .frame(width: 32, height: 40)
                }
            }
            .padding(.horizontal, 11)
            .padding(.bottom, 2)
            .frame(maxHeight: .infinity)

            // Clean bottom hairline progress bar hugging the pill bottom curve
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(primaryFG.opacity(0.14))
                    Capsule()
                        .fill(primaryFG.opacity(0.90))
                        .frame(width: max(progress > 0 ? 6 : 0, barGeo.size.width * progress))
                }
            }
            .frame(height: 2.0)
            .padding(.horizontal, 24)
            .padding(.bottom, 1.5)
        }
        .frame(width: width, height: LiquidLoupePhysics.miniHeight)
        .clipShape(Capsule())
        .scaleEffect(physics.miniPressScale)
    }

    // MARK: - Bottom Navbar Layer 2 Visuals (Borderless Resting Pill + 4 Vector Tabs)

    private func navbarVisual(dockWidth: CGFloat) -> some View {
        let inactiveColor = glassConfig.overLight
            ? Color(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0).opacity(0.56)
            : Color.white.opacity(0.64)
        let activeColor = glassConfig.overLight
            ? Color(red: 11.0 / 255.0, green: 13.0 / 255.0, blue: 20.0 / 255.0)
            : Color.white
        let restPillColor = glassConfig.overLight
            ? Color.white.opacity(0.56)
            : Color.white.opacity(0.16)

        let trackW = max(40, dockWidth - LiquidLoupePhysics.barHorizontalInset * 2)
        let tabW = max(1, trackW / CGFloat(tabs.count))

        return ZStack(alignment: .leading) {
            // Borderless resting active pill (melts smoothly into the overflowing Metal Liquid Loupe)
            Capsule()
                .fill(restPillColor)
                .frame(width: tabW, height: LiquidLoupePhysics.trackHeight)
                .scaleEffect(
                    x: physics.restPillScale.width,
                    y: physics.restPillScale.height,
                    anchor: .center
                )
                .offset(x: physics.pos)
                .opacity(physics.restPillOpacity)

            // 4 Crisp Navigation Items (Exact custom vector icons ported from liquid-nav)
            HStack(spacing: 0) {
                ForEach(Array(tabs.enumerated()), id: \.element.id) { idx, tab in
                    let isHighlighted = (physics.hoveredIndex ?? physics.activeIndex) == idx
                    let isLensHover = physics.hoveredIndex == idx
                    let isPopping = physics.tabTapBounceIndex == idx
                    let fgColor = isHighlighted ? activeColor : inactiveColor

                    VStack(spacing: 2.5) {
                        AuroraTabIcon(
                            tab: tab,
                            isActive: isHighlighted,
                            tint: fgColor
                        )
                        .scaleEffect(isPopping ? 1.16 : 1.0)
                        .animation(.spring(response: 0.22, dampingFraction: 0.56), value: isPopping)

                        Text(glassConfig.label(for: idx))
                            .font(.system(size: 10.75, weight: isHighlighted ? .semibold : .medium))
                            .tracking(-0.1)
                            .foregroundStyle(fgColor)
                            .lineLimit(1)
                    }
                    .scaleEffect(isLensHover ? 1.08 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.74), value: isLensHover)
                    .frame(width: tabW, height: LiquidLoupePhysics.trackHeight)
                }
            }
        }
        .frame(width: trackW, height: LiquidLoupePhysics.trackHeight)
        .padding(.horizontal, LiquidLoupePhysics.barHorizontalInset)
        .frame(width: dockWidth, height: LiquidLoupePhysics.barHeight)
        .clipShape(Capsule())
    }
}

/// Transparent Interactive Hit Overlay sitting directly above `MetalLiquidDockView`:
/// - Leaves all space outside the Mini-Player and Navbar pills 100% open for scrolling `NavigationStack`.
/// - Handles native Mini-Player tap-to-expand, horizontal track swipe, Heart, Play/Pause, Next,
///   and 120Hz continuous 4-tab `DragGesture` + full VoiceOver accessibility.
struct LiquidDockHitOverlay: View {
    @Binding var selectedTab: AppTab
    @Binding var miniSwipeOffsetX: CGFloat
    let physics: LiquidLoupePhysics
    let bridge: BackdropCaptureBridge
    let containerWidth: CGFloat
    let safeAreaBottom: CGFloat
    let onExpandPlayer: () -> Void

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(LiquidGlassConfig.self) private var glassConfig
    @GestureState private var isNavGestureActive = false
    @GestureState private var isMiniGestureActive = false

    private let tabs = AppTab.allCases

    var body: some View {
        let dockW = LiquidLoupePhysics.dockWidth(forContainerWidth: containerWidth)
        let trackW = max(40, dockW - LiquidLoupePhysics.barHorizontalInset * 2)
        let bottomM = LiquidLoupePhysics.bottomMargin(safeAreaBottom: safeAreaBottom)

        VStack(spacing: LiquidLoupePhysics.dockGap) {
            if let track = player.currentTrack {
                miniPlayerHitTarget(track: track, width: dockW)
            }

            navbarHitTarget(dockWidth: dockW, trackWidth: trackW)
        }
        .padding(.bottom, bottomM)
        .onAppear {
            physics.updateTrackWidth(trackW)
        }
        .onChange(of: trackW) { _, newWidth in
            physics.updateTrackWidth(newWidth)
        }
    }

    private func miniPlayerHitTarget(track: Track, width: CGFloat) -> some View {
        return HStack(spacing: 0) {
            // Left & center body: instant tactile press, tap to expand, swipe horizontally to skip, swipe up to expand
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isMiniGestureActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            if !physics.isMiniPlayerPressed {
                                physics.setMiniPlayerPressed(true)
                            }
                            if abs(value.translation.width) > 12 && abs(value.translation.width) > abs(value.translation.height) {
                                physics.setMiniSwipeOffset(value.translation.width, animated: false)
                                miniSwipeOffsetX = value.translation.width
                                bridge.miniSwipeOffsetX = value.translation.width
                            }
                        }
                        .onEnded { value in
                            physics.setMiniPlayerPressed(false)
                            let dx = value.translation.width
                            let dy = value.translation.height
                            if abs(dx) < 12 && abs(dy) < 12 {
                                Haptics.light()
                                onExpandPlayer()
                            } else if dy < -28 {
                                Haptics.light()
                                onExpandPlayer()
                            } else if dx < -52 {
                                Haptics.light()
                                player.skipNext()
                            } else if dx > 52 {
                                Haptics.light()
                                player.skipPrevious()
                            }
                            physics.setMiniSwipeOffset(0, animated: true)
                            bridge.miniSwipeOffsetX = 0
                            miniSwipeOffsetX = 0
                        }
                )
                .onChange(of: isMiniGestureActive) { _, active in
                    if !active {
                        physics.setMiniPlayerPressed(false)
                        physics.setMiniSwipeOffset(0, animated: true)
                        bridge.miniSwipeOffsetX = 0
                        miniSwipeOffsetX = 0
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("\(track.title) oleh \(track.artist)")
                .accessibilityHint("Ketuk untuk membuka pemutar penuh")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    Haptics.light()
                    onExpandPlayer()
                }

            // Trailing action buttons aligned 1:1 over the native Mini-Player icons
            HStack(spacing: 5) {
                Button {
                    Haptics.light()
                    Task { await player.toggleLike(for: track) }
                } label: {
                    Color.clear.frame(width: 34, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isLiked(track.id) ? "Batal suka" : "Sukai lagu")

                Button {
                    Haptics.medium()
                    player.togglePlayPause()
                } label: {
                    Color.clear.frame(width: 40, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Jeda" : "Putar")

                Button {
                    Haptics.light()
                    player.skipNext()
                } label: {
                    Color.clear.frame(width: 32, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Lagu berikutnya")
            }
            .padding(.trailing, 11)
        }
        .frame(width: width, height: LiquidLoupePhysics.miniHeight)
        .clipShape(Capsule())
    }

    private func navbarHitTarget(dockWidth: CGFloat, trackWidth: CGFloat) -> some View {
        let tabW = max(1, trackWidth / CGFloat(tabs.count))

        return HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { idx, _ in
                let isHighlighted = (physics.hoveredIndex ?? physics.activeIndex) == idx
                Color.clear
                    .frame(width: tabW, height: LiquidLoupePhysics.trackHeight)
                    .contentShape(Rectangle())
                    .accessibilityElement()
                    .accessibilityLabel(glassConfig.label(for: idx))
                    .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : [.isButton])
                    .accessibilityAction {
                        if tabs.indices.contains(idx) {
                            Haptics.selection()
                            physics.triggerTabPop(idx)
                            selectedTab = tabs[idx]
                        }
                    }
            }
        }
        .frame(width: trackWidth, height: LiquidLoupePhysics.trackHeight)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($isNavGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    physics.handleDragChanged(localX: value.location.x) { hoveredIdx in
                        Haptics.selection()
                        physics.triggerTabPop(hoveredIdx)
                        if tabs.indices.contains(hoveredIdx) && selectedTab != tabs[hoveredIdx] {
                            selectedTab = tabs[hoveredIdx]
                        }
                    }
                }
                .onEnded { value in
                    physics.handleDragEnded(localX: value.location.x) { targetIdx in
                        if tabs.indices.contains(targetIdx) {
                            physics.triggerTabPop(targetIdx)
                            if selectedTab != tabs[targetIdx] {
                                Haptics.selection()
                                selectedTab = tabs[targetIdx]
                            } else {
                                Haptics.light()
                            }
                        }
                    }
                }
        )
        .onChange(of: isNavGestureActive) { _, active in
            if !active {
                physics.cancelActiveTouch()
            }
        }
        .padding(.horizontal, LiquidLoupePhysics.barHorizontalInset)
        .frame(width: dockWidth, height: LiquidLoupePhysics.barHeight)
    }
}
