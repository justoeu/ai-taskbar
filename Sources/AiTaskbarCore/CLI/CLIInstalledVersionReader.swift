import Foundation

/// Finds the installed CLIs and their versions from the files their
/// installers leave behind. Never runs a CLI: Muse's launcher updates itself
/// over the network when started, and a `--version` call of another
/// process is a slow, side-effecting way to read a number that is on disk.
///
/// Sources, measured on a real machine (2026-12-10):
/// - Claude Code: `ClaudeCLIVersion` (launcher symlink, versions folder,
///   Homebrew cask, npm manifest); channel from `~/.claude/settings.json`
///   `autoUpdatesChannel`, the only key decoded.
/// - Codex / Gemini CLI: the npm package manifest under a global
///   `node_modules`, or a Homebrew cask/formula folder.
/// - opencode: npm manifest or Homebrew formula; for the install script's
///   `~/.opencode/bin/opencode`, the last `cli starting … version=` line of
///   its own log (the binary carries no manifest).
/// - Muse: the launcher's `.muse-version` next to `~/.local/bin/muse`.
/// - Grok: `~/.grok/version.json` (`version`, and `stable_version`, the
///   newest release the CLI itself last saw).
public struct CLIInstalledVersionReader: Sendable {
    public static let defaultPrefixes = ["/opt/homebrew", "/usr/local"]
    /// Manifests and settings are small; anything bigger is not what we expect.
    static let maximumFileBytes = 4 * 1024 * 1024
    /// opencode's log is append-only and grows to tens of MiB: only its tail
    /// is read, in windows from the end.
    static let logWindowBytes = 1024 * 1024
    static let maximumLogWindows = 8

    public let home: URL
    public let prefixes: [String]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                prefixes: [String] = CLIInstalledVersionReader.defaultPrefixes) {
        self.home = home
        self.prefixes = prefixes
    }

    /// Every installed CLI, in `CLITool` order.
    public func installations() -> [CLIInstallation] {
        CLITool.allCases.compactMap(installation(of:))
    }

    public func installation(of tool: CLITool) -> CLIInstallation? {
        switch tool {
        case .claudeCode: return claudeCode()
        case .codex:      return packaged(tool, npm: "@openai/codex", cask: "codex", formula: nil)
        case .geminiCLI:  return packaged(tool, npm: "@google/gemini-cli", cask: nil, formula: "gemini-cli")
        case .opencode:   return opencode()
        case .muse:       return muse()
        case .grok:       return grok()
        }
    }

    // MARK: - Claude Code

    private struct ClaudeSettings: Decodable {
        let autoUpdatesChannel: String?
    }

    private func claudeCode() -> CLIInstallation? {
        guard let version = CLIVersionText.normalized(ClaudeCLIVersion.installed(home: home, prefixes: prefixes))
        else { return nil }
        let settings = home.appendingPathComponent(".claude/settings.json")
        let channel = readSmall(settings)
            .flatMap { try? JSONDecoder().decode(ClaudeSettings.self, from: $0) }?
            .autoUpdatesChannel
        // Only the two documented channels; anything else follows `latest`.
        let known = channel.flatMap { ["latest", "stable"].contains($0) ? $0 : nil }
        return CLIInstallation(tool: .claudeCode, version: version, source: .vendorInstaller, channel: known)
    }

    // MARK: - npm / Homebrew packages

    private struct PackageManifest: Decodable {
        let version: String?
    }

    /// Global `node_modules` folders: each prefix, npm's common user
    /// prefixes, every nvm Node version, and bun's global folder.
    func npmRoots() -> [URL] {
        var roots = prefixes.map { URL(fileURLWithPath: $0).appendingPathComponent("lib/node_modules") }
        roots.append(home.appendingPathComponent(".npm-global/lib/node_modules"))
        roots.append(home.appendingPathComponent(".local/lib/node_modules"))
        roots.append(home.appendingPathComponent(".bun/install/global/node_modules"))
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let nodes = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? []
        for node in nodes.sorted() {
            roots.append(nvm.appendingPathComponent(node).appendingPathComponent("lib/node_modules"))
        }
        return roots
    }

    private func npmVersion(_ package: String) -> String? {
        npmRoots()
            .compactMap { root -> String? in
                let manifest = root.appendingPathComponent(package).appendingPathComponent("package.json")
                guard let data = readSmall(manifest),
                      let decoded = try? JSONDecoder().decode(PackageManifest.self, from: data) else { return nil }
                return CLIVersionText.normalized(decoded.version)
            }
            .max(by: { Semver.isNewer($1, than: $0) })
    }

    /// The newest version folder of a Homebrew cask (`Caskroom/<cask>/<v>`)
    /// or formula (`Cellar/<formula>/<v>`, revision `_N` dropped).
    private func homebrewVersion(cask: String?, formula: String?) -> String? {
        var folders: [URL] = []
        for prefix in prefixes {
            let base = URL(fileURLWithPath: prefix)
            if let cask { folders.append(base.appendingPathComponent("Caskroom").appendingPathComponent(cask)) }
            if let formula { folders.append(base.appendingPathComponent("Cellar").appendingPathComponent(formula)) }
        }
        return folders
            .flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] }
            .compactMap { name -> String? in
                let bare = name.replacingOccurrences(of: #"_[0-9]+$"#, with: "", options: .regularExpression)
                return CLIVersionText.normalized(bare)
            }
            .max(by: { Semver.isNewer($1, than: $0) })
    }

    /// npm and Homebrew can both hold a copy; the newer one is reported, since
    /// which comes first on `PATH` is not knowable from here.
    private func packaged(_ tool: CLITool, npm: String, cask: String?, formula: String?) -> CLIInstallation? {
        let fromNpm = npmVersion(npm)
        let fromBrew = homebrewVersion(cask: cask, formula: formula)
        switch (fromNpm, fromBrew) {
        case let (n?, b?):
            return Semver.isNewer(b, than: n)
                ? CLIInstallation(tool: tool, version: b, source: .homebrew)
                : CLIInstallation(tool: tool, version: n, source: .npm)
        case let (n?, nil): return CLIInstallation(tool: tool, version: n, source: .npm)
        case let (nil, b?): return CLIInstallation(tool: tool, version: b, source: .homebrew)
        case (nil, nil):    return nil
        }
    }

    // MARK: - opencode

    private func opencode() -> CLIInstallation? {
        if let packaged = packaged(.opencode, npm: "opencode-ai", cask: nil, formula: "opencode") {
            return packaged
        }
        let binary = home.appendingPathComponent(".opencode/bin/opencode")
        guard FileManager.default.isExecutableFile(atPath: binary.path) else { return nil }
        let log = home.appendingPathComponent(".local/share/opencode/log/opencode.log")
        guard let version = Self.lastStartVersion(inLog: log) else { return nil }
        return CLIInstallation(tool: .opencode, version: version, source: .vendorInstaller)
    }

    /// Literal pattern; nil only on a programming error, which the tests catch.
    private static let startLine = try? NSRegularExpression(
        pattern: #"message="cli starting" version=([0-9][0-9A-Za-z.+-]{0,63})"#)

    /// The version on the LAST `cli starting` line, read backwards in
    /// windows from the end of the file (overlapping, so a line split across
    /// two windows is still seen). Nil when none is in the last 8 MiB.
    static func lastStartVersion(inLog url: URL) -> String? {
        guard let startLine, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0 else { return nil }
        let overlap: UInt64 = 256
        var end = size
        for _ in 0..<maximumLogWindows {
            let start = end > UInt64(logWindowBytes) ? end - UInt64(logWindowBytes) : 0
            guard (try? handle.seek(toOffset: start)) != nil,
                  let data = try? handle.read(upToCount: Int(end - start)) else { return nil }
            let text = String(decoding: data, as: UTF8.self)
            let range = NSRange(text.startIndex..., in: text)
            if let match = startLine.matches(in: text, range: range).last,
               let found = Range(match.range(at: 1), in: text),
               let version = CLIVersionText.normalized(String(text[found])) {
                return version
            }
            if start == 0 { return nil }
            end = start + overlap
        }
        return nil
    }

    // MARK: - Muse

    private struct MuseReleaseInfo: Decodable {
        let channel: String?
    }

    private func muse() -> CLIInstallation? {
        let dir = home.appendingPathComponent(".local/bin")
        guard FileManager.default.isExecutableFile(atPath: dir.appendingPathComponent("muse").path),
              let data = readSmall(dir.appendingPathComponent(".muse-version")) else { return nil }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard CLIVersionText.isMuseVersion(raw), let version = CLIVersionText.normalized(raw) else { return nil }
        let channel = readSmall(dir.appendingPathComponent(".muse-release-info.json"))
            .flatMap { try? JSONDecoder().decode(MuseReleaseInfo.self, from: $0) }?
            .channel
            .flatMap { CLIVersionText.isMuseChannel($0) ? $0 : nil }
        return CLIInstallation(tool: .muse, version: version, source: .vendorInstaller, channel: channel)
    }

    // MARK: - Grok

    private struct GrokVersionFile: Decodable {
        let version: String?
        let stableVersion: String?

        enum CodingKeys: String, CodingKey {
            case version
            case stableVersion = "stable_version"
        }
    }

    private func grok() -> CLIInstallation? {
        let root = home.appendingPathComponent(".grok")
        guard FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("bin/grok").path),
              let data = readSmall(root.appendingPathComponent("version.json")),
              let file = try? JSONDecoder().decode(GrokVersionFile.self, from: data),
              let version = CLIVersionText.normalized(file.version) else { return nil }
        return CLIInstallation(tool: .grok, version: version, source: .vendorInstaller,
                               selfReportedLatest: CLIVersionText.normalized(file.stableVersion))
    }

    // MARK: - Files

    /// A regular file's bytes, or nil when it is missing, not a regular file
    /// or larger than `maximumFileBytes`.
    func readSmall(_ url: URL) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size <= Self.maximumFileBytes else { return nil }
        return try? Data(contentsOf: url)
    }
}
