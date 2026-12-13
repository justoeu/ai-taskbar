import Foundation

/// When to suggest updating CLIs at the top of the popover
/// (`docs/SDD-cli-versions.md`, "Update reminder").
///
/// A CLI is overdue once a newer version has been available for
/// `CLIUpdateNag.delay` (24 h), counted from the first time the app SAW it
/// outdated — not from the release date, which no feed reports uniformly.
/// The clock survives relaunches (`CLIUpdateNagState` is persisted) and runs
/// until the CLI is seen up to date or uninstalled; a still newer release in
/// the meantime does not restart it (the user has been behind all along).
///
/// Dismissing hides the reminder for the versions shown; it returns only
/// when one of those CLIs publishes a version newer than the dismissed one.
public struct CLIUpdateNagState: Codable, Equatable, Sendable {
    /// Tool raw value → first time it was seen outdated.
    public var outdatedSince: [String: Date]
    /// Tool raw value → the newest version shown when the user dismissed.
    public var dismissedVersions: [String: String]

    public init(outdatedSince: [String: Date] = [:], dismissedVersions: [String: String] = [:]) {
        self.outdatedSince = outdatedSince
        self.dismissedVersions = dismissedVersions
    }
}

/// One CLI the reminder lists.
public struct CLIOverdueUpdate: Equatable, Sendable, Identifiable {
    public let status: CLIVersionStatus
    /// First time the app saw it outdated.
    public let since: Date

    public init(status: CLIVersionStatus, since: Date) {
        self.status = status
        self.since = since
    }

    public var id: CLITool { status.tool }
}

public enum CLIUpdateNag {
    public static let delay: TimeInterval = 24 * 3600

    /// Moves the clocks forward from the current statuses:
    /// - outdated → starts its clock (kept if already running; a clock in
    ///   the future, from clock skew, restarts now);
    /// - known up to date or no longer installed → clock and dismissal
    ///   cleared, so the next update starts fresh;
    /// - newest version unknown (not fetched yet) → left as is.
    public static func advance(_ state: CLIUpdateNagState,
                               statuses: [CLIVersionStatus],
                               now: Date) -> CLIUpdateNagState {
        var next = state
        let installed = Set(statuses.map(\.tool.rawValue))
        for key in Array(next.outdatedSince.keys) where !installed.contains(key) {
            next.outdatedSince[key] = nil
        }
        for key in Array(next.dismissedVersions.keys) where !installed.contains(key) {
            next.dismissedVersions[key] = nil
        }
        for status in statuses {
            let key = status.tool.rawValue
            if status.isUpdateAvailable {
                if let since = next.outdatedSince[key], since <= now { continue }
                next.outdatedSince[key] = now
            } else if status.latest != nil {
                next.outdatedSince[key] = nil
                next.dismissedVersions[key] = nil
            }
        }
        return next
    }

    /// The CLIs to list: outdated for at least `delay`, and not dismissed at
    /// their current newest version. Ordered as `statuses`.
    public static func overdue(_ state: CLIUpdateNagState,
                               statuses: [CLIVersionStatus],
                               now: Date) -> [CLIOverdueUpdate] {
        statuses.compactMap { status in
            let key = status.tool.rawValue
            guard status.isUpdateAvailable, let latest = status.latest,
                  let since = state.outdatedSince[key], since <= now,
                  now.timeIntervalSince(since) >= delay else { return nil }
            if let dismissed = state.dismissedVersions[key],
               !Semver.isNewer(latest, than: dismissed) {
                return nil
            }
            return CLIOverdueUpdate(status: status, since: since)
        }
    }

    /// Records a dismissal of everything currently listed.
    public static func dismissing(_ state: CLIUpdateNagState,
                                  overdue: [CLIOverdueUpdate]) -> CLIUpdateNagState {
        var next = state
        for item in overdue {
            if let latest = item.status.latest {
                next.dismissedVersions[item.status.tool.rawValue] = latest
            }
        }
        return next
    }
}
