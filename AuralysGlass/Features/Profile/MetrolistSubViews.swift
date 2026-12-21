import SwiftUI

// MARK: - 1. Riwayat Pemutaran (Listening History)

struct ListeningHistoryView: View {
    @Environment(AudioPlayerEngine.self) private var player
    @Environment(ListeningStatsManager.self) private var statsManager

    @State private var showClearAlert = false

    private var ytHistory: [Track] {
        player.combinedYTMusicHistory
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !ytHistory.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Riwayat & Favorit YouTube Music")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white)
                                Text("\(ytHistory.count) lagu tersinkron • Prioritas #1 Smart Shuffle")
                                    .font(.caption)
                                    .foregroundStyle(AuralysTheme.accentCyan)
                            }
                            Spacer()
                            Button {
                                Haptics.medium()
                                player.playShuffled(tracks: ytHistory, fromPlaylist: false)
                            } label: {
                                Label("Acak", systemImage: "shuffle")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Color.white, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(ytHistory.prefix(35)) { track in
                            TrackRowView(track: track) {
                                player.play(track: track, inQueue: ytHistory)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }

                if statsManager.history.isEmpty && ytHistory.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 38))
                            .foregroundStyle(AuralysTheme.textTertiary)
                        Text("Belum ada riwayat pemutaran")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("Masuk akun YouTube Music atau putar lagu di Aurora agar riwayat otomatis tersinkron di sini.")
                            .font(.caption)
                            .foregroundStyle(AuralysTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 64)
                } else if !statsManager.history.isEmpty {
                    Text("Baru Diputar di Perangkat")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.top, 4)

                    let tracks = statsManager.history.map(\.track)
                    ForEach(statsManager.history) { entry in
                        TrackRowView(track: entry.track) {
                            player.play(track: entry.track, inQueue: tracks)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, AuralysTheme.bottomContentInsetWithMiniPlayer)
        }
        .background(AuralysTheme.obsidianBase.ignoresSafeArea())
        .navigationTitle("Riwayat")
        .navigationBarTitleDisplayMode(.large)
        .refreshable {
            await player.syncYTMusicAccountData()
        }
        .task {
            if player.ytMusicHistory.isEmpty {
                await player.syncYTMusicAccountData()
            }
        }
        .toolbar {
            if !statsManager.history.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Hapus") {
                        showClearAlert = true
                    }
                    .foregroundStyle(AuralysTheme.accentRose)
                }
            }
        }
        .confirmationDialog("Hapus seluruh riwayat pemutaran?", isPresented: $showClearAlert, titleVisibility: .visible) {
            Button("Hapus Riwayat", role: .destructive) {
                Task { await statsManager.clearHistory() }
            }
            Button("Batal", role: .cancel) {}
        }
    }
}

// MARK: - 2. Statistik dan Recap (Metrolist Stats Dashboard)

struct StatsRecapView: View {
    @Environment(AudioPlayerEngine.self) private var player
    @Environment(ListeningStatsManager.self) private var statsManager

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                StreakBannerCard(
                    streakDays: statsManager.streakDays,
                    listenedToday: statsManager.listenedToday
                )

                // Summary Stat Cards
                HStack(spacing: 12) {
                    statMetricCard(
                        value: "\(statsManager.totalMinutesListened)",
                        label: "Menit didengar",
                        icon: "headphones",
                        tint: AuralysTheme.accentCyan
                    )
                    statMetricCard(
                        value: "\(statsManager.history.count)",
                        label: "Total putar",
                        icon: "play.circle.fill",
                        tint: AuralysTheme.accentIndigo
                    )
                }

                // Top Songs
                if !statsManager.topTracks.isEmpty {
                    let topList = statsManager.topTracks.prefix(15).map(\.track)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Lagu Terpopuler Kamu")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                Haptics.medium()
                                if let first = topList.first {
                                    player.play(track: first, inQueue: topList)
                                }
                            } label: {
                                Text("Putar Semua")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.white, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        VStack(spacing: 2) {
                            ForEach(Array(statsManager.topTracks.prefix(15).enumerated()), id: \.element.id) { idx, stat in
                                HStack(spacing: 0) {
                                    TrackRowView(track: stat.track, indexNumber: idx + 1) {
                                        player.play(track: stat.track, inQueue: topList)
                                    }
                                }
                            }
                        }
                    }
                }

                // Top Artists
                if !statsManager.topArtists.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Artis Teratas")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)

                        ForEach(Array(statsManager.topArtists.prefix(8).enumerated()), id: \.offset) { idx, item in
                            HStack(spacing: 12) {
                                Text("\(idx + 1)")
                                    .font(.subheadline.monospacedDigit().weight(.bold))
                                    .foregroundStyle(AuralysTheme.textTertiary)
                                    .frame(width: 22)

                                CachedArtworkView(url: item.artworkURL, cornerRadius: 22, fallbackIcon: "person.fill", maxPixelSize: 120)
                                    .frame(width: 44, height: 44)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.artist)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Text("\(item.playCount)x diputar")
                                        .font(.caption)
                                        .foregroundStyle(AuralysTheme.textSecondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, AuralysTheme.bottomContentInsetWithMiniPlayer)
        }
        .background(AuralysTheme.obsidianBase.ignoresSafeArea())
        .navigationTitle("Statistik & Recap")
        .navigationBarTitleDisplayMode(.large)
    }

    private func statMetricCard(value: String, label: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .default))
                .monospacedDigit()
                .foregroundStyle(.white)
            Text(label)
                .font(.caption)
                .foregroundStyle(AuralysTheme.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AuralysTheme.hairlineBorder, lineWidth: 0.7)
        )
    }
}

// MARK: - 3. Ekualiser, Tempo / Pitch (Slowed & Sped Up) & SponsorBlock (Metrolist Audio Engine)

struct AudioFXControlView: View {
    @Environment(AudioPlayerEngine.self) private var player

    var body: some View {
        @Bindable var bindablePlayer = player

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                // 12 Gaya Suara (8D Audio, Slowed + Reverb, Nightcore, Lo-Fi, Underwater...)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Gaya Suara", systemImage: "sparkles")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(AudioEffectTemplate.allCases.count) pilihan")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AuralysTheme.textSecondary)
                    }

                    LazyVGrid(
                        columns: [GridItem(.flexible(minimum: 0), spacing: 10), GridItem(.flexible(minimum: 0), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(AudioEffectTemplate.allCases) { tpl in
                            let active = player.effectTemplate == tpl
                            Button {
                                Haptics.medium()
                                withAnimation(AuralysTheme.glassSpring) {
                                    player.applyEffectTemplate(tpl)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(tpl.rawValue)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(active ? .black : .white)
                                        .lineLimit(1)
                                    Text(tpl.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(active ? .black.opacity(0.68) : AuralysTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 12)
                                .background(
                                    active ? Color.white : AuralysTheme.cardSurface,
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .strokeBorder(active ? Color.clear : AuralysTheme.hairlineBorder, lineWidth: 0.7)
                                )
                            }
                            .buttonStyle(TactileBounceButtonStyle(pressedScale: 0.96))
                        }
                    }
                }

                // Pengaturan Ruang & Nuansa Suara
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: $bindablePlayer.spatial8DEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Audio Ruang 8D (360°)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Suara berputar kiri-kanan secara halus (paling terasa dengan earphone).")
                                .font(.caption2)
                                .foregroundStyle(AuralysTheme.textSecondary)
                        }
                    }
                    .tint(AuralysTheme.accentCyan)

                    Divider().overlay(AuralysTheme.hairlineBorder)

                    HStack {
                        Text("Gema Ruangan")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(Int((player.reverbWet * 100).rounded()))%")
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(AuralysTheme.accentCyan)
                    }
                    Slider(value: $bindablePlayer.reverbWet, in: 0...1, step: 0.02)
                        .tint(AuralysTheme.accentCyan)

                    Divider().overlay(AuralysTheme.hairlineBorder)

                    HStack {
                        Text("Nuansa Suara")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(AudioToneFilterMode.allCases) { mode in
                                let active = player.toneFilterMode == mode
                                Button {
                                    Haptics.selection()
                                    player.toneFilterMode = mode
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(active ? .black : .white)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(active ? Color.white : AuralysTheme.cardSurfaceElevated, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
                .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                // Kecepatan Instan (Slowed / Sped Up)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Kecepatan Instan")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)

                    LazyVGrid(
                        columns: [GridItem(.flexible(minimum: 0), spacing: 10), GridItem(.flexible(minimum: 0), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(PlaybackMoodPreset.allCases) { preset in
                            let isActive = abs(player.playbackRate - preset.rate) < 0.02
                                && player.pitchShiftWithSpeed == preset.pitchShiftEnabled
                            Button {
                                Haptics.medium()
                                player.applyMoodPreset(preset)
                            } label: {
                                VStack(spacing: 4) {
                                    Text(preset.rawValue)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(isActive ? .black : .white)
                                    Text(String(format: "%.2fx", preset.rate))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(isActive ? .black.opacity(0.75) : AuralysTheme.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    isActive ? Color.white : AuralysTheme.cardSurface,
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Pengaturan Kecepatan & Nada
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Kecepatan Lagu")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(String(format: "%.2fx", player.playbackRate))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(AuralysTheme.accentCyan)
                    }

                    Slider(value: $bindablePlayer.playbackRate, in: 0.50...2.00, step: 0.01)
                        .tint(AuralysTheme.accentCyan)

                    Toggle(isOn: $bindablePlayer.pitchShiftWithSpeed) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ubah Nada Ikuti Kecepatan")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                            Text("Membuat efek Slowed dan Sped Up terdengar lebih natural.")
                                .font(.caption2)
                                .foregroundStyle(AuralysTheme.textSecondary)
                        }
                    }
                    .tint(AuralysTheme.accentCyan)
                }
                .padding(16)
                .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                // Ekualiser Suara 5-Band
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Ekualiser Suara")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(player.eqPreset.rawValue)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AuralysTheme.accentCyan)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AudioEQPreset.allCases.filter { $0 != .custom }) { preset in
                                let active = player.eqPreset == preset
                                Button {
                                    Haptics.selection()
                                    player.eqPreset = preset
                                } label: {
                                    Text(preset.rawValue)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(active ? .black : .white)
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 8)
                                        .background(active ? Color.white : AuralysTheme.cardSurfaceElevated, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    let bandLabels = ["60Hz", "230Hz", "910Hz", "3.6kHz", "14kHz"]
                    VStack(spacing: 10) {
                        ForEach(0..<5, id: \.self) { idx in
                            let val = player.eqBandsDB.indices.contains(idx) ? player.eqBandsDB[idx] : 0
                            HStack(spacing: 10) {
                                Text(bandLabels[idx])
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(AuralysTheme.textSecondary)
                                    .frame(width: 44, alignment: .leading)

                                Slider(
                                    value: Binding(
                                        get: { player.eqBandsDB.indices.contains(idx) ? player.eqBandsDB[idx] : 0 },
                                        set: { newVal in
                                            var updated = player.eqBandsDB.count == 5 ? player.eqBandsDB : [0, 0, 0, 0, 0]
                                            updated[idx] = newVal
                                            player.eqBandsDB = updated
                                            player.eqPreset = .custom
                                        }
                                    ),
                                    in: -10.0...10.0,
                                    step: 0.5
                                )
                                .tint(AuralysTheme.accentCyan)

                                Text(String(format: "%+.1f", val))
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                    }
                }
                .padding(16)
                .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                // Transisi Lagu, Bagian Non-Musik & Waktu Lirik
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Transisi Halus Antar Lagu")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(player.crossfadeSeconds < 1.0 ? "Mati" : "\(Int(player.crossfadeSeconds)) dtk")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(AuralysTheme.accentCyan)
                    }

                    Slider(value: $bindablePlayer.crossfadeSeconds, in: 0...8, step: 1)
                        .tint(AuralysTheme.accentCyan)

                    Divider().overlay(AuralysTheme.hairlineBorder)

                    Toggle(isOn: $bindablePlayer.sponsorBlockEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lewati Bagian Non-Musik")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                            Text("Otomatis melompati intro panjang, jeda bicara, dan segmen sponsor.")
                                .font(.caption2)
                                .foregroundStyle(AuralysTheme.textSecondary)
                        }
                    }
                    .tint(AuralysTheme.accentCyan)

                    Divider().overlay(AuralysTheme.hairlineBorder)

                    HStack {
                        Text("Geser Waktu Lirik")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(String(format: "%+.1f dtk", player.lyricsTimingOffsetSeconds))
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(AuralysTheme.accentCyan)
                    }

                    Slider(value: $bindablePlayer.lyricsTimingOffsetSeconds, in: -2.0...2.0, step: 0.1)
                        .tint(AuralysTheme.accentCyan)
                }
                .padding(16)
                .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, AuralysTheme.bottomContentInsetWithMiniPlayer)
        }
        .background(AuralysTheme.obsidianBase.ignoresSafeArea())
        .navigationTitle("Audio & Tempo FX")
        .navigationBarTitleDisplayMode(.large)
    }
}

// MARK: - 4. Local / Smart Playlist Detail View

struct LocalPlaylistDetailView: View {
    let playlist: LocalPlaylist

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(ListeningStatsManager.self) private var statsManager
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(OfflineDownloadManager.self) private var downloadManager
    @Environment(\.dismiss) private var dismiss

    @State private var showAddTracksSheet = false
    @State private var showRenameAlert = false
    @State private var renameDraft = ""
    @State private var showDeleteConfirm = false
    @State private var isReordering = false

    private var livePlaylist: LocalPlaylist {
        statsManager.localPlaylists.first(where: { $0.id == playlist.id }) ?? playlist
    }

    private var isEditable: Bool {
        statsManager.localPlaylists.contains(where: { $0.id == playlist.id })
    }

    private var allDownloaded: Bool {
        !livePlaylist.tracks.isEmpty && livePlaylist.tracks.allSatisfy { downloadManager.isDownloaded($0.id) }
    }

    var body: some View {
        Group {
            if isReordering && isEditable {
                reorderListView
            } else {
                standardDetailScrollView
            }
        }
        .background(AuralysTheme.obsidianBase.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isEditable {
                ToolbarItem(placement: .topBarTrailing) {
                    if isReordering {
                        Button("Selesai") {
                            Haptics.light()
                            withAnimation(AuralysTheme.glassSpring) {
                                isReordering = false
                            }
                        }
                        .fontWeight(.bold)
                        .foregroundStyle(AuralysTheme.accentCyan)
                    } else {
                        Menu {
                            Button {
                                showAddTracksSheet = true
                            } label: {
                                Label("Tambah Lagu", systemImage: "plus.circle")
                            }

                            Button {
                                renameDraft = livePlaylist.title
                                showRenameAlert = true
                            } label: {
                                Label("Ubah Nama Playlist", systemImage: "pencil")
                            }

                            if livePlaylist.tracks.count > 1 {
                                Button {
                                    Haptics.selection()
                                    withAnimation(AuralysTheme.glassSpring) {
                                        isReordering = true
                                    }
                                } label: {
                                    Label("Atur Urutan Lagu", systemImage: "arrow.up.arrow.down")
                                }
                            }

                            Button(role: .destructive) {
                                showDeleteConfirm = true
                            } label: {
                                Label("Hapus Playlist", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showAddTracksSheet) {
            AddTracksToPlaylistSheet(playlist: livePlaylist)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .alert("Ubah Nama Playlist", isPresented: $showRenameAlert) {
            TextField("Nama playlist", text: $renameDraft)
            Button("Batal", role: .cancel) {}
            Button("Simpan") {
                let targetTitle = renameDraft
                Task {
                    await statsManager.renamePlaylist(
                        id: livePlaylist.id,
                        newTitle: targetTitle,
                        session: authManager.session
                    )
                }
            }
        }
        .confirmationDialog(
            "Hapus playlist \"\(livePlaylist.title)\"?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Hapus Playlist", role: .destructive) {
                Haptics.medium()
                Task {
                    await statsManager.deleteLocalPlaylist(id: livePlaylist.id)
                    dismiss()
                }
            }
            Button("Batal", role: .cancel) {}
        }
    }

    private var standardDetailScrollView: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 18) {
                PlaylistCollageArtworkView(
                    tracks: livePlaylist.tracks,
                    cornerRadius: 20,
                    maxPixelSize: 500
                )
                .frame(width: 204, height: 204)
                .shadow(color: .black.opacity(0.42), radius: 20, y: 10)
                .padding(.top, 12)

                VStack(spacing: 4) {
                    Text(livePlaylist.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Text("\(livePlaylist.tracks.count) lagu\(livePlaylist.isSyncedWithYTMusic ? " • Tersinkron YT Music" : "")")
                        .font(.caption)
                        .foregroundStyle(AuralysTheme.textSecondary)
                }
                .padding(.horizontal, 20)

                HStack(spacing: 10) {
                    Button {
                        guard let first = livePlaylist.tracks.first else { return }
                        Haptics.medium()
                        player.play(track: first, inQueue: livePlaylist.tracks, fromPlaylist: true)
                    } label: {
                        Label("Putar", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(livePlaylist.tracks.isEmpty)

                    Button {
                        Haptics.medium()
                        player.playShuffled(tracks: livePlaylist.tracks, fromPlaylist: true, smart: true)
                    } label: {
                        Label("Acak Pintar", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AuralysTheme.accentMint)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AuralysTheme.accentMint.opacity(0.14), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(AuralysTheme.accentMint.opacity(0.32), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(livePlaylist.tracks.isEmpty)

                    Button {
                        Haptics.light()
                        if downloadManager.isBatchDownloading {
                            downloadManager.cancelBatchDownload()
                        } else {
                            downloadManager.downloadPlaylist(
                                title: livePlaylist.title,
                                tracks: livePlaylist.tracks,
                                session: authManager.session,
                                quality: player.preferredQuality
                            )
                        }
                    } label: {
                        Image(systemName: allDownloaded ? "checkmark.circle.fill" : (downloadManager.isBatchDownloading ? "stop.circle.fill" : "arrow.down.circle"))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(allDownloaded ? AuralysTheme.accentMint : (downloadManager.isBatchDownloading ? AuralysTheme.accentRose : .white))
                            .frame(width: 46, height: 46)
                            .background(AuralysTheme.cardSurface, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(livePlaylist.tracks.isEmpty)
                    .accessibilityLabel("Unduh semua lagu offline")
                }
                .padding(.horizontal, 16)

                if isEditable {
                    Button {
                        Haptics.light()
                        showAddTracksSheet = true
                    } label: {
                        Label("Tambah Lagu ke Playlist", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(AuralysTheme.cardSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(AuralysTheme.hairlineBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                }

                if downloadManager.isBatchDownloading {
                    BatchDownloadProgressBanner()
                        .padding(.horizontal, 16)
                }

                if !livePlaylist.tracks.isEmpty {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(livePlaylist.tracks.enumerated()), id: \.element.id) { idx, track in
                            TrackRowView(
                                track: track,
                                indexNumber: idx + 1,
                                onRemoveFromPlaylist: isEditable ? {
                                    Task { await statsManager.removeTrack(track.id, from: livePlaylist) }
                                } : nil
                            ) {
                                player.play(track: track, inQueue: livePlaylist.tracks, fromPlaylist: true)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 34))
                            .foregroundStyle(AuralysTheme.textTertiary)
                        Text("Playlist ini masih kosong")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("Ketuk \"Tambah Lagu ke Playlist\" atau geser kiri pada lagu mana saja untuk menambahkannya.")
                            .font(.caption)
                            .foregroundStyle(AuralysTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .padding(.top, 20)
                }
            }
            .padding(.bottom, AuralysTheme.bottomContentInsetWithMiniPlayer)
        }
    }

    private var reorderListView: some View {
        List {
            Section {
                ForEach(livePlaylist.tracks) { track in
                    HStack(spacing: 12) {
                        CachedArtworkView(url: track.thumbnailURL, cornerRadius: 8, maxPixelSize: 120)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .listRowBackground(AuralysTheme.cardSurface)
                }
                .onMove { source, destination in
                    Task {
                        await statsManager.moveTracks(
                            in: livePlaylist.id,
                            fromOffsets: source,
                            toOffset: destination
                        )
                    }
                }
                .onDelete { offsets in
                    let idsToRemove = offsets.compactMap { idx -> String? in
                        guard livePlaylist.tracks.indices.contains(idx) else { return nil }
                        return livePlaylist.tracks[idx].id
                    }
                    Task {
                        for id in idsToRemove {
                            await statsManager.removeTrack(id, from: livePlaylist)
                        }
                    }
                }
            } header: {
                Text("Seret pegangan untuk mengubah urutan atau geser untuk menghapus")
                    .font(.caption)
                    .foregroundStyle(AuralysTheme.textSecondary)
                    .textCase(nil)
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: AuralysTheme.bottomContentInsetWithMiniPlayer)
        }
    }
}
