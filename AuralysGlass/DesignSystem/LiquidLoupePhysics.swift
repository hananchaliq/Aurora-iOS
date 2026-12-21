import Foundation
import Observation
import QuartzCore
import SwiftUI

private final class DisplayLinkTarget: NSObject {
    var onFrame: ((CFTimeInterval) -> Void)?

    @objc func handleTick(_ link: CADisplayLink) {
        onFrame?(link.timestamp)
    }
}

private final class DisplayLinkHolder {
    var link: CADisplayLink?
    var target: DisplayLinkTarget?

    deinit {
        link?.invalidate()
    }
}

/// Shared exact geometry constants & 120Hz ProMotion spring-physics port of `liquid-nav/src/App.tsx`:
/// - Pill Position Spring: stiff 460/250, damp 31/21 with exponential damping
/// - Inflate / Deflate Morph Spring: stiff 310/210, damp 21/22
/// - Velocity-Driven Jelly Squash & Stretch: desired = min(0.26, speed/1550 * jelly), stiff 300, damp 19
/// - Rubber-band overscroll (* 0.22) at ends, 0.28s flightBoost on tab switch, 0.14s pulse on same-tab tap
/// - Auto-pauses CADisplayLink at 0% CPU the moment the springs settle.
@Observable
@MainActor
final class LiquidLoupePhysics {
    static let tabCount: Int = 4
    static let maxDockWidth: CGFloat = 368
    static let dockHorizontalPadding: CGFloat = 14
    static let barHorizontalInset: CGFloat = 4
    static let barHeight: CGFloat = 62
    static let trackHeight: CGFloat = 56
    static let miniHeight: CGFloat = 60
    static let dockGap: CGFloat = 10
    static let stripHeadroomAboveMini: CGFloat = 34

    // Single source of truth for bottom strip geometry across Metal, Layer 2 Visuals & Hit Overlay
    // Matches Reference Video & Approved Preview (`24pt` above physical bottom on Face ID iPhones, `16pt` on SE).
    static func bottomMargin(safeAreaBottom: CGFloat) -> CGFloat {
        max(safeAreaBottom - 10, 16)
    }

    static func stripHeight(safeAreaBottom: CGFloat) -> CGFloat {
        bottomMargin(safeAreaBottom: safeAreaBottom) + barHeight + dockGap + miniHeight + stripHeadroomAboveMini
    }

    static func dockWidth(forContainerWidth width: CGFloat) -> CGFloat {
        min(maxDockWidth, max(240, width - dockHorizontalPadding * 2))
    }

    // Measured track width (360pt max on iPhone, matching `min(360px, 100vw - 36px)`)
    private(set) var trackWidth: CGFloat = 360

    // Spring-simulated optical state
    private(set) var pos: CGFloat = 0
    private(set) var morph: CGFloat = 0
    private(set) var squash: CGFloat = 0
    private(set) var hoveredIndex: Int? = nil
    private(set) var activeIndex: Int = 0
    private(set) var isAnimating: Bool = false

    // Tactile press & WA/IG elastic overscroll feedback (clean spring, ZERO water ripple)
    private(set) var isMiniPlayerPressed: Bool = false
    private(set) var miniPressScale: CGFloat = 1.0
    @ObservationIgnored private var miniPressScaleVel: CGFloat = 0
    private(set) var miniSwipeOffsetX: CGFloat = 0
    @ObservationIgnored private var miniSwipeTarget: CGFloat = 0
    @ObservationIgnored private var miniSwipeVel: CGFloat = 0
    private(set) var barOverscrollX: CGFloat = 0
    private(set) var barElasticScaleX: CGFloat = 1.0
    private(set) var barElasticScaleY: CGFloat = 1.0
    private(set) var barTapScale: CGFloat = 1.0
    @ObservationIgnored private var barOverscrollTarget: CGFloat = 0
    @ObservationIgnored private var barOverscrollVel: CGFloat = 0
    @ObservationIgnored private var barTapScaleVel: CGFloat = 0
    @ObservationIgnored private var tapBounceDecay: Double = 0
    private(set) var tabTapBounceIndex: Int? = nil
    @ObservationIgnored var onWakeLoupeMetal: (() -> Void)?

    /// Launch-only fractional tab offset (e.g. `--preview-lens-offset 0.45`) for mid-glide CI verification.
    let previewTabOffset: CGFloat?

    init(initialTabIndex: Int = 0) {
        let clamped = max(0, min(Self.tabCount - 1, initialTabIndex))
        self.activeIndex = clamped

        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "--preview-lens-offset"),
           idx + 1 < args.count,
           let parsed = Double(args[idx + 1]) {
            self.previewTabOffset = CGFloat(max(0.0, min(Double(Self.tabCount - 1), parsed)))
        } else {
            self.previewTabOffset = nil
        }

        let startSlot = self.previewTabOffset ?? CGFloat(clamped)
        let initialPos = startSlot * (360.0 / CGFloat(Self.tabCount))
        self.pos = initialPos
        self.posTarget = initialPos
    }

    // Internal simulation variables
    @ObservationIgnored private var posTarget: CGFloat = 0
    @ObservationIgnored private var posVel: CGFloat = 0
    @ObservationIgnored private var morphTarget: CGFloat = 0
    @ObservationIgnored private var morphVel: CGFloat = 0
    @ObservationIgnored private var squashVel: CGFloat = 0
    @ObservationIgnored private var flightBoost: Double = 0
    @ObservationIgnored private var isPointerDown: Bool = false
    @ObservationIgnored private var isDragging: Bool = false
    @ObservationIgnored private var startX: CGFloat = 0
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored private var hasSyncedInitialPos = false

    @ObservationIgnored private let displayLinkHolder = DisplayLinkHolder()
    @ObservationIgnored private weak var config: LiquidGlassConfig?

    var tabWidth: CGFloat {
        max(1, trackWidth / CGFloat(Self.tabCount))
    }

    var clampedMorph: Double {
        max(0, min(1, Double(morph)))
    }

    /// True ONLY when the overflowing 114x80 Liquid Loupe needs Metal GPU rendering.
    /// False while resting, scrolling, or interacting with the Mini-Player -> 0% Metal CPU/GPU cost!
    var wantsLoupeRender: Bool {
        clampedMorph > 0.002 || isPointerDown || flightBoost > 0 || (config?.effectiveAlwaysShowLens == true)
    }

    var restPillOpacity: Double {
        max(0, 1.0 - clampedMorph * 1.6)
    }

    var restPillScale: CGSize {
        CGSize(width: 1.0 + squash * 0.45, height: 1.0 - squash * 0.20)
    }

    var loupeScale: CGSize {
        let pop = CGFloat(config?.loupePop ?? LiquidGlassConfig.defaultLoupePop)
        let baseScale = 0.76 + morph * (pop - 0.76)
        let sx = max(0.70, baseScale * (1.0 + squash))
        let sy = max(0.68, baseScale * (1.0 - squash * 0.38))
        return CGSize(width: sx, height: sy)
    }

    /// Exact loupe center inside the bottom strip coordinate space (`0...stripWidth`, `0...stripHeight`).
    func loupeCenterInStrip(containerWidth: CGFloat, safeAreaBottom: CGFloat) -> CGPoint {
        let dockW = Self.dockWidth(forContainerWidth: containerWidth)
        let actualTrackW = max(40, dockW - Self.barHorizontalInset * 2)
        let trackLeft = (containerWidth - actualTrackW) / 2.0
        let cx = trackLeft + pos + (actualTrackW / CGFloat(Self.tabCount)) / 2.0 + barOverscrollX
        let stripH = Self.stripHeight(safeAreaBottom: safeAreaBottom)
        let margin = Self.bottomMargin(safeAreaBottom: safeAreaBottom)
        let cy = stripH - margin - Self.barHeight / 2.0
        return CGPoint(x: cx, y: cy)
    }

    /// Asymptotic rubber-band edge overscroll curve matching WhatsApp / Instagram iOS 26 dock feel.
    nonisolated static func rubberBandOffset(forRawOverscroll raw: CGFloat, maxTravel: CGFloat = 12.0) -> CGFloat {
        guard raw.isFinite, maxTravel.isFinite, raw != 0, maxTravel > 0 else { return 0 }
        let sign: CGFloat = raw < 0 ? -1 : 1
        let mag = abs(raw)
        return sign * maxTravel * (1.0 - exp(-mag / (maxTravel * 2.6)))
    }

    func bind(config: LiquidGlassConfig, initialTabIndex: Int) {
        self.config = config
        let clamped = max(0, min(Self.tabCount - 1, initialTabIndex))
        self.activeIndex = clamped
        let targetSlot = previewTabOffset ?? CGFloat(clamped)
        let exactX = targetSlot * tabWidth
        self.pos = exactX
        self.posTarget = exactX
        self.posVel = 0
        self.hasSyncedInitialPos = true

        if config.effectiveAlwaysShowLens {
            morph = 1.0
            morphTarget = 1.0
            if let previewTabOffset {
                hoveredIndex = max(0, min(Self.tabCount - 1, Int(previewTabOffset.rounded())))
                squash = 0.055
            }
        }
        setupDisplayLinkIfNeeded()
        wakeLoop()
    }

    func updateTrackWidth(_ newWidth: CGFloat) {
        guard newWidth > 40 else { return }
        let widthChanged = abs(newWidth - trackWidth) > 0.5
        guard widthChanged || !hasSyncedInitialPos else { return }
        trackWidth = newWidth
        hasSyncedInitialPos = true
        let targetSlot = previewTabOffset ?? CGFloat(activeIndex)
        let exactX = targetSlot * tabWidth
        pos = exactX
        posTarget = exactX
        posVel = 0
        if config?.effectiveAlwaysShowLens == true {
            morph = 1.0
            morphTarget = 1.0
            wakeLoop()
        }
    }

    func syncExternalTabSelection(_ index: Int) {
        let clamped = max(0, min(Self.tabCount - 1, index))
        guard clamped != activeIndex else { return }
        activeIndex = clamped
        if !isPointerDown {
            posTarget = CGFloat(clamped) * tabWidth
            flightBoost = 0.28
            wakeLoop()
        }
    }

    func refreshConfigChange() {
        wakeLoop()
    }

    func setMiniPlayerPressed(_ pressed: Bool) {
        isMiniPlayerPressed = pressed
        wakeLoop()
    }

    /// Drives the Mini-Player horizontal swipe offset on the exact same 120Hz spring shared by SwiftUI & Metal.
    func setMiniSwipeOffset(_ x: CGFloat, animated: Bool) {
        let safeX = x.isFinite ? x : 0
        miniSwipeTarget = safeX
        if !animated {
            miniSwipeOffsetX = safeX
            miniSwipeVel = 0
        }
        wakeLoop()
    }

    func triggerTabPop(_ index: Int) {
        tabTapBounceIndex = index
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 190_000_000)
            if self?.tabTapBounceIndex == index {
                self?.tabTapBounceIndex = nil
            }
        }
    }

    // MARK: - Pointer / Touch Interaction (1:1 from liquid-nav)

    func handleDragChanged(localX: CGFloat, onTabHovered: (Int) -> Void) {
        if !isPointerDown {
            isPointerDown = true
            isDragging = false
            startX = localX
            let left = localXToPillLeft(localX)
            let pressedIdx = slotIndex(forPillLeft: left)
            hoveredIndex = pressedIdx
            if pressedIdx != activeIndex {
                posTarget = CGFloat(pressedIdx) * tabWidth
            }
            wakeLoop()
            return
        }

        if !isDragging && abs(localX - startX) > 4 {
            isDragging = true
        }

        if isDragging {
            let (left, rawOverscroll) = localXToPillLeftAndOverscroll(localX)
            posTarget = left
            barOverscrollTarget = Self.rubberBandOffset(forRawOverscroll: rawOverscroll, maxTravel: 12.0)
            let idx = slotIndex(forPillLeft: left)
            if hoveredIndex != idx {
                hoveredIndex = idx
                onTabHovered(idx)
            }
            wakeLoop()
        }
    }

    func handleDragEnded(localX: CGFloat, onCommitTab: (Int) -> Void) {
        guard isPointerDown else { return }
        isPointerDown = false
        let wasDragging = isDragging
        isDragging = false
        barOverscrollTarget = 0

        let (left, _) = localXToPillLeftAndOverscroll(localX)
        let targetIdx = slotIndex(forPillLeft: left)

        if !wasDragging && targetIdx == activeIndex {
            // Subtle liquid pulse even when tapping the already-active tab
            flightBoost = max(flightBoost, 0.14)
        }

        let switched = targetIdx != activeIndex
        activeIndex = targetIdx
        hoveredIndex = nil
        posTarget = CGFloat(targetIdx) * tabWidth
        tapBounceDecay = 0.085
        if !wasDragging && switched {
            flightBoost = 0.28
        }
        onCommitTab(targetIdx)
        wakeLoop()
    }

    /// Safely deflates the loupe if iOS interrupts/cancels the DragGesture (home bar swipe, Control Center, call).
    func cancelActiveTouch() {
        guard isPointerDown else { return }
        isPointerDown = false
        isDragging = false
        hoveredIndex = nil
        barOverscrollTarget = 0
        tapBounceDecay = 0
        posTarget = CGFloat(activeIndex) * tabWidth
        wakeLoop()
    }

    // MARK: - Helpers

    private func localXToPillLeft(_ localX: CGFloat) -> CGFloat {
        localXToPillLeftAndOverscroll(localX).left
    }

    private func localXToPillLeftAndOverscroll(_ localX: CGFloat) -> (left: CGFloat, rawOverscroll: CGFloat) {
        let tw = tabWidth
        let desired = localX - tw / 2.0
        let maxLeft = max(0, trackWidth - tw)
        if desired < 0 {
            let rubber = Self.rubberBandOffset(forRawOverscroll: desired, maxTravel: tw * 0.24)
            return (rubber, desired)
        } else if desired > maxLeft {
            let rawOver = desired - maxLeft
            let rubber = Self.rubberBandOffset(forRawOverscroll: rawOver, maxTravel: tw * 0.24)
            return (maxLeft + rubber, rawOver)
        }
        return (desired, 0)
    }

    private func slotIndex(forPillLeft left: CGFloat) -> Int {
        let tw = tabWidth
        let raw = Int(floor((left + tw / 2.0) / tw))
        return max(0, min(Self.tabCount - 1, raw))
    }

    // MARK: - 120Hz ProMotion CADisplayLink Loop (Zero per-frame allocations)

    private func setupDisplayLinkIfNeeded() {
        guard displayLinkHolder.link == nil else { return }
        let target = DisplayLinkTarget()
        target.onFrame = { [weak self] ts in
            MainActor.assumeIsolated {
                self?.step(timestamp: ts)
            }
        }
        let link = CADisplayLink(target: target, selector: #selector(DisplayLinkTarget.handleTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        displayLinkHolder.target = target
        displayLinkHolder.link = link
    }

    private func wakeLoop() {
        setupDisplayLinkIfNeeded()
        isAnimating = true
        if wantsLoupeRender {
            onWakeLoupeMetal?()
        }
        if displayLinkHolder.link?.isPaused == true {
            lastTimestamp = 0
            displayLinkHolder.link?.isPaused = false
        }
    }

    private func step(timestamp: CFTimeInterval) {
        let dt: Double
        if lastTimestamp <= 0 {
            dt = 1.0 / 120.0
        } else {
            dt = min(0.032, max(0.001, timestamp - lastTimestamp))
        }
        lastTimestamp = timestamp

        let cfg = config
        let alwaysLens = cfg?.effectiveAlwaysShowLens ?? false
        let jelly = cfg?.jelly ?? LiquidGlassConfig.defaultJelly

        // Hold exact synthetic mid-glide frame for CI Simulator screenshot verification
        if previewTabOffset != nil && !isPointerDown && alwaysLens {
            morph = 1.0
            morphTarget = 1.0
            squash = 0.055
            isAnimating = false
            displayLinkHolder.link?.isPaused = true
            return
        }

        // 1. Pill Position Spring (WA/IG iOS 26 calibrated snappier release)
        let posStiff: Double = isDragging ? 520.0 : 285.0
        let posDamp: Double = isDragging ? 32.0 : 18.8
        let posVelNext = (Double(posVel) + Double(posTarget - pos) * posStiff * dt) * exp(-posDamp * dt)
        posVel = CGFloat(posVelNext)
        pos += posVel * CGFloat(dt)

        if flightBoost > 0 {
            flightBoost = max(0, flightBoost - dt)
        }
        if tapBounceDecay > 0 {
            tapBounceDecay = max(0, tapBounceDecay - dt)
        }

        let speed = abs(Double(posVel))
        let distToTarget = abs(Double(posTarget - pos))
        let isSettling = distToTarget > 1.2 || speed > 20.0
        let wantLens = alwaysLens || isPointerDown || flightBoost > 0 || (Double(morph) > 0.2 && isSettling)

        // 2. Inflate / Deflate Morph Spring
        morphTarget = wantLens ? 1.0 : 0.0
        let morphStiff: Double = wantLens ? 360.0 : 240.0
        let morphDamp: Double = wantLens ? 18.5 : 21.0
        let morphVelNext = (Double(morphVel) + Double(morphTarget - morph) * morphStiff * dt) * exp(-morphDamp * dt)
        morphVel = CGFloat(morphVelNext)
        morph += morphVel * CGFloat(dt)

        // 3. Velocity-Driven Jelly Squash & Stretch Spring
        let desiredSquash = min(0.28, (speed / 1450.0) * jelly)
        let squashVelNext = (Double(squashVel) + (desiredSquash - Double(squash)) * 320.0 * dt) * exp(-17.5 * dt)
        squashVel = CGFloat(squashVelNext)
        squash += squashVel * CGFloat(dt)

        // 4. Whole-Bar Rubber-Band Edge Overscroll & Subtle Tap-Settle Bounce
        let overStiff: Double = isDragging ? 460.0 : 275.0
        let overDamp: Double = isDragging ? 30.0 : 17.5
        let overVelNext = (Double(barOverscrollVel) + Double(barOverscrollTarget - barOverscrollX) * overStiff * dt) * exp(-overDamp * dt)
        barOverscrollVel = CGFloat(overVelNext)
        barOverscrollX += barOverscrollVel * CGFloat(dt)

        let overMag = abs(barOverscrollX)
        barElasticScaleX = 1.0 + min(0.036, overMag / 340.0)
        barElasticScaleY = 1.0 - min(0.022, overMag / 520.0)

        let barTapTarget: CGFloat
        if isPointerDown && !isDragging {
            barTapTarget = 0.988
        } else if tapBounceDecay > 0 {
            barTapTarget = 1.012
        } else {
            barTapTarget = 1.0
        }
        let tapVelNext = (Double(barTapScaleVel) + Double(barTapTarget - barTapScale) * 340.0 * dt) * exp(-19.0 * dt)
        barTapScaleVel = CGFloat(tapVelNext)
        barTapScale += barTapScaleVel * CGFloat(dt)

        // 5. Mini-Player Tactile Press & Swipe Return Springs (0% CPU once settled, zero water ripple)
        let isHoldingAny = isPointerDown || isMiniPlayerPressed
        let miniTarget: CGFloat = isMiniPlayerPressed ? 0.972 : 1.0
        let miniVelNext = (Double(miniPressScaleVel) + Double(miniTarget - miniPressScale) * 420.0 * dt) * exp(-26.0 * dt)
        miniPressScaleVel = CGFloat(miniVelNext)
        miniPressScale += miniPressScaleVel * CGFloat(dt)

        let swipeVelNext = (Double(miniSwipeVel) + Double(miniSwipeTarget - miniSwipeOffsetX) * 360.0 * dt) * exp(-21.0 * dt)
        miniSwipeVel = CGFloat(swipeVelNext)
        miniSwipeOffsetX += miniSwipeVel * CGFloat(dt)

        // Auto-pause loop once completely settled -> 0% idle CPU/battery
        let posSettled = distToTarget < 0.05 && speed < 0.4
        let morphSettled = abs(Double(morphTarget - morph)) < 0.002 && abs(Double(morphVel)) < 0.01
        let squashSettled = abs(Double(squash)) < 0.001 && abs(Double(squashVel)) < 0.01
        let overSettled = abs(Double(barOverscrollTarget - barOverscrollX)) < 0.04 && abs(Double(barOverscrollVel)) < 0.25
        let tapSettled = abs(Double(barTapTarget - barTapScale)) < 0.0008 && abs(Double(barTapScaleVel)) < 0.005
        let miniSettled = abs(Double(miniTarget - miniPressScale)) < 0.0008 && abs(Double(miniPressScaleVel)) < 0.005
        let miniSwipeSettled = abs(Double(miniSwipeTarget - miniSwipeOffsetX)) < 0.05 && abs(Double(miniSwipeVel)) < 0.4

        if !isHoldingAny && flightBoost <= 0 && tapBounceDecay <= 0 && posSettled && morphSettled && squashSettled && overSettled && tapSettled && miniSettled && miniSwipeSettled {
            miniPressScale = miniTarget
            miniPressScaleVel = 0
            miniSwipeOffsetX = miniSwipeTarget
            miniSwipeVel = 0
            barOverscrollX = 0
            barOverscrollVel = 0
            barElasticScaleX = 1.0
            barElasticScaleY = 1.0
            barTapScale = 1.0
            barTapScaleVel = 0
            pos = posTarget
            posVel = 0
            morph = morphTarget
            morphVel = 0
            squash = 0
            squashVel = 0
            isAnimating = false
            displayLinkHolder.link?.isPaused = true
        }
    }
}
