import SwiftUI
import AppKit
import AiTaskbarCore

/// Settings panel — overlays the popover (same pattern as `AboutView`).
/// Binds directly to `SettingsViewModel.draft` so SwiftUI handles the diff
/// tracking. The Save button calls `viewModel.save()` which routes through
/// `ConfigLoader.applyChanges` (comment-preserving) and then surfaces the
/// "relaunch to apply" banner via `viewModel.didSaveSuccessfully`.
///
/// **Layout:** matches the popover's 420×540 frame exactly. The header +
/// footer are pinned outside the scroll view so Save/Cancel are always
/// visible. Vendor sections are flat SwiftUI `Section`s (NOT nested
/// DisclosureGroups, which macOS 13's Form+Section rendering breaks).
public struct SettingsView: View {
    public let onDone: () -> Void
    @EnvironmentObject private var viewModel: SettingsViewModel

    @State private var showOAuthConfirmVendor: String?
    @State private var showResetConfirm = false
    @State private var pinHostsText: String = ""
    @State private var expandedVendor: String? = nil
    @State private var activeHelpKey: String? = nil
    @State private var showGeminiAdvanced = false
    @State private var showXAIAdvanced = false
    /// Cached so the probe (file read + Keychain query) runs when the
    /// section appears / paths change, not on every body pass.
    @State private var metaDetection: MetaLoginDetection = .missing
    @State private var metaSessionsPresent = false
    @State private var metaDetectionTask: Task<Void, Never>?

    public init(onDone: @escaping () -> Void) {
        self.onDone = onDone
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                generalSection
                thresholdsSection
                notificationsSection
                updatesSection
                securitySection
                // Vendors as flat Sections — DisclosureGroup nesting inside
                // a Form+Section on macOS 13 silently breaks expand/collapse.
                // The header line on each Section acts as the affordance.
                Section(content: { vendorAnthropic },
                        header: { vendorHeader("Anthropic", isEnabled: viewModel.draft.anthropic.enabled, vendor: .anthropic) },
                        footer: { Text(L10n.localizedString("settings_vendor_footer")).font(.caption2).foregroundStyle(.secondary) })
                Section(content: { vendorOpenAI },
                        header: { vendorHeader("OpenAI / Codex", isEnabled: viewModel.draft.openai.enabled, vendor: .openai) })
                Section(content: { vendorZAI },
                        header: { vendorHeader("Z.AI", isEnabled: viewModel.draft.zai.enabled, vendor: .zai) })
                Section(content: { vendorOpenRouter },
                        header: { vendorHeader("OpenRouter", isEnabled: viewModel.draft.openrouter.enabled, vendor: .openrouter) })
                Section(content: { vendorKimi },
                        header: { vendorHeader("Kimi (Moonshot)", isEnabled: viewModel.draft.kimi.enabled, vendor: .kimi) })
                Section(content: { vendorGemini },
                        header: { vendorHeader("Gemini", isEnabled: viewModel.draft.gemini.enabled, vendor: .gemini) })
                Section(content: { vendorDeepSeek },
                        header: { vendorHeader("DeepSeek", isEnabled: viewModel.draft.deepseek.enabled, vendor: .deepseek) })
                Section(content: { vendorXAI },
                        header: { vendorHeader("xAI (Grok)", isEnabled: viewModel.draft.xai.enabled, vendor: .xai) })
                Section(content: { vendorTypeSafe },
                        header: { vendorHeader("Jev (TypeSafe)", isEnabled: viewModel.draft.typesafe.enabled, vendor: .typesafe) },
                        footer: { Text(L10n.localizedString("settings_typesafe_footer")).font(.caption2).foregroundStyle(.secondary) })
                Section(content: { vendorMeta },
                        header: { vendorHeader("Muse (Meta)", isEnabled: viewModel.draft.meta.enabled, vendor: .meta) },
                        footer: { Text(L10n.localizedString("settings_meta_footer")).font(.caption2).foregroundStyle(.secondary) })
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            Divider()
            footer
        }
        .frame(width: 420, height: 540)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
                .shadow(radius: 20)
        )
        .environment(\.activeHelpKey, $activeHelpKey)
        .overlay(alignment: .bottom) {
            if let key = activeHelpKey {
                HelpBanner(helpKey: key) { activeHelpKey = nil }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 54)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.15), value: activeHelpKey)
        .onAppear { syncPinHostsText() }
        // In-window confirmations (`ConfirmationCenter`), never native
        // alert windows: those closed the menu-bar popover mid-click.
        .onChange(of: viewModel.saveError) { error in
            guard let error else { return }
            ConfirmationCenter.shared.present(ConfirmationRequest(
                title: L10n.localizedString("settings_save_failed"), message: error,
                symbol: "exclamationmark.triangle.fill", tint: .orange,
                confirmTitle: L10n.localizedString("done"),
                onConfirm: { viewModel.saveError = nil },
                onCancel: { viewModel.saveError = nil }))
        }
        .onChange(of: showOAuthConfirmVendor) { vendor in
            guard let vendor else { return }
            ConfirmationCenter.shared.present(ConfirmationRequest(
                title: L10n.localizedString("settings_oauth_confirm_title"),
                message: L10n.localizedString("settings_oauth_confirm_body"),
                symbol: "exclamationmark.shield.fill", tint: .orange,
                confirmTitle: L10n.localizedString("settings_oauth_confirm_understand"),
                isDestructive: true,
                cancelTitle: L10n.localizedString("cancel"),
                onConfirm: { showOAuthConfirmVendor = nil },
                onCancel: {
                    if vendor == "anthropic" { viewModel.draft.anthropic.manageOAuthRefresh = false }
                    if vendor == "openai" { viewModel.draft.openai.manageOAuthRefresh = false }
                    showOAuthConfirmVendor = nil
                }))
        }
        .onChange(of: showResetConfirm) { show in
            guard show else { return }
            ConfirmationCenter.shared.present(ConfirmationRequest(
                title: L10n.localizedString("settings_reset_confirm_title"),
                message: L10n.localizedString("settings_reset_confirm_body"),
                symbol: "arrow.uturn.backward.circle.fill", tint: .red,
                confirmTitle: L10n.localizedString("settings_reset"),
                isDestructive: true,
                cancelTitle: L10n.localizedString("cancel"),
                onConfirm: {
                    showResetConfirm = false
                    do {
                        try viewModel.resetToDefaults()
                        syncPinHostsText()
                        if let backup = viewModel.lastResetBackup {
                            ConfirmationCenter.shared.present(ConfirmationRequest(
                                title: L10n.localizedString("settings_reset_done_title"),
                                message: L10n.localizedString("settings_reset_done_fmt", backup.lastPathComponent),
                                symbol: "checkmark.circle.fill", tint: .green,
                                confirmTitle: L10n.localizedString("done")))
                        }
                    } catch {
                        // Not swallowed: a failed reset write must be seen.
                        viewModel.saveError = error.localizedDescription
                    }
                },
                onCancel: { showResetConfirm = false }))
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Image(systemName: "gearshape.fill")
                .foregroundStyle(.tint)
            L10n.text("settings_title")
                .font(.headline)
            Spacer()
            Button { onDone() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .help(L10n.localizedString("cancel"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Button(role: .destructive) {
                showResetConfirm = true
            } label: {
                L10n.text("settings_reset_to_defaults")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            Spacer()
            Button { onDone() } label: {
                L10n.text("cancel")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Button {
                do {
                    try viewModel.save()
                    syncPinHostsText()
                    // Close the Settings overlay on successful save so the
                    // underlying "Config changed — relaunch" banner is
                    // visible (the only honest UX given most settings need
                    // a restart to take effect). Save failures stay open
                    // with the error alert — see `settings_save_failed`.
                    onDone()
                } catch {
                    // saveError already populated by the VM; the alert
                    // surfaces it. Don't close — let the user retry.
                }
            } label: {
                Label(L10n.localizedString("save"), systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!viewModel.hasUnsavedChanges)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - General

    @ViewBuilder
    private var generalSection: some View {
        Section {
            Picker(selection: menuBarModeSelection) {
                ForEach(MenuBarMode.allCases, id: \.self) { m in
                    Text(menuBarModeLabel(m)).tag(m)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(L10n.localizedString("settings_menu_bar_mode"))
                    FieldHelpButton(helpKey: "settings_menu_bar_mode_help")
                }
            }
            .pickerStyle(.menu)
            .help(L10n.localizedString("settings_menu_bar_mode_help"))
            HStack {
                Text(L10n.localizedString("settings_refresh_interval"))
                FieldHelpButton(helpKey: "settings_refresh_interval_help")
                Spacer()
                Stepper(value: refreshIntervalBinding,
                        in: 15...3600,
                        step: 15) {
                    Text("\(Int(saturating: viewModel.draft.ui.refreshIntervalSeconds))s")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Picker(selection: languageSelection) {
                Text(L10n.localizedString("settings_system_default")).tag(String?.none)
                ForEach(["en", "pt-BR", "es"], id: \.self) { code in
                    Text(languageDisplayName(code)).tag(Optional(code))
                }
            } label: {
                HStack(spacing: 4) {
                    Text(L10n.localizedString("settings_language"))
                    FieldHelpButton(helpKey: "settings_language_help")
                }
            }
            .pickerStyle(.menu)
            .help(L10n.localizedString("settings_language_help"))
        } header: {
            Text(L10n.localizedString("settings_general"))
        }
    }

    private var menuBarModeSelection: Binding<MenuBarMode> {
        Binding(get: { viewModel.draft.ui.menuBarMode },
                set: { viewModel.draft.ui.menuBarMode = $0 })
    }
    private var refreshIntervalBinding: Binding<Double> {
        Binding(get: { viewModel.draft.ui.refreshIntervalSeconds },
                set: { viewModel.draft.ui.refreshIntervalSeconds = max(15, $0) })
    }
    private var languageSelection: Binding<String?> {
        Binding(get: { viewModel.draft.ui.language },
                set: { viewModel.draft.ui.language = $0 })
    }

    private func menuBarModeLabel(_ m: MenuBarMode) -> String {
        switch m {
        case .icon:            return L10n.localizedString("settings_mb_icon_only")
        case .iconAndPercent:  return L10n.localizedString("settings_mb_icon_and_percent")
        case .rotating:        return L10n.localizedString("settings_mb_rotating")
        }
    }

    private func languageDisplayName(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)?.capitalized ?? code
    }

    // MARK: - Thresholds

    @ViewBuilder
    private var thresholdsSection: some View {
        Section {
            HStack {
                Text(L10n.localizedString("settings_warning"))
                FieldHelpButton(helpKey: "settings_warning_help")
                Spacer()
                Slider(value: Binding(
                    get: { viewModel.draft.thresholds.warning },
                    set: { viewModel.draft.thresholds.warning = $0 }),
                       in: 0...100) { EmptyView() }
                    .frame(maxWidth: 140)
                Text("\(Int(saturating: viewModel.draft.thresholds.warning))%")
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 36, alignment: .trailing)
            }
            HStack {
                Text(L10n.localizedString("settings_critical"))
                FieldHelpButton(helpKey: "settings_critical_help")
                Spacer()
                Slider(value: Binding(
                    get: { viewModel.draft.thresholds.critical },
                    set: { viewModel.draft.thresholds.critical = $0 }),
                       in: 0...100) { EmptyView() }
                    .frame(maxWidth: 140)
                Text("\(Int(saturating: viewModel.draft.thresholds.critical))%")
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 36, alignment: .trailing)
            }
        } header: {
            Text(L10n.localizedString("settings_thresholds"))
        } footer: {
            Text(L10n.localizedString("settings_thresholds_help"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Notifications

    @ViewBuilder
    private var notificationsSection: some View {
        Section {
            HelpToggle(label: L10n.localizedString("settings_notifications_enabled"),
                       helpKey: "settings_notifications_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.notifications.enabled },
                        set: { viewModel.draft.notifications.enabled = $0 }))
                .disabled(NotificationService.isRuntimeKnownIncompatible)
            HelpToggle(label: L10n.localizedString("settings_discreet"),
                       helpKey: "settings_discreet_help",
                       isOn: Binding(
                        get: { viewModel.draft.notifications.discreet },
                        set: { viewModel.draft.notifications.discreet = $0 }))
                .disabled(NotificationService.isRuntimeKnownIncompatible)
        } header: {
            Text(L10n.localizedString("settings_notifications"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if NotificationService.isRuntimeKnownIncompatible {
                    Label {
                        Text(L10n.localizedString("settings_notifications_unavailable_tahoe"))
                            .font(.caption2)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                Text(L10n.localizedString("settings_notify_at_hint"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Updates

    @ViewBuilder
    private var updatesSection: some View {
        Section {
            HelpToggle(label: L10n.localizedString("settings_updates_enabled"),
                       helpKey: "settings_updates_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.updates.enabled },
                        set: { viewModel.draft.updates.enabled = $0 }))
            HelpToggle(label: L10n.localizedString("settings_updates_prereleases"),
                       helpKey: "settings_updates_prereleases_help",
                       isOn: Binding(
                        get: { viewModel.draft.updates.includePrereleases },
                        set: { viewModel.draft.updates.includePrereleases = $0 }))
            HelpToggle(label: L10n.localizedString("settings_updates_cli_versions"),
                       helpKey: "settings_updates_cli_versions_help",
                       isOn: Binding(
                        get: { viewModel.draft.updates.checkCLIVersions },
                        set: { viewModel.draft.updates.checkCLIVersions = $0 }))
        } header: {
            Text(L10n.localizedString("settings_updates"))
        }
    }

    // MARK: - Security

    @ViewBuilder
    private var securitySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(L10n.localizedString("settings_pin_hosts"))
                        .font(.subheadline)
                    FieldHelpButton(helpKey: "settings_pin_hosts_help")
                }
                TextEditor(text: $pinHostsText)
                    .font(.subheadline.monospaced())
                    .frame(minHeight: 36, maxHeight: 72)
                    .onChange(of: pinHostsText) { new in
                        viewModel.draft.security.pinHosts = parseHostList(new)
                    }
            }
            HelpToggle(label: L10n.localizedString("settings_pin_audit_only"),
                       helpKey: "settings_pin_audit_help",
                       isOn: Binding(
                        get: { viewModel.draft.security.pinAuditOnly },
                        set: { viewModel.draft.security.pinAuditOnly = $0 }))
        } header: {
            HStack(spacing: 4) {
                Text(L10n.localizedString("settings_security"))
                Image(systemName: "shield.lefthalf.filled")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(L10n.localizedString("settings_security_help"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func syncPinHostsText() {
        pinHostsText = viewModel.draft.security.pinHosts.joined(separator: "\n")
    }

    private func parseHostList(_ text: String) -> [String] {
        text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    // MARK: - Vendor headers (Section header pattern)

    /// Per-vendor Section header. Clicking toggles the expansion state we
    /// track locally — the body content reads the same flag to show/hide.
    /// Shows a green checkmark when enabled, a neutral circle when disabled,
    /// and differentiates font weight and foreground style.
    private func vendorHeader(_ name: String, isEnabled: Bool, vendor: VendorId) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isEnabled ? "checkmark.circle.fill" : "circle")
                .font(.subheadline)
                .foregroundStyle(isEnabled ? Color.green : Color.secondary.opacity(0.4))
            VendorBrandIcon(vendorId: vendor, size: 14, isEnabled: isEnabled)
            Text(name)
                .font(.subheadline.weight(isEnabled ? .semibold : .regular))
                .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expandedVendor == name ? 90 : 0))
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.15)) {
                expandedVendor = (expandedVendor == name) ? nil : name
            }
        }
    }

    @ViewBuilder
    private func vendorBody<Content: View>(
        _ name: String,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        // Only THIS vendor's body renders when it's the expanded one. The
        // previous bug checked `expandedVendor != nil` which fired for ALL
        // vendors as soon as any one was opened.
        if expandedVendor == name {
            content()
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    // MARK: - Vendor: Anthropic

    @ViewBuilder
    private var vendorAnthropic: some View {
        vendorBody("Anthropic") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.anthropic.enabled },
                        set: { viewModel.draft.anthropic.enabled = $0 }))
            HelpTextField(label: L10n.localizedString("settings_keychain_account"),
                          helpKey: "settings_keychain_account_help",
                          text: Binding(
                            get: { viewModel.draft.anthropic.keychainAccount ?? "" },
                            set: { viewModel.draft.anthropic.keychainAccount = $0.isEmpty ? nil : $0 }))
            HelpToggle(label: L10n.localizedString("settings_manage_oauth_anthropic"),
                       helpKey: "settings_manage_oauth_help",
                       isOn: Binding(
                        get: { viewModel.draft.anthropic.manageOAuthRefresh },
                        set: { newVal in
                            viewModel.draft.anthropic.manageOAuthRefresh = newVal
                            if newVal { showOAuthConfirmVendor = "anthropic" }
                        }))
        }
    }

    // MARK: - Vendor: OpenAI / Codex

    @ViewBuilder
    private var vendorOpenAI: some View {
        vendorBody("OpenAI / Codex") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.openai.enabled },
                        set: { viewModel.draft.openai.enabled = $0 }))
            HelpTextField(label: L10n.localizedString("settings_codex_auth_path"),
                          helpKey: "settings_codex_auth_path_help",
                          text: Binding(
                            get: { viewModel.draft.openai.codexAuthPath ?? "" },
                            set: { viewModel.draft.openai.codexAuthPath = $0.isEmpty ? nil : $0 }))
            HelpToggle(label: L10n.localizedString("settings_manage_oauth_openai"),
                       helpKey: "settings_manage_oauth_help",
                       isOn: Binding(
                        get: { viewModel.draft.openai.manageOAuthRefresh },
                        set: { newVal in
                            viewModel.draft.openai.manageOAuthRefresh = newVal
                            if newVal { showOAuthConfirmVendor = "openai" }
                        }))
        }
    }

    // MARK: - Vendor: ZAI

    @ViewBuilder
    private var vendorZAI: some View {
        vendorBody("Z.AI") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.zai.enabled },
                        set: { viewModel.draft.zai.enabled = $0 }))
            HelpTextField(label: L10n.localizedString("settings_api_key_env"),
                          helpKey: "settings_api_key_env_help",
                          text: Binding(
                            get: { viewModel.draft.zai.apiKeyEnv },
                            set: { viewModel.draft.zai.apiKeyEnv = $0 }))
            SecureInlineField(label: L10n.localizedString("settings_api_key"),
                              helpKey: "settings_api_key_help",
                              value: Binding(
                                get: { viewModel.draft.zai.apiKey ?? "" },
                                set: { viewModel.draft.zai.apiKey = $0.isEmpty ? nil : $0 }))
            Picker(selection: Binding(
                    get: { viewModel.draft.zai.planTier ?? "" },
                    set: { viewModel.draft.zai.planTier = $0.isEmpty ? nil : $0 })) {
                Text(L10n.localizedString("settings_system_default")).tag("")
                ForEach(["lite", "pro", "max"], id: \.self) { Text($0).tag($0) }
            } label: {
                HStack(spacing: 4) {
                    Text(L10n.localizedString("settings_plan_tier"))
                    FieldHelpButton(helpKey: "settings_plan_tier_help")
                }
            }
            .pickerStyle(.menu)
            .help(L10n.localizedString("settings_plan_tier_help"))
        }
    }

    // MARK: - Vendor: OpenRouter

    @ViewBuilder
    private var vendorOpenRouter: some View {
        vendorBody("OpenRouter") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.openrouter.enabled },
                        set: { viewModel.draft.openrouter.enabled = $0 }))
            HelpTextField(label: L10n.localizedString("settings_api_key_env"),
                          helpKey: "settings_api_key_env_help",
                          text: Binding(
                            get: { viewModel.draft.openrouter.apiKeyEnv },
                            set: { viewModel.draft.openrouter.apiKeyEnv = $0 }))
            SecureInlineField(label: L10n.localizedString("settings_api_key"),
                              helpKey: "settings_api_key_help",
                              value: Binding(
                                get: { viewModel.draft.openrouter.apiKey ?? "" },
                                set: { viewModel.draft.openrouter.apiKey = $0.isEmpty ? nil : $0 }))
        }
    }

    // MARK: - Vendor: Kimi

    @ViewBuilder
    private var vendorKimi: some View {
        vendorBody("Kimi (Moonshot)") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.kimi.enabled },
                        set: { viewModel.draft.kimi.enabled = $0 }))
            HelpTextField(label: L10n.localizedString("settings_api_key_env"),
                          helpKey: "settings_api_key_env_help",
                          text: Binding(
                            get: { viewModel.draft.kimi.apiKeyEnv },
                            set: { viewModel.draft.kimi.apiKeyEnv = $0 }))
            SecureInlineField(label: L10n.localizedString("settings_api_key"),
                              helpKey: "settings_api_key_help",
                              value: Binding(
                                get: { viewModel.draft.kimi.apiKey ?? "" },
                                set: { viewModel.draft.kimi.apiKey = $0.isEmpty ? nil : $0 }))
            Picker(selection: Binding(
                    get: { viewModel.draft.kimi.baseURL },
                    set: { viewModel.draft.kimi.baseURL = $0 })) {
                Text("api.moonshot.ai").tag("https://api.moonshot.ai/v1")
                Text("api.moonshot.cn").tag("https://api.moonshot.cn/v1")
            } label: {
                HStack(spacing: 4) {
                    Text(L10n.localizedString("settings_base_url"))
                    FieldHelpButton(helpKey: "settings_base_url_help")
                }
            }
            .pickerStyle(.menu)
            .help(L10n.localizedString("settings_base_url_help"))
        }
    }

    // MARK: - Vendor: Gemini

    @ViewBuilder
    private var vendorGemini: some View {
        vendorBody("Gemini") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.gemini.enabled },
                        set: { viewModel.draft.gemini.enabled = $0 }))

            HelpTextField(label: L10n.localizedString("settings_gemini_agy_path"),
                          helpKey: "settings_gemini_agy_path_help",
                          text: Binding(
                            get: { viewModel.draft.gemini.agyPath ?? "" },
                            set: { viewModel.draft.gemini.agyPath = $0.isEmpty ? nil : $0 }))

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text(L10n.localizedString("gemini_antigravity_settings_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showGeminiAdvanced.toggle()
                }
            } label: {
                HStack {
                    Text(L10n.localizedString("settings_gemini_advanced"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showGeminiAdvanced ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.localizedString("settings_gemini_advanced_help"))

            if showGeminiAdvanced {
                HelpTextField(label: L10n.localizedString("settings_api_key_env"),
                              helpKey: "settings_api_key_env_help",
                              text: Binding(
                                get: { viewModel.draft.gemini.apiKeyEnv },
                                set: { viewModel.draft.gemini.apiKeyEnv = $0 }))
                SecureInlineField(label: L10n.localizedString("settings_api_key"),
                                  helpKey: "settings_api_key_help",
                                  value: Binding(
                                    get: { viewModel.draft.gemini.apiKey ?? "" },
                                    set: { viewModel.draft.gemini.apiKey = $0.isEmpty ? nil : $0 }))
                Picker(L10n.localizedString("settings_base_url"),
                       selection: Binding(
                        get: { viewModel.draft.gemini.baseURL },
                        set: { viewModel.draft.gemini.baseURL = $0 })) {
                    Text("v1beta").tag("https://generativelanguage.googleapis.com/v1beta")
                    Text("v1").tag("https://generativelanguage.googleapis.com/v1")
                    Text("v1alpha").tag("https://generativelanguage.googleapis.com/v1alpha")
                }
                .pickerStyle(.menu)
                .help(L10n.localizedString("settings_base_url_help"))
            }
        }
    }

    // MARK: - Vendor: DeepSeek

    @ViewBuilder
    private var vendorDeepSeek: some View {
        vendorBody("DeepSeek") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.deepseek.enabled },
                        set: { viewModel.draft.deepseek.enabled = $0 }))
            HelpTextField(label: L10n.localizedString("settings_api_key_env"),
                          helpKey: "settings_api_key_env_help",
                          text: Binding(
                            get: { viewModel.draft.deepseek.apiKeyEnv },
                            set: { viewModel.draft.deepseek.apiKeyEnv = $0 }))
            SecureInlineField(label: L10n.localizedString("settings_api_key"),
                              helpKey: "settings_api_key_help",
                              value: Binding(
                                get: { viewModel.draft.deepseek.apiKey ?? "" },
                                set: { viewModel.draft.deepseek.apiKey = $0.isEmpty ? nil : $0 }))
            Picker(L10n.localizedString("settings_base_url"),
                   selection: Binding(
                    get: { viewModel.draft.deepseek.baseURL },
                    set: { viewModel.draft.deepseek.baseURL = $0 })) {
                Text("api.deepseek.com").tag("https://api.deepseek.com")
            }
            .pickerStyle(.menu)
            .help(L10n.localizedString("settings_base_url_help"))
        }
    }

    // MARK: - Vendor: TypeSafe (Jev)

    @ViewBuilder
    private var vendorTypeSafe: some View {
        vendorBody("Jev (TypeSafe)") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.typesafe.enabled },
                        set: { viewModel.draft.typesafe.enabled = $0 }))
            HelpTextField(label: L10n.localizedString("settings_api_key_env"),
                          helpKey: "settings_api_key_env_help",
                          text: Binding(
                            get: { viewModel.draft.typesafe.apiKeyEnv },
                            set: { viewModel.draft.typesafe.apiKeyEnv = $0 }))
            SecureInlineField(label: L10n.localizedString("settings_api_key"),
                              helpKey: "settings_api_key_help",
                              value: Binding(
                                get: { viewModel.draft.typesafe.apiKey ?? "" },
                                set: { viewModel.draft.typesafe.apiKey = $0.isEmpty ? nil : $0 }))
            Picker(L10n.localizedString("settings_base_url"),
                   selection: Binding(
                    get: { viewModel.draft.typesafe.baseURL },
                    set: { viewModel.draft.typesafe.baseURL = $0 })) {
                Text("api.typesafe.ai").tag(TypeSafeConfig.defaultBaseURL)
            }
            .pickerStyle(.menu)
            .help(L10n.localizedString("settings_base_url_help"))
            TypeSafeConsoleSettingsRow()
        }
    }

    // MARK: - Vendor: Meta (Muse)

    @ViewBuilder
    private var vendorMeta: some View {
        vendorBody("Muse (Meta)") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.meta.enabled },
                        set: { viewModel.draft.meta.enabled = $0 }))
            // Detection state (SDD-meta-muse §11): login three-way plus
            // session-log presence. No secret reaches this view.
            LabeledContent(L10n.localizedString("settings_meta_login")) {
                Text(L10n.localizedString(metaDetectionKey))
                    .foregroundStyle(.secondary)
            }
            LabeledContent(L10n.localizedString("settings_meta_sessions")) {
                Text(L10n.localizedString(metaSessionsPresent
                    ? "settings_meta_sessions_found" : "settings_meta_sessions_missing"))
                    .foregroundStyle(.secondary)
            }
            .onAppear { refreshMetaDetection() }
            .onChange(of: viewModel.draft.meta.authPath) { _ in refreshMetaDetection() }
            .onChange(of: viewModel.draft.meta.sessionsDir) { _ in refreshMetaDetection() }
            HelpTextField(label: L10n.localizedString("settings_meta_sessions_dir"),
                          helpKey: "settings_meta_sessions_dir_help",
                          text: Binding(
                            get: { viewModel.draft.meta.sessionsDir ?? "" },
                            set: { viewModel.draft.meta.sessionsDir = $0.isEmpty ? nil : $0 }))
            HelpTextField(label: L10n.localizedString("settings_meta_auth_path"),
                          helpKey: "settings_meta_auth_path_help",
                          text: Binding(
                            get: { viewModel.draft.meta.authPath ?? "" },
                            set: { viewModel.draft.meta.authPath = $0.isEmpty ? nil : $0 }))
        }
    }

    private var metaDetectionKey: String {
        switch metaDetection {
        case .detected: return "settings_meta_login_detected"
        case .keychainBlocked: return "settings_meta_login_blocked"
        case .unavailable: return "settings_meta_login_unavailable"
        case .missing: return "settings_meta_login_missing"
        }
    }

    /// Debounced and off-main: detection does a file read plus a Keychain
    /// query, and the path fields retrigger it per keystroke.
    private func refreshMetaDetection() {
        metaDetectionTask?.cancel()
        let config = viewModel.draft.meta
        metaDetectionTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            let detected = try? await OffPool.run {
                MetaCredentialReader(config: config).detection()
            }
            let dir = AppEnvironment.museSessionsDir(for: config)
                ?? Paths.museSessionsDir()
            var isDir: ObjCBool = false
            let present = FileManager.default
                .fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue
            if let detected { metaDetection = detected }
            metaSessionsPresent = present
        }
    }

    // MARK: - Vendor: xAI
 
    @ViewBuilder
    private var vendorXAI: some View {
        vendorBody("xAI (Grok)") {
            HelpToggle(label: L10n.localizedString("settings_enabled"),
                       helpKey: "settings_enabled_help",
                       isOn: Binding(
                        get: { viewModel.draft.xai.enabled },
                        set: { viewModel.draft.xai.enabled = $0 }))

            // Disclaimer banner
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text(L10n.localizedString("settings_grok_cli_disclaimer"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            HelpTextField(label: L10n.localizedString("settings_grok_auth_path"),
                          helpKey: "settings_grok_auth_path_help",
                          text: Binding(
                            get: { viewModel.draft.xai.grokAuthPath ?? "" },
                            set: { viewModel.draft.xai.grokAuthPath = $0.isEmpty ? nil : $0 }))

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showXAIAdvanced.toggle()
                }
            } label: {
                HStack {
                    Text(L10n.localizedString("settings_xai_advanced"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showXAIAdvanced ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.localizedString("settings_xai_advanced_help"))

            if showXAIAdvanced {
                HelpTextField(label: L10n.localizedString("settings_xai_management_key_env"),
                              helpKey: "settings_xai_management_key_env_help",
                              text: Binding(
                                get: { viewModel.draft.xai.apiKeyEnv },
                                set: { viewModel.draft.xai.apiKeyEnv = $0 }))
                SecureInlineField(label: L10n.localizedString("settings_xai_management_key"),
                                  helpKey: "settings_xai_management_key_help",
                                  value: Binding(
                                    get: { viewModel.draft.xai.apiKey ?? "" },
                                    set: { viewModel.draft.xai.apiKey = $0.isEmpty ? nil : $0 }))
                HelpTextField(label: L10n.localizedString("settings_team_id"),
                              helpKey: "settings_team_id_help",
                              text: Binding(
                                get: { viewModel.draft.xai.teamId },
                                set: { viewModel.draft.xai.teamId = $0 }))
                Picker(L10n.localizedString("settings_base_url"),
                       selection: Binding(
                        get: { viewModel.draft.xai.baseURL },
                        set: { viewModel.draft.xai.baseURL = $0 })) {
                    Text("management-api.x.ai").tag("https://management-api.x.ai")
                }
                .pickerStyle(.menu)
                .help(L10n.localizedString("settings_base_url_help"))
            }
        }
    }
}

/// A SecureField with a show/hide toggle. Sits on one row with the label to
/// keep the Settings UI dense (vendor sections stack 3-4 of these).
struct SecureInlineField: View {
    let label: String
    var helpKey: String? = nil
    @Binding var value: String
    @State private var visible = false

    var body: some View {
        HStack {
            Text(label)
            if let helpKey {
                FieldHelpButton(helpKey: helpKey)
            }
            Spacer()
            Group {
                if visible {
                    TextField(label, text: $value)
                } else {
                    SecureField(label, text: $value)
                }
            }
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 200)
            .font(.subheadline.monospaced())
            Button {
                visible.toggle()
            } label: {
                Image(systemName: visible ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .help(L10n.localizedString(visible ? "settings_hide" : "settings_show"))
        }
    }
}

/// Environment plumbing for the field-help banner (see `HelpBanner` below).
/// `FieldHelpButton` instances are scattered across many leaf views with no
/// direct line to `SettingsView`'s state, so the "which help key is open"
/// binding is threaded via environment instead of a constructor param —
/// avoids touching every one of the ~10 call sites.
private struct ActiveHelpKeyEnvironmentKey: EnvironmentKey {
    static let defaultValue: Binding<String?> = .constant(nil)
}

extension EnvironmentValues {
    fileprivate var activeHelpKey: Binding<String?> {
        get { self[ActiveHelpKeyEnvironmentKey.self] }
        set { self[ActiveHelpKeyEnvironmentKey.self] = newValue }
    }
}

/// Small "?" affordance placed next to a field label. Click toggles a
/// banner (see `HelpBanner`) anchored to the bottom of `SettingsView`;
/// hovering also surfaces the text as a native macOS tooltip via `.help`.
///
/// Deliberately NOT a real `.popover()`: `SettingsView` itself is a fake
/// "window" rendered in-place inside the menu bar's single real `NSPopover`
/// (see the comment on `SettingsView`). Attaching a second, real NSPopover
/// to a button inside that already-popover-hosted view breaks AppKit's
/// content-size calculation — the popover renders to the full screen
/// height instead of hugging its content. A `.fixedSize()` on the popover
/// content does not fix this; the nesting itself is the problem.
struct FieldHelpButton: View {
    let helpKey: String
    @Environment(\.activeHelpKey) private var activeHelpKey

    var body: some View {
        Button {
            activeHelpKey.wrappedValue = (activeHelpKey.wrappedValue == helpKey) ? nil : helpKey
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help(L10n.localizedString(helpKey))
    }
}

/// The floating help card shown by `FieldHelpButton`. Rendered as an
/// overlay on `SettingsView`'s root frame (outside the `Form`/`ScrollView`),
/// so it's never clipped by scroll bounds and always stays within the
/// fixed 420×540 panel.
private struct HelpBanner: View {
    let helpKey: String
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(L10n.localizedString(helpKey))
                .font(.caption)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.localizedString("settings_field_help_close"))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Deliberately a solid, lighter color — not `.regularMaterial` — so
        // the banner stands out from the settings panel behind it, which
        // uses that same material as its own background (see `body` above).
        .background(Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.separator)
        )
        .shadow(radius: 8, y: 2)
    }
}

/// A toggle row that pairs the control with an optional "?" help affordance.
/// Equivalent to SwiftUI's `Toggle(label, isOn:)` but adds the help button
/// right after the label text, preserving the Form's automatic alignment.
struct HelpToggle: View {
    let label: String
    var helpKey: String? = nil
    let isOn: Binding<Bool>

    var body: some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 4) {
                Text(label)
                if let helpKey {
                    FieldHelpButton(helpKey: helpKey)
                }
            }
        }
    }
}

/// A bordered TextField row paired with a label and an optional "?" help
/// affordance. The bordered style is what makes the input *look* like an
/// input — plain `TextField` inside `.formStyle(.grouped)` renders borderless
/// and is indistinguishable from static text (the bug being fixed here).
struct HelpTextField: View {
    let label: String
    var helpKey: String? = nil
    let text: Binding<String>

    var body: some View {
        HStack {
            Text(label)
            if let helpKey {
                FieldHelpButton(helpKey: helpKey)
            }
            Spacer()
            TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)
                .font(.subheadline.monospaced())
        }
    }
}

/// Console sign-in state for TypeSafe. Applies immediately (no Save): the
/// login writes its own encrypted slot and the card refreshes.
private struct TypeSafeConsoleSettingsRow: View {
    @ObservedObject private var login = TypeSafeLoginController.shared

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = L10n.effectiveLocale
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        LabeledContent(L10n.localizedString("settings_typesafe_console")) {
            HStack(spacing: 8) {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if login.session == nil {
                    Button(L10n.localizedString("typesafe_console_sign_in")) { login.signIn() }
                        .disabled(login.isSigningIn)
                } else {
                    Button(L10n.localizedString("settings_typesafe_console_sign_out")) { login.signOut() }
                        .help(L10n.localizedString("settings_typesafe_console_sign_out_help"))
                }
            }
        }
    }

    private var status: String {
        guard let session = login.session else {
            return L10n.localizedString("settings_typesafe_console_not_connected")
        }
        if session.isExpired(now: .now) { return L10n.localizedString("typesafe_console_expired") }
        guard let expiresAt = session.expiresAt else {
            return L10n.localizedString("settings_typesafe_console_connected")
        }
        return L10n.localizedString("settings_typesafe_console_connected_fmt",
                                    Self.dateFormatter.string(from: expiresAt))
    }
}
