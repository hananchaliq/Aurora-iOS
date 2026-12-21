import SwiftUI

enum LibrarySegment: String, CaseIterable, Identifiable {
    case semua = "Semua"
    case playlist = "Playlist"
    case lagu = "Lagu"
    case album = "Album"
    case artis = "Artis"
    case diunduh = "Diunduh"

    var id: String { rawValue }
}

private enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case newest = "Terbaru"
    case alphabetical = "A–Z"
    case trackCount = "Jumlah Lagu"

    var id: String { rawValue }
}

private struct LibraryArtistEntry: Identifiable, Hashable {
    var id: String { name.lowercased() }
    let name: String
    let playCount: Int
    let trackCount: Int
    let artworkURL: URL?
    let tracks: [Track]
}

struct LibraryView: View {
    private static let pinnedDefaultsKey = "aurora_pinned_playlist_ids_v1"
    private static let smartMonthlySentinelDate = Date(timeIntervalSince1970: 1)
    private static let smartWeeklySentinelDate = Date(timeIntervalSince1970: 0)
    private static let trackCountRegex = try? NSRegularExpression(
        pattern: #"(\d+)\s*(?:lagu|tracks?|songs?|items?)\b"#,
        options: [.caseInsensitive]
    )

    let onSelectCollection: (MusicCollectionItem) -> Void
    let onSelectLocalPlaylist: (LocalPlaylist) -> Void

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(OfflineDownloadManager.self) private var downloadManager
    @Environment(ListeningStatsManager.self) private var statsManager

    @State private var selectedSegment: LibrarySegment = .semua
    @State private var sortOrder: LibrarySortOrder = .newest
    @State private var searchText = ""
    @State private var isGridView = true
    @State private var fetchedPlaylists: [MusicCollectionItem] = []
    @State private var fetchedAlbums: [MusicCollectionItem] = []
    @State private var fetchedLikedSongs: [Track] = []
    @State private var isLoading = false

    @State private var pinnedPlaylistIds: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: LibraryView.pinnedDefaultsKey) ?? []
    )
    @State private var showCreatePlaylistSheet = false
    @State private var showSpotifyImportSheet = false
    @State private var newPlaylistName = ""
    @State private var syncNewPlaylistToYT = true
    @State private var isCreatingPlaylist = false

    @State private var renamingPlaylist: LocalPlaylist?
    @State private var renameDraft = ""

    // MARK: - Live Synchronized Data Sources

    private var effectiveRemotePlaylists: [MusicCollectionItem] {
        guard authManager.isSignedIn else { return [] }
        return player.syncedPlaylists.isEmpty ? fetchedPlaylists : player.syncedPlaylists
    }

    private var effectiveAlbums: [MusicCollectionItem] {
        guard authManager.isSignedIn else { return [] }
        return player.syncedAlbums.isEmpty ? fetchedAlbums : player.syncedAlbums
    }

    private var effectiveLikedSongs: [Track] {
        guard authManager.isSignedIn else { return [] }
        return player.syncedLikedSongs.isEmpty ? fetchedLikedSongs : player.syncedLikedSongs
    }

    private var queryTerm: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var smartMonthlyPlaylist: LocalPlaylist {
        LocalPlaylist(
            id: "smart_monthly",
            title: "Terpopuler Bulanan",
            tracks: statsManager.monthlyTopTracks.isEmpty ? statsManager.topTracks.map(\.track) : statsManager.monthlyTopTracks,
            isSyncedWithYTMusic: false,
            remotePlaylistId: nil,
            createdAt: Self.smartMonthlySentinelDate
        )
    }

    private var smartWeeklyPlaylist: LocalPlaylist {
        LocalPlaylist(
            id: "smart_weekly",
            title: "Terpopuler Mingguan",
            tracks: statsManager.weeklyTopTracks.isEmpty ? statsManager.topTracks.map(\.track) : statsManager.weeklyTopTracks,
            isSyncedWithYTMusic: false,
            remotePlaylistId: nil,
            createdAt: Self.smartWeeklySentinelDate
        )
    }

    private var allLocalPlaylists: [LocalPlaylist] {
        let base = statsManager.localPlaylists + [smartMonthlyPlaylist, smartWeeklyPlaylist]
        let filtered: [LocalPlaylist]
        if queryTerm.isEmpty {
            filtered = base
        } else {
            filtered = base.filter { pl in
                pl.title.lowercased().contains(queryTerm)
                    || pl.tracks.contains(where: { $0.title.lowercased().contains(queryTerm) || $0.artist.lowercased().contains(queryTerm) })
            }
        }
        return sortLocalPlaylists(filtered)
    }

    private var filteredRemotePlaylists: [MusicCollectionItem] {
        let filtered: [MusicCollectionItem]
        if queryTerm.isEmpty {
            filtered = effectiveRemotePlaylists
        } else {
            filtered = effectiveRemotePlaylists.filter {
                $0.title.lowercased().contains(queryTerm) || $0.subtitle.lowercased().contains(queryTerm)
            }
        }
        return sortCollections(filtered)
    }

    private var filteredLikedSongs: [Track] {
        let filtered: [Track]
        if queryTerm.isEmpty {
            filtered = effectiveLikedSongs
        } else {
            filtered = effectiveLikedSongs.filter {
                $0.title.lowercased().contains(queryTerm) || $0.artist.lowercased().contains(queryTerm)
            }
        }
        switch sortOrder {
        case .newest:
            return filtered
        case .alphabetical:
            return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .trackCount:
            return filtered.sorted { $0.durationSeconds > $1.durationSeconds }
        }
    }

    private var filteredAlbums: [MusicCollectionItem] {
        let filtered: [MusicCollectionItem]
        if queryTerm.isEmpty {
            filtered = effectiveAlbums
        } else {
            filtered = effectiveAlbums.filter {
                $0.title.lowercased().contains(queryTerm) || $0.subtitle.lowercased().contains(queryTerm)
            }
        }
        return sortCollections(filtered)
    }

    private var filteredDownloads: [OfflineTrackRecord] {
        let base = downloadManager.downloadedRecords
        let filtered: [OfflineTrackRecord]
        if queryTerm.isEmpty {
            filtered = base
        } else {
            filtered = base.filter {
                $0.track.title.lowercased().contains(queryTerm) || $0.track.artist.lowercased().contains(queryTerm)
            }
        }
        switch sortOrder {
        case .newest:
            return filtered.sorted { $0.downloadedAt > $1.downloadedAt }
        case .alphabetical:
            return filtered.sorted { $0.track.title.localizedCaseInsensitiveCompare($1.track.title) == .orderedAscending }
        case .trackCount:
            return filtered.sorted { $0.fileSizeBytes > $1.fileSizeBytes }
        }
    }

    private var filteredArtists: [LibraryArtistEntry] {
        var tracksByArtist: [String: [Track]] = [:]
        var seenTrackIDsByArtist: [String: Set<String>] = [:]
        var playCountByArtist: [String: Int] = [:]
        var artByArtist: [String: URL] = [:]
        var displayNameByKey: [String: String] = [:]

        func ingestTrack(_ track: Track, plays: Int = 0) {
            let primary = track.artist
                .components(separatedBy: CharacterSet(charactersIn: ",•·"))
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? track.artist
            guard !primary.isEmpty, primary.lowercased() != "youtube music" else { return }
            let key = primary.lowercased()
            if displayNameByKey[key] == nil { displayNameByKey[key] = primary }
            if artByArtist[key] == nil, let url = track.highResArtworkURL ?? track.thumbnailURL {
                artByArtist[key] = url
            }
            if plays > 0 {
                playCountByArtist[key, default: 0] += plays
            }
            if seenTrackIDsByArtist[key, default: []].insert(track.id).inserted {
                tracksByArtist[key, default: []].append(track)
            }
        }

        for stat in statsManager.trackStats {
            ingestTrack(stat.track, plays: stat.playCount)
        }
        for track in effectiveLikedSongs { ingestTrack(track) }
        for rec in downloadManager.downloadedRecords { ingestTrack(rec.track) }
        for pl in statsManager.localPlaylists {
            for t in pl.tracks { ingestTrack(t) }
        }
        for track in player.recentlyPlayed { ingestTrack(track) }

        var entries: [LibraryArtistEntry] = displayNameByKey.compactMap { key, displayName in
            let tracks = tracksByArtist[key] ?? []
            guard !tracks.isEmpty else { return nil }
            return LibraryArtistEntry(
                name: displayName,
                playCount: playCountByArtist[key] ?? 0,
                trackCount: tracks.count,
                artworkURL: artByArtist[key],
                tracks: tracks
            )
        }

        if !queryTerm.isEmpty {
            entries = entries.filter { $0.name.lowercased().contains(queryTerm) }
        }

        switch sortOrder {
        case .newest:
            return entries.sorted {
                if $0.playCount != $1.playCount { return $0.playCount > $1.playCount }
                return $0.trackCount > $1.trackCount
            }
        case .alphabetical:
            return entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .trackCount:
            return entries.sorted {
                if $0.trackCount != $1.trackCount { return $0.trackCount > $1.trackCount }
                return $0.playCount > $1.playCount
            }
        }
    }

    // MARK: - Body

    var body: some View {
        let localPlaylists = (selectedSegment == .semua || selectedSegment == .playlist) ? allLocalPlaylists : []
        let remotePlaylists = (selectedSegment == .semua || selectedSegment == .playlist) ? filteredRemotePlaylists : []
        let likedList = (selectedSegment == .lagu) ? filteredLikedSongs : []
        let albumsList = (selectedSegment == .semua || selectedSegment == .album) ? filteredAlbums : []
        let artistsList = (selectedSegment == .semua || selectedSegment == .artis) ? filteredArtists : []
        let downloadsList = (selectedSegment == .diunduh) ? filteredDownloads : []
        let countLabel: String = {
            switch selectedSegment {
            case .semua:
                return "\(localPlaylists.count + remotePlaylists.count + albumsList.count) koleksi"
            case .playlist:
                return "\(localPlaylists.count + remotePlaylists.count) playlist"
            case .lagu:
                return "\(likedList.count) lagu"
            case .album:
                return "\(albumsList.count) album"
            case .artis:
                return "\(artistsList.count) artis"
            case .diunduh:
                return "\(downloadsList.count) lagu • \(downloadManager.totalStorageFormatted)"
            }
        }()

        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 18) {
                headerAndSearchSection
                toolbarSection(countLabel: countLabel)

                switch selectedSegment {
                case .semua:
                    unifiedOverviewSection(
                        localPlaylists: localPlaylists,
                        remotePlaylists: remotePlaylists,
                        artists: artistsList,
                        albums: albumsList
                    )
                case .playlist:
                    playlistsBody(localList: localPlaylists, remoteList: remotePlaylists)
                case .lagu:
                    likedSongsSection(likedList: likedList)
                case .album:
                    albumsSection(albumsList: albumsList)
                case .artis:
                    artistsSection(artistsList: artistsList)
                case .diunduh:
                    offlineDownloadsSection(downloadsList: downloadsList)
                }
            }
            .padding(
                .bottom,
                player.currentTrack == nil
                    ? AuralysTheme.bottomContentInsetTabOnly
                    : AuralysTheme.bottomContentInsetWithMiniPlayer
            )
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AuralysTheme.obsidianBase)
        .refreshable {
            await syncLibraryFromYTMusic()
        }
        .task(id: authManager.session?.updatedAt) {
            if authManager.isSignedIn {
                await syncLibraryFromYTMusic()
            }
        }
        .onChange(of: authManager.isSignedIn) { _, signedIn in
            if !signedIn {
                fetchedPlaylists = []
                fetchedAlbums = []
                fetchedLikedSongs = []
            }
        }
        .sheet(isPresented: $showCreatePlaylistSheet) {
            createPlaylistSheet
                .presentationDetents([.height(280)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSpotifyImportSheet) {
            SpotifyImportSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .alert(
            "Ubah Nama Playlist",
            isPresented: Binding(
                get: { renamingPlaylist != nil },
                set: { if !$0 { renamingPlaylist = nil } }
            )
        ) {
            TextField("Nama playlist...", text: $renameDraft)
            Button("Batal", role: .cancel) { renamingPlaylist = nil }
            Button("Simpan") {
                guard let target = renamingPlaylist else { return }
                let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                renamingPlaylist = nil
                guard !trimmed.isEmpty else { return }
                Task {
                    await statsManager.renamePlaylist(id: target.id, newTitle: trimmed, session: authManager.session)
                }
            }
        }
    }

    // MARK: - Header, Inline Filter Bar & Segments

    private var headerAndSearchSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Pustaka")
                    .font(AuroraTypography.screenTitle)
                    .tracking(AuroraTypography.screenTitleTracking)
                    .foregroundStyle(.white)

                Spacer()

                Button {
                    Haptics.light()
                    showSpotifyImportSheet = true
                } label: {
                    Label("Impor", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.90))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(AuralysTheme.cardSurfaceElevated, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Impor playlist dari Spotify")

                Button {
                    Haptics.medium()
                    newPlaylistName = ""
                    syncNewPlaylistToYT = authManager.isSignedIn
                    showCreatePlaylistSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 34, height: 34)
                        .background(Color.white, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Buat playlist baru")
            }
            .padding(.horizontal, 16)

            // Inline Library Search / Filter Bar
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AuralysTheme.textTertiary)

                TextField("Filter playlist, lagu, artis, album...", text: $searchText)
                    .font(AuroraTypography.subhead)
                    .foregroundStyle(.white)
                    .tint(AuralysTheme.accentCyan)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(AuralysTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Bersihkan filter pustaka")
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)

            // Horizontal Underline Segment Tabs (Semua | Playlist | Lagu | Album | Artis | Diunduh)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(LibrarySegment.allCases) { seg in
                        let isSelected = selectedSegment == seg
                        Button {
                            Haptics.selection()
                            withAnimation(AuralysTheme.navLensSpring) {
                                selectedSegment = seg
                            }
                        } label: {
                            VStack(spacing: 7) {
                                Text(seg.rawValue)
                                    .font(AuroraTypography.subhead.weight(isSelected ? .bold : .medium))
                                    .foregroundStyle(isSelected ? .white : AuralysTheme.textSecondary)

                                Capsule()
                                    .fill(isSelected ? Color.white : Color.clear)
                                    .frame(height: 2.5)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.top, 10)
    }

    private func toolbarSection(countLabel: String) -> some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(LibrarySortOrder.allCases) { option in
                    Button {
                        Haptics.selection()
                        sortOrder = option
                    } label: {
                        if sortOrder == option {
                            Label(option.rawValue, systemImage: "checkmark")
                        } else {
                            Text(option.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption2.weight(.semibold))
                    Text(sortOrder.rawValue)
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(AuralysTheme.cardSurface, in: Capsule())
            }

            Spacer()

            Text(countLabel)
                .font(AuroraTypography.caption.monospacedDigit())
                .foregroundStyle(AuralysTheme.textSecondary)

            if selectedSegment == .semua || selectedSegment == .playlist || selectedSegment == .album {
                Button {
                    Haptics.selection()
                    withAnimation(AuralysTheme.glassSpring) {
                        isGridView.toggle()
                    }
                } label: {
                    Image(systemName: isGridView ? "square.grid.2x2" : "list.bullet")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ubah tampilan grid atau daftar")
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Unified Flagship Overview (`.semua`)

    @ViewBuilder
    private func unifiedOverviewSection(
        localPlaylists: [LocalPlaylist],
        remotePlaylists: [MusicCollectionItem],
        artists: [LibraryArtistEntry],
        albums: [MusicCollectionItem]
    ) -> some View {
        // 1. Quick-Access 2x2 Pinned Cards
        if queryTerm.isEmpty {
            let quickColumns = [
                GridItem(.flexible(minimum: 0), spacing: 10),
                GridItem(.flexible(minimum: 0), spacing: 10)
            ]

            LazyVGrid(columns: quickColumns, spacing: 10) {
                quickAccessCard(
                    icon: "heart.fill",
                    tint: AuralysTheme.accentRose,
                    title: "Lagu Disukai",
                    detail: authManager.isSignedIn ? "\(effectiveLikedSongs.count) lagu" : "Masuk untuk sinkron"
                ) {
                    if authManager.isSignedIn {
                        withAnimation(AuralysTheme.navLensSpring) { selectedSegment = .lagu }
                    } else {
                        authManager.showLoginSheet = true
                    }
                }

                quickAccessCard(
                    icon: "flame.fill",
                    tint: AuralysTheme.streakFlame,
                    title: "Sering Diputar",
                    detail: "\(statsManager.topTracks.count) lagu teratas"
                ) {
                    onSelectLocalPlaylist(smartMonthlyPlaylist)
                }

                quickAccessCard(
                    icon: "clock.fill",
                    tint: AuralysTheme.accentCyan,
                    title: "Baru Diputar",
                    detail: "\(player.recentlyPlayed.count) lagu terakhir"
                ) {
                    onSelectLocalPlaylist(
                        LocalPlaylist(
                            id: "cached_recent",
                            title: "Baru Diputar",
                            tracks: player.recentlyPlayed,
                            isSyncedWithYTMusic: false,
                            remotePlaylistId: nil,
                            createdAt: Date()
                        )
                    )
                }

                quickAccessCard(
                    icon: "arrow.down.circle.fill",
                    tint: AuralysTheme.accentMint,
                    title: "Koleksi Offline",
                    detail: "\(downloadManager.downloadedRecords.count) • \(downloadManager.totalStorageFormatted)"
                ) {
                    withAnimation(AuralysTheme.navLensSpring) { selectedSegment = .diunduh }
                }
            }
            .padding(.horizontal, 16)
        }

        // 2. Pinned + Custom + Synced Playlists
        if !localPlaylists.isEmpty || !remotePlaylists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Playlist")
                    .font(AuroraTypography.sectionTitle)
                    .tracking(AuroraTypography.sectionTitleTracking)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)

                playlistsBody(localList: localPlaylists, remoteList: remotePlaylists)
            }
        }

        // 3. Horizontal Circular Top Artists Rail
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Artis Favorit")
                        .font(AuroraTypography.sectionTitle)
                        .tracking(AuroraTypography.sectionTitleTracking)
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Lihat semua") {
                        Haptics.selection()
                        withAnimation(AuralysTheme.navLensSpring) { selectedSegment = .artis }
                    }
                    .font(AuroraTypography.caption.weight(.semibold))
                    .foregroundStyle(AuralysTheme.textSecondary)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(artists.prefix(12)) { artist in
                            Button {
                                Haptics.light()
                                playArtist(artist)
                            } label: {
                                VStack(spacing: 8) {
                                    CachedArtworkView(
                                        url: artist.artworkURL,
                                        cornerRadius: 46,
                                        fallbackIcon: "person.fill",
                                        maxPixelSize: 220
                                    )
                                    .frame(width: 92, height: 92)

                                    Text(artist.name)
                                        .font(AuroraTypography.subhead.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)

                                    Text(artist.playCount > 0 ? "\(artist.playCount)x diputar" : "\(artist.trackCount) lagu")
                                        .font(AuroraTypography.micro.monospacedDigit())
                                        .foregroundStyle(AuralysTheme.textTertiary)
                                        .lineLimit(1)
                                }
                                .frame(width: 96)
                            }
                            .buttonStyle(TactileGlassPressStyle(pressedScale: 0.94, cornerRadius: 16))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }

        // 4. Saved Albums Overview
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Album Tersimpan")
                        .font(AuroraTypography.sectionTitle)
                        .tracking(AuroraTypography.sectionTitleTracking)
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Lihat semua") {
                        Haptics.selection()
                        withAnimation(AuralysTheme.navLensSpring) { selectedSegment = .album }
                    }
                    .font(AuroraTypography.caption.weight(.semibold))
                    .foregroundStyle(AuralysTheme.textSecondary)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(albums.prefix(10)) { album in
                            Button {
                                Haptics.light()
                                onSelectCollection(album)
                            } label: {
                                CollectionCardView(item: album, width: 144)
                            }
                            .buttonStyle(TactileGlassPressStyle(pressedScale: 0.955, cornerRadius: 14))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func quickAccessCard(
        icon: String,
        tint: Color,
        title: String,
        detail: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold, design: .default))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(detail)
                        .font(AuroraTypography.micro.monospacedDigit())
                        .foregroundStyle(AuralysTheme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(11)
            .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(TactileGlassPressStyle(pressedScale: 0.96, cornerRadius: 14))
    }

    // MARK: - Playlists Grid / List with Pinning & Context Menu

    @ViewBuilder
    private func playlistsBody(localList: [LocalPlaylist], remoteList: [MusicCollectionItem]) -> some View {
        if localList.isEmpty && remoteList.isEmpty {
            emptyFilterView(message: "Tidak ada playlist yang cocok dengan \"\(searchText)\".")
        } else if isGridView {
            let columns = [
                GridItem(.flexible(minimum: 0), spacing: 12),
                GridItem(.flexible(minimum: 0), spacing: 12)
            ]
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(localList) { pl in
                    Button {
                        Haptics.light()
                        onSelectLocalPlaylist(pl)
                    } label: {
                        localPlaylistGridCard(pl)
                    }
                    .buttonStyle(TactileGlassPressStyle(pressedScale: 0.955, cornerRadius: 14))
                    .contextMenu { localPlaylistContextMenu(pl) }
                }

                ForEach(remoteList) { pl in
                    Button {
                        Haptics.light()
                        onSelectCollection(pl)
                    } label: {
                        remotePlaylistGridCard(pl)
                    }
                    .buttonStyle(TactileGlassPressStyle(pressedScale: 0.955, cornerRadius: 14))
                    .contextMenu { remotePlaylistContextMenu(pl) }
                }
            }
            .padding(.horizontal, 16)
        } else {
            VStack(spacing: 8) {
                ForEach(localList) { pl in
                    Button {
                        Haptics.light()
                        onSelectLocalPlaylist(pl)
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistCollageArtworkView(
                                tracks: pl.tracks,
                                cornerRadius: 10,
                                maxPixelSize: 160
                            )
                            .frame(width: 52, height: 52)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    if isPinned(pl.id) {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(AuralysTheme.accentCyan)
                                    }
                                    Text(pl.title)
                                        .font(AuroraTypography.cardTitle)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                                Text("\(pl.tracks.count) lagu")
                                    .font(AuroraTypography.caption.monospacedDigit())
                                    .foregroundStyle(AuralysTheme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textTertiary)
                        }
                        .padding(8)
                        .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { localPlaylistContextMenu(pl) }
                }

                ForEach(remoteList) { pl in
                    Button {
                        Haptics.light()
                        onSelectCollection(pl)
                    } label: {
                        HStack(spacing: 12) {
                            CachedArtworkView(url: pl.thumbnailURL, cornerRadius: 10, fallbackIcon: "music.note.list", maxPixelSize: 160)
                                .frame(width: 52, height: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    if isPinned(pl.id) {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(AuralysTheme.accentCyan)
                                    }
                                    Text(pl.title)
                                        .font(AuroraTypography.cardTitle)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                                Text(pl.subtitle)
                                    .font(AuroraTypography.caption)
                                    .foregroundStyle(AuralysTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textTertiary)
                        }
                        .padding(8)
                        .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { remotePlaylistContextMenu(pl) }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func localPlaylistGridCard(_ playlist: LocalPlaylist) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                PlaylistCollageArtworkView(
                    tracks: playlist.tracks,
                    cornerRadius: 14,
                    maxPixelSize: 320
                )
                .aspectRatio(1, contentMode: .fit)

                if isPinned(playlist.id) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(Color.black.opacity(0.62), in: Circle())
                        .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title)
                    .font(AuroraTypography.cardTitle)
                    .tracking(AuroraTypography.cardTitleTracking)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(playlist.tracks.count) lagu")
                    .font(AuroraTypography.caption.monospacedDigit())
                    .foregroundStyle(AuralysTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func remotePlaylistGridCard(_ playlist: MusicCollectionItem) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                CachedArtworkView(
                    url: playlist.highResArtworkURL,
                    cornerRadius: 14,
                    fallbackIcon: "music.note.list",
                    maxPixelSize: 320
                )
                .aspectRatio(1, contentMode: .fit)

                if isPinned(playlist.id) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(Color.black.opacity(0.62), in: Circle())
                        .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title)
                    .font(AuroraTypography.cardTitle)
                    .tracking(AuroraTypography.cardTitleTracking)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !playlist.subtitle.isEmpty {
                    Text(playlist.subtitle)
                        .font(AuroraTypography.caption)
                        .foregroundStyle(AuralysTheme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func localPlaylistContextMenu(_ pl: LocalPlaylist) -> some View {
        let isCustomEditable = (pl.id != "smart_monthly" && pl.id != "smart_weekly")

        if let first = pl.tracks.first {
            Button {
                player.play(track: first, inQueue: pl.tracks, fromPlaylist: true, source: .playlist)
            } label: {
                Label("Putar", systemImage: "play.fill")
            }

            Button {
                player.playShuffled(tracks: pl.tracks, fromPlaylist: true, smart: true)
            } label: {
                Label("Acak", systemImage: "shuffle")
            }
        }

        Button {
            togglePin(pl.id)
        } label: {
            Label(isPinned(pl.id) ? "Lepas Sematan" : "Sematkan", systemImage: isPinned(pl.id) ? "pin.slash" : "pin")
        }

        if isCustomEditable {
            Button {
                renameDraft = pl.title
                renamingPlaylist = pl
            } label: {
                Label("Ubah Nama", systemImage: "pencil")
            }

            Button(role: .destructive) {
                unpinIfNeeded(pl.id)
                Task { await statsManager.deleteLocalPlaylist(id: pl.id) }
            } label: {
                Label("Hapus", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func remotePlaylistContextMenu(_ pl: MusicCollectionItem) -> some View {
        Button {
            onSelectCollection(pl)
        } label: {
            Label("Buka Playlist", systemImage: "music.note.list")
        }

        Button {
            togglePin(pl.id)
        } label: {
            Label(isPinned(pl.id) ? "Lepas Sematan" : "Sematkan", systemImage: isPinned(pl.id) ? "pin.slash" : "pin")
        }
    }

    // MARK: - Lagu Disukai Segment

    @ViewBuilder
    private func likedSongsSection(likedList: [Track]) -> some View {
        if !authManager.isSignedIn {
            signInInlineCard
        } else if isLoading && effectiveLikedSongs.isEmpty {
            ProgressView().tint(AuralysTheme.accentCyan).frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if likedList.isEmpty {
            emptyFilterView(
                message: queryTerm.isEmpty
                    ? "Belum ada lagu disukai. Tarik ke bawah untuk menyegarkan."
                    : "Tidak ada lagu disukai yang cocok dengan \"\(searchText)\"."
            )
        } else {
            VStack(spacing: 12) {
                playAndShuffleActionBar(tracks: likedList, fromPlaylist: false)

                VStack(spacing: 2) {
                    ForEach(likedList) { track in
                        TrackRowView(track: track) {
                            player.play(track: track, inQueue: likedList, source: .library)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Album Segment

    @ViewBuilder
    private func albumsSection(albumsList: [MusicCollectionItem]) -> some View {
        if !authManager.isSignedIn {
            signInInlineCard
        } else if albumsList.isEmpty {
            emptyFilterView(
                message: queryTerm.isEmpty
                    ? "Belum ada album tersimpan di akun YouTube Music kamu."
                    : "Tidak ada album yang cocok dengan \"\(searchText)\"."
            )
        } else if isGridView {
            let columns = [
                GridItem(.flexible(minimum: 0), spacing: 12),
                GridItem(.flexible(minimum: 0), spacing: 12)
            ]
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(albumsList) { album in
                    Button {
                        Haptics.light()
                        onSelectCollection(album)
                    } label: {
                        CollectionCardView(item: album, width: nil)
                    }
                    .buttonStyle(TactileGlassPressStyle(pressedScale: 0.955, cornerRadius: 14))
                }
            }
            .padding(.horizontal, 16)
        } else {
            VStack(spacing: 8) {
                ForEach(albumsList) { album in
                    Button {
                        Haptics.light()
                        onSelectCollection(album)
                    } label: {
                        HStack(spacing: 12) {
                            CachedArtworkView(url: album.thumbnailURL, cornerRadius: 10, fallbackIcon: "square.stack", maxPixelSize: 160)
                                .frame(width: 52, height: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(album.title)
                                    .font(AuroraTypography.cardTitle)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(album.subtitle)
                                    .font(AuroraTypography.caption)
                                    .foregroundStyle(AuralysTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textTertiary)
                        }
                        .padding(8)
                        .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Artis Segment

    @ViewBuilder
    private func artistsSection(artistsList: [LibraryArtistEntry]) -> some View {
        if artistsList.isEmpty {
            emptyFilterView(
                message: queryTerm.isEmpty
                    ? "Artis favorit akan muncul otomatis setelah kamu memutar atau menyukai lagu."
                    : "Tidak ada artis yang cocok dengan \"\(searchText)\"."
            )
        } else {
            VStack(spacing: 8) {
                ForEach(artistsList) { artist in
                    Button {
                        Haptics.light()
                        playArtist(artist)
                    } label: {
                        HStack(spacing: 12) {
                            CachedArtworkView(
                                url: artist.artworkURL,
                                cornerRadius: 27,
                                fallbackIcon: "person.fill",
                                maxPixelSize: 160
                            )
                            .frame(width: 54, height: 54)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(artist.name)
                                    .font(AuroraTypography.cardTitle)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    Text("\(artist.trackCount) lagu")
                                    if artist.playCount > 0 {
                                        Text("• \(artist.playCount)x diputar")
                                    }
                                }
                                .font(AuroraTypography.caption.monospacedDigit())
                                .foregroundStyle(AuralysTheme.textSecondary)
                            }

                            Spacer()

                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.86))
                        }
                        .padding(10)
                        .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(TactileGlassPressStyle(pressedScale: 0.975, cornerRadius: 14))
                    .contextMenu {
                        Button {
                            playArtist(artist)
                        } label: {
                            Label("Putar Lagu Artis", systemImage: "play.fill")
                        }
                        Button {
                            player.playShuffled(tracks: artist.tracks, fromPlaylist: false, smart: true)
                        } label: {
                            Label("Acak Lagu Artis", systemImage: "shuffle")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Diunduh (Offline) Segment

    @ViewBuilder
    private func offlineDownloadsSection(downloadsList: [OfflineTrackRecord]) -> some View {
        if downloadManager.downloadedRecords.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 36))
                    .foregroundStyle(AuralysTheme.textTertiary)
                Text("Belum ada lagu offline")
                    .font(AuroraTypography.cardTitle)
                    .foregroundStyle(.white)
                Text("Unduh lagu dari menu titik tiga atau pemutar penuh untuk diputar tanpa internet.")
                    .font(AuroraTypography.caption)
                    .foregroundStyle(AuralysTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        } else if downloadsList.isEmpty {
            emptyFilterView(message: "Tidak ada unduhan yang cocok dengan \"\(searchText)\".")
        } else {
            let tracks = downloadsList.map(\.track)
            VStack(spacing: 12) {
                // Storage Summary Bar
                HStack(spacing: 12) {
                    Image(systemName: "internaldrive.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AuralysTheme.accentMint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Penyimpanan Offline")
                            .font(AuroraTypography.subhead.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("\(downloadManager.downloadedRecords.count) file M4A • \(downloadManager.totalStorageFormatted)")
                            .font(AuroraTypography.micro.monospacedDigit())
                            .foregroundStyle(AuralysTheme.textSecondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)

                playAndShuffleActionBar(tracks: tracks, fromPlaylist: false)

                VStack(spacing: 2) {
                    ForEach(tracks) { track in
                        TrackRowView(track: track) {
                            player.play(track: track, inQueue: tracks, source: .library)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func playAndShuffleActionBar(tracks: [Track], fromPlaylist: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                Haptics.medium()
                if let first = tracks.first {
                    player.play(track: first, inQueue: tracks, fromPlaylist: fromPlaylist, source: .library)
                }
            } label: {
                Label("Putar Semua", systemImage: "play.fill")
                    .font(AuroraTypography.subhead.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                Haptics.medium()
                player.playShuffled(tracks: tracks, fromPlaylist: fromPlaylist, smart: true)
            } label: {
                Label("Acak", systemImage: "shuffle")
                    .font(AuroraTypography.subhead.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(AuralysTheme.cardSurface, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    private func emptyFilterView(message: String) -> some View {
        Text(message)
            .font(AuroraTypography.subhead)
            .foregroundStyle(AuralysTheme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 36)
    }

    private var signInInlineCard: some View {
        VStack(spacing: 12) {
            Text("Masuk ke YouTube Music")
                .font(AuroraTypography.cardTitle)
                .foregroundStyle(.white)
            Text("Sinkronkan seluruh Playlist, Lagu Disukai, dan Album langsung dari akun Google kamu.")
                .font(AuroraTypography.caption)
                .foregroundStyle(AuralysTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                authManager.showLoginSheet = true
            } label: {
                Text("Masuk dengan Google")
                    .font(AuroraTypography.subhead.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
    }

    // MARK: - Create Playlist Sheet

    private var createPlaylistSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer()
                Text("Buat Playlist")
                    .font(AuroraTypography.sectionTitle)
                    .tracking(AuroraTypography.sectionTitleTracking)
                    .foregroundStyle(.white)
                Spacer()
            }
            .padding(.top, 14)

            TextField("Nama playlist...", text: $newPlaylistName)
                .font(AuroraTypography.body)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(AuralysTheme.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(.white)
                .tint(AuralysTheme.accentCyan)

            Toggle(isOn: $syncNewPlaylistToYT) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sinkronkan ke YouTube Music")
                        .font(AuroraTypography.subhead.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Playlist ikut tersimpan di akun Google kamu saat masuk.")
                        .font(AuroraTypography.micro)
                        .foregroundStyle(AuralysTheme.textTertiary)
                }
            }
            .tint(AuralysTheme.accentCyan)

            HStack {
                Spacer()
                Button("Batal") {
                    showCreatePlaylistSheet = false
                }
                .font(AuroraTypography.subhead.weight(.semibold))
                .foregroundStyle(AuralysTheme.textSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Button {
                    guard !isCreatingPlaylist else { return }
                    isCreatingPlaylist = true
                    Task {
                        _ = await statsManager.createPlaylist(
                            title: newPlaylistName,
                            syncWithYTMusic: syncNewPlaylistToYT,
                            session: authManager.session
                        )
                        isCreatingPlaylist = false
                        showCreatePlaylistSheet = false
                        if syncNewPlaylistToYT && authManager.isSignedIn {
                            await syncLibraryFromYTMusic()
                        }
                    }
                } label: {
                    Text(isCreatingPlaylist ? "Menyimpan..." : "Simpan")
                        .font(AuroraTypography.subhead.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AuralysTheme.cardSurface.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: - Pinning, Sorting & Sync Helpers

    private func isPinned(_ id: String) -> Bool {
        pinnedPlaylistIds.contains(id)
    }

    private func togglePin(_ id: String) {
        Haptics.selection()
        if pinnedPlaylistIds.contains(id) {
            pinnedPlaylistIds.remove(id)
        } else {
            pinnedPlaylistIds.insert(id)
        }
        UserDefaults.standard.set(Array(pinnedPlaylistIds), forKey: Self.pinnedDefaultsKey)
    }

    private func unpinIfNeeded(_ id: String) {
        if pinnedPlaylistIds.remove(id) != nil {
            UserDefaults.standard.set(Array(pinnedPlaylistIds), forKey: Self.pinnedDefaultsKey)
        }
    }

    private func sortLocalPlaylists(_ list: [LocalPlaylist]) -> [LocalPlaylist] {
        list.sorted { a, b in
            let pinA = isPinned(a.id)
            let pinB = isPinned(b.id)
            if pinA != pinB { return pinA }
            switch sortOrder {
            case .newest:
                return (a.updatedAt ?? a.createdAt) > (b.updatedAt ?? b.createdAt)
            case .alphabetical:
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            case .trackCount:
                if a.tracks.count != b.tracks.count { return a.tracks.count > b.tracks.count }
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
        }
    }

    private func sortCollections(_ list: [MusicCollectionItem]) -> [MusicCollectionItem] {
        list.enumerated().sorted { lhs, rhs in
            let a = lhs.element
            let b = rhs.element
            let pinA = isPinned(a.id)
            let pinB = isPinned(b.id)
            if pinA != pinB { return pinA }
            switch sortOrder {
            case .newest:
                return lhs.offset < rhs.offset
            case .alphabetical:
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            case .trackCount:
                let countA = Self.extractTrackCount(from: a.subtitle)
                let countB = Self.extractTrackCount(from: b.subtitle)
                if countA != countB { return countA > countB }
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
        }
        .map(\.element)
    }

    static func extractTrackCount(from subtitle: String) -> Int {
        let ns = subtitle as NSString
        let range = NSRange(location: 0, length: ns.length)
        if let regex = trackCountRegex,
           let match = regex.firstMatch(in: subtitle, range: range),
           match.numberOfRanges >= 2 {
            let numStr = ns.substring(with: match.range(at: 1))
            if let val = Int(numStr) {
                return val
            }
        }
        let integers = subtitle
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .compactMap { $0.isEmpty ? nil : Int($0) }
        return integers.last(where: { !(1900...2099).contains($0) }) ?? 0
    }

    private func playArtist(_ artist: LibraryArtistEntry) {
        guard let first = artist.tracks.first else { return }
        player.play(track: first, inQueue: artist.tracks, source: .library)
    }

    private func syncLibraryFromYTMusic() async {
        guard let session = authManager.session, session.isValid else { return }
        isLoading = true
        defer { isLoading = false }

        await player.syncYTMusicAccountData()
        fetchedPlaylists = player.syncedPlaylists
        fetchedAlbums = player.syncedAlbums
        fetchedLikedSongs = player.syncedLikedSongs
        if fetchedPlaylists.isEmpty {
            fetchedPlaylists = (try? await YTMusicClient.shared.fetchLibraryPlaylists(session: session)) ?? []
        }
        if fetchedAlbums.isEmpty {
            fetchedAlbums = (try? await YTMusicClient.shared.fetchLibraryAlbums(session: session)) ?? []
        }
        if fetchedLikedSongs.isEmpty {
            fetchedLikedSongs = (try? await YTMusicClient.shared.fetchLikedSongs(session: session)) ?? []
            player.registerLikedTrackIDs(fetchedLikedSongs.map(\.id))
        }
    }
}
