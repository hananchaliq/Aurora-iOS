import Foundation
import Observation
import SwiftUI

struct AuroraReleaseUpdate: Equatable, Sendable {
    let version: String
    let downloadURL: URL
    let changelogLines: [String]

    var changelogPreview: String {
        changelogLines.prefix(2).joined(separator: " • ")
    }
}

/// Lightweight in-app release update checker polling `https://aurora.naan.my.id/api/releases`
/// once per session with a 24-hour throttle and per-version dismissal memory.
@Observable
@MainActor
final class AuroraUpdateChecker {
    static let currentVersion = "1.6.1"
    static let releasesEndpoint = "https://aurora.naan.my.id/api/releases"

    private static let lastCheckDefaultsKey = "aurora_update_last_check_ts_v1"
    private static let dismissedVersionDefaultsKey = "aurora_update_dismissed_version_v1"
    private static let throttleIntervalSeconds: TimeInterval = 24 * 3600

    private(set) var availableUpdate: AuroraReleaseUpdate?
    private(set) var isChecking = false
    private(set) var isDismissed = false
    private(set) var lastManualCheckNotice: String?

    @ObservationIgnored private var hasCheckedThisSession = false

    var shouldShowBanner: Bool {
        availableUpdate != nil && !isDismissed
    }

    nonisolated static var resolvedCurrentVersion: String {
        if let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !bundleVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return bundleVersion
        }
        return currentVersion
    }

    func checkForUpdatesIfNeeded(force: Bool = false) async {
        guard !isChecking else { return }
        if !force {
            if hasCheckedThisSession { return }
            let lastTs = UserDefaults.standard.double(forKey: Self.lastCheckDefaultsKey)
            if lastTs > 0 && Date().timeIntervalSince1970 - lastTs < Self.throttleIntervalSeconds {
                hasCheckedThisSession = true
                return
            }
        }

        isChecking = true
        hasCheckedThisSession = true
        if force { lastManualCheckNotice = nil }
        defer { isChecking = false }

        guard let url = URL(string: Self.releasesEndpoint) else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("AuroraMusic/\(Self.resolvedCurrentVersion) (iOS)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            if force {
                lastManualCheckNotice = "Tidak dapat memeriksa pembaruan sekarang."
            }
            return
        }

        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckDefaultsKey)

        if let update = Self.parseReleaseUpdate(from: data, currentVersion: Self.resolvedCurrentVersion) {
            availableUpdate = update
            let dismissedVer = UserDefaults.standard.string(forKey: Self.dismissedVersionDefaultsKey)
            isDismissed = !force && (dismissedVer == update.version)
            if force {
                lastManualCheckNotice = "Versi baru v\(update.version) tersedia!"
            }
        } else {
            availableUpdate = nil
            isDismissed = false
            if force {
                lastManualCheckNotice = "Aurora v\(Self.resolvedCurrentVersion) sudah versi terbaru."
            }
        }
    }

    func dismissBanner() {
        if let version = availableUpdate?.version {
            UserDefaults.standard.set(version, forKey: Self.dismissedVersionDefaultsKey)
        }
        isDismissed = true
    }

    // MARK: - Pure Testable Version Comparator & JSON Parser

    nonisolated static func isVersion(_ remote: String, newerThan current: String) -> Bool {
        let rParts = numericVersionParts(remote)
        let cParts = numericVersionParts(current)
        guard !rParts.isEmpty && !cParts.isEmpty else { return false }
        let count = max(rParts.count, cParts.count)
        for i in 0..<count {
            let rv = i < rParts.count ? rParts[i] : 0
            let cv = i < cParts.count ? cParts[i] : 0
            if rv != cv { return rv > cv }
        }
        return false
    }

    nonisolated static func isTrustedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        return host == "aurora.naan.my.id"
            || host == "github.com"
            || host.hasSuffix(".github.com")
    }

    nonisolated static func parseReleaseUpdate(from data: Data, currentVersion: String) -> AuroraReleaseUpdate? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let platforms = root["platforms"] as? [String: Any]
        let ios = platforms?["ios"] as? [String: Any]

        let rawVersion = (ios?["version"] as? String)
            ?? (root["version"] as? String)
            ?? ""
        let cleanVersion = rawVersion.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)

        guard !cleanVersion.isEmpty, isVersion(cleanVersion, newerThan: currentVersion) else {
            return nil
        }

        let rawURL = (ios?["downloadUrl"] as? String)
            ?? (ios?["ipaUrl"] as? String)
            ?? (ios?["url"] as? String)
            ?? (root["downloadUrl"] as? String)
            ?? "https://aurora.naan.my.id"
        guard let url = URL(string: rawURL), isTrustedDownloadURL(url) else { return nil }

        let notes = extractChangelogLines(from: ios?["changelog"] ?? ios?["notes"] ?? root["changelog"] ?? root["releaseNotes"] ?? root["notes"])
        return AuroraReleaseUpdate(
            version: cleanVersion,
            downloadURL: url,
            changelogLines: notes.isEmpty ? ["Peningkatan performa & fitur terbaru Aurora Music."] : notes
        )
    }

    private nonisolated static func numericVersionParts(_ raw: String) -> [Int] {
        let stripped = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            .split(separator: "-", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        return stripped
            .split(separator: ".")
            .compactMap { Int($0.filter(\.isNumber)) }
    }

    private nonisolated static func extractChangelogLines(from value: Any?) -> [String] {
        if let arr = value as? [String] {
            return arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let str = value as? String {
            return str
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " •-*")) }
                .filter { !$0.isEmpty }
        }
        return []
    }
}

/// Sleek matte obsidian dismissible update notification banner for HomeView & SettingsView.
struct AuroraUpdateBannerView: View {
    @Environment(AuroraUpdateChecker.self) private var updateChecker
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let update = updateChecker.availableUpdate, updateChecker.shouldShowBanner {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.app.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AuralysTheme.accentCyan)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Pembaruan Aurora Tersedia")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Text("v\(update.version)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AuralysTheme.accentCyan, in: Capsule())
                        }

                        Text(update.changelogPreview)
                            .font(.caption)
                            .foregroundStyle(AuralysTheme.textSecondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 4)

                    Button {
                        Haptics.light()
                        withAnimation(AuralysTheme.glassSpring) {
                            updateChecker.dismissBanner()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AuralysTheme.textTertiary)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tutup banner pembaruan")
                }

                Button {
                    guard AuroraUpdateChecker.isTrustedDownloadURL(update.downloadURL) else { return }
                    Haptics.medium()
                    openURL(update.downloadURL)
                } label: {
                    Label("Unduh Aurora v\(update.version)", systemImage: "arrow.down.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .background(AuralysTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(AuralysTheme.accentCyan.opacity(0.32), lineWidth: 0.9)
            )
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
