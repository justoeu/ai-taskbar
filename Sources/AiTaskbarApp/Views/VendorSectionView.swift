import SwiftUI
import AppKit
import AiTaskbarCore
import AiTaskbarProviders

public struct VendorSectionView: View {
    @ObservedObject var vm: VendorViewModel
    @EnvironmentObject private var store: UsageStore
    public let thresholds: ThresholdsConfig
    /// Plain reference — NOT `@ObservedObject`. The cost footer (the only
    /// consumer of cost data inside this section) is now isolated in
    /// `CostFooterView`, which holds its own observation. This keeps the
    /// per-vendor section body from re-rendering every ≥60 s when the
    /// shared `CostEstimator` flips `isLoading` / `byVendor`.
    public let cost: CostEstimator
    public let onOpenAnalytics: ((VendorId) -> Void)?
    /// The card's accounts when the vendor has several (two Claude logins);
    /// nil or a single member draws no switcher.
    public let group: VendorGroup?
    /// Installed CLI versions; nil draws no CLI footer.
    let cliVersions: CLIVersionStore?

    /// Re-login and Authorize progress, per ACCOUNT: a multi-account card
    /// keeps its view identity while the switcher changes `vm`, so one
    /// account's pending re-login or denied authorization must not show
    /// under another's banner.
    private struct AccountActionState {
        /// An in-progress CLI re-login triggered by `reloginAffordance`.
        /// Flips true on click, back to false once the vendor recovers
        /// (`needsReauth` clears) or after a timeout — whichever comes first.
        var reloginPending = false
        /// Set when the login process couldn't even be spawned (very rare —
        /// `/bin/zsh` missing); surfaces a copy-the-command fallback.
        var reloginSpawnFailed = false
        /// In-flight flag for the one-time Keychain authorization (the native
        /// password dialog blocks until dismissed).
        var keychainAuthPending = false
        /// Non-nil after a failed authorization attempt — rendered under the
        /// banner so the user sees why (canceling sets nothing).
        var keychainAuthError: String?
    }
    @State private var actionStates: [ProviderInstanceKey: AccountActionState] = [:]

    private var reloginPending: Bool { actionStates[vm.instanceKey]?.reloginPending ?? false }
    private var reloginSpawnFailed: Bool { actionStates[vm.instanceKey]?.reloginSpawnFailed ?? false }
    private var keychainAuthPending: Bool { actionStates[vm.instanceKey]?.keychainAuthPending ?? false }
    private var keychainAuthError: String? { actionStates[vm.instanceKey]?.keychainAuthError }

    /// Updates one account's state; async callers pass the key captured when
    /// they started, so a reply lands on that account even after a switch.
    private func updateActions(_ key: ProviderInstanceKey, _ change: (inout AccountActionState) -> Void) {
        change(&actionStates[key, default: AccountActionState()])
    }

    public init(vm: VendorViewModel,
                thresholds: ThresholdsConfig,
                cost: CostEstimator,
                onOpenAnalytics: ((VendorId) -> Void)? = nil,
                group: VendorGroup? = nil,
                cliVersions: CLIVersionStore? = nil) {
        self.vm = vm
        self.group = group
        self.cliVersions = cliVersions
        self.thresholds = thresholds
        self.cost = cost
        self.onOpenAnalytics = onOpenAnalytics
    }

    /// True when this vendor is "disabled" (no credentials).
    private var isDisabled: Bool {
        vm.isDisabled
    }

    private var effectiveExpanded: Bool {
        // Vendors without credentials stay folded regardless of preference.
        isDisabled ? false : vm.isExpanded
    }

    public var body: some View {
        let state = vm.state
        VStack(alignment: .leading, spacing: 8) {
            header(state: state)
            if let group, group.hasAccounts {
                AccountSwitcherView(
                    chips: group.members.map {
                        AccountChip(id: $0.instanceKey.storageKey, name: $0.accountDisplayName,
                                    needsAttention: $0.needsAttention(thresholds: thresholds))
                    },
                    selectedID: vm.instanceKey.storageKey,
                    onSelect: { raw in
                        if let key = ProviderInstanceKey(storageKey: raw) { store.selectAccount(key) }
                    })
            }
            if effectiveExpanded {
                content(state: state)
                // A vendor with no utilization (TypeSafe) has no % to plot or
                // pin: a flat 0% line and a disabled toggle only mislead.
                if vm.vendorId.reportsUtilization, !vm.history.isEmpty {
                    SparklineView(samples: vm.history, thresholds: thresholds)
                }
                CostFooterView(vendorId: vm.vendorId, cost: cost, instanceKey: vm.instanceKey)
                if let cliVersions {
                    VendorCLIVersionsFooter(vendorId: vm.vendorId, store: cliVersions)
                }
                if vm.vendorId.reportsUtilization {
                    pinToMenuBarSlice
                }
                if onOpenAnalytics != nil {
                    moreDetailsButton
                }
            } else if isDisabled {
                disabledHint
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .animation(.easeInOut(duration: 0.15), value: effectiveExpanded)
    }

    @ViewBuilder
    private var disabledHint: some View {
        Label(L10n.localizedString("no_credentials_short"),
              systemImage: "key.slash")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func header(state: VendorViewModel.State) -> some View {
        // Leading block (chevron + title + flexible space) is the expand/
        // collapse hit target for the whole "header" area. Trailing controls
        // stay outside that Button so dashboard / reorder / refresh keep
        // working independently.
        HStack(spacing: 6) {
            if isDisabled {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .frame(width: 14)
                    headerTitle(state: state)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(L10n.localizedString("locked_help"))
            } else {
                HStack(spacing: 6) {
                    Button {
                        vm.isExpanded.toggle()
                    } label: {
                        Image(systemName: effectiveExpanded ? "chevron.down" : "chevron.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 14, height: 28, alignment: .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.localizedString(
                        effectiveExpanded ? "collapse_fmt" : "expand_fmt",
                        vm.vendorId.displayName))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            VendorBrandIcon(vendorId: vm.vendorId, size: 14, isEnabled: !isDisabled)

                            Text(vm.vendorId.displayName)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    vm.isExpanded.toggle()
                                }

                            if store.isPinned(vm.vendorId) {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(Color.accentColor)
                                    .help(L10n.localizedString("pin_to_menu_bar_help"))
                            }
                        }
                        if let plan = state.outcome?.snapshot.planLabel {
                            Text(plan)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    vm.isExpanded.toggle()
                                }
                        }
                    }

                    Spacer(minLength: 0)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            vm.isExpanded.toggle()
                        }
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            }
            if let url = vm.vendorId.dashboardURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(L10n.localizedString("open_dashboard_fmt", url.host ?? "dashboard"))
            }
            statusIndicator(state: state)
            reorderControls
            if !isDisabled {
                Button {
                    vm.refresh(forceRefresh: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(L10n.localizedString("refresh_vendor_fmt", vm.vendorId.displayName))
            }
        }
    }

    @ViewBuilder
    private func headerTitle(state: VendorViewModel.State) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(vm.vendorId.displayName)
                .font(.headline)
                .foregroundStyle(.primary)
            if let plan = state.outcome?.snapshot.planLabel {
                Text(plan)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// ↑/↓ reorder — MenuBarExtra windows do not deliver drag-and-drop
    /// reliably, so explicit buttons are the supported path.
    @ViewBuilder
    private var reorderControls: some View {
        let idx = store.displayIndex(of: vm.vendorId)
        let count = store.displayCount
        let canUp = (idx ?? 0) > 0
        let canDown = idx.map { $0 < count - 1 } ?? false
        HStack(spacing: 0) {
            Button {
                store.moveVendorUp(vm.vendorId)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.bold))
                    .frame(width: 18, height: 16)
            }
            .buttonStyle(.borderless)
            .disabled(!canUp)
            .help(L10n.localizedString("move_vendor_up_help"))
            Button {
                store.moveVendorDown(vm.vendorId)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .frame(width: 18, height: 16)
            }
            .buttonStyle(.borderless)
            .disabled(!canDown)
            .help(L10n.localizedString("move_vendor_down_help"))
        }
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var pinToMenuBarSlice: some View {
        HStack(spacing: 9) {
            Image(systemName: store.isPinned(vm.vendorId) ? "pin.fill" : "pin")
                .font(.system(size: 13))
                .foregroundStyle(store.isPinned(vm.vendorId) ? Color.accentColor : Color.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.localizedString("pin_to_menubar_title"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(L10n.localizedString("pin_to_menubar_desc"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Toggle("", isOn: Binding(
                get: { store.isPinned(vm.vendorId) },
                set: { _ in store.togglePinned(vm.vendorId) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .disabled(!vm.vendorId.reportsUtilization)
        }
        .help(vm.vendorId.reportsUtilization ? "" : L10n.localizedString("pin_unavailable_no_usage"))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    @ViewBuilder
    private var moreDetailsButton: some View {
        HStack {
            Spacer()
            MoreDetailsLinkView(
                vendorId: vm.vendorId,
                onOpenAnalytics: onOpenAnalytics
            )
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func statusIndicator(state: VendorViewModel.State) -> some View {
        switch state {
        case .loading:
            ProgressView().controlSize(.small)
        case .ok(let outcome) where outcome.isStale:
            // Tooltip now surfaces WHY the data is stale (last error message)
            // when available — credential ACL mismatch, schema drift, etc.
            // Falls back to the generic "stale" hint if no error captured.
            let detail = VendorNoticeText.staleDetail(for: outcome.lastError)
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .help(detail)
        case .failed(let err, _) where err.isDisabled:
            Image(systemName: "key.slash")
                .foregroundStyle(.secondary)
                .help(L10n.localizedString("no_credentials_help"))
        case .failed:
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .help(L10n.localizedString("last_fetch_failed_help"))
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func content(state: VendorViewModel.State) -> some View {
        switch state {
        case .idle:
            L10n.text("waiting_first_refresh")
                .font(.subheadline)
                .foregroundStyle(.secondary)

        case .loading(previous: nil):
            L10n.text("loading")
                .font(.subheadline)
                .foregroundStyle(.secondary)

        case .loading, .ok:
            VStack(alignment: .leading, spacing: 8) {
                if state.isKeychainACLBlocked {
                    keychainAuthorizeAffordance
                }
                if vm.needsReauth {
                    reloginAffordance
                }
                if let snap = state.outcome?.snapshot {
                    if !Self.rendersSnapshot(snap, vendorId: vm.vendorId) {
                        L10n.text("no_usage_windows")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    } else {
                        renderSnapshot(snap)
                    }
                }
            }

        case .failed(let err, let fallback):
            VStack(alignment: .leading, spacing: 6) {
                if vm.needsReauth {
                    reloginAffordance
                }
                if err.isDisabled {
                    Label(L10n.localizedString("no_credentials_for_vendor_fmt",
                                               vm.vendorId.displayName),
                          systemImage: "key.slash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    L10n.text("no_credentials_hint")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if err.isKeychainACLBlocked {
                    keychainAuthorizeAffordance
                } else {
                    Text(VendorNoticeText.message(for: err))
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                if let snap = fallback?.snapshot, Self.rendersSnapshot(snap, vendorId: vm.vendorId) {
                    Divider()
                    L10n.text("showing_cached_data")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    renderSnapshot(snap)
                }
            }
        }
    }

    /// Actionable Keychain banner shown after a prompt-suppressed scheduled
    /// read is blocked. The button grants this signed app durable access to
    /// Claude Code's credential ACL. Runs off the main actor because the one
    /// native SecurityAgent password dialog blocks until the user responds.
    @ViewBuilder
    private var keychainAuthorizeAffordance: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                L10n.text("keychain_auth_title")
                    .font(.subheadline.weight(.semibold))
                if keychainAuthPending {
                    L10n.text("keychain_auth_pending")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let message = keychainAuthError {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                } else {
                    // Each vendor names its own credential: the Muse card
                    // used to say "the Claude Code credential".
                    L10n.text(vm.vendorId == .meta ? "keychain_auth_hint_muse" : "keychain_auth_hint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            Button {
                runKeychainAuthorization()
            } label: {
                Label(L10n.localizedString("keychain_auth_button"),
                      systemImage: "key.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(keychainAuthPending)
        }
    }

    private func runKeychainAuthorization() {
        let vm = self.vm
        let key = vm.instanceKey
        updateActions(key) {
            $0.keychainAuthPending = true
            $0.keychainAuthError = nil
        }
        let provider = vm.provider
        Task {
            // The native dialog blocks until the user answers;
            // `authorizeCredentialsOffPool` already runs it on a GCD thread,
            // so no detached task is needed to keep it off this actor.
            let result: Result<Bool, Error>
            do { result = .success(try await provider.authorizeCredentialsOffPool()) }
            catch { result = .failure(error) }
            await MainActor.run {
                var message: String?
                switch result {
                case .success(let authorized):
                    if authorized { vm.refresh(forceRefresh: true) }
                case .failure(let error):
                    if let failure = error as? KeychainAccessAuthorizer.AuthorizationFailure,
                       failure == .authorizationDenied {
                        message = L10n.localizedString(
                            vm.vendorId == .meta ? "keychain_auth_denied_muse" : "keychain_auth_denied")
                    } else if let failure = error as? KeychainAccessAuthorizer.AuthorizationFailure,
                              failure == .permissionNotPersistent {
                        message = L10n.localizedString("keychain_auth_not_persistent")
                    } else {
                        message = (error as? LocalizedError)?.errorDescription
                            ?? String(describing: error)
                    }
                }
                updateActions(key) {
                    $0.keychainAuthPending = false
                    $0.keychainAuthError = message
                }
            }
        }
    }

    /// Actionable "token expired — re-login" banner. Shown only when the
    /// vendor's last fetch was a 401 AND the vendor has a CLI login command
    /// (Claude Code or OpenAI/Codex). The button runs that command in the
    /// background — delegating re-auth to the CLI that owns the token, so the
    /// monitor never rotates the shared refresh_token itself.
    @ViewBuilder
    private var reloginAffordance: some View {
        if let command = vm.provider.reloginCommand {
            HStack(spacing: 8) {
                Image(systemName: reloginPending
                      ? "person.badge.key.fill"
                      : "person.badge.key.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    L10n.text("token_expired_title")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if reloginSpawnFailed {
                        Text(command)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } else if reloginPending {
                        L10n.text("relogin_started")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        L10n.text("token_expired_relogin_hint")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if reloginSpawnFailed {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    } label: {
                        Label(L10n.localizedString("copy"),
                              systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        runRelogin(command: command)
                    } label: {
                        Label(reloginPending
                              ? L10n.localizedString("relogin_started")
                              : L10n.localizedString("relogin"),
                              systemImage: reloginPending
                                ? "checkmark.circle"
                                : "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(reloginPending)
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.orange.opacity(0.12))
            )
        }
    }

    /// Spawns the vendor's login command in the background via a login shell.
    /// GUI apps inherit a minimal PATH that excludes `/opt/homebrew/bin`, so
    /// we run through `/bin/zsh -l -c` to source the user's profile first;
    /// this finds `claude` or `codex`. The CLI itself opens the browser for the OAuth
    /// flow and writes the renewed token — no Terminal window and no macOS
    /// Automation permission needed (the AppleScript/Terminal approach was
    /// fragile under ad-hoc signing: TCC dropped the grant on every rebuild).
    /// `scheduleReauthRetry()` re-checks the token afterwards.
    private func runRelogin(command: String) {
        let key = vm.instanceKey
        updateActions(key) { $0.reloginSpawnFailed = false }
        do {
            // Tracked on the view model: a retry terminates the previous
            // login child instead of stacking another one (LEAK-FAN-005).
            try vm.reloginProcess.start(command: command)
        } catch {
            updateActions(key) { $0.reloginSpawnFailed = true }
            return
        }
        updateActions(key) { $0.reloginPending = true }
        vm.scheduleReauthRetry()
        // Re-arm the button after a grace window so the user can retry if the
        // browser flow never completed. Cleared earlier by the view when the
        // vendor recovers (needsReauth flips false → affordance vanishes).
        let pendingReset = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
            if !Task.isCancelled { updateActions(key) { $0.reloginPending = false } }
        }
        // If the view goes away, cancel the reset (harmless either way).
        _ = pendingReset
    }

    /// Whether a snapshot has something to draw. Empty windows mean schema
    /// drift for a vendor that reports utilization; for one that never does
    /// (TypeSafe), its whole card lives in `extras`, so it always renders.
    nonisolated static func rendersSnapshot(_ snap: VendorSnapshot, vendorId: VendorId) -> Bool {
        if !snap.windows.isEmpty || !vendorId.reportsUtilization { return true }
        // Meta reports utilization only with an active subscription: a
        // pay-as-you-go or idle snapshot legitimately has no windows and
        // renders its state row, not the schema-drift warning
        // (docs/SDD-meta-muse.md §4.1).
        if case .meta = snap { return true }
        return false
    }

    /// The note under a carried Muse weekly bar: when it was last read live,
    /// and why this response has none (SDD-meta-muse §20).
    static func metaWeeklyLastSeenText(_ seen: Date) -> String {
        let locale = L10n.effectiveLocale
        let formatter: DateFormatter
        if let cached = lastSeenFormatter, cached.locale.identifier == locale.identifier {
            formatter = cached
        } else {
            formatter = DateFormatter()
            formatter.locale = locale
            formatter.doesRelativeDateFormatting = true
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            lastSeenFormatter = formatter
        }
        return L10n.localizedString("meta_weekly_last_seen_fmt", formatter.string(from: seen))
    }

    /// Memoized per effective locale: the card body re-runs on every state
    /// change, and a `DateFormatter` is costly to build.
    private static var lastSeenFormatter: DateFormatter?

    @ViewBuilder
    private func renderSnapshot(_ snap: VendorSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // One 1 Hz TimelineView for all windows in this card (N1-NEX-005).
            // Only the windows read the clock, for their reset countdowns.
            // `extras` depends on nothing time-varying, so it stays outside:
            // inside, every card re-ran it once a second — cheap for two
            // labels, wasteful now that the OpenAI card formats numbers and
            // does several bundle lookups there.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(snap.windows, id: \.label) { w in
                        ProviderRowView(window: w, thresholds: thresholds, now: context.date)
                    }
                }
            }
            extras(for: snap)
        }
    }

    /// Drops the credits baseline on the provider that owns it, then refreshes
    /// so the bar re-seeds from the current balance immediately.
    private func recalibrateCredits() {
        guard let provider = vm.provider as? OpenAIProvider else { return }
        provider.recalibrateCreditBaseline()
        vm.refresh(forceRefresh: true)
    }

    /// Top-5 model share list shared by the OpenRouter and Z.AI cards.
    private func topModelsList(_ models: [ModelShare]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "chart.bar.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                L10n.text("models_label")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
            }
            ForEach(models.prefix(5), id: \.model) { m in
                HStack(spacing: 6) {
                    Text("•")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                    Text(m.model)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(PercentText.format(m.percent))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .padding(.leading, 4)
            }
        }
        .padding(.leading, 2)
    }

    @ViewBuilder
    private func extras(for snap: VendorSnapshot) -> some View {
        switch snap {
        case .anthropic:
            // Usage credits + model-scoped windows (e.g. Fable) now render as
            // regular rows via `VendorSnapshot.windows`; only resets add UI.
            if let reset = vm.claudeReset {
                LimitResetControls(vm: vm, reset: reset, presentation: .claude)
            }
        case .openai(let s):
            OpenAIResetControls(vm: vm, reset: vm.openAIReset)
            if let credits = s.credits, credits.isWorthShowing {
                OpenAICreditsView(credits: credits, thresholds: thresholds,
                                  onRecalibrate: recalibrateCredits)
            }
        case .openrouter(let s):
            if let models = s.topModels, !models.isEmpty {
                topModelsList(models)
            }
        case .zai(let s):
            if let reset = vm.zaiReset {
                LimitResetControls(vm: vm, reset: reset, presentation: .zai)
            }
            if let models = s.topModels, !models.isEmpty {
                topModelsList(models)
            }
        case .gemini(let s):
            VStack(alignment: .leading, spacing: 4) {
                if let count = s.modelCount, !s.isAntigravityActive {
                    Label(L10n.localizedString("models_available_fmt", count),
                          systemImage: "sparkles")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if let disclaimer = s.disclaimer {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(VendorNoticeText.text(for: disclaimer))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)
                }
            }
        case .kimi(let s):
            VStack(alignment: .leading, spacing: 2) {
                if let avail = s.availableUSD {
                    Label(L10n.localizedString("balance_fmt", avail),
                          systemImage: "dollarsign.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let voucher = s.voucherUSD, voucher > 0 {
                    Label(L10n.localizedString("voucher_fmt", voucher),
                          systemImage: "ticket")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let cash = s.cashUSD, cash > 0 {
                    Label(L10n.localizedString("cash_fmt", cash),
                          systemImage: "creditcard")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        case .deepseek(let s):
            VStack(alignment: .leading, spacing: 2) {
                if let total = s.totalBalance {
                    Label(L10n.localizedString("balance_fmt", total),
                          systemImage: "dollarsign.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let granted = s.grantedBalance, granted > 0 {
                    Label(L10n.localizedString("voucher_fmt", granted),
                          systemImage: "ticket")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let toppedUp = s.toppedUpBalance, toppedUp > 0 {
                    Label(L10n.localizedString("cash_fmt", toppedUp),
                          systemImage: "creditcard")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        case .typesafe(let s):
            TypeSafeCardView(snapshot: s, thresholds: thresholds)
        case .meta(let s):
            // Windows render via `VendorSnapshot.windows`; extras carry only
            // the states that have no honest bar to draw (SDD-meta-muse §4.1).
            switch s.subscription {
            case .payAsYouGo:
                Label(L10n.localizedString("meta_payg"), systemImage: "creditcard")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .billingIncomplete:
                Label(L10n.localizedString("meta_billing_incomplete"),
                      systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .active where s.session == nil && s.weekly == nil:
                // Unknown, not 0%: Meta omits every window while the session
                // is idle — which a spent weekly cap causes — so say so, and
                // point to the one place that still shows the week.
                VStack(alignment: .leading, spacing: 4) {
                    Label(L10n.localizedString("meta_quota_unavailable"),
                          systemImage: "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let url = VendorId.meta.dashboardURL {
                        Button(L10n.localizedString("meta_open_usage")) {
                            NSWorkspace.shared.open(url)
                        }
                        .buttonStyle(.link)
                        .font(.subheadline)
                    }
                }
            case .active:
                if let seen = s.weeklyLastSeenAt {
                    Label(Self.metaWeeklyLastSeenText(seen), systemImage: "clock.arrow.circlepath")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .xai(let s):
            VStack(alignment: .leading, spacing: 2) {
                if let prepaid = s.prepaidUSD {
                    Label(L10n.localizedString("balance_fmt", prepaid),
                          systemImage: "dollarsign.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let spent = s.spentUSD {
                    Label(L10n.localizedString("cash_fmt", spent),
                          systemImage: "creditcard")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let disclaimer = s.disclaimer {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(VendorNoticeText.text(for: disclaimer))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)
                }
            }
        }
    }
}

private struct MoreDetailsLinkView: View {
    let vendorId: VendorId
    let onOpenAnalytics: ((VendorId) -> Void)?
    @State private var isHovered: Bool = false

    var body: some View {
        Button {
            if isHovered {
                isHovered = false
                NSCursor.pop()
            }
            onOpenAnalytics?(vendorId)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chart.pie.fill")
                    .font(.caption)
                Text(L10n.localizedString("more_details"))
                    .font(.system(size: 12, weight: .semibold))
                    .underline(isHovered)
            }
            .foregroundStyle(Color.accentColor)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                if !isHovered {
                    isHovered = true
                    NSCursor.pointingHand.push()
                }
            } else {
                if isHovered {
                    isHovered = false
                    NSCursor.pop()
                }
            }
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                NSCursor.pop()
            }
        }
        .help(L10n.localizedString("more_details_help"))
    }
}

