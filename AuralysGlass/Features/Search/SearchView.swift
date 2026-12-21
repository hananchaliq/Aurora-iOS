import SwiftUI

struct SearchView: View {
    @Binding var initialQuery: String
    let onSelectCollection: (MusicCollectionItem) -> Void

    @Environment(AudioPlayerEngine.self) private var player
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(OfflineDownloadManager.self) private var downloadManager
    @Environment(ListeningStatsManager.self) private var statsManager

    @State private var query = ""
    @State private var scope: SearchScope = .youtube
    @State private var selectedSource: SearchSource = .all
    @State private var selectedFilter: SearchFilter = .songs
    @State private var results = SearchResults(tracks: [], collections: [])
    @State private var spotifyOutcome = SpotifySearchOutcome(tracks: [], notice: nil, usedFallback: false)
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var resolvingSpotifyID: String?
    @State private var resolveErrorNotice: String?
    @State private var recentQueries: [String] = []
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    private let spotifyGreen = Color(red: 0.12, green: 0.86, blue: 0.40)

    private var localMatchingTracks: [Track] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var pool: [Track] = []
        var seen = Set<String>()
        for rec in downloadManager.downloadedRecords {
            if seen.insert(rec.track.id).inserted { pool.append(rec.track) }
        }
        for pl in statsManager.localPlaylists {
            for t in pl.tracks where seen.insert(t.id).inserted { pool.append(t) }
        }
        for t in player.recentlyPlayed where seen.insert(t.id).inserted { pool.append(t) }

        guard !q.isEmpty else { return pool }
        return pool.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }
    }

    private var hasAnyOnlineResults: Bool {
        switch selectedSource {
        case .all:
            return !results.tracks.isEmpty || !results.collections.isEmpty || !spotifyOutcome.tracks.isEmpty
        case .ytMusic:
            return !results.tracks.isEmpty || !results.collections.isEmpty
        case .spotify:
            return !spotifyOutcome.tracks.isEmpty
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            // Top Search Capsule
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.medium))
                        .foregroundStyle(AuralysTheme.textSecondary)

                    TextField("Cari lagu, artis, atau link Spotify...", text: $query)
                        .focused($isSearchFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .foregroundStyle(.white)
                        .tint(AuralysTheme.accentCyan)
                        .onSubmit {
                            triggerSearch(immediate: true)
                        }

                    if !query.isEmpty {
                        Button {
                            query = ""
                            results = SearchResults(tracks: [], collections: [])
                            spotifyOutcome = SpotifySearchOutcome(tracks: [], notice: nil, usedFallback: false)
                            errorMessage = nil
                            resolveErrorNotice = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .foregroundStyle(AuralysTheme.textTertiary)
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Hapus pencarian")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(AuralysTheme.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(AuralysTheme.hairlineBorder, lineWidth: 0.8))

                // Segmented Toggle: Online | Perangkat
                HStack(spacing: 4) {
                    ForEach(SearchScope.allCases) { item in
                        let selected = scope == item
                        Button {
                            Haptics.selection()
                            withAnimation(AuralysTheme.navLensSpring) {
                                scope = item
                            }
                            if item == .youtube && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                                triggerSearch(immediate: true)
                            }
                        } label: {
                            Text(item.rawValue)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(selected ? .white : AuralysTheme.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background {
                                    if selected {
                                        Capsule().fill(AuralysTheme.cardSurfaceElevated)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(AuralysTheme.cardSurface, in: Capsule())

                // Dual-Source Catalog Switcher Chip Bar: Semua | YT Music | Spotify
                if scope == .youtube {
                    HStack(spacing: 8) {
                        ForEach(SearchSource.allCases) { source in
                            let isSelected = selectedSource == source
                            Button {
                                Haptics.selection()
                                withAnimation(AuralysTheme.navLensSpring) {
                                    selectedSource = source
                                }
                                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                                    triggerSearch(immediate: true)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    if source == .spotify {
                                        Circle()
                                            .fill(spotifyGreen)
                                            .frame(width: 7, height: 7)
                                    } else if source == .ytMusic {
                                        Circle()
                                            .fill(AuralysTheme.accentRose)
                                            .frame(width: 7, height: 7)
                                    } else {
                                        Image(systemName: "music.note.list")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(isSelected ? .black : AuralysTheme.textSecondary)
                                    }
                                    Text(source.rawValue)
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundStyle(isSelected ? .black : .white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .background(
                                    isSelected ? Color.white : AuralysTheme.cardSurface,
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if scope == .youtube && selectedSource != .spotify && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SearchFilter.allCases) { filter in
                                let isSelected = selectedFilter == filter
                                Button {
                                    Haptics.selection()
                                    selectedFilter = filter
                                    triggerSearch(immediate: true)
                                } label: {
                                    Text(filter.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isSelected ? .black : .white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(
                                            isSelected ? Color.white : AuralysTheme.cardSurface,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            // Main Content Scroll
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if let resolveErrorNotice {
                        Text(resolveErrorNotice)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AuralysTheme.accentRose)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AuralysTheme.accentRose.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(.horizontal, 16)
                    }

                    if scope == .perangkat {
                        deviceSearchResults
                    } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        idleDiscoveryContent
                    } else if isSearching {
                        VStack(spacing: 10) {
                            ProgressView()
                                .tint(selectedSource == .spotify ? spotifyGreen : AuralysTheme.accentCyan)
                            Text(selectedSource == .spotify ? "Mencari katalog Spotify..." : "Mencari musik...")
                                .font(.caption)
                                .foregroundStyle(AuralysTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else if let errorMessage, !hasAnyOnlineResults {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(AuralysTheme.accentRose)
                            .padding(.horizontal, 16)
                    } else if !hasAnyOnlineResults {
                        VStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 32))
                                .foregroundStyle(AuralysTheme.textTertiary)
                            Text("Tidak ada hasil untuk \"\(query)\"")
                                .font(.headline)
                                .foregroundStyle(.white)
                            if let notice = spotifyOutcome.notice, selectedSource == .spotify {
                                Text(notice)
                                    .font(.caption)
                                    .foregroundStyle(AuralysTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 28)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else {
                        onlineSearchResults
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
        }
        .background(AuralysTheme.obsidianBase)
        .onAppear {
            loadRecentQueries()
            if !initialQuery.isEmpty {
                query = initialQuery
                initialQuery = ""
                scope = .youtube
                triggerSearch(immediate: true)
            }
        }
        .onChange(of: initialQuery) { _, newValue in
            guard !newValue.isEmpty else { return }
            query = newValue
            initialQuery = ""
            scope = .youtube
            triggerSearch(immediate: true)
        }
        .onChange(of: query) { _, _ in
            if scope == .youtube {
                triggerSearch(immediate: false)
            }
        }
    }

    // MARK: - Idle State: "Terakhir diputar" + "Paling sering diputar"

    @ViewBuilder
    private var idleDiscoveryContent: some View {
        if !player.recentlyPlayed.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Terakhir diputar")
                    .font(AuroraTypography.sectionTitle)
                    .tracking(AuroraTypography.sectionTitleTracking)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(player.recentlyPlayed.prefix(10)) { track in
                            Button {
                                Haptics.light()
                                player.play(track: track, inQueue: player.recentlyPlayed)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    CachedArtworkView(url: track.highResArtworkURL, cornerRadius: 12, maxPixelSize: 280)
                                        .frame(width: 132, height: 132)
                                    Text(track.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(track.artist)
                                        .font(.caption2)
                                        .foregroundStyle(AuralysTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 132, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }

        if !statsManager.topTracks.isEmpty {
            let rankedTracks = statsManager.topTracks.prefix(10).map(\.track)
            VStack(alignment: .leading, spacing: 10) {
                Text("Paling sering diputar")
                    .font(AuroraTypography.sectionTitle)
                    .tracking(AuroraTypography.sectionTitleTracking)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)

                VStack(spacing: 2) {
                    ForEach(Array(rankedTracks.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(track: track, indexNumber: idx + 1) {
                            player.play(track: track, inQueue: rankedTracks)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        } else if !recentQueries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Pencarian terakhir")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Hapus") {
                        recentQueries = []
                        UserDefaults.standard.removeObject(forKey: "aurora_recent_searches")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AuralysTheme.accentCyan)
                }
                .padding(.horizontal, 16)

                VStack(spacing: 2) {
                    ForEach(recentQueries, id: \.self) { term in
                        Button {
                            query = term
                            triggerSearch(immediate: true)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .foregroundStyle(AuralysTheme.textTertiary)
                                Text(term)
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: "arrow.up.left")
                                    .font(.caption)
                                    .foregroundStyle(AuralysTheme.textTertiary)
                            }
                            .padding(.vertical, 10)
                            .padding(.horizontal, 14)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "waveform.and.magnifyingglass")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(AuralysTheme.textTertiary)
                Text("Cari di YT Music & Spotify")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Temukan jutaan lagu dari YouTube Music & katalog Spotify, putar 1 ketuk bebas iklan.")
                    .font(.caption)
                    .foregroundStyle(AuralysTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
        }
    }

    // MARK: - Dual-Source Online Results (Spotify + YouTube Music)

    @ViewBuilder
    private var onlineSearchResults: some View {
        // Spotify Catalog Section (shown for `Spotify` or `Semua`)
        if (selectedSource == .spotify || selectedSource == .all) && (!spotifyOutcome.tracks.isEmpty || (selectedSource == .spotify && spotifyOutcome.notice != nil)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(spotifyGreen)
                        .frame(width: 8, height: 8)
                    Text(spotifyOutcome.usedFallback ? "Katalog Publik (Spotify Fallback)" : "Katalog Spotify")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("Putar 1 ketuk")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(spotifyGreen)
                }
                .padding(.horizontal, 16)

                if let notice = spotifyOutcome.notice {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .font(.caption)
                            .foregroundStyle(spotifyGreen)
                        Text(notice)
                            .font(.caption2)
                            .foregroundStyle(AuralysTheme.textSecondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 16)
                }

                let displayedSpotify = selectedSource == .all
                    ? Array(spotifyOutcome.tracks.prefix(6))
                    : spotifyOutcome.tracks

                VStack(spacing: 4) {
                    ForEach(displayedSpotify) { spTrack in
                        spotifyTrackRow(spTrack)
                    }
                }
                .padding(.horizontal, 16)
            }
        }

        // YouTube Music Section (shown for `YT Music` or `Semua`)
        if selectedSource == .ytMusic || selectedSource == .all {
            if selectedSource == .all && (!results.tracks.isEmpty || !results.collections.isEmpty) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(AuralysTheme.accentRose)
                        .frame(width: 8, height: 8)
                    Text("YouTube Music")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 16)
            }

            if !results.tracks.isEmpty {
                VStack(spacing: 2) {
                    ForEach(results.tracks) { track in
                        TrackRowView(track: track) {
                            isSearchFocused = false
                            player.play(track: track, inQueue: nil, source: .search)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            if !results.collections.isEmpty {
                VStack(spacing: 8) {
                    ForEach(results.collections) { col in
                        Button {
                            isSearchFocused = false
                            Haptics.light()
                            onSelectCollection(col)
                        } label: {
                            HStack(spacing: 12) {
                                CachedArtworkView(
                                    url: col.thumbnailURL,
                                    cornerRadius: col.kind == .artist ? 26 : 10,
                                    fallbackIcon: "music.note.list",
                                    maxPixelSize: 160
                                )
                                .frame(width: 52, height: 52)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(col.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(col.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(AuralysTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AuralysTheme.textTertiary)
                            }
                            .padding(10)
                            .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func spotifyTrackRow(_ spTrack: SpotifyCatalogTrack) -> some View {
        let isResolving = resolvingSpotifyID == spTrack.id
        return Button {
            isSearchFocused = false
            Haptics.light()
            playSpotifyTrack(spTrack)
        } label: {
            HStack(spacing: 12) {
                CachedArtworkView(
                    url: spTrack.artworkURL,
                    cornerRadius: 10,
                    fallbackIcon: "music.note",
                    maxPixelSize: 160
                )
                .frame(width: 50, height: 50)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(spTrack.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if spTrack.isExplicit {
                            Image(systemName: "e.square.fill")
                                .font(.caption2)
                                .foregroundStyle(AuralysTheme.textTertiary)
                        }
                    }

                    HStack(spacing: 5) {
                        Text(spTrack.isNativeSpotifyResult ? "Spotify" : "Katalog")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(spotifyGreen)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(spotifyGreen.opacity(0.16), in: Capsule())

                        Text(spTrack.artist)
                            .font(.caption)
                            .foregroundStyle(AuralysTheme.textSecondary)
                            .lineLimit(1)

                        if !spTrack.formattedDuration.isEmpty {
                            Text("• \(spTrack.formattedDuration)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AuralysTheme.textTertiary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isResolving {
                    ProgressView()
                        .tint(spotifyGreen)
                        .scaleEffect(0.85)
                        .frame(width: 34, height: 34)
                } else {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(spotifyGreen)
                        .frame(width: 34, height: 34)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .background(AuralysTheme.cardSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileGlassPressStyle(pressedScale: 0.975, cornerRadius: 12))
        .disabled(isResolving)
    }

    private func playSpotifyTrack(_ spTrack: SpotifyCatalogTrack) {
        resolveErrorNotice = nil
        resolvingSpotifyID = spTrack.id
        let session = authManager.session

        Task { @MainActor in
            defer {
                if resolvingSpotifyID == spTrack.id {
                    resolvingSpotifyID = nil
                }
            }
            if let playable = await SpotifyCatalogService.shared.resolveToPlayableTrack(spTrack, session: session) {
                player.play(track: playable, inQueue: nil, source: .search)
            } else {
                resolveErrorNotice = "Tidak dapat menemukan stream audio untuk \"\(spTrack.title)\". Coba cari di sumber YT Music."
            }
        }
    }

    @ViewBuilder
    private var deviceSearchResults: some View {
        if localMatchingTracks.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "iphone")
                    .font(.system(size: 34))
                    .foregroundStyle(AuralysTheme.textTertiary)
                Text("Belum ada lagu tersimpan di perangkat")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Unduh lagu favoritmu agar bisa dicari & diputar 100% offline.")
                    .font(.caption)
                    .foregroundStyle(AuralysTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 52)
        } else {
            VStack(spacing: 2) {
                ForEach(localMatchingTracks) { track in
                    TrackRowView(track: track) {
                        isSearchFocused = false
                        player.play(track: track, inQueue: localMatchingTracks)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func triggerSearch(immediate: Bool) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isSearching = false
            results = SearchResults(tracks: [], collections: [])
            spotifyOutcome = SpotifySearchOutcome(tracks: [], notice: nil, usedFallback: false)
            return
        }

        let activeSource = selectedSource
        let activeFilter = selectedFilter
        let session = authManager.session

        searchTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 340_000_000)
                if Task.isCancelled { return }
            }

            isSearching = true
            errorMessage = nil
            resolveErrorNotice = nil
            defer { isSearching = false }

            switch activeSource {
            case .ytMusic:
                spotifyOutcome = SpotifySearchOutcome(tracks: [], notice: nil, usedFallback: false)
                do {
                    let fetched = try await YTMusicClient.shared.search(
                        query: trimmed,
                        filter: activeFilter,
                        session: session
                    )
                    if !Task.isCancelled {
                        results = fetched
                        saveRecentQuery(trimmed)
                    }
                } catch {
                    if !Task.isCancelled {
                        errorMessage = error.localizedDescription
                    }
                }

            case .spotify:
                results = SearchResults(tracks: [], collections: [])
                let outcome = await SpotifyCatalogService.shared.searchTracks(query: trimmed, limit: 18)
                if !Task.isCancelled {
                    spotifyOutcome = outcome
                    if !outcome.tracks.isEmpty {
                        saveRecentQuery(trimmed)
                    }
                }

            case .all:
                async let ytTask: SearchResults? = try? YTMusicClient.shared.search(
                    query: trimmed,
                    filter: activeFilter,
                    session: session
                )
                async let spTask = SpotifyCatalogService.shared.searchTracks(query: trimmed, limit: 8)

                let (ytRes, spRes) = await (ytTask, spTask)
                if !Task.isCancelled {
                    results = ytRes ?? SearchResults(tracks: [], collections: [])
                    spotifyOutcome = spRes
                    if !results.tracks.isEmpty || !results.collections.isEmpty || !spRes.tracks.isEmpty {
                        saveRecentQuery(trimmed)
                    }
                }
            }
        }
    }

    private func saveRecentQuery(_ term: String) {
        recentQueries.removeAll { $0.caseInsensitiveCompare(term) == .orderedSame }
        recentQueries.insert(term, at: 0)
        if recentQueries.count > 10 {
            recentQueries = Array(recentQueries.prefix(10))
        }
        UserDefaults.standard.set(recentQueries, forKey: "aurora_recent_searches")
    }

    private func loadRecentQueries() {
        recentQueries = UserDefaults.standard.stringArray(forKey: "aurora_recent_searches") ?? []
    }
}
