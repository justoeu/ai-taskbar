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
                Label(L10n.localizedString("cli_update_available_fmt", latest),
                      systemImage: "arrow.up.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .help(Self.updateHelp(status))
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
