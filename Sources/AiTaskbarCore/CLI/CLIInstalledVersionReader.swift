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
    /// How far opencode's log has been scanned; lives as long as the reader
    /// (the app keeps one), so a popover open reads only what was appended.
    let opencodeLog = OpencodeLogMemo()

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
        return CLIInstallation(tool: .claudeCode, version: version, source: claudeSource(of: version),
                               channel: known)
    }

    /// Which install `ClaudeCLIVersion` reported, checked in its own order:
    /// the native build (its versions folder has an entry of that name), a
    /// Homebrew cask folder of that version, an npm manifest of that version.
    /// The source picks the update command and the feed it is compared with.
    func claudeSource(of version: String) -> CLIInstallSource {
        let native = home.appendingPathComponent(".local/share/claude/versions").appendingPathComponent(version)
        if FileManager.default.fileExists(atPath: native.path) { return .vendorInstaller }
        if homebrewVersions(cask: "claude-code", formula: nil).contains(version) { return .homebrew }
        if npmVersions("@anthropic-ai/claude-code").contains(version) { return .npm }
        return .vendorInstaller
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

    private func npmVersions(_ package: String) -> [String] {
        npmRoots().compactMap { root -> String? in
            let manifest = root.appendingPathComponent(package).appendingPathComponent("package.json")
            guard let data = readSmall(manifest),
                  let decoded = try? JSONDecoder().decode(PackageManifest.self, from: data) else { return nil }
            return CLIVersionText.normalized(decoded.version)
        }
    }

    /// The newest version folder of a Homebrew cask (`Caskroom/<cask>/<v>`)
    /// or formula (`Cellar/<formula>/<v>`, revision `_N` dropped).
    private func homebrewVersions(cask: String?, formula: String?) -> [String] {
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
    }

    private static func newest(_ versions: [String]) -> String? {
        versions.max(by: { Semver.isNewer($1, than: $0) })
    }

    /// npm and Homebrew can both hold a copy; the newer one is reported, since
    /// which comes first on `PATH` is not knowable from here.
    private func packaged(_ tool: CLITool, npm: String, cask: String?, formula: String?) -> CLIInstallation? {
        let fromNpm = Self.newest(npmVersions(npm))
        let fromBrew = Self.newest(homebrewVersions(cask: cask, formula: formula))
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

    /// A leftover npm/Homebrew copy must not hide a newer install-script
    /// binary (or the reverse): the newer one is reported, like `packaged`.
    private func opencode() -> CLIInstallation? {
        let packaged = packaged(.opencode, npm: "opencode-ai", cask: nil, formula: "opencode")
        let script = scriptOpencode()
        switch (packaged, script) {
        case let (p?, s?): return Semver.isNewer(p.version, than: s.version) ? p : s
        case let (p?, nil): return p
        case let (nil, s?): return s
        case (nil, nil): return nil
        }
    }

    private func scriptOpencode() -> CLIInstallation? {
        let binary = home.appendingPathComponent(".opencode/bin/opencode")
        guard FileManager.default.isExecutableFile(atPath: binary.path) else { return nil }
        let log = home.appendingPathComponent(".local/share/opencode/log/opencode.log")
        guard let version = opencodeLog.version(inLog: log) else { return nil }
        return CLIInstallation(tool: .opencode, version: version, source: .vendorInstaller)
    }

    /// Literal pattern; nil only on a programming error, which the tests catch.
    private static let startLine = try? NSRegularExpression(
        pattern: #"message="cli starting" version=([0-9][0-9A-Za-z.+-]{0,63})"#)

    /// Bytes re-read before a resume point / between windows: longer than
    /// any match (~95 bytes), so a line split across a boundary is still seen.
    static let logOverlapBytes: UInt64 = 256

    /// The version on the LAST `cli starting` line between `lower` and the
    /// end of the file, read backwards in overlapping windows. Nil when none
    /// is within 8 MiB of the end (or above `lower`).
    static func lastStartVersion(inLog url: URL, from lower: UInt64 = 0) -> String? {
        guard let startLine, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > lower else { return nil }
        let overlap = logOverlapBytes
        var end = size
        for _ in 0..<maximumLogWindows {
            let start = end > lower + UInt64(logWindowBytes) ? end - UInt64(logWindowBytes) : lower
            guard (try? handle.seek(toOffset: start)) != nil,
                  let data = try? handle.read(upToCount: Int(end - start)) else { return nil }
            let text = String(decoding: data, as: UTF8.self)
            let range = NSRange(text.startIndex..., in: text)
            if let match = startLine.matches(in: text, range: range).last,
               let found = Range(match.range(at: 1), in: text),
               let version = CLIVersionText.normalized(String(text[found])) {
                return version
            }
            if start == lower { return nil }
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
    /// or larger than `maximumFileBytes`. A symlink is followed (dotfiles
    /// managers link the Claude settings file); its target must be a regular
    /// file — `resourceValues` on the link itself reports "not regular".
    func readSmall(_ url: URL) -> Data? {
        let url = url.resolvingSymlinksInPath()
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size <= Self.maximumFileBytes else { return nil }
        return try? Data(contentsOf: url)
    }
}

/// Remembers where opencode's log was last scanned and what it found, so a
/// popover open reads only the bytes appended since (the log grows by MiBs
/// per session; a full tail scan was 23–30 ms per open on a 47 MB log). A
/// new file (rotation: other inode) or a shorter one is scanned from the end
/// again. The last version found is kept while the file is the same, so a
/// long session that pushes the start line far back does not hide opencode.
final class OpencodeLogMemo: @unchecked Sendable {
    private struct State {
        let file: UInt64
        let size: UInt64
        let version: String?
    }
    private let lock = NSLock()
    private var state: State?

    func version(inLog url: URL) -> String? {
        let path = url.resolvingSymlinksInPath().path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              let file = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value else {
            lock.withLock { state = nil }
            return nil
        }
        return lock.withLock {
            var lower: UInt64 = 0
            var previous: String?
            if let known = state, known.file == file, size >= known.size {
                if size == known.size { return known.version }
                let overlap = CLIInstalledVersionReader.logOverlapBytes
                lower = known.size > overlap ? known.size - overlap : 0
                previous = known.version
            }
            let found = CLIInstalledVersionReader.lastStartVersion(inLog: URL(fileURLWithPath: path), from: lower)
            let version = found ?? previous
            state = State(file: file, size: size, version: version)
            return version
        }
    }
}
