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
/// - Besides every popover open, `startPeriodicChecks` refreshes at launch
///   and again whenever the next feed falls due (`delayUntilNextCheck`, from
///   the stored attempt dates — a fixed 6 h sleep woke a hair early and
///   skipped every feed, so lookups ran every 12 h), on a continuous clock
///   so a sleeping Mac checks on wake. A CLI's "outdated since" clock
///   (`CLIUpdateNag`) therefore runs while the popover stays closed.
/// - `overdueUpdates` feeds the reminder at the top of the popover: CLIs
///   outdated for 24 h or more, minus the versions the user dismissed. With
///   lookups off there is no reminder: it would rest on cached answers the
///   user chose not to refresh.
@MainActor
public final class CLIVersionStore: ObservableObject {
    @Published public private(set) var statuses: [CLIVersionStatus] = []
    @Published public private(set) var overdueUpdates: [CLIOverdueUpdate] = []

    public static let latestCheckInterval: TimeInterval = 6 * 3600
    static let latestVersionsKey = "cliLatestVersions"
    static let latestCheckedAtKey = "cliLatestCheckedAt"
    static let nagStateKey = "cliUpdateNagState"

    private let checksLatest: Bool
    private let readInstalled: @Sendable () -> [CLIInstallation]
    private let fetchLatest: @Sendable (CLILatestSource) async throws -> String?
    private let defaults: UserDefaults
    private let now: () -> Date
    private var inFlight: Task<Void, Never>?
    private var periodic: Task<Void, Never>?
    /// Internal so tests can await the loop.
    var periodicTask: Task<Void, Never>? { periodic }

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

    /// Refreshes now and then each time a feed falls due, until stopped or
    /// the store is released. A second call is ignored. `sleep` is injected
    /// for tests; the default uses `ContinuousClock`, which keeps counting
    /// while the Mac sleeps.
    public func startPeriodicChecks(
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        }
    ) {
        guard periodic == nil else { return }
        periodic = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.refreshAndNextDelay() else { return }
                do {
                    try await sleep(delay)
                } catch {
                    return // cancelled
                }
            }
        }
    }

    private func refreshAndNextDelay() async -> TimeInterval {
        refresh()
        await inFlight?.value
        return delayUntilNextCheck()
    }

    /// Seconds until the earliest installed CLI's feed is due again, plus a
    /// second so `dueSources` sees it due; between 60 s and one interval.
    /// With lookups off, or nothing to look up, one interval.
    func delayUntilNextCheck() -> TimeInterval {
        let interval = Self.latestCheckInterval
        guard checksLatest else { return interval }
        let current = now()
        let attempts = checkedAt
        let keys = statuses.compactMap { $0.installation.latestSource.cacheKey }
        let dates = keys.compactMap { attempts[$0] }.filter { $0 <= current }
        guard dates.count == keys.count, let earliest = dates.min() else { return interval }
        let wait = earliest.addingTimeInterval(interval).timeIntervalSince(current) + 1
        return min(max(wait, 60), interval + 1)
    }

    /// Stops `startPeriodicChecks`.
    public func stopPeriodicChecks() {
        periodic?.cancel()
        periodic = nil
    }

    /// Hides the reminder for the versions it lists now.
    public func dismissOverdueUpdates() {
        let next = CLIUpdateNag.dismissing(nagState, overdue: overdueUpdates)
        saveNagState(next)
        overdueUpdates = CLIUpdateNag.overdue(next, statuses: statuses, now: now())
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
        updateNag()
    }

    /// Advances the "outdated since" clocks and recomputes the reminder.
    /// Runs on every publish, so the 24 h threshold is checked at each
    /// popover open and each periodic refresh.
    private func updateNag() {
        guard checksLatest else {
            if !overdueUpdates.isEmpty { overdueUpdates = [] }
            return
        }
        let current = now()
        let previous = nagState
        let next = CLIUpdateNag.advance(previous, statuses: statuses, now: current)
        if next != previous { saveNagState(next) }
        let overdue = CLIUpdateNag.overdue(next, statuses: statuses, now: current)
        if overdue != overdueUpdates { overdueUpdates = overdue }
    }

    /// A missing or unreadable value starts over (worst case: the reminder
    /// waits another 24 h); it holds only dates and version strings.
    private var nagState: CLIUpdateNagState {
        guard let data = defaults.data(forKey: Self.nagStateKey) else { return CLIUpdateNagState() }
        do {
            return try JSONDecoder().decode(CLIUpdateNagState.self, from: data)
        } catch {
            // Removed, so the error is logged once, not on every open.
            AppLog.updates.error("CLI update reminder state unreadable, starting over: \(String(describing: error), privacy: .public)")
            defaults.removeObject(forKey: Self.nagStateKey)
            return CLIUpdateNagState()
        }
    }

    private func saveNagState(_ state: CLIUpdateNagState) {
        do {
            defaults.set(try JSONEncoder().encode(state), forKey: Self.nagStateKey)
        } catch {
            AppLog.updates.error("CLI update reminder state not saved: \(String(describing: error), privacy: .public)")
        }
    }

    /// Per entry, so one value of the wrong type drops only itself.
    private var latestVersions: [String: String] {
        (defaults.dictionary(forKey: Self.latestVersionsKey) ?? [:]).compactMapValues { $0 as? String }
    }

    private var checkedAt: [String: Date] {
        (defaults.dictionary(forKey: Self.latestCheckedAtKey) ?? [:]).compactMapValues { $0 as? Date }
    }
}
