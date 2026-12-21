import SwiftUI
import UIKit

/// Pixel-matched "Pengaturan" screen inspired by Reference Video Frame 00:03
struct SettingsView: View {
    let onOpenLiquidGlassSettings: () -> Void

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(OfflineDownloadManager.self) private var downloadManager
    @Environment(ListeningStatsManager.self) private var statsManager
    @Environment(AuroraUpdateChecker.self) private var updateChecker

    @State private var filterText = ""
    @State private var showClearDownloadsConfirm = false
    @State private var cacheNotice: String?
    @State private var artworkCacheSize = "0 KB"
    @State private var selectedCacheLimit: CacheStorageLimit = .mb100
    @State private var backupCopied = false

    var body: some View {
        @Bindable var bindablePlayer = player

        ZStack {
            AuralysTheme.obsidianBase.ignoresSafeArea()

            List {
                // Search Bar inside Settings (Matches Frame 00:03!)
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(AuralysTheme.textSecondary)
                        TextField("Cari pengaturan...", text: $filterText)
                            .foregroundStyle(.white)
                            .tint(AuralysTheme.accentCyan)
                    }
                }
                .listRowBackground(AuralysTheme.cardSurface)

                if updateChecker.shouldShowBanner {
                    Section {
                        AuroraUpdateBannerView()
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                            .listRowBackground(Color.clear)
                    }
                }

                // YouTube Music Account Section
                if matches("youtube music akun login keluar sinkronisasi") {
                    Section("YouTube Music") {
                        HStack(spacing: 14) {
                            if let avatarURL = authManager.avatarURL {
                                CachedArtworkView(url: avatarURL, cornerRadius: 24, fallbackIcon: "person.fill", maxPixelSize: 120)
                                    .frame(width: 48, height: 48)
                            } else {
                                Image(systemName: authManager.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                                    .font(.system(size: 36))
                                    .foregroundStyle(.white.opacity(0.86))
                                    .frame(width: 48, height: 48)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(authManager.isSignedIn ? authManager.displayName : "Mode Tamu")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                Text("Sinkronkan riwayat, lagu disukai, pustaka & playlist")
                                    .font(.caption)
                                    .foregroundStyle(AuralysTheme.textSecondary)
                            }
                        }
                        .padding(.vertical, 4)

                        Toggle(isOn: $bindablePlayer.autoSyncAccount) {
                            Label("Sinkronisasi otomatis dengan akun", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .tint(AuralysTheme.accentCyan)

                        if authManager.isSignedIn {
                            Button(role: .destructive) {
                                Task { await authManager.signOut() }
                            } label: {
                                Label("Keluar", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        } else {
                            Button {
                                authManager.showLoginSheet = true
                            } label: {
                                Label("Masuk dengan Google / YT Music", systemImage: "person.badge.key.fill")
                                    .foregroundStyle(AuralysTheme.accentCyan)
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                    .listRowBackground(AuralysTheme.cardSurface)
                }

                // Tampilan & Optik Liquid Glass
                if matches("tampilan liquid glass refraksi chromatic blur bevel lensa optik") {
                    Section("Tampilan") {
                        Button {
                            Haptics.light()
                            onOpenLiquidGlassSettings()
                        } label: {
                            HStack(spacing: 12) {
                                Label("Liquid Glass Settings", systemImage: "square.2.layers.3d")
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AuralysTheme.textTertiary)
                            }
                        }
                    }
                    .listRowBackground(AuralysTheme.cardSurface)
                }

                // Suara dan Pemutaran
                if matches("suara pemutaran audio kualitas autoplay sponsorblock tempo pitch crossfade eq latar belakang tiktok instagram game panggilan campur mix") {
                    Section("Suara dan pemutaran") {
                        Picker("Kualitas Audio", selection: $bindablePlayer.preferredQuality) {
                            ForEach(AudioQuality.allCases) { quality in
                                Text(quality.rawValue).tag(quality)
                            }
                        }

                        Toggle(isOn: $bindablePlayer.mixAudioInBackground) {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Putar Tanpa Jeda di Aplikasi Lain", systemImage: "speaker.wave.2")
                                Text("Musik tetap berjalan saat membuka TikTok, Instagram, atau game. Matikan untuk kontrol eksklusif Layar Terkunci.")
                                    .font(.caption2)
                                    .foregroundStyle(AuralysTheme.textSecondary)
                            }
                        }
                        .tint(AuralysTheme.accentCyan)

                        Toggle(isOn: $bindablePlayer.autoplayEnabled) {
                            Label("Radio Putar Otomatis", systemImage: "infinity")
                        }
                        .tint(AuralysTheme.accentCyan)

                        Toggle(isOn: $bindablePlayer.sponsorBlockEnabled) {
                            Label("SponsorBlock (Lewati Non-Musik)", systemImage: "forward.end.alt")
                        }
                        .tint(AuralysTheme.accentCyan)

                        Toggle(isOn: $bindablePlayer.pitchShiftWithSpeed) {
                            Label("Varispeed Pitch (Slowed / Sped Up)", systemImage: "waveform.path")
                        }
                        .tint(AuralysTheme.accentCyan)
                    }
                    .listRowBackground(AuralysTheme.cardSurface)
                }

                // Penyimpanan & Cache
                if matches("penyimpanan cache offline unduhan hapus") {
                    Section("Penyimpanan") {
                        HStack {
                            Label("Lagu Offline", systemImage: "arrow.down.circle.fill")
                            Spacer()
                            Text("\(downloadManager.downloadedRecords.count) lagu (\(downloadManager.totalStorageFormatted))")
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textSecondary)
                        }

                        HStack {
                            Label("Cache Gambar Artwork", systemImage: "photo.stack")
                            Spacer()
                            Text(artworkCacheSize)
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textSecondary)
                        }

                        Picker("Batas Cache Gambar & Stream", selection: $selectedCacheLimit) {
                            ForEach(CacheStorageLimit.allCases) { limit in
                                Text(limit.title).tag(limit)
                            }
                        }
                        .onChange(of: selectedCacheLimit) { _, newLimit in
                            Task {
                                _ = await ImageCacheStore.shared.setCacheLimit(newLimit)
                                artworkCacheSize = await ImageCacheStore.shared.diskCacheFormattedSize()
                            }
                        }

                        Button {
                            Task {
                                await StreamExtractor.shared.clearCache()
                                await ImageCacheStore.shared.clearDiskCache()
                                artworkCacheSize = await ImageCacheStore.shared.diskCacheFormattedSize()
                                cacheNotice = "Cache stream & gambar berhasil dibersihkan."
                            }
                        } label: {
                            Label(cacheNotice ?? "Bersihkan Cache Stream & Gambar", systemImage: "arrow.counterclockwise")
                        }

                        if !downloadManager.downloadedRecords.isEmpty {
                            Button(role: .destructive) {
                                showClearDownloadsConfirm = true
                            } label: {
                                Label("Hapus Semua Unduhan Offline", systemImage: "trash")
                            }
                        }
                    }
                    .listRowBackground(AuralysTheme.cardSurface)
                }

                // Cadangan & Impor
                if matches("cadangan impor backup ekspor riwayat") {
                    Section("Cadangan dan impor") {
                        Button {
                            Task {
                                if let json = await statsManager.exportBackupJSON() {
                                    UIPasteboard.general.string = json
                                    backupCopied = true
                                }
                            }
                        } label: {
                            Label(
                                backupCopied ? "Backup JSON disalin ke Clipboard!" : "Salin Cadangan Statistik & Playlist (JSON)",
                                systemImage: "square.and.arrow.up"
                            )
                        }
                    }
                    .listRowBackground(AuralysTheme.cardSurface)
                }

                // Tentang Aurora
                if matches("tentang aurora versi pembaruan update") {
                    Section("Tentang Aurora") {
                        HStack {
                            Text("Versi")
                            Spacer()
                            Text("Aurora v\(AuroraUpdateChecker.resolvedCurrentVersion)")
                                .font(AuroraTypography.subhead.monospacedDigit())
                                .foregroundStyle(AuralysTheme.textSecondary)
                        }

                        Button {
                            Haptics.light()
                            Task {
                                await updateChecker.checkForUpdatesIfNeeded(force: true)
                            }
                        } label: {
                            HStack {
                                Label(
                                    updateChecker.isChecking
                                        ? "Memeriksa pembaruan..."
                                        : (updateChecker.lastManualCheckNotice ?? "Cek Pembaruan Aurora"),
                                    systemImage: "arrow.triangle.2.circlepath.circle"
                                )
                                Spacer()
                                if updateChecker.isChecking {
                                    ProgressView()
                                        .tint(AuralysTheme.accentCyan)
                                        .scaleEffect(0.8)
                                }
                            }
                        }
                        .disabled(updateChecker.isChecking)
                    }
                    .listRowBackground(AuralysTheme.cardSurface)
                }
            }
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(
                    height: player.currentTrack == nil
                        ? AuralysTheme.bottomContentInsetTabOnly
                        : AuralysTheme.bottomContentInsetWithMiniPlayer
                )
            }
        }
        .navigationTitle("Pengaturan")
        .navigationBarTitleDisplayMode(.large)
        .task {
            selectedCacheLimit = await ImageCacheStore.shared.currentCacheLimit()
            artworkCacheSize = await ImageCacheStore.shared.diskCacheFormattedSize()
        }
        .confirmationDialog(
            "Hapus semua lagu offline?",
            isPresented: $showClearDownloadsConfirm,
            titleVisibility: .visible
        ) {
            Button("Hapus Semua", role: .destructive) {
                Task { await downloadManager.clearAllDownloads() }
            }
            Button("Batal", role: .cancel) {}
        }
    }

    private func matches(_ keywords: String) -> Bool {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        return keywords.contains(q)
    }
}
