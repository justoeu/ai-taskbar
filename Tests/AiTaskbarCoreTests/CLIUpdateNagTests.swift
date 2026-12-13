import Foundation
import Testing
@testable import AiTaskbarCore

@Suite("CLIUpdateNag")
struct CLIUpdateNagTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 24 * 3600

    private func status(_ tool: CLITool, _ installed: String, _ latest: String?) -> CLIVersionStatus {
        CLIVersionStatus(installation: CLIInstallation(tool: tool, version: installed, source: .npm),
                         latest: latest)
    }

    @Test("an outdated CLI starts its clock the first time it is seen")
    func startsClock() {
        let state = CLIUpdateNag.advance(CLIUpdateNagState(),
                                         statuses: [status(.codex, "0.177.3", "0.177.4")], now: t0)
        #expect(state.outdatedSince["codex"] == t0)
    }

    @Test("a running clock is kept, even when a still newer version appears")
    func keepsClock() {
        let start = CLIUpdateNagState(outdatedSince: ["codex": t0])
        let state = CLIUpdateNag.advance(start, statuses: [status(.codex, "0.177.3", "0.178.0")],
                                         now: t0 + 3 * day)
        #expect(state.outdatedSince["codex"] == t0)
    }

    @Test("a clock in the future (clock skew) restarts now")
    func futureClockRestarts() {
        let start = CLIUpdateNagState(outdatedSince: ["codex": t0 + 10 * day])
        let state = CLIUpdateNag.advance(start, statuses: [status(.codex, "0.177.3", "0.177.4")], now: t0)
        #expect(state.outdatedSince["codex"] == t0)
    }

    @Test("an up-to-date CLI clears its clock and its dismissal")
    func upToDateClears() {
        let start = CLIUpdateNagState(outdatedSince: ["codex": t0], dismissedVersions: ["codex": "0.177.4"])
        let state = CLIUpdateNag.advance(start, statuses: [status(.codex, "0.177.4", "0.177.4")], now: t0 + day)
        #expect(state.outdatedSince["codex"] == nil)
        #expect(state.dismissedVersions["codex"] == nil)
    }

    @Test("an unknown newest version leaves the clock alone")
    func unknownLatestKeeps() {
        let start = CLIUpdateNagState(outdatedSince: ["codex": t0])
        let state = CLIUpdateNag.advance(start, statuses: [status(.codex, "0.177.3", nil)], now: t0 + day)
        #expect(state.outdatedSince["codex"] == t0)
    }

    @Test("an uninstalled CLI clears its clock and its dismissal")
    func uninstalledClears() {
        let start = CLIUpdateNagState(outdatedSince: ["muse": t0], dismissedVersions: ["muse": "1.4.28"])
        let state = CLIUpdateNag.advance(start, statuses: [], now: t0 + day)
        #expect(state.outdatedSince.isEmpty)
        #expect(state.dismissedVersions.isEmpty)
    }

    @Test("nothing is overdue before 24 h, and it is at exactly 24 h")
    func threshold() {
        let state = CLIUpdateNagState(outdatedSince: ["codex": t0])
        let statuses = [status(.codex, "0.177.3", "0.177.4")]
        #expect(CLIUpdateNag.overdue(state, statuses: statuses, now: t0 + day - 1).isEmpty)
        let overdue = CLIUpdateNag.overdue(state, statuses: statuses, now: t0 + day)
        #expect(overdue.map(\.status.tool) == [.codex])
        #expect(overdue.first?.since == t0)
    }

    @Test("an up-to-date CLI is never overdue, whatever its stored clock")
    func upToDateNeverOverdue() {
        let state = CLIUpdateNagState(outdatedSince: ["claude-code": t0])
        let overdue = CLIUpdateNag.overdue(state, statuses: [status(.claudeCode, "2.1.346", "2.1.341")],
                                           now: t0 + 5 * day)
        #expect(overdue.isEmpty)
    }

    @Test("a clock in the future is not overdue")
    func futureNotOverdue() {
        let state = CLIUpdateNagState(outdatedSince: ["codex": t0 + day])
        #expect(CLIUpdateNag.overdue(state, statuses: [status(.codex, "0.177.3", "0.177.4")], now: t0).isEmpty)
    }

    @Test("several overdue CLIs keep the statuses' order")
    func order() {
        let state = CLIUpdateNagState(outdatedSince: ["codex": t0, "muse": t0, "opencode": t0])
        let statuses = [status(.codex, "0.177.3", "0.177.4"),
                        status(.muse, "1.4.14", "1.4.28"),
                        status(.grok, "1.0.104", "1.0.104"),
                        status(.opencode, "2.4.4", "2.5.1")]
        let overdue = CLIUpdateNag.overdue(state, statuses: statuses, now: t0 + 2 * day)
        #expect(overdue.map(\.status.tool) == [.codex, .muse, .opencode])
    }

    @Test("a dismissal hides that version and returns for a newer one")
    func dismissal() {
        let start = CLIUpdateNagState(outdatedSince: ["codex": t0])
        let now = t0 + 2 * day
        let listed = CLIUpdateNag.overdue(start, statuses: [status(.codex, "0.177.3", "0.177.4")], now: now)
        let dismissed = CLIUpdateNag.dismissing(start, overdue: listed)
        #expect(dismissed.dismissedVersions["codex"] == "0.177.4")
        #expect(CLIUpdateNag.overdue(dismissed, statuses: [status(.codex, "0.177.3", "0.177.4")], now: now).isEmpty)
        let newer = CLIUpdateNag.overdue(dismissed, statuses: [status(.codex, "0.177.3", "0.178.0")], now: now)
        #expect(newer.map(\.status.tool) == [.codex])
    }

    @Test("the state round-trips through JSON")
    func codable() throws {
        let state = CLIUpdateNagState(outdatedSince: ["codex": t0], dismissedVersions: ["muse": "1.4.28-R10562.1"])
        let decoded = try JSONDecoder().decode(CLIUpdateNagState.self, from: JSONEncoder().encode(state))
        #expect(decoded == state)
    }
}
