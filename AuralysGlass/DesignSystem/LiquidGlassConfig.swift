import Foundation
import Observation

/// Optical Liquid Glass configuration calibrated for Aurora v1.6.0 (WA/IG iOS 26 elastic springs):
/// Refraksi Kaca = 13, Chromatic Aberration = 6, Lebar Bevel = 20%, Blur Navbar = 7px,
/// Tint Opacity = 38%, Saturation = 220%, Ukuran Keluar Lensa (Pop) = 1.08x,
/// Elastisitas Jelly Motion = 0.82, Tampilkan Lensa Terus = OFF, Mode Terang = OFF.
@Observable
@MainActor
final class LiquidGlassConfig {
    private static let storageKey = "aurora_liquid_glass_config_v5"

    // Calibrated v1.6.0 Liquid Glass reference defaults
    static let defaultRefraction: Double = 13
    static let defaultChromatic: Double = 6
    static let defaultBezelWidth: Double = 20
    static let defaultBarBlur: Double = 7
    static let defaultTintOpacity: Double = 38
    static let defaultSaturation: Double = 220
    static let defaultLoupePop: Double = 1.08
    static let defaultJelly: Double = 0.82
    static let defaultAlwaysShowLens: Bool = false
    static let defaultOverLight: Bool = false
    static let defaultAutoDriftBg: Bool = true
    static let defaultLabels: [String] = ["Beranda", "Cari", "Pustaka", "Kamu"]

    struct Snapshot: Codable, Equatable {
        var refraction: Double
        var chromatic: Double
        var bezelWidth: Double
        var barBlur: Double
        var tintOpacity: Double
        var saturation: Double
        var loupePop: Double
        var jelly: Double
        var alwaysShowLens: Bool
        var overLight: Bool
        var autoDriftBg: Bool
        var labels: [String]
    }

    var refraction: Double { didSet { persist() } }
    var chromatic: Double { didSet { persist() } }
    var bezelWidth: Double { didSet { persist() } }
    var barBlur: Double { didSet { persist() } }
    var tintOpacity: Double { didSet { persist() } }
    var saturation: Double { didSet { persist() } }
    var loupePop: Double { didSet { persist() } }
    var jelly: Double { didSet { persist() } }
    var alwaysShowLens: Bool { didSet { persist() } }
    var overLight: Bool { didSet { persist() } }
    var autoDriftBg: Bool { didSet { persist() } }
    var labels: [String] { didSet { persist() } }

    /// Launch-only override for CI Simulator screenshots (`--preview-lens`) without mutating persisted user defaults.
    let forcePreviewLens: Bool

    var effectiveAlwaysShowLens: Bool {
        alwaysShowLens || forcePreviewLens
    }

    private var isRestoring = false
    /// Monotonic counter incremented on every config mutation so MetalLiquidDockView detects changes in O(1).
    @ObservationIgnored private(set) var configVersion: Int = 0

    init() {
        self.forcePreviewLens = ProcessInfo.processInfo.arguments.contains("--preview-lens")

        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            self.refraction = saved.refraction
            self.chromatic = saved.chromatic
            self.bezelWidth = saved.bezelWidth
            self.barBlur = saved.barBlur
            self.tintOpacity = saved.tintOpacity
            self.saturation = saved.saturation
            self.loupePop = saved.loupePop
            self.jelly = saved.jelly
            self.alwaysShowLens = saved.alwaysShowLens
            self.overLight = saved.overLight
            self.autoDriftBg = saved.autoDriftBg
            self.labels = saved.labels.count == 4 ? saved.labels : Self.defaultLabels
        } else {
            self.refraction = Self.defaultRefraction
            self.chromatic = Self.defaultChromatic
            self.bezelWidth = Self.defaultBezelWidth
            self.barBlur = Self.defaultBarBlur
            self.tintOpacity = Self.defaultTintOpacity
            self.saturation = Self.defaultSaturation
            self.loupePop = Self.defaultLoupePop
            self.jelly = Self.defaultJelly
            self.alwaysShowLens = Self.defaultAlwaysShowLens
            self.overLight = Self.defaultOverLight
            self.autoDriftBg = Self.defaultAutoDriftBg
            self.labels = Self.defaultLabels
        }
    }

    func label(for index: Int) -> String {
        guard index >= 0 && index < labels.count else {
            return Self.defaultLabels.indices.contains(index) ? Self.defaultLabels[index] : ""
        }
        let custom = labels[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? Self.defaultLabels[index] : custom
    }

    func resetDefaults() {
        isRestoring = true
        refraction = Self.defaultRefraction
        chromatic = Self.defaultChromatic
        bezelWidth = Self.defaultBezelWidth
        barBlur = Self.defaultBarBlur
        tintOpacity = Self.defaultTintOpacity
        saturation = Self.defaultSaturation
        loupePop = Self.defaultLoupePop
        jelly = Self.defaultJelly
        alwaysShowLens = Self.defaultAlwaysShowLens
        overLight = Self.defaultOverLight
        autoDriftBg = Self.defaultAutoDriftBg
        labels = Self.defaultLabels
        isRestoring = false
        persist()
    }

    private func persist() {
        guard !isRestoring else { return }
        configVersion &+= 1
        let snap = Snapshot(
            refraction: refraction,
            chromatic: chromatic,
            bezelWidth: bezelWidth,
            barBlur: barBlur,
            tintOpacity: tintOpacity,
            saturation: saturation,
            loupePop: loupePop,
            jelly: jelly,
            alwaysShowLens: alwaysShowLens,
            overLight: overLight,
            autoDriftBg: autoDriftBg,
            labels: labels
        )
        if let data = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
