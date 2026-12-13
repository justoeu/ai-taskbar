import SwiftUI
import AppKit
import AiTaskbarCore

/// One installed CLI: name, installed version and, when a newer one is
/// published, that version plus a button copying the upgrade command. The
/// app never runs the command itself — upgrading another vendor's tool is
/// the user's call, in their own terminal.
struct CLIVersionLine: View {
    let status: CLIVersionStatus
    @State private var copied = false
    /// Bumped per click, so only the latest click's timer clears `copied`.
    @State private var copyGeneration = 0

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(status.tool.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(status.installation.version)
                .font(.caption.monospacedDigit())
            Spacer(minLength: 4)
            if status.isUpdateAvailable, let latest = status.latest {
                // A long version (Muse's "1.4.28-R10562.1") does not fit
                // with "available": show the bare version instead of "…".
                ViewThatFits(in: .horizontal) {
                    Label(L10n.localizedString("cli_update_available_fmt", latest),
                          systemImage: "arrow.up.circle.fill")
                    Label(latest, systemImage: "arrow.up.circle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(1)
                .help(L10n.localizedString("cli_update_available_fmt", latest) + "\n" + Self.updateHelp(status))
                if let command = status.installation.updateCommand {
                    Button {
                        Self.copy(command)
                        copied = true
                        copyGeneration += 1
                        let generation = copyGeneration
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            if copyGeneration == generation { copied = false }
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.localizedString("cli_copy_update_command_fmt", command))
                    .accessibilityLabel(L10n.localizedString("cli_copy_update_command_fmt", command))
                }
            } else if status.latest != nil {
                Image(systemName: "checkmark.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help(L10n.localizedString("cli_up_to_date"))
                    .accessibilityLabel(L10n.localizedString("cli_up_to_date"))
            }
        }
    }

    static func updateHelp(_ status: CLIVersionStatus) -> String {
        if status.tool.updatesItself {
            return L10n.localizedString("cli_updates_itself")
        }
        if let command = status.installation.updateCommand {
            return L10n.localizedString("cli_update_command_fmt", command)
        }
        return L10n.localizedString("cli_update_no_command")
    }

    static func copy(_ command: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(command, forType: .string)
    }
}

/// The CLIs of one vendor, under its card's cost footer. Draws nothing when
/// none is installed. Observes the store itself so a version change
/// re-renders this footer only, not the whole card (`CostFooterView` pattern).
struct VendorCLIVersionsFooter: View {
    let vendorId: VendorId
    @ObservedObject var store: CLIVersionStore

    var body: some View {
        let statuses = store.statuses(for: vendorId)
        if !statuses.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                ForEach(statuses) { CLIVersionLine(status: $0) }
            }
        }
    }
}

/// Every installed CLI, for the About page (the only place opencode, a
/// client of several vendors, is listed).
struct AllCLIVersionsSection: View {
    @ObservedObject var store: CLIVersionStore

    var body: some View {
        if !store.statuses.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                L10n.text("cli_versions_title")
                    .font(.caption.weight(.semibold))
                ForEach(store.statuses) { CLIVersionLine(status: $0) }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))
            )
        }
    }
}

/// Top-of-popover reminder: CLIs outdated for 24 h or more
/// (`CLIUpdateNag`). Observes the store itself, so the popover body does not
/// re-render on version changes; draws nothing (no divider either) when
/// nothing is overdue.
struct CLIUpdateReminderBanner: View {
    @ObservedObject var store: CLIVersionStore
    let onShow: () -> Void

    var body: some View {
        let overdue = store.overdueUpdates
        if !overdue.isEmpty {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "arrow.up.circle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.title(overdue))
                        .font(.subheadline)
                        .lineLimit(1)
                    Text(Self.detail(overdue, now: Date()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(Self.fullList(overdue))
                Spacer(minLength: 4)
                Button(action: onShow) {
                    L10n.text("cli_reminder_show")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button {
                    store.dismissOverdueUpdates()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help(L10n.localizedString("cli_reminder_dismiss"))
                .accessibilityLabel(L10n.localizedString("cli_reminder_dismiss"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.1))
            Divider()
        }
    }

    static func title(_ overdue: [CLIOverdueUpdate]) -> String {
        if overdue.count == 1, let only = overdue.first {
            return L10n.localizedString("cli_reminder_title_one_fmt", only.status.tool.displayName)
        }
        return L10n.localizedString("cli_reminder_title_many_fmt", overdue.count)
    }

    /// One CLI: "0.177.3 → 0.177.4 · outdated for 2 days". Several: their
    /// names and the oldest wait.
    static func detail(_ overdue: [CLIOverdueUpdate], now: Date) -> String {
        let what: String
        if overdue.count == 1, let only = overdue.first {
            what = "\(only.status.installation.version) → \(only.status.latest ?? "")"
        } else {
            what = listFormatter.string(from: overdue.map(\.status.tool.displayName))
                ?? overdue.map(\.status.tool.displayName).joined(separator: ", ")
        }
        let oldest = overdue.map(\.since).min() ?? now
        return L10n.localizedString("cli_reminder_detail_fmt", what, waitText(since: oldest, now: now))
    }

    /// "2 days" / "1 day, 3 hours" style, at least one day by construction.
    static func waitText(since: Date, now: Date) -> String {
        durationFormatter.string(from: max(0, now.timeIntervalSince(since))) ?? ""
    }

    static func fullList(_ overdue: [CLIOverdueUpdate]) -> String {
        overdue.map { item in
            "\(item.status.tool.displayName) \(item.status.installation.version) → \(item.status.latest ?? "")"
        }.joined(separator: "\n")
    }

    /// Locale captured at first use, after the L10n override is applied
    /// (same rule as the popover's relative formatter).
    private static let listFormatter: ListFormatter = {
        let f = ListFormatter()
        f.locale = L10n.effectiveLocale
        return f
    }()

    private static let durationFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = L10n.effectiveLocale
        f.calendar = calendar
        f.unitsStyle = .full
        f.allowedUnits = [.day, .hour]
        f.maximumUnitCount = 1
        return f
    }()
}
