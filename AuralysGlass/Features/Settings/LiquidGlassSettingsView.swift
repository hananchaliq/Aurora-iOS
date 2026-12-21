import SwiftUI

/// Exact iOS port of the user's `Liquid Glass Settings` panel (Reference Screenshot #2).
/// Every slider updates the live Metal Liquid Glass Navbar & Optical Loupe below in real time at 120fps.
struct LiquidGlassSettingsView: View {
    @Environment(LiquidGlassConfig.self) private var glassConfig
    @Environment(AudioPlayerEngine.self) private var player

    var body: some View {
        @Bindable var config = glassConfig

        ZStack {
            AuralysTheme.obsidianBase.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Liquid Glass Settings")
                            .font(.system(size: 24, weight: .bold, design: .default))
                            .tracking(-0.4)
                            .foregroundStyle(.white)
                        Text("Tahan & geser tombol navigasi di bawah untuk melihat refraksi kaca liquid")
                            .font(.caption)
                            .foregroundStyle(AuralysTheme.textSecondary)
                    }
                    .padding(.top, 4)

                    // Mode Toggles (exact match to Screenshot #2)
                    VStack(spacing: 0) {
                        toggleRow(title: "Tampilkan Lensa Terus (Preview)", isOn: $config.alwaysShowLens)
                        Divider().overlay(AuralysTheme.hairlineBorder)
                        toggleRow(title: "Mode Terang (Light Glass)", isOn: $config.overLight)
                    }
                    .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(AuralysTheme.hairlineBorder, lineWidth: 0.7)
                    )

                    // Optik Liquid Loupe
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Optik Liquid Loupe")
                            .font(AuroraTypography.subhead.weight(.semibold))
                            .foregroundStyle(AuralysTheme.textSecondary)

                        sliderRow(
                            title: "Refraksi Kaca (Liquid Bend)",
                            valueText: "\(Int(config.refraction.rounded()))",
                            value: $config.refraction,
                            range: 0...65,
                            step: 1
                        )

                        sliderRow(
                            title: "Chromatic Aberration (RGB)",
                            valueText: "\(Int(config.chromatic.rounded()))",
                            value: $config.chromatic,
                            range: 0...28,
                            step: 1
                        )

                        sliderRow(
                            title: "Lebar Bevel Kaca",
                            valueText: "\(Int(config.bezelWidth.rounded()))%",
                            value: $config.bezelWidth,
                            range: 20...75,
                            step: 1
                        )

                        sliderRow(
                            title: "Blur Navbar",
                            valueText: "\(Int(config.barBlur.rounded()))px",
                            value: $config.barBlur,
                            range: 0...36,
                            step: 1
                        )

                        sliderRow(
                            title: "Tint Opacity Navbar",
                            valueText: "\(Int(config.tintOpacity.rounded()))%",
                            value: $config.tintOpacity,
                            range: 10...80,
                            step: 1
                        )

                        sliderRow(
                            title: "Saturation",
                            valueText: "\(Int(config.saturation.rounded()))%",
                            value: $config.saturation,
                            range: 100...220,
                            step: 5
                        )

                        sliderRow(
                            title: "Ukuran Keluar Lensa (Pop)",
                            valueText: String(format: "%.2fx", config.loupePop),
                            value: $config.loupePop,
                            range: 0.95...1.25,
                            step: 0.01
                        )

                        sliderRow(
                            title: "Elastisitas Jelly Motion",
                            valueText: String(format: "%.2f", config.jelly),
                            value: $config.jelly,
                            range: 0.0...2.0,
                            step: 0.05
                        )
                    }
                    .padding(16)
                    .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(AuralysTheme.hairlineBorder, lineWidth: 0.7)
                    )

                    // Label Navigasi
                    VStack(alignment: .leading, spacing: 10) {
                        Text("LABEL NAVIGASI")
                            .font(.caption2.weight(.bold))
                            .tracking(0.9)
                            .foregroundStyle(AuralysTheme.textSecondary)

                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                            spacing: 10
                        ) {
                            ForEach(0..<4, id: \.self) { idx in
                                TextField(
                                    LiquidGlassConfig.defaultLabels[idx],
                                    text: Binding(
                                        get: { config.labels.indices.contains(idx) ? config.labels[idx] : "" },
                                        set: { newValue in
                                            var updated = config.labels
                                            while updated.count < 4 {
                                                updated.append(LiquidGlassConfig.defaultLabels[updated.count])
                                            }
                                            updated[idx] = String(newValue.prefix(14))
                                            config.labels = updated
                                        }
                                    )
                                )
                                .font(.subheadline)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(AuralysTheme.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(AuralysTheme.hairlineBorder, lineWidth: 0.7)
                                )
                            }
                        }
                    }
                    .padding(16)
                    .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(AuralysTheme.hairlineBorder, lineWidth: 0.7)
                    )

                    // Reset Default (restores exact Screenshot #2 preset!)
                    Button {
                        Haptics.medium()
                        config.resetDefaults()
                    } label: {
                        Text("Reset Default")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(AuralysTheme.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(
                    .bottom,
                    player.currentTrack == nil
                        ? AuralysTheme.bottomContentInsetTabOnly
                        : AuralysTheme.bottomContentInsetWithMiniPlayer
                )
            }
        }
        .navigationTitle("Liquid Glass")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func toggleRow(title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
        }
        .tint(Color(red: 0.20, green: 0.84, blue: 0.45))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text(valueText)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(AuralysTheme.textSecondary)
            }
            Slider(value: value, in: range, step: step)
                .tint(.white)
        }
    }
}
