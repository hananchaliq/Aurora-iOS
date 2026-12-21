import SwiftUI

@main
struct AuroraApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var authManager = YTMusicAuthManager()
    @State private var downloadManager = OfflineDownloadManager()
    @State private var statsManager = ListeningStatsManager()
    @State private var playerEngine = AudioPlayerEngine()
    @State private var glassConfig = LiquidGlassConfig()
    @State private var listenTogether = ListenTogetherManager()
    @State private var updateChecker = AuroraUpdateChecker()

    var body: some Scene {
        WindowGroup {
            RootTabContainerView()
                .environment(authManager)
                .environment(downloadManager)
                .environment(statsManager)
                .environment(playerEngine)
                .environment(glassConfig)
                .environment(listenTogether)
                .environment(updateChecker)
                .onOpenURL { url in
                    _ = listenTogether.joinFromSyncLink(
                        url.absoluteString,
                        displayName: authManager.displayName
                    )
                }
                .onAppear {
                    playerEngine.attach(
                        authManager: authManager,
                        downloadManager: downloadManager,
                        statsManager: statsManager
                    )
                    listenTogether.attach(player: playerEngine)
                    statsManager.loadDemoPreviewStatsIfRequested()
                    playerEngine.loadDemoPreviewStateIfRequested()

                    // Pre-warm watch-config visitorData, enforce LRU disk cache limit, and check updates (24h throttled)
                    Task {
                        _ = await VisitorDataStore.shared.ensureVisitorData()
                        _ = await ImageCacheStore.shared.pruneDiskCacheIfNeeded()
                        await updateChecker.checkForUpdatesIfNeeded()
                    }
                    if authManager.isSignedIn {
                        Task {
                            await authManager.refreshProfile()
                            await playerEngine.syncYTMusicAccountData()
                        }
                    }
                }
                .onChange(of: authManager.session?.updatedAt) { _, newValue in
                    if newValue != nil && authManager.isSignedIn {
                        Task {
                            await playerEngine.syncYTMusicAccountData()
                        }
                    } else if newValue == nil {
                        playerEngine.clearSyncedAccountData()
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        playerEngine.refreshForegroundAudioHealth()
                    }
                }
        }
    }
}
