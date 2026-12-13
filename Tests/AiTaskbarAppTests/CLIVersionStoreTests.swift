import Foundation
import Testing
@testable import AiTaskbarApp
import AiTaskbarCore

/// Counts and scripts the network lookups the store makes.
private final class FeedStub: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: Result<String?, Error>]
    private(set) var calls: [String] = []

    init(_ answers: [String: Result<String?, Error>]) { self.answers = answers }

    func set(_ key: String, _ answer: Result<String?, Error>) {
        lock.withLock { answers[key] = answer }
    }

    var callCount: Int { lock.withLock { calls.count } }

    func fetch(_ source: CLILatestSource) throws -> String? {
        let key = source.cacheKey ?? "self"
        let answer: Result<String?, Error>? = lock.withLock {
            calls.append(key)
            return answers[key]
        }
        guard let answer else { throw AppError.transport("no answer for \(key)") }
        return try answer.get()
    }
}

final class CLITestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@MainActor
@Suite("CLIVersionStore")
struct CLIVersionStoreTests {
    let defaults: UserDefaults
    let clock = CLITestClock(Date(timeIntervalSince1970: 1_800_000_000))

    static let codexKey = "npm:@openai/codex@latest"
    static let codex = CLIInstallation(tool: .codex, version: "0.174.0", source: .npm)
    static let grok = CLIInstallation(tool: .grok, version: "1.0.104", source: .vendorInstaller,
                                      selfReportedLatest: "1.0.105")
    static let opencode = CLIInstallation(tool: .opencode, version: "2.2.5", source: .vendorInstaller)

    init() {
        let suite = "ai-taskbar-cli-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    private func store(_ installed: [CLIInstallation], feed: FeedStub, checksLatest: Bool = true) -> CLIVersionStore {
        let clock = self.clock
        return CLIVersionStore(checksLatest: checksLatest,
                               readInstalled: { installed },
                               fetchLatest: { try feed.fetch($0) },
                               defaults: defaults,
                               now: { clock.now })
    }

    private func refresh(_ store: CLIVersionStore) async {
        store.refresh()
        await store.pendingRefresh?.value
    }

    @Test("installed versions are published with the newest one from the feed")
    func publishesLatest() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let store = store([Self.codex], feed: feed)
        await refresh(store)
        #expect(store.statuses.count == 1)
        #expect(store.statuses.first?.latest == "0.177.0")
        expectTrue(store.statuses.first?.isUpdateAvailable == true)
        #expect(feed.callCount == 1)
    }

    @Test("a second open within the interval asks no feed again, and a relaunch reuses the answer")
    func throttled() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let first = store([Self.codex], feed: feed)
        await refresh(first)
        clock.now = clock.now.addingTimeInterval(CLIVersionStore.latestCheckInterval - 60)
        await refresh(first)
        #expect(feed.callCount == 1)
        // A new store over the same defaults (relaunch) shows the cached answer.
        let relaunched = store([Self.codex], feed: feed)
        await refresh(relaunched)
        #expect(relaunched.statuses.first?.latest == "0.177.0")
        #expect(feed.callCount == 1)
    }

    @Test("after the interval the feed is asked again and a newer answer replaces the old")
    func refetchesWhenDue() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let store = store([Self.codex], feed: feed)
        await refresh(store)
        feed.set(Self.codexKey, .success("0.180.0"))
        clock.now = clock.now.addingTimeInterval(CLIVersionStore.latestCheckInterval)
        await refresh(store)
        #expect(feed.callCount == 2)
        #expect(store.statuses.first?.latest == "0.180.0")
    }

    @Test("a failing feed keeps the last answer and is not retried on every open")
    func failureKeepsLastAnswer() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let store = store([Self.codex], feed: feed)
        await refresh(store)
        feed.set(Self.codexKey, .failure(AppError.http(status: 503, body: "")))
        clock.now = clock.now.addingTimeInterval(CLIVersionStore.latestCheckInterval)
        await refresh(store)
        #expect(store.statuses.first?.latest == "0.177.0")
        clock.now = clock.now.addingTimeInterval(60)
        await refresh(store)
        #expect(feed.callCount == 2)
    }

    @Test("a last attempt dated in the future (clock skew) is due")
    func futureAttemptIsDue() async {
        defaults.set([Self.codexKey: clock.now.addingTimeInterval(3600)], forKey: CLIVersionStore.latestCheckedAtKey)
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let store = store([Self.codex], feed: feed)
        await refresh(store)
        #expect(feed.callCount == 1)
    }

    @Test("check_cli_versions = false: no lookup, but Grok's own record still shows")
    func lookupsDisabled() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let store = store([Self.codex, Self.grok], feed: feed, checksLatest: false)
        await refresh(store)
        #expect(feed.callCount == 0)
        #expect(store.statuses.map(\.latest) == [nil, "1.0.105"])
        expectTrue(store.statuses.last?.isUpdateAvailable == true)
    }

    @Test("the update master switch also stops the CLI lookups")
    func masterSwitch() {
        expectTrue(CLIVersionStore.looksUpLatest(UpdatesConfig()))
        expectFalse(CLIVersionStore.looksUpLatest(UpdatesConfig(enabled: false)))
        expectFalse(CLIVersionStore.looksUpLatest(UpdatesConfig(checkCLIVersions: false)))
    }

    @Test("a cache value of the wrong type drops only itself")
    func partialCache() async {
        defaults.set([Self.codexKey: "0.177.0", "github:anomalyco/opencode": 42],
                     forKey: CLIVersionStore.latestVersionsKey)
        defaults.set([Self.codexKey: clock.now, "github:anomalyco/opencode": clock.now],
                     forKey: CLIVersionStore.latestCheckedAtKey)
        let feed = FeedStub([:])
        let store = store([Self.codex, Self.opencode], feed: feed)
        await refresh(store)
        #expect(store.statuses.map(\.latest) == ["0.177.0", nil])
        #expect(feed.callCount == 0)
    }

    @Test("self-reported sources never reach the network")
    func selfReportedNoNetwork() async {
        let feed = FeedStub([:])
        let store = store([Self.grok], feed: feed)
        await refresh(store)
        #expect(feed.callCount == 0)
    }

    @Test("a cards shows its vendor's CLIs; opencode is on no card")
    func perVendor() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0"), "github:anomalyco/opencode": .success("2.5.1")])
        let store = store([Self.codex, Self.grok, Self.opencode], feed: feed)
        await refresh(store)
        #expect(store.statuses(for: .openai).map(\.tool) == [.codex])
        #expect(store.statuses(for: .xai).map(\.tool) == [.grok])
        #expect(store.statuses(for: .anthropic).isEmpty)
        #expect(store.statuses.count == 3)
        let opencodeStatus = store.statuses.first { $0.tool == .opencode }
        #expect(opencodeStatus?.latest == "2.5.1")
    }

    @Test("a cached answer that is not a version is ignored")
    func corruptCache() async {
        defaults.set([Self.codexKey: "<b>9.9.9</b>"], forKey: CLIVersionStore.latestVersionsKey)
        defaults.set([Self.codexKey: clock.now], forKey: CLIVersionStore.latestCheckedAtKey)
        let store = store([Self.codex], feed: FeedStub([:]))
        await refresh(store)
        #expect(store.statuses.first?.latest == nil)
    }

    @Test("due sources are keyed by feed: a channel change is due at once")
    func dueByKey() {
        defaults.set(["npm:@anthropic-ai/claude-code@latest": clock.now],
                     forKey: CLIVersionStore.latestCheckedAtKey)
        let store = store([], feed: FeedStub([:]))
        let latest = CLIInstallation(tool: .claudeCode, version: "2.1.0", source: .vendorInstaller)
        let stable = CLIInstallation(tool: .claudeCode, version: "2.1.0", source: .vendorInstaller, channel: "stable")
        #expect(store.dueSources(for: [latest]).isEmpty)
        #expect(Array(store.dueSources(for: [stable]).keys) == ["npm:@anthropic-ai/claude-code@stable"])
    }

    @Test("the update help names the command, the self-update, or neither")
    func updateHelp() {
        let codex = CLIVersionStatus(installation: Self.codex, latest: "0.177.0")
        #expect(CLIVersionLine.updateHelp(codex).contains("npm install -g @openai/codex@latest"))
        let muse = CLIVersionStatus(
            installation: CLIInstallation(tool: .muse, version: "1.4.14-R1", source: .vendorInstaller),
            latest: "1.4.28-R1")
        #expect(CLIVersionLine.updateHelp(muse) == L10n.localizedString("cli_updates_itself"))
        let grok = CLIVersionStatus(installation: Self.grok, latest: "1.0.105")
        #expect(CLIVersionLine.updateHelp(grok) == L10n.localizedString("cli_update_no_command"))
    }

    @Test("CLI strings exist in every language")
    func localization() throws {
        let keys = ["cli_versions_title", "cli_update_available_fmt", "cli_up_to_date", "cli_update_command_fmt",
                    "cli_copy_update_command_fmt", "cli_update_no_command", "cli_updates_itself",
                    "settings_updates_cli_versions", "settings_updates_cli_versions_help"]
        for language in LocalizableStrings.languages {
            let contents = try LocalizableStrings.contents(language)
            for key in keys {
                expectTrue(LocalizableStrings.defines(key, in: contents), "missing \(key) in \(language)")
            }
        }
    }

    // MARK: - Update reminder

    @Test("the reminder lists an outdated CLI only after 24 h, and the clock survives a relaunch")
    func reminderAfterADay() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let first = store([Self.codex], feed: feed)
        await refresh(first)
        #expect(first.overdueUpdates.isEmpty)

        clock.now += CLIUpdateNag.delay - 60
        await refresh(first)
        #expect(first.overdueUpdates.isEmpty)

        clock.now += 60
        let relaunched = store([Self.codex], feed: feed)
        await refresh(relaunched)
        #expect(relaunched.overdueUpdates.map(\.status.tool) == [.codex])
        #expect(relaunched.overdueUpdates.first?.since == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test("dismissing hides the reminder until a newer version is published")
    func reminderDismissal() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let store = store([Self.codex], feed: feed)
        await refresh(store)
        clock.now += CLIUpdateNag.delay
        await refresh(store)
        #expect(store.overdueUpdates.count == 1)

        store.dismissOverdueUpdates()
        #expect(store.overdueUpdates.isEmpty)
        clock.now += 60
        await refresh(store)
        #expect(store.overdueUpdates.isEmpty)

        feed.set(Self.codexKey, .success("0.178.0"))
        clock.now += CLIVersionStore.latestCheckInterval
        await refresh(store)
        #expect(store.overdueUpdates.first?.status.latest == "0.178.0")
    }

    @Test("an up-to-date CLI never shows the reminder")
    func reminderUpToDate() async {
        let feed = FeedStub([Self.codexKey: .success("0.174.0")])
        let store = store([Self.codex], feed: feed)
        await refresh(store)
        clock.now += 3 * CLIUpdateNag.delay
        await refresh(store)
        #expect(store.overdueUpdates.isEmpty)
    }

    @Test("an unreadable reminder state starts over instead of failing")
    func reminderCorruptState() async {
        defaults.set(Data("not json".utf8), forKey: CLIVersionStore.nagStateKey)
        let feed = FeedStub([Self.codexKey: .success("0.174.0")])
        let store = store([Self.codex], feed: feed)
        await refresh(store)
        #expect(store.overdueUpdates.isEmpty)
        #expect(defaults.data(forKey: CLIVersionStore.nagStateKey) == nil)
        feed.set(Self.codexKey, .success("0.177.0"))
        clock.now += CLIVersionStore.latestCheckInterval
        await refresh(store)
        #expect(store.overdueUpdates.isEmpty)
        clock.now += CLIUpdateNag.delay
        await refresh(store)
        #expect(store.overdueUpdates.count == 1)
    }

    @Test("periodic checks refresh at start, then sleep until the feed is due; a second start is ignored")
    func periodicChecks() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let store = store([Self.codex], feed: feed)
        let sleeps = SleepRecorder()
        store.startPeriodicChecks { seconds in
            sleeps.record(seconds)
            throw CancellationError()
        }
        store.startPeriodicChecks { _ in sleeps.record(-1) }
        await store.periodicTask?.value
        #expect(store.statuses.first?.latest == "0.177.0")
        #expect(sleeps.values == [CLIVersionStore.latestCheckInterval + 1])
        store.stopPeriodicChecks()
    }

    @Test("the next check waits for the earliest feed to fall due, never less than a minute")
    func nextCheckDelay() async {
        let feed = FeedStub([Self.codexKey: .success("0.177.0")])
        let store = store([Self.codex], feed: feed)
        await refresh(store)
        clock.now += 2 * 3600
        #expect(store.delayUntilNextCheck() == 4 * 3600 + 1)
        clock.now += 4 * 3600
        #expect(store.delayUntilNextCheck() == 60)
    }

    @Test("with lookups off, checks wait a full interval and no reminder is shown")
    func lookupsOff() async {
        defaults.set([Self.codexKey: "0.177.0"], forKey: CLIVersionStore.latestVersionsKey)
        let feed = FeedStub([:])
        let store = store([Self.codex], feed: feed, checksLatest: false)
        await refresh(store)
        clock.now += 3 * CLIUpdateNag.delay
        await refresh(store)
        #expect(store.overdueUpdates.isEmpty)
        #expect(store.delayUntilNextCheck() == CLIVersionStore.latestCheckInterval)
        #expect(feed.callCount == 0)
    }
}

private final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [TimeInterval] = []
    func record(_ value: TimeInterval) { lock.withLock { recorded.append(value) } }
    var values: [TimeInterval] { lock.withLock { recorded } }
}

