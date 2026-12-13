import SwiftUI
import AppKit
import AiTaskbarCore
import AiTaskbarProviders

@main
struct AiTaskbarApp: App {
    @StateObject private var store: UsageStore
    @StateObject private var statusStore: ServiceStatusStore
    @StateObject private var scheduler: RefreshScheduler
    @StateObject private var loginItem = LoginItemService()
    @StateObject private var cost: CostEstimator
    @StateObject private var updates: UpdateChecker
    @StateObject private var cliVersions: CLIVersionStore
    @StateObject private var configWatcher: ConfigWatcher
    @StateObject private var claudeAccountWatcher: ClaudeAccountWatcher
    @StateObject private var settingsViewModel: SettingsViewModel
    @StateObject private var analyticsStore: AnalyticsStore
    private let env: AppEnvironment

    init() {
        let env = AppEnvironment.live()
        let updates = UpdateChecker(config: env.config.updates, http: env.http)
        _updates = StateObject(wrappedValue: updates)
        let cliVersions = CLIVersionStore(config: env.config.updates, http: env.http)
        cliVersions.startPeriodicChecks()
        _cliVersions = StateObject(wrappedValue: cliVersions)
        let watcherPath = (try? Paths.configFile())
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("ai-taskbar-config.toml")
        let configWatcher = ConfigWatcher(path: watcherPath)
        _configWatcher = StateObject(wrappedValue: configWatcher)
        let launchConfig = env.config
        _claudeAccountWatcher = StateObject(wrappedValue: ClaudeAccountWatcher(
            launchAccounts: env.claudeAccounts,
            discover: { AppEnvironment.discoverClaudeAccounts(launchConfig, log: false) }))
        // Wire ConfigLoader's post-save hook so the ConfigWatcher doesn't
        // surface a "Config changed — relaunch" banner for writes the
        // Settings UI itself just made (it surfaces the banner via
        // SettingsViewModel.didSaveSuccessfully instead).
        //
        // `onAfterSave` is `@Sendable () -> Void` (called from inside
        // ConfigLoader which is a Sendable struct). In practice the call
        // always lands on MainActor because the SettingsViewModel.save()
        // path that triggers it is @MainActor — `assumeIsolated` asserts
        // that invariant and lets us reach the @MainActor method.
        env.configLoader.onAfterSave = { [weak configWatcher] in
            MainActor.assumeIsolated {
                configWatcher?.adoptCurrentAsBaseline()
            }
        }
        // Apply language override from config BEFORE any view reads strings,
        // so the very first render uses the right locale.
        L10n.languageOverride = env.config.ui.language
        let notifications = NotificationService(config: env.config.notifications)
        let vendors = env.makeProviders().map {
            VendorViewModel(provider: $0, notifications: notifications)
        }
        let store = UsageStore(
            vendors: vendors,
            primary: env.config.ui.primary,
            thresholds: env.config.thresholds,
            refreshIntervalSeconds: env.config.ui.refreshIntervalSeconds
        )
        TypeSafeLoginController.shared.configure(
            configLoader: env.configLoader, store: env.typeSafeSession,
            onChange: { [weak store] in store?.refresh(vendor: .typesafe) })
        let enabledStatusIds = VendorOrder.ordered(
            entries: env.enabledVendorIds().map { ($0, false) },
            preferred: VendorOrder.load()
        )
        let statusStore = ServiceStatusStore(
            vendorIds: enabledStatusIds,
            providers: env.makeStatusProviders(for: enabledStatusIds)
        )
        let costEstimator = CostEstimator(
            museSessionsDir: AppEnvironment.museSessionsDir(for: env.config.meta),
            museEnabled: env.config.meta.enabled,
            geminiEnabled: env.config.gemini.enabled,
            // Any non-default account: with `~/.claude` logged out and one
            // extra left, the single card is that extra's and must scan its
            // folder, not `~/.claude/projects`.
            claudeRoots: env.claudeAccounts.contains(where: { !$0.isDefault })
                ? env.claudeAccounts.map { .init(key: $0.instanceKey.storageKey, projectsDir: $0.projectsDir) }
                : [])
        costEstimator.refresh()
        _cost = StateObject(wrappedValue: costEstimator)
        let scheduler = RefreshScheduler(store: store,
                                         statusStore: statusStore,
                                         costEstimator: costEstimator,
                                         updates: updates,
                                         interval: env.config.ui.refreshIntervalSeconds)
        // Kick off the refresh + compact loops from launch so usage starts
        // accumulating without requiring the user to open the popover first.
        scheduler.start()
        let analyticsStore = AnalyticsStore(usageStore: store, costEstimator: costEstimator)
        _analyticsStore = StateObject(wrappedValue: analyticsStore)
        _settingsViewModel = StateObject(wrappedValue: SettingsViewModel(
            config: env.config, configLoader: env.configLoader))
        self.env = env
        _store = StateObject(wrappedValue: store)
        _statusStore = StateObject(wrappedValue: statusStore)
        _scheduler = StateObject(wrappedValue: scheduler)
        PinnedStatusItemManager.shared.configure(store: store)
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(
                onQuit: { NSApplication.shared.terminate(nil) },
                cliVersions: cliVersions
            )
            .environmentObject(store)
            .environmentObject(statusStore)
            .environmentObject(loginItem)
            .environmentObject(cost)
            .environmentObject(analyticsStore)
            .environmentObject(updates)
            .environmentObject(configWatcher)
            .environmentObject(claudeAccountWatcher)
            .environmentObject(settingsViewModel)
            .frame(width: 420, height: 540)
        } label: {
            MenuBarLabelView(store: store, mode: env.config.ui.menuBarMode)
        }
        .menuBarExtraStyle(.window)
    }
}
