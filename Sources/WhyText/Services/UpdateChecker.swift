import AppKit
import Foundation
import WhyTextCore

/// Compares the running version with the latest GitHub release and, on request,
/// installs it in place (see `UpdateInstaller`). Nothing is installed without a click.
@MainActor
final class UpdateChecker: ObservableObject {
    struct AvailableUpdate: Equatable {
        var version: SemanticVersion
        var pageURL: URL
        /// The release's `WhyText-<version>-mac.zip`, if it has one.
        var downloadURL: URL?
    }

    enum InstallState: Equatable {
        case idle
        case downloading(Double)
        case installing
        case failed(String)
    }

    struct DiscoveredUpdate: Equatable {
        var info: AvailableUpdate
        var checkedAt: Date
        var install: InstallState
    }

    enum State: Equatable {
        case idle
        case checking(previous: DiscoveredUpdate?)
        case upToDate(checkedAt: Date)
        case updateAvailable(DiscoveredUpdate)
        case failed(String, previous: DiscoveredUpdate?)

        var discoveredUpdate: DiscoveredUpdate? {
            switch self {
            case .updateAvailable(let update):
                return update
            case .checking(let previous), .failed(_, let previous):
                return previous
            case .idle, .upToDate:
                return nil
            }
        }
    }

    private enum ScheduleState {
        case disabled
        case active(initialTask: Task<Void, Never>, timer: Timer)
    }

    static let releasesPageURL = URL(string: "https://github.com/lima1217/whytext/releases")!
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/lima1217/whytext/releases/latest")!
    private static let automaticInterval: TimeInterval = 24 * 60 * 60

    @Published private(set) var state: State = .idle

    var availableUpdate: AvailableUpdate? {
        state.discoveredUpdate?.info
    }

    var isChecking: Bool {
        if case .checking = state { return true }
        return false
    }

    var installState: InstallState {
        state.discoveredUpdate?.install ?? .idle
    }

    /// Nil for unbundled development builds, which never check automatically.
    let currentVersion: SemanticVersion?

    private let session: URLSession
    private let installer = UpdateInstaller()
    private var checkGeneration = 0
    private nonisolated(unsafe) var scheduleState: ScheduleState = .disabled

    init(
        session: URLSession = .shared,
        currentVersion: SemanticVersion? = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
            .flatMap(SemanticVersion.init)
    ) {
        self.session = session
        self.currentVersion = currentVersion
    }

    deinit {
        if case .active(let initialTask, let timer) = scheduleState {
            timer.invalidate()
            initialTask.cancel()
        }
    }

    /// Checks shortly after launch, then once a day while the app runs.
    func setAutomaticChecks(enabled: Bool) {
        if case .active(let initialTask, let timer) = scheduleState {
            timer.invalidate()
            initialTask.cancel()
        }
        scheduleState = .disabled
        guard enabled, currentVersion != nil else { return }

        // Don't compete with launch work or a first translation.
        let initialTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.check()
        }
        let timer = Timer.scheduledTimer(withTimeInterval: Self.automaticInterval, repeats: true) { [weak self] _ in
            Task { await self?.check() }
        }
        scheduleState = .active(initialTask: initialTask, timer: timer)
    }

    func check() async {
        guard !isChecking, !isInstalling else { return }
        let previous = state.discoveredUpdate
        guard let currentVersion else {
            state = .failed(L10n.t("开发版本没有版本号，无法检查更新。"), previous: previous)
            return
        }

        checkGeneration += 1
        let generation = checkGeneration
        state = .checking(previous: previous)
        do {
            let release = try await fetchLatestRelease()
            guard checkGeneration == generation, !isInstalling else { return }
            let latestKnown = state.discoveredUpdate
            let checkedAt = Date()
            if let latest = SemanticVersion(release.tag_name), latest > currentVersion {
                let asset = release.assets.first { $0.name.hasPrefix("WhyText-") && $0.name.hasSuffix("-mac.zip") }
                let nextUpdate = AvailableUpdate(
                    version: latest,
                    pageURL: release.html_url,
                    downloadURL: asset?.browser_download_url
                )
                let nextInstall = (latestKnown?.info == nextUpdate) ? (latestKnown?.install ?? .idle) : .idle
                state = .updateAvailable(DiscoveredUpdate(info: nextUpdate, checkedAt: checkedAt, install: nextInstall))
            } else {
                state = .upToDate(checkedAt: checkedAt)
            }
        } catch {
            guard checkGeneration == generation, !isInstalling else { return }
            state = .failed(error.localizedDescription, previous: state.discoveredUpdate)
        }
    }

    func openDownloadPage() {
        NSWorkspace.shared.open(availableUpdate?.pageURL ?? Self.releasesPageURL)
    }

    /// Whether the available update can be installed with one click; otherwise the
    /// UI offers the download page.
    var canInstallUpdate: Bool {
        availableUpdate?.downloadURL != nil && installer.canInstallInPlace
    }

    var isInstalling: Bool {
        switch installState {
        case .downloading, .installing: true
        case .idle, .failed: false
        }
    }

    /// Downloads, verifies, and installs the available update, then relaunches.
    func installUpdate() {
        guard !isChecking, !isInstalling, let discovered = state.discoveredUpdate else { return }
        let update = discovered.info
        guard let downloadURL = update.downloadURL, installer.canInstallInPlace else {
            openDownloadPage()
            return
        }

        state = .updateAvailable(DiscoveredUpdate(info: update, checkedAt: discovered.checkedAt, install: .downloading(0)))
        Task {
            do {
                try await installer.install(version: update.version, from: downloadURL) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self,
                              let active = self.state.discoveredUpdate,
                              active.info == update,
                              case .downloading(let current) = active.install else { return }
                        if fraction >= 1 {
                            self.state = .updateAvailable(DiscoveredUpdate(info: active.info, checkedAt: active.checkedAt, install: .installing))
                        } else if fraction > current {
                            self.state = .updateAvailable(DiscoveredUpdate(info: active.info, checkedAt: active.checkedAt, install: .downloading(fraction)))
                        }
                    }
                }
                if let active = state.discoveredUpdate, active.info == update {
                    state = .updateAvailable(DiscoveredUpdate(info: active.info, checkedAt: active.checkedAt, install: .installing))
                }
                installer.relaunch()
            } catch {
                if let active = state.discoveredUpdate, active.info == update {
                    state = .updateAvailable(DiscoveredUpdate(info: active.info, checkedAt: active.checkedAt, install: .failed(error.localizedDescription)))
                }
            }
        }
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            var name: String
            var browser_download_url: URL
        }

        var tag_name: String
        var html_url: URL
        var assets: [Asset]
    }

    private func fetchLatestRelease() async throws -> Release {
        var request = URLRequest(url: Self.latestReleaseAPI)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard http.statusCode == 200 else {
            throw NSError(
                domain: "WhyText.UpdateChecker",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: L10n.f("GitHub 返回 HTTP %@", String(http.statusCode))]
            )
        }
        return try JSONDecoder().decode(Release.self, from: data)
    }
}
