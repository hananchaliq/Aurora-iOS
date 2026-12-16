import SwiftUI

struct RootTabContainerView: View {
    @Environment(AudioPlayerEngine.self) private var player
    @Environment(YTMusicAuthManager.self) private var authManager
    @Environment(OfflineDownloadManager.self) private var downloadManager
    @Environment(ListeningStatsManager.self) private var statsManager
    @Environment(LiquidGlassConfig.self) private var glassConfig
    @Environment(ListenTogetherManager.self) private var listenTogether
    @Environment(AuroraUpdateChecker.self) private var updateChecker

    @State private var selectedTab: AppTab
    @State private var navigationPath = NavigationPath()
    @State private var pendingMoodQuery = ""
    @State private var dockPhysics: LiquidLoupePhysics
    @State private var captureBridge = BackdropCaptureBridge()
    @State private var miniSwipeOffsetX: CGFloat = 0

    init() {
        let args = ProcessInfo.processInfo.arguments
        let initialTab: AppTab
        if let idx = args.firstIndex(of: "--preview-tab"), idx + 1 < args.count,
           let tab = AppTab(rawValue: args[idx + 1]) {
            initialTab = tab
        } else {
            initialTab = .beranda
        }
        let initialIdx = AppTab.allCases.firstIndex(of: initialTab) ?? 0
        _selectedTab = State(initialValue: initialTab)
        _dockPhysics = State(initialValue: LiquidLoupePhysics(initialTabIndex: initialIdx))
    }

    var body: some View {
        @Bindable var bindablePlayer = player
        @Bindable var bindableAuth = authManager

        GeometryReader { rootGeo in
            let safeBottom = rootGeo.safeAreaInsets.bottom
            let stripHeight = LiquidLoupePhysics.stripHeight(safeAreaBottom: safeBottom)
            let width = rootGeo.size.width

            ZStack(alignment: .bottom) {
                // Layer 1 (Isolated Backdrop Source): Live scrollable NavigationStack & colorful album art
                IsolatedCaptureHostView(bridge: captureBridge, role: .backdrop) {
                    ZStack {
                        AuralysTheme.obsidianBase.ignoresSafeArea()

                        NavigationStack(path: $navigationPath) {
                            tabContent
                                .toolbar(.hidden, for: .navigationBar)
                                .navigationDestination(for: AppRoute.self) { route in
                                    switch route {
                                    case .collection(let item):
                                        PlaylistDetailView(collection: item)
                                    case .localPlaylist(let playlist):
                                        LocalPlaylistDetailView(playlist: playlist)
                                    case .history:
                                        ListeningHistoryView()
                                    case .stats:
                                        StatsRecapView()
                                    case .audioFX:
                                        AudioFXControlView()
                                    case .settings:
                                        SettingsView(onOpenLiquidGlassSettings: {
                                            navigationPath.append(AppRoute.liquidGlassSettings)
                                        })
                                    case .liquidGlassSettings:
                                        LiquidGlassSettingsView()
                                    }
                                }
                        }
                        .tint(AuralysTheme.accentCyan)
                    }
                    .environment(player)
                    .environment(authManager)
                    .environment(downloadManager)
                    .environment(statsManager)
                    .environment(glassConfig)
                    .environment(listenTogether)
                    .environment(updateChecker)
                    .preferredColorScheme(.dark)
                }
                .ignoresSafeArea()

                // Layers 2a, 2b, 3, 4: Bottom Dock Strip pinned cleanly to physical screen bottom
                ZStack(alignment: .bottom) {
                    // Layer 2a (Native 120Hz GPU Glass Pills — UIVisualEffectView CABackdropLayer, 0% CPU scroll lag!)
                    LiquidDockNativeGlassLayer(
                        physics: dockPhysics,
                        safeAreaBottom: safeBottom,
                        miniSwipeOffsetX: miniSwipeOffsetX
                    )
                    .frame(width: width, height: stripHeight)
                    .allowsHitTesting(false)

                    // Layer 2b (Isolated Foreground Controls — crisp native 120Hz controls & Metal Loupe source)
                    IsolatedCaptureHostView(bridge: captureBridge, role: .foreground) {
                        LiquidDockVisualLayer(
                            physics: dockPhysics,
                            safeAreaBottom: safeBottom,
                            miniSwipeOffsetX: miniSwipeOffsetX
                        )
                        .environment(player)
                        .environment(authManager)
                        .environment(downloadManager)
                        .environment(statsManager)
                        .environment(glassConfig)
                        .environment(listenTogether)
                        .environment(updateChecker)
                        .preferredColorScheme(.dark)
                    }
                    .frame(width: width, height: stripHeight)
                    .allowsHitTesting(false)

                    // Layer 3 (On-Demand 120Hz Metal Overflowing Liquid Loupe — 0% CPU/GPU at rest & during scroll!)
                    MetalLiquidDockView(
                        bridge: captureBridge,
                        physics: dockPhysics,
                        glassConfig: glassConfig,
                        player: player,
                        hasMiniPlayer: player.currentTrack != nil,
                        safeAreaBottom: safeBottom,
                        isPlayerExpanded: player.isPlayerExpanded,
                        isLoupeActive: dockPhysics.wantsLoupeRender
                    )
                    .frame(width: width, height: stripHeight)
                    .allowsHitTesting(false)

                    // Layer 4 (Transparent Interactive Hit Overlay — zero blocking outside capsules)
                    LiquidDockHitOverlay(
                        selectedTab: $selectedTab,
                        miniSwipeOffsetX: $miniSwipeOffsetX,
                        physics: dockPhysics,
                        bridge: captureBridge,
                        containerWidth: width,
                        safeAreaBottom: safeBottom,
                        onExpandPlayer: {
                            player.isPlayerExpanded = true
                        }
                    )
                }
                .frame(width: width, height: stripHeight, alignment: .bottom)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(edges: .bottom)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onChange(of: selectedTab) { _, newTab in
            if let idx = AppTab.allCases.firstIndex(of: newTab) {
                dockPhysics.syncExternalTabSelection(idx)
            }
            if !navigationPath.isEmpty {
                navigationPath = NavigationPath()
            }
        }
        .onAppear {
            let initialIdx = AppTab.allCases.firstIndex(of: selectedTab) ?? 0
            dockPhysics.bind(config: glassConfig, initialTabIndex: initialIdx)
            if ProcessInfo.processInfo.arguments.contains("--preview-liquid-settings") {
                navigationPath.append(AppRoute.liquidGlassSettings)
            }
        }
        .onChange(of: glassConfig.alwaysShowLens) { _, _ in
            dockPhysics.refreshConfigChange()
        }
        .onChange(of: glassConfig.loupePop) { _, _ in
            dockPhysics.refreshConfigChange()
        }
        .fullScreenCover(isPresented: $bindablePlayer.isPlayerExpanded) {
            FullPlayerView()
        }
        .sheet(isPresented: $bindableAuth.showLoginSheet) {
            GoogleLoginSheetView()
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .beranda:
            HomeView(
                onSelectCollection: { item in
                    navigationPath.append(AppRoute.collection(item))
                },
                onQuickSearchMood: { mood in
                    pendingMoodQuery = mood
                    withAnimation(AuralysTheme.navLensSpring) {
                        selectedTab = .cari
                    }
                },
                onOpenStats: {
                    navigationPath.append(AppRoute.stats)
                }
            )
        case .cari:
            SearchView(
                initialQuery: $pendingMoodQuery,
                onSelectCollection: { item in
                    navigationPath.append(AppRoute.collection(item))
                }
            )
        case .pustaka:
            LibraryView(
                onSelectCollection: { item in
                    navigationPath.append(AppRoute.collection(item))
                },
                onSelectLocalPlaylist: { playlist in
                    navigationPath.append(AppRoute.localPlaylist(playlist))
                }
            )
        case .kamu:
            ProfileHubView(
                onOpenHistory: {
                    navigationPath.append(AppRoute.history)
                },
                onOpenStats: {
                    navigationPath.append(AppRoute.stats)
                },
                onOpenAudioFX: {
                    navigationPath.append(AppRoute.audioFX)
                },
                onOpenSettings: {
                    navigationPath.append(AppRoute.settings)
                },
                onOpenLiquidGlassSettings: {
                    navigationPath.append(AppRoute.liquidGlassSettings)
                }
            )
        }
    }
}
