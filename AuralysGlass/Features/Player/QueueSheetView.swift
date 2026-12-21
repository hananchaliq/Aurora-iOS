import SwiftUI

private struct QueueRowItem: Identifiable {
    let index: Int
    let track: Track
    let id: String
}

struct QueueSheetView: View {
    @Environment(AudioPlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    private var queueRows: [QueueRowItem] {
        var counts: [String: Int] = [:]
        return player.queue.enumerated().map { idx, track in
            let occ = counts[track.id, default: 0]
            counts[track.id] = occ + 1
            return QueueRowItem(index: idx, track: track, id: "\(track.id)#\(occ)")
        }
    }

    var body: some View {
        @Bindable var bindablePlayer = player

        NavigationStack {
            ZStack {
                AuralysTheme.obsidianBase.ignoresSafeArea()

                List {
                    Section("Mode Pemutaran Pintar") {
                        // Spotify-style 3-Mode Shuffle Control directly inside Queue Sheet!
                        HStack(spacing: 6) {
                            ForEach(ShuffleMode.allCases, id: \.self) { mode in
                                let active = player.shuffleMode == mode
                                Button {
                                    Haptics.selection()
                                    withAnimation(AuralysTheme.glassSpring) {
                                        player.setShuffleMode(mode)
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        if mode == .smart {
                                            Image(systemName: "sparkles")
                                                .font(.caption2.weight(.bold))
                                        }
                                        Text(mode == .off ? "Urut" : (mode == .standard ? "Acak" : "Acak Pintar"))
                                            .font(.caption.weight(.bold))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(active ? .black : .white.opacity(0.82))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        active
                                            ? AnyShapeStyle(mode == .smart ? AuralysTheme.accentMint : Color.white)
                                            : AnyShapeStyle(AuralysTheme.cardSurfaceElevated),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(TactileBounceButtonStyle(pressedScale: 0.94))
                            }
                        }
                        .padding(.vertical, 4)

                        Toggle(isOn: $bindablePlayer.autoplayEnabled) {
                            Label("Radio Putar Otomatis", systemImage: "infinity")
                                .font(.subheadline.weight(.medium))
                        }
                        .tint(AuralysTheme.accentCyan)
                    }
                    .listRowBackground(AuralysTheme.cardSurface)

                    if !player.queue.isEmpty {
                        Section {
                            ForEach(queueRows) { row in
                                let index = row.index
                                let track = row.track
                                let isCurrent = index == player.currentIndex
                                let isSmartPick = player.smartInjectedTrackIDs.contains(track.id)

                                HStack(spacing: 12) {
                                    CachedArtworkView(url: track.thumbnailURL, cornerRadius: 8, maxPixelSize: 140)
                                        .frame(width: 44, height: 44)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(track.title)
                                                .font(.subheadline.weight(isCurrent ? .bold : .medium))
                                                .foregroundStyle(isCurrent ? AuralysTheme.accentCyan : .white)
                                                .lineLimit(1)

                                            if isSmartPick {
                                                Text("Smart")
                                                    .font(.system(size: 9.5, weight: .bold, design: .default))
                                                    .foregroundStyle(.black)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(AuralysTheme.accentMint, in: Capsule())
                                            }
                                        }
                                        Text(track.artist)
                                            .font(.caption)
                                            .foregroundStyle(AuralysTheme.textSecondary)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    if isCurrent {
                                        LiveAudioVisualizerBars(isPlaying: player.isPlaying, tint: AuralysTheme.accentCyan)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Haptics.light()
                                    player.playQueueItem(at: index)
                                }
                            }
                            .onMove { source, destination in
                                player.moveQueueItems(from: source, to: destination)
                            }
                            .onDelete { offsets in
                                player.removeQueueItem(at: offsets)
                            }
                        } header: {
                            Text("Antrean (\(player.queue.count) lagu)")
                                .monospacedDigit()
                        }
                        .listRowBackground(AuralysTheme.cardSurface)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Antrean Putar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Selesai") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
