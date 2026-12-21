import SwiftUI

/// Tab 4 — "Kamu" (Pixel-matched to Reference Video Frames 00:02 - 00:06 & 00:16)
struct ProfileHubView: View {
    let onOpenHistory: () -> Void
    let onOpenStats: () -> Void
    let onOpenAudioFX: () -> Void
    let onOpenSettings: () -> Void
    let onOpenLiquidGlassSettings: () -> Void

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(ListeningStatsManager.self) private var statsManager

    var body: some View {
        @Bindable var bindablePlayer = player

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // Header Row
                HStack {
                    Text("Kamu")
                        .font(AuroraTypography.screenTitle)
                        .tracking(AuroraTypography.screenTitleTracking)
                        .foregroundStyle(.white)

                    Spacer()

                    Button {
                        Haptics.light()
                        onOpenSettings()
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 42)
                            .background(AuralysTheme.cardSurface, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pengaturan")
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                // Streak Card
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

                // Primary Metrolist Action Group (Matches Video Frame 00:02)
                VStack(spacing: 0) {
                    hubRow(icon: "clock.arrow.circlepath", title: "Riwayat", badge: "\(statsManager.history.count)") {
                        onOpenHistory()
                    }
                    Divider().overlay(AuralysTheme.hairlineBorder).padding(.leading, 52)

                    hubRow(icon: "chart.bar.xaxis", title: "Statistik dan recap", badge: "\(statsManager.totalMinutesListened) mnt") {
                        onOpenStats()
                    }
                    Divider().overlay(AuralysTheme.hairlineBorder).padding(.leading, 52)

                    hubRow(
                        icon: "slider.vertical.3",
                        title: "Ekualiser & Tempo / Pitch",
                        badge: player.playbackRate == 1.0 ? "Normal" : String(format: "%.2fx", player.playbackRate)
                    ) {
                        onOpenAudioFX()
                    }
                    Divider().overlay(AuralysTheme.hairlineBorder).padding(.leading, 52)

                    hubRow(icon: "square.2.layers.3d", title: "Liquid Glass Settings", badge: nil) {
                        onOpenLiquidGlassSettings()
                    }
                    Divider().overlay(AuralysTheme.hairlineBorder).padding(.leading, 52)

                    hubRow(icon: "gearshape", title: "Pengaturan lengkap", badge: nil) {
                        onOpenSettings()
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(AuralysTheme.cardSurface)
                )
                .padding(.horizontal, 16)

                // "YouTube Music" Account Sync Section (Exact Match to Video Frame 00:02-00:05)
                VStack(alignment: .leading, spacing: 10) {
                    Text("YouTube Music")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AuralysTheme.textSecondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        HStack(spacing: 14) {
                            if let avatarURL = authManager.avatarURL {
                                CachedArtworkView(url: avatarURL, cornerRadius: 22, fallbackIcon: "person.fill", maxPixelSize: 120)
                                    .frame(width: 44, height: 44)
                            } else {
                                Image(systemName: authManager.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                                    .font(.system(size: 32))
                                    .foregroundStyle(.white.opacity(0.86))
                                    .frame(width: 44, height: 44)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(authManager.isSignedIn ? authManager.displayName : "Masuk YouTube Music")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                if authManager.isSignedIn {
                                    Text(
                                        statsManager.isSyncingCloudVault
                                            ? "Menyinkronkan 3 perangkat..."
                                            : (statsManager.lastCloudSyncDate != nil
                                                ? "Tersinkron di Windows, iOS & Android"
                                                : "Streak, Statistik & Playlist lintas perangkat aktif")
                                    )
                                    .font(.caption)
                                    .foregroundStyle(AuralysTheme.textSecondary)
                                    .lineLimit(2)
                                } else {
                                    Text("Masuk untuk sinkronisasi 1 akun di Windows, iOS & Android")
                                        .font(.caption)
                                        .foregroundStyle(AuralysTheme.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer()
                            if authManager.isSignedIn {
                                Button {
                                    Haptics.light()
                                    Task {
                                        await player.syncYTMusicAccountData()
                                        await statsManager.syncWithCloudVault(session: authManager.session)
                                    }
                                } label: {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(8)
                                        .background(AuralysTheme.cardSurfaceElevated, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .disabled(statsManager.isSyncingCloudVault)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)

                        Divider().overlay(AuralysTheme.hairlineBorder).padding(.leading, 52)

                        HStack(spacing: 14) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.white.opacity(0.86))
                                .frame(width: 28)

                            Text("Sinkronisasi otomatis dengan akun")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)

                            Spacer()

                            Toggle("", isOn: $bindablePlayer.autoSyncAccount)
                                .labelsHidden()
                                .tint(AuralysTheme.accentCyan)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)

                        Divider().overlay(AuralysTheme.hairlineBorder).padding(.leading, 52)

                        if authManager.isSignedIn {
                            Button {
                                Haptics.medium()
                                Task { await authManager.signOut() }
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "rectangle.portrait.and.arrow.right")
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.86))
                                        .frame(width: 28)
                                    Text("Keluar")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.white)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                Haptics.medium()
                                authManager.showLoginSheet = true
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "person.badge.key.fill")
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundStyle(AuralysTheme.accentCyan)
                                        .frame(width: 28)
                                    Text("Masuk dengan Google")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(AuralysTheme.accentCyan)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AuralysTheme.textTertiary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(AuralysTheme.cardSurface)
                    )
                }
                .padding(.horizontal, 16)
            }
            .padding(
                .bottom,
                player.currentTrack == nil
                    ? AuralysTheme.bottomContentInsetTabOnly
                    : AuralysTheme.bottomContentInsetWithMiniPlayer
            )
        }
        .background(AuralysTheme.obsidianBase)
    }

    private func hubRow(icon: String, title: String, badge: String?, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 28)

                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)

                Spacer()

                if let badge {
                    Text(badge)
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(AuralysTheme.textTertiary)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AuralysTheme.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 15)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileGlassPressStyle(pressedScale: 0.98, cornerRadius: 12))
    }
}
