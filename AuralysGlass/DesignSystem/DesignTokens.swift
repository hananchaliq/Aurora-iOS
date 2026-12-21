import SwiftUI
import UIKit

enum AuralysTheme {
    // MARK: - Matte Obsidian & Official Icon-Derived Brand Palette (ZERO alay neon glow)
    static let obsidianBase = Color(red: 0.031, green: 0.035, blue: 0.047)
    static let cardSurface = Color(red: 0.082, green: 0.086, blue: 0.110)
    static let cardSurfaceElevated = Color(red: 0.118, green: 0.125, blue: 0.157)
    static let deepSurface = Color(red: 0.055, green: 0.060, blue: 0.078)
    static let hairlineBorder = Color.white.opacity(0.08)

    // Strictly derived from Aurora icon.png (#4CC9F0, #4BE3AC, #7B6EF6, #FA2D55)
    static let accentCyan = Color(red: 0.298, green: 0.788, blue: 0.941)
    static let accentIndigo = Color(red: 0.482, green: 0.431, blue: 0.965)
    static let accentRose = Color(red: 0.980, green: 0.176, blue: 0.333)
    static let accentMint = Color(red: 0.294, green: 0.890, blue: 0.675)
    static let streakFlame = Color(red: 1.00, green: 0.44, blue: 0.22)

    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.68)
    static let textTertiary = Color.white.opacity(0.45)

    // MARK: - Spacing Scale
    static let spacingXS: CGFloat = 4
    static let spacingSM: CGFloat = 8
    static let spacingMD: CGFloat = 16
    static let spacingLG: CGFloat = 24
    static let spacingXL: CGFloat = 32

    // MARK: - Bottom Safe Clearance (Unified 4-Tab Liquid Glass Dock + MiniPlayer)
    static let bottomContentInsetWithMiniPlayer: CGFloat = 166
    static let bottomContentInsetTabOnly: CGFloat = 96

    // MARK: - Responsive Spring Physics (120fps ProMotion Snappy)
    static let navLensSpring = Animation.interactiveSpring(response: 0.28, dampingFraction: 0.78, blendDuration: 0.08)
    static let glassSpring = Animation.spring(response: 0.34, dampingFraction: 0.82)
    static let artworkSpring = Animation.spring(response: 0.44, dampingFraction: 0.76)
    static let lyricSpring = Animation.spring(response: 0.38, dampingFraction: 0.84)
}

/// Instagram / Threads-grade pure SF Pro typography scale (zero inconsistent `.rounded` headers).
enum AuroraTypography {
    static let screenTitle = Font.system(size: 28, weight: .bold, design: .default)
    static let screenTitleTracking: CGFloat = -0.5

    static let sectionTitle = Font.system(size: 20, weight: .bold, design: .default)
    static let sectionTitleTracking: CGFloat = -0.35

    static let cardTitle = Font.system(size: 15.5, weight: .semibold, design: .default)
    static let cardTitleTracking: CGFloat = -0.15

    static let body = Font.system(size: 15, weight: .regular, design: .default)
    static let subhead = Font.system(size: 13.5, weight: .medium, design: .default)
    static let caption = Font.system(size: 13, weight: .regular, design: .default)
    static let micro = Font.system(size: 11.5, weight: .medium, design: .default)
}

enum Haptics {
    @MainActor
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @MainActor
    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    @MainActor
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
