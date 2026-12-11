import Foundation

/// A command-line client the app already integrates with (it reads its
/// credentials, its local usage records, or both). The app shows which
/// version of each is installed and whether a newer one is published
/// (`docs/SDD-cli-versions.md`).
///
/// Antigravity (`agy`) is deliberately absent: it leaves no version file on
/// disk (its log names the embedded language server, not the CLI) and has no
/// public release feed, so any number shown would be a guess.
public enum CLITool: String, CaseIterable, Codable, Sendable, Identifiable {
    case claudeCode = "claude-code"
    case codex
    case geminiCLI = "gemini-cli"
    case muse
    case grok
    case opencode

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex:      return "Codex CLI"
        case .geminiCLI:  return "Gemini CLI"
        case .muse:       return "Muse"
        case .grok:       return "Grok CLI"
        case .opencode:   return "opencode"
        }
    }

    /// The card the CLI is shown on. opencode is a client of several vendors,
    /// not a vendor of its own, so it has none (it is listed in About only).
    public var vendor: VendorId? {
        switch self {
        case .claudeCode: return .anthropic
        case .codex:      return .openai
        case .geminiCLI:  return .gemini
        case .muse:       return .meta
        case .grok:       return .xai
        case .opencode:   return nil
        }
    }

    /// The CLI replaces its own binary when it runs, so "update" means
    /// "run it" — there is no command worth copying.
    public var updatesItself: Bool { self == .muse }
}

/// How a CLI got onto this Mac. Only used to pick the update command: the
/// same CLI installed by npm or by Homebrew is upgraded differently.
public enum CLIInstallSource: String, Codable, Sendable, Equatable {
    case npm
    case homebrew
    /// The vendor's own installer or launcher (Claude's native build, the
    /// opencode install script, Muse's launcher, Grok's downloads folder).
    case vendorInstaller = "vendor"
}

/// A CLI found on disk, with the version its own files declare.
public struct CLIInstallation: Equatable, Sendable, Codable {
    public let tool: CLITool
    public let version: String
    public let source: CLIInstallSource
    /// The release channel the CLI follows, when it says (Claude Code's
    /// `autoUpdatesChannel`, Muse's launcher channel). Nil = the default.
    public let channel: String?
    /// The newest version the CLI itself last saw, when it records one on
    /// disk (Grok's `version.json`). Used instead of a network lookup.
    public let selfReportedLatest: String?

    public init(tool: CLITool, version: String, source: CLIInstallSource,
                channel: String? = nil, selfReportedLatest: String? = nil) {
        self.tool = tool
        self.version = version
        self.source = source
        self.channel = channel
        self.selfReportedLatest = selfReportedLatest
    }

    /// The shell command that upgrades this install, or nil when there is
    /// nothing to copy (Muse updates itself; Grok's command is undocumented).
    public var updateCommand: String? {
        switch (tool, source) {
        case (.claudeCode, .homebrew): return "brew upgrade --cask claude-code"
        case (.claudeCode, _):        return "claude update"
        case (.codex, .homebrew):     return "brew upgrade --cask codex"
        case (.codex, _):             return "npm install -g @openai/codex@latest"
        case (.geminiCLI, .homebrew): return "brew upgrade gemini-cli"
        case (.geminiCLI, _):         return "npm install -g @google/gemini-cli@latest"
        case (.opencode, .homebrew):  return "brew upgrade opencode"
        case (.opencode, _):          return "opencode upgrade"
        case (.muse, _), (.grok, _):  return nil
        }
    }

    /// Where the newest published version is read from: the channel the
    /// install actually upgrades from. A Homebrew copy is compared with
    /// Homebrew (a cask can lag npm by a release, and `brew upgrade` cannot
    /// install what Homebrew does not have yet), an npm copy with npm.
    public var latestSource: CLILatestSource {
        switch tool {
        case .claudeCode:
            if source == .homebrew { return .homebrewCask("claude-code") }
            // Claude Code's two channels are npm dist-tags of the same name.
            let tag = channel == "stable" ? "stable" : "latest"
            return .npm(package: "@anthropic-ai/claude-code", distTag: tag)
        case .codex:
            if source == .homebrew { return .homebrewCask("codex") }
            return .npm(package: "@openai/codex", distTag: "latest")
        case .geminiCLI:
            if source == .homebrew { return .homebrewFormula("gemini-cli") }
            return .npm(package: "@google/gemini-cli", distTag: "latest")
        case .opencode:
            switch source {
            case .npm:      return .npm(package: "opencode-ai", distTag: "latest")
            case .homebrew: return .homebrewFormula("opencode")
            // The install script and `opencode upgrade` fetch GitHub
            // releases (2.x), which the npm package (1.x) never received.
            case .vendorInstaller: return .githubRelease(repo: "anomalyco/opencode")
            }
        case .muse:
            return .museChannel(channel ?? CLIVersionText.defaultMuseChannel)
        case .grok:
            return .selfReported(selfReportedLatest)
        }
    }
}

/// Where a CLI's newest published version comes from. Every network source is
/// a fixed public host; nothing here is user-configurable.
public enum CLILatestSource: Equatable, Sendable {
    case npm(package: String, distTag: String)
    /// `formulae.brew.sh/api/cask/<name>.json` → `version`.
    case homebrewCask(String)
    /// `formulae.brew.sh/api/formula/<name>.json` → `versions.stable`.
    case homebrewFormula(String)
    case githubRelease(repo: String)
    case museChannel(String)
    /// No lookup: the CLI recorded the value itself (nil = it never did).
    case selfReported(String?)

    /// Identity of a network lookup, used to cache its answer: a Claude Code
    /// switched from `latest` to `stable` must not reuse the `latest` number.
    /// Nil for a source that needs no lookup.
    public var cacheKey: String? {
        switch self {
        case let .npm(package, tag):     return "npm:\(package)@\(tag)"
        case let .homebrewCask(name):    return "brew-cask:\(name)"
        case let .homebrewFormula(name): return "brew-formula:\(name)"
        case let .githubRelease(repo):   return "github:\(repo)"
        case let .museChannel(channel):  return "muse:\(channel)"
        case .selfReported:              return nil
        }
    }
}

/// What the card shows for one CLI.
public struct CLIVersionStatus: Equatable, Sendable, Identifiable {
    public let installation: CLIInstallation
    /// The newest published version, nil until known.
    public let latest: String?

    public init(installation: CLIInstallation, latest: String?) {
        self.installation = installation
        self.latest = latest
    }

    public var id: CLITool { installation.tool }
    public var tool: CLITool { installation.tool }

    /// True only when the published version is strictly newer. A build ahead
    /// of the channel (a `next` Claude Code, a Codex alpha) is not "outdated".
    public var isUpdateAvailable: Bool {
        guard let latest else { return false }
        return Semver.isNewer(latest, than: installation.version)
    }
}

/// Version strings read from other programs' files and from the network end
/// up in the UI and in a copied command line, so only a plain version shape
/// is accepted: a digit first, then digits, letters, `.`, `-`, `+`.
public enum CLIVersionText {
    public static let maximumLength = 64
    public static let defaultMuseChannel = "muse-stable"

    /// Returns the version without a leading `v`, or nil when it is not a
    /// plain version.
    public static func normalized(_ raw: String?) -> String? {
        guard var s = raw else { return nil }
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        guard (1...maximumLength).contains(s.count),
              let first = s.unicodeScalars.first, ("0"..."9").contains(first) else { return nil }
        let allowed = s.unicodeScalars.allSatisfy { c in
            ("0"..."9").contains(c) || ("a"..."z").contains(c) || ("A"..."Z").contains(c)
                || c == "." || c == "-" || c == "+"
        }
        return allowed ? s : nil
    }

    /// Muse's launcher accepts only `1.4.28-R10562.1` (trailing part optional).
    public static func isMuseVersion(_ s: String) -> Bool {
        s.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+-R[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil
    }

    /// A Muse channel name goes into a URL path: lowercase, digits, dashes.
    public static func isMuseChannel(_ s: String) -> Bool {
        s.range(of: #"^[a-z0-9][a-z0-9-]{0,39}$"#, options: .regularExpression) != nil
    }
}
