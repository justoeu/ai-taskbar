import Foundation
import AiTaskbarCore

/// Installed CLI versions and whether a newer one is published
/// (`docs/SDD-cli-versions.md`).
///
/// - Installed versions are re-read from disk every time the popover opens
///   (off the main actor), so an upgrade done in a terminal shows at once.
/// - Newest versions come from each CLI's public feed, at most once per
///   `latestCheckInterval` PER FEED. The attempt is recorded BEFORE the
///   request, so a failing feed is retried after the interval, not on every
///   open (the BUG-MAE-012 lesson from `UpdateChecker`). A failure keeps the
///   last known answer. Answers and attempt dates live in `UserDefaults`
///   (version strings only — nothing secret), so a relaunch burst does not
///   re-ask GitHub's unauthenticated API (60/h, shared with the app's own
///   update check).
/// - `[updates] enabled = false` (the master switch) or
///   `check_cli_versions = false` stops the network lookups only. Grok's
///   newest version is what the CLI itself wrote to disk, so it shows either
///   way.
@MainActor
public final class CLIVersionStore: ObservableObject {
    @Published public private(set) var statuses: [CLIVersionStatus] = []

    public static let latestCheckInterval: TimeInterval = 6 * 3600
    static let latestVersionsKey = "cliLatestVersions"
    static let latestCheckedAtKey = "cliLatestCheckedAt"

    private let checksLatest: Bool
    private let readInstalled: @Sendable () -> [CLIInstallation]
    private let fetchLatest: @Sendable (CLILatestSource) async throws -> String?
    private let defaults: UserDefaults
    private let now: () -> Date
    private var inFlight: Task<Void, Never>?

    public init(checksLatest: Bool,
                readInstalled: @escaping @Sendable () -> [CLIInstallation],
                fetchLatest: @escaping @Sendable (CLILatestSource) async throws -> String?,
                defaults: UserDefaults = .standard,
                now: @escaping () -> Date = Date.init) {
        self.checksLatest = checksLatest
        self.readInstalled = readInstalled
        self.fetchLatest = fetchLatest
        self.defaults = defaults
        self.now = now
    }

    public convenience init(config: UpdatesConfig, http: HTTPClient) {
        let reader = CLIInstalledVersionReader()
        let fetcher = CLILatestVersionFetcher(http: http,
                                              userAgent: "ai-taskbar/\(UpdateChecker.bundleVersion())")
        self.init(checksLatest: Self.looksUpLatest(config),
                  readInstalled: { reader.installations() },
                  fetchLatest: { try await fetcher.latest($0) })
    }

    /// The master switch covers these lookups too: a user who turned update
    /// checks off must not start reaching npm, Homebrew, GitHub or Meta.
    nonisolated static func looksUpLatest(_ config: UpdatesConfig) -> Bool {
        config.enabled && config.checkCLIVersions
    }

    /// The CLIs shown on one vendor's card.
    public func statuses(for vendor: VendorId) -> [CLIVersionStatus] {
        statuses.filter { $0.tool.vendor == vendor }
    }

    /// Re-reads the installed versions and, when due, the newest ones. One
    /// refresh at a time; a call while one runs is dropped.
    public func refresh() {
        guard inFlight == nil else { return }
        inFlight = Task { [weak self] in
            await self?.performRefresh()
            self?.inFlight = nil
        }
    }

    /// Internal so tests can await a `refresh()`.
    var pendingRefresh: Task<Void, Never>? { inFlight }

    private func performRefresh() async {
        let read = readInstalled
        let installed = await Task.detached(priority: .utility) { read() }.value
        publish(installed)
        guard checksLatest else { return }
        let due = dueSources(for: installed)
        guard !due.isEmpty else { return }
        var attempts = checkedAt
        for key in due.keys { attempts[key] = now() }
        defaults.set(attempts, forKey: Self.latestCheckedAtKey)

        let fetch = fetchLatest
        let found = await withTaskGroup(of: (String, String?).self) { group in
            for (key, source) in due {
                group.addTask {
                    do {
                        return (key, try await fetch(source))
                    } catch is CancellationError {
                        return (key, nil)
                    } catch {
                        AppLog.updates.error(
                            "CLI version lookup \(key, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                        return (key, nil)
                    }
                }
            }
            var out: [String: String] = [:]
            for await (key, version) in group {
                if let version { out[key] = version }
            }
            return out
        }
        guard !found.isEmpty else { return }
        defaults.set(latestVersions.merging(found) { _, new in new }, forKey: Self.latestVersionsKey)
        publish(installed)
    }

    /// Network sources whose last attempt is missing, older than the
    /// interval, or in the future (clock skew). Keyed by `cacheKey`.
    func dueSources(for installed: [CLIInstallation]) -> [String: CLILatestSource] {
        let attempts = checkedAt
        let current = now()
        var out: [String: CLILatestSource] = [:]
        for installation in installed {
            let source = installation.latestSource
            guard let key = source.cacheKey else { continue }
            if let last = attempts[key], last <= current,
               current.timeIntervalSince(last) < Self.latestCheckInterval {
                continue
            }
            out[key] = source
        }
        return out
    }

    private func publish(_ installed: [CLIInstallation]) {
        let cached = latestVersions
        let next = installed.map { installation -> CLIVersionStatus in
            let source = installation.latestSource
            let latest: String?
            if case let .selfReported(value) = source {
                latest = CLIVersionText.normalized(value)
            } else {
                latest = source.cacheKey.flatMap { cached[$0] }.flatMap(CLIVersionText.normalized)
            }
            return CLIVersionStatus(installation: installation, latest: latest)
        }
        if next != statuses { statuses = next }
    }

    /// Per entry, so one value of the wrong type drops only itself.
    private var latestVersions: [String: String] {
        (defaults.dictionary(forKey: Self.latestVersionsKey) ?? [:]).compactMapValues { $0 as? String }
    }

    private var checkedAt: [String: Date] {
        (defaults.dictionary(forKey: Self.latestCheckedAtKey) ?? [:]).compactMapValues { $0 as? Date }
    }
}
