import Foundation
import TOMLKit

/// One atomic edit to a field in `config.toml`. `ConfigLoader.applyChanges`
/// accepts a batch of these and applies them via `TOMLEditor` (comment-
/// preserving surgical edit). The `secret` case envelopes the value with
/// `SecretBox.encrypt` before it hits disk.
public enum ConfigChange: Sendable, Equatable {
    case double(section: String, key: String, value: Double)
    case bool(section: String, key: String, value: Bool)
    /// String value. Nil writes `""` (semantically equivalent to "cleared"
    /// for all Optional<String> fields in the AppConfig schema).
    case string(section: String, key: String, value: String?)
    case stringArray(section: String, key: String, value: [String])
    /// Numeric array written as unquoted TOML numbers (`[80, 95]`), not
    /// strings — required for `flexibleDoubleArray` round-trip (BUG-ART-001).
    case doubleArray(section: String, key: String, value: [Double])
    /// Plaintext secret. Nil clears the slot. Non-nil is auto-encrypted
    /// before write.
    case secret(section: String, key: String, plaintext: String?)

    public var section: String {
        switch self {
        case .double(let s, _, _),
             .bool(let s, _, _),
             .string(let s, _, _),
             .stringArray(let s, _, _),
             .doubleArray(let s, _, _),
             .secret(let s, _, _):
            return s
        }
    }

    public var key: String {
        switch self {
        case .double(_, let k, _),
             .bool(_, let k, _),
             .string(_, let k, _),
             .stringArray(_, let k, _),
             .doubleArray(_, let k, _),
             .secret(_, let k, _):
            return k
        }
    }
}

public struct ConfigLoader: Sendable {
    public let path: URL

    /// Hook invoked AFTER a successful write (save/applyChanges) but BEFORE
    /// control returns to the caller. The Settings UI uses this to call
    /// `ConfigWatcher.adoptCurrentAsBaseline()` so the user doesn't see the
    /// yellow "Config changed — relaunch" banner for an edit they just made
    /// through the app itself. Defaults to no-op.
    public var onAfterSave: @Sendable () -> Void = {}

    /// Hardware UUID the `enc:v2:` secrets are bound to. Internal, not
    /// public: tests inject it (via `@testable`) to play "this Mac" and
    /// "another Mac" (see `SecretBox`); app code cannot swap it.
    var machineID: String? = MachineIdentity.current

    /// Use when you have an explicit path (tests, fallback). Statically
    /// non-throwing — separating from the default-path init avoids the
    /// previous `try!` smell in `AppEnvironment.live()`'s fallback branch.
    public init(path: URL) {
        self.path = path
    }

    /// Default location: `~/Library/Application Support/ai-taskbar/config.toml`.
    /// Can throw if the Application Support dir can't be created.
    public init() throws {
        self.path = try Paths.configFile()
    }

    public func load() throws -> AppConfig {
        if !FileManager.default.fileExists(atPath: path.path) {
            return AppConfig()
        }
        // Retroactively tighten perms on files created before we started
        // chmod'ing — best-effort, doesn't fail load if it can't.
        try? FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o600)],
            ofItemAtPath: path.path
        )
        let raw: String
        do {
            raw = try String(contentsOf: path, encoding: .utf8)
        } catch {
            throw AppError.io("read config.toml: \(error)")
        }
        var config: AppConfig
        do {
            let decoder = TOMLDecoder()
            config = try decoder.decode(AppConfig.self, from: raw)
        } catch {
            throw AppError.toml("parse \(path.path): \(error)")
        }
        // Transparently decrypt `enc:v2:` / `enc:v1:` secrets. Plaintext
        // values pass through unchanged (upgraded by `upgradeSecretsIfNeeded`).
        Self.decryptSecrets(in: &config, machineID: machineID)
        return config
    }

    /// The decoded file with every secret exactly as stored (no decryption).
    private func loadStored() throws -> AppConfig? {
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let raw: String
        do {
            raw = try String(contentsOf: path, encoding: .utf8)
        } catch {
            throw AppError.io("read config.toml: \(error)")
        }
        do {
            return try TOMLDecoder().decode(AppConfig.self, from: raw)
        } catch {
            throw AppError.toml("parse \(path.path): \(error)")
        }
    }

    /// Rewrites every inline secret still stored as plaintext or legacy
    /// `enc:v1:` in the current format (`enc:v2:`, bound to `machineID`).
    ///
    /// **No backup file is written**: a copy of the original would add one
    /// more long-lived copy of the plaintext / v1 values (and carry it into
    /// Time Machine). The upgrade cannot purge copies that already exist —
    /// earlier Time Machine backups, APFS snapshots, freed disk blocks — it
    /// only avoids making a new one. Safety comes from the original
    /// bytes held in memory instead: after the rewrite the file is re-loaded,
    /// and unless it decodes to the very same configuration the original is
    /// written back and the call throws.
    ///
    /// Already-`enc:v2:` values — including another Mac's, which `load()`
    /// treats as absent so the card asks again — are not touched. A legacy
    /// value that does not decrypt (tampered `enc:v1:`) is skipped and left
    /// on disk; `load()` logs and clears it in memory. Returns how many
    /// secrets were rewritten; 0 means the file was not touched.
    @discardableResult
    public func upgradeSecretsIfNeeded() throws -> Int {
        guard machineID != nil, let stored = try loadStored() else { return 0 }
        var changes: [ConfigChange] = []
        for field in Self.secretFields {
            guard let value = stored[keyPath: field.path], !value.isEmpty,
                  !SecretBox.isCurrentFormat(value, machineID: machineID) else { continue }
            let plaintext: String
            if SecretBox.isEncrypted(value) {
                let decrypted: String?
                do {
                    decrypted = try SecretBox.decryptIfPresent(value, field: field.id, machineID: machineID)
                } catch {
                    // The error carries only the CryptoKit / format reason, never the value.
                    AppLog.config.warning(
                        "\(field.id, privacy: .public) legacy value undecryptable — left as is: \(String(describing: error), privacy: .public)")
                    continue
                }
                guard let decrypted else {
                    AppLog.config.warning("\(field.id, privacy: .public) legacy value is not UTF-8 — left as is")
                    continue
                }
                plaintext = decrypted
            } else {
                plaintext = value
            }
            changes.append(.secret(section: field.section, key: field.key, plaintext: plaintext))
        }
        guard !changes.isEmpty else { return 0 }

        let original: Data
        do {
            original = try Data(contentsOf: path)
        } catch {
            throw AppError.io("read config.toml for secret upgrade: \(error)")
        }
        let expected = try load()
        try applyChanges(changes)
        let reloaded: AppConfig
        do {
            reloaded = try load()
        } catch {
            try rollBack(to: original)
            throw error
        }
        guard reloaded == expected else {
            try rollBack(to: original)
            throw AppError.other("secret upgrade changed the decoded config — original restored")
        }
        return changes.count
    }

    private func rollBack(to original: Data) throws {
        try AtomicFileWrite.write(original, to: path, permissions: 0o600)
        onAfterSave()
    }

    /// Copies the current `config.toml` to `config.toml.bak-<yyyyMMdd-HHmmss>`
    /// next to it, user-only (0600) at write time, before a destructive
    /// rewrite such as "Restore defaults". Returns nil when there is no file
    /// yet. The copy keeps every inline secret exactly as stored.
    @discardableResult
    public func backupCurrentFile(now: Date = Date()) throws -> URL? {
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: path)
        } catch {
            throw AppError.io("read config.toml for backup: \(error)")
        }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let backup = path.deletingLastPathComponent()
            .appendingPathComponent(path.lastPathComponent + ".bak-" + stamp.string(from: now))
        try AtomicFileWrite.write(data, to: backup, permissions: 0o600)
        return backup
    }

    public func save(_ config: AppConfig) throws {
        do {
            // Re-encrypt any plaintext api_key fields before TOML encode so
            // load()→save() cannot strip encryption (ARCH-ATL-002 / CQ-FOR-003).
            var toWrite = config
            try Self.encryptSecretsForDisk(in: &toWrite, machineID: machineID)
            let encoder = TOMLEncoder()
            let s = try encoder.encode(toWrite)
            // config.toml may contain inline `api_key = "..."` — lock it down
            // to user-only at write time.
            try AtomicFileWrite.write(Data(s.utf8), to: path, permissions: 0o600)
            onAfterSave()
        } catch let app as AppError {
            throw app
        } catch {
            throw AppError.toml("encode config.toml: \(error)")
        }
    }

    /// Every inline secret in the schema: its TOML location and its field.
    /// The one list `save`, `load` and `upgradeSecretsIfNeeded` walk — a new
    /// secret field added here is sealed, unsealed and upgraded everywhere.
    struct SecretField: Sendable {
        let section: String
        let key: String
        let path: WritableKeyPath<AppConfig, String?> & Sendable
        /// `"section.key"` — what a v2 value is bound to (`SecretBox`).
        var id: String { Self.id(section: section, key: key) }
        /// The one place the binding id is spelled. `applyChanges` uses it
        /// too: a write and a load that disagreed on it would seal values
        /// that never open again.
        static func id(section: String, key: String) -> String { "\(section).\(key)" }
    }

    static let secretFields: [SecretField] = [
        SecretField(section: "zai", key: "api_key", path: \.zai.apiKey),
        SecretField(section: "openrouter", key: "api_key", path: \.openrouter.apiKey),
        SecretField(section: "kimi", key: "api_key", path: \.kimi.apiKey),
        SecretField(section: "gemini", key: "api_key", path: \.gemini.apiKey),
        SecretField(section: "deepseek", key: "api_key", path: \.deepseek.apiKey),
        SecretField(section: "xai", key: "api_key", path: \.xai.apiKey),
        SecretField(section: "typesafe", key: "api_key", path: \.typesafe.apiKey),
        SecretField(section: "typesafe", key: "console_session", path: \.typesafe.consoleSession),
    ]

    /// Encrypts non-empty secret fields that are not already encrypted.
    private static func encryptSecretsForDisk(in config: inout AppConfig, machineID: String?) throws {
        for field in secretFields {
            guard let plain = config[keyPath: field.path], !plain.isEmpty,
                  !SecretBox.isEncrypted(plain) else { continue }
            config[keyPath: field.path] = try SecretBox.encrypt(plain, field: field.id, machineID: machineID)
        }
    }

    /// Surgical write path: applies a batch of changes to the existing file
    /// via `TOMLEditor.setValue`, preserving every comment, blank line, and
    /// unknown key. Used by the Settings UI so hand-written annotations in
    /// `config.toml` survive an edit done through the app. If the file
    /// doesn't exist yet, bootstraps it from the default-snippet table.
    ///
    /// `secret` changes are auto-encrypted via `SecretBox` (so the on-disk
    /// value is `enc:v2:...`, not plaintext). Other types are written as
    /// plain TOML literals.
    public func applyChanges(_ changes: [ConfigChange]) throws {
        var content: String
        if FileManager.default.fileExists(atPath: path.path) {
            do {
                content = try String(contentsOf: path, encoding: .utf8)
            } catch {
                throw AppError.io("read config.toml for edit: \(error)")
            }
        } else {
            // First-write bootstrap: start from defaults so the file has the
            // full schema (preserving comments in the snippet table).
            content = Self.defaultSnippets.map { $0.snippet }.joined()
        }

        for change in changes {
            let encoded: TOMLEditor.EncodedValue
            switch change {
            case .double(_, _, let v):       encoded = .double(v)
            case .bool(_, _, let v):         encoded = .bool(v)
            case .string(_, _, let v?):
                // Empty string clears the slot — write as "" so the decoder's
                // `decodeIfPresent` reads it as missing. (TOML `""` decodes
                // as a valid empty String, which the config loader treats
                // equivalently to nil for the api_key_env-shaped fields.)
                encoded = .string(v)
            case .string(_, _, nil):
                // Removing a key entirely is harder (line deletion) — for the
                // Settings UI v1 we write the empty literal, which has the
                // same semantic effect for every Optional<String> in the schema.
                encoded = .string("")
            case .stringArray(_, _, let v):  encoded = .stringArray(v)
            case .doubleArray(_, _, let v):  encoded = .doubleArray(v)
            case .secret(let section, let key, let plaintext?):
                let enc = try SecretBox.encrypt(plaintext, field: SecretField.id(section: section, key: key),
                                             machineID: machineID)
                encoded = .encrypted(enc)
            case .secret(_, _, nil):
                // Clear secret = empty string slot.
                encoded = .string("")
            }
            do {
                content = try TOMLEditor.setValue(
                    in: content, section: change.section, key: change.key, value: encoded)
            } catch {
                throw AppError.toml("applyChanges [\(change.section).\(change.key)]: \(error)")
            }
        }

        try AtomicFileWrite.write(Data(content.utf8), to: path, permissions: 0o600)
        onAfterSave()
    }

    /// Replaces every encrypted secret with its plaintext. Plaintext values
    /// pass through unchanged. A value that cannot be decrypted — tampered,
    /// or an `enc:v2:` sealed on another Mac or for another field — is logged
    /// and cleared rather than failing the whole load, so the card asks for
    /// that key again.
    private static func decryptSecrets(in config: inout AppConfig, machineID: String?) {
        for field in secretFields {
            guard let enc = config[keyPath: field.path], SecretBox.isEncrypted(enc) else { continue }
            do {
                if let pt = try SecretBox.decryptIfPresent(enc, field: field.id, machineID: machineID) {
                    config[keyPath: field.path] = pt
                } else {
                    AppLog.config.warning("\(field.id, privacy: .public) decrypted to non-UTF-8 — clearing")
                    config[keyPath: field.path] = nil
                }
            } catch {
                // The error carries only the CryptoKit / format reason, never the value.
                AppLog.config.warning(
                    "\(field.id, privacy: .public) encrypted but undecryptable (another Mac, another field or tampered) — clearing: \(String(describing: error), privacy: .public)")
                config[keyPath: field.path] = nil
            }
        }
    }

    /// Idempotently appends any vendor section that's missing from the user's
    /// config file. Preserves all existing content (including comments) — we
    /// only add what isn't already there, never rewrite what is.
    /// Returns the list of section headers that were appended, if any.
    @discardableResult
    public func ensureAllVendorSections() throws -> [String] {
        guard FileManager.default.fileExists(atPath: path.path) else { return [] }
        // A file that exists but cannot be read (permissions, encoding) must
        // throw: treating it as "" would append every default section to
        // nothing and atomically replace the user's config (BUG-MAE-008).
        let existing: String
        do {
            existing = try String(contentsOf: path, encoding: .utf8)
        } catch {
            throw AppError.io("read config.toml for top-up: \(error)")
        }
        var appended: [String] = []
        var addition = ""

        // Match real section headers only (line-anchored), not comments or
        // string values that happen to contain "[anthropic]" (BUG-ART-008).
        let presentHeaders = Set(
            existing.split(whereSeparator: \.isNewline)
                .compactMap { TOMLEditor.parseSectionHeader(String($0)).map { "[\($0)]" } }
        )
        for (header, snippet) in Self.defaultSnippets {
            if !presentHeaders.contains(header) {
                addition += snippet
                appended.append(header)
            }
        }
        guard !addition.isEmpty else { return [] }

        let separator = existing.hasSuffix("\n") ? "\n" : "\n\n"
        let updated = existing + separator + addition
        try AtomicFileWrite.write(Data(updated.utf8), to: path, permissions: 0o600)
        return appended
    }

    /// Default TOML snippet appended for each vendor when missing. Keep in
    /// sync with `config.example.toml` so users see the same content either
    /// way.
    private static let defaultSnippets: [(header: String, snippet: String)] = [
        ("[ui]", """

        [ui]
        # primary = "anthropic"             # which tab opens first
        # menu_bar_mode = "icon_and_percent"  # icon | icon_and_percent | rotating
        # refresh_interval_seconds = 300    # default 300 (5m). Floor 15. Common: 60, 150, 300, 600.
        # language = "pt-BR"                # force UI language (en | pt-BR | es). Default: system locale.

        """),
        ("[thresholds]", """

        [thresholds]
        warning  = 70
        critical = 90

        """),
        ("[notifications]", """

        [notifications]
        enabled   = true
        notify_at = [90, 100]
        # discreet = true   # hides vendor name from notification title (lock-screen friendly)

        """),
        ("[security]", """

        [security]
        # TLS pinning (SPKI hash, Trust-On-First-Use). Empty list = no pinning.
        # pin_hosts = ["api.anthropic.com", "chatgpt.com", "openrouter.ai", "api.z.ai", "api.moonshot.ai", "api.deepseek.com", "management-api.x.ai", "api.typesafe.ai"]
        # pin_audit_only = false

        """),
        ("[updates]", """

        [updates]
        # Default points at the upstream repo. Override if you forked.
        # enabled = true
        # owner_repo = "justoeu/ai-taskbar"
        # include_prereleases = false
        # check_cli_versions = true   # ask npm/GitHub/Meta for the CLIs' newest version (every 6 h)

        """),
        ("[anthropic]", """

        [anthropic]
        enabled = true
        # config_dirs = ["/Volumes/work/.claude"]   # extra accounts outside ~; ~/.claude-* are found automatically
        # keychain_account = "your.short.username"   # pin if you have multiple Claude entries
        # manage_oauth_refresh = false   # default false: read-only, let Claude Code own token renewal.
        #                                 # Set true ONLY if you run the app without the Claude Code CLI;
        #                                 # true rotates the shared token and can log out other CLI sessions.

        """),
        ("[openai]", """

        [openai]
        enabled = true
        # manage_oauth_refresh = false   # default false: read-only, let the Codex CLI own token renewal.
        #                                 # Set true ONLY if you run the app without the Codex CLI;
        #                                 # true rotates the shared token and can log out other CLI sessions.

        """),
        ("[openrouter]", """

        [openrouter]
        enabled     = true
        api_key_env = "OPENROUTER_API_KEY"
        # api_key   = "sk-or-v1-..."

        """),
        ("[zai]", """

        [zai]
        enabled     = true
        api_key_env = "ZAI_API_KEY"
        # api_key   = "..."

        """),
        ("[kimi]", """

        [kimi]
        enabled     = true
        api_key_env = "MOONSHOT_API_KEY"
        # api_key   = "sk-..."
        # base_url  = "https://api.moonshot.ai/v1"   # use https://api.moonshot.cn/v1 for China region

        """),
        ("[gemini]", """

        [gemini]
        enabled     = true
        api_key_env = "GEMINI_API_KEY"
        # api_key   = "AIza..."
        # base_url  = "https://generativelanguage.googleapis.com/v1beta"

        """),
        ("[deepseek]", """

        [deepseek]
        enabled     = true
        api_key_env = "DEEPSEEK_API_KEY"
        # api_key   = "sk-..."
        # base_url  = "https://api.deepseek.com"

        """),
        ("[xai]", """

        [xai]
        enabled     = true
        api_key_env = "XAI_MANAGEMENT_KEY"
        # api_key   = "xai-..."          # management key (NOT the inference key)
        # team_id   = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
        # base_url  = "https://management-api.x.ai"

        """),
        ("[typesafe]", """

        [typesafe]
        # TypeSafe AI (Jev). Off until you save a key in Settings.
        enabled     = false
        api_key_env = "TYPESAFE_API_KEY"
        # api_key   = "..."               # stored encrypted
        # base_url  = "https://api.typesafe.ai"

        """),
        ("[meta]", """

        [meta]
        # Meta Muse. Off until enabled in Settings. Quota comes from the Muse
        # CLI login (run `muse login`) — API keys cannot read subscription quota.
        enabled = false
        # sessions_dir = "~/.local/share/muse/sessions"  # overrides MUSE_SESSIONS_DIR
        # auth_path = "~/.config/muse/auth.json"          # overrides MUSE_AUTH_PATH

        """),
    ]
}
