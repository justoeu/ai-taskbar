import Testing
import Foundation
@testable import AiTaskbarCore

@Suite("Installed CLI versions read from disk")
struct CLIInstalledVersionReaderTests {
    let home: URL
    let prefix: URL
    let reader: CLIInstalledVersionReader

    init() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ai-taskbar-cli-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        prefix = root.appendingPathComponent("prefix")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: prefix, withIntermediateDirectories: true)
        reader = CLIInstalledVersionReader(home: home, prefixes: [prefix.path])
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func executable(_ url: URL) throws {
        try write("#!/bin/sh\n", to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private func folder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    @Test("nothing installed → no CLI")
    func nothing() {
        #expect(reader.installations().isEmpty)
    }

    // MARK: Claude Code

    @Test("Claude Code: version from its install, channel from settings")
    func claudeCode() throws {
        try write("", to: home.appendingPathComponent(".local/share/claude/versions/2.1.340"))
        var found = reader.installation(of: .claudeCode)
        #expect(found?.version == "2.1.340")
        #expect(found?.channel == nil)
        #expect(found?.source == .vendorInstaller)

        try write(#"{"env":{"X":"y"},"autoUpdatesChannel":"stable"}"#,
                  to: home.appendingPathComponent(".claude/settings.json"))
        found = reader.installation(of: .claudeCode)
        #expect(found?.channel == "stable")

        try write(#"{"autoUpdatesChannel":"nightly"}"#, to: home.appendingPathComponent(".claude/settings.json"))
        #expect(reader.installation(of: .claudeCode)?.channel == nil)

        try write("not json", to: home.appendingPathComponent(".claude/settings.json"))
        #expect(reader.installation(of: .claudeCode)?.version == "2.1.340")
    }

    @Test("Claude Code: the install source is where its version lives")
    func claudeCodeSource() throws {
        try folder(prefix.appendingPathComponent("Caskroom/claude-code/2.1.332"))
        var found = reader.installation(of: .claudeCode)
        #expect(found?.version == "2.1.332")
        #expect(found?.source == .homebrew)
        #expect(found?.updateCommand == "brew upgrade --cask claude-code")

        try FileManager.default.removeItem(at: prefix.appendingPathComponent("Caskroom"))
        try write(#"{"version":"2.1.300"}"#,
                  to: prefix.appendingPathComponent("lib/node_modules/@anthropic-ai/claude-code/package.json"))
        found = reader.installation(of: .claudeCode)
        #expect(found?.version == "2.1.300")
        #expect(found?.source == .npm)

        #expect(reader.claudeSource(of: "9.9.9") == .vendorInstaller)
        try write("", to: home.appendingPathComponent(".local/share/claude/versions/2.1.300"))
        #expect(reader.claudeSource(of: "2.1.300") == .vendorInstaller)
    }

    @Test("a symlinked settings file (dotfiles) is followed")
    func symlinkedSettings() throws {
        try write("", to: home.appendingPathComponent(".local/share/claude/versions/2.1.340"))
        let target = home.appendingPathComponent("dotfiles/claude-settings.json")
        try write(#"{"autoUpdatesChannel":"stable"}"#, to: target)
        let link = home.appendingPathComponent(".claude/settings.json")
        try folder(link.deletingLastPathComponent())
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(reader.installation(of: .claudeCode)?.channel == "stable")
    }

    @Test("a symlinked version file is followed; a link to a folder is not a file")
    func symlinkedVersionFile() throws {
        let root = home.appendingPathComponent(".grok")
        try executable(root.appendingPathComponent("bin/grok"))
        let target = home.appendingPathComponent("elsewhere/version.json")
        try write(#"{"version":"1.0.104"}"#, to: target)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("version.json"),
                                                   withDestinationURL: target)
        #expect(reader.installation(of: .grok)?.version == "1.0.104")
        let dirLink = home.appendingPathComponent("dir-link")
        try FileManager.default.createSymbolicLink(at: dirLink, withDestinationURL: home)
        #expect(reader.readSmall(dirLink) == nil)
    }

    // MARK: npm / Homebrew

    @Test("Codex from the global npm manifest")
    func codexNpm() throws {
        try write(#"{"name":"@openai/codex","version":"0.174.0"}"#,
                  to: prefix.appendingPathComponent("lib/node_modules/@openai/codex/package.json"))
        let found = reader.installation(of: .codex)
        #expect(found?.version == "0.174.0")
        #expect(found?.source == .npm)
    }

    @Test("npm and Homebrew both present → the newer copy is reported")
    func npmVersusHomebrew() throws {
        try write(#"{"version":"0.174.0"}"#,
                  to: prefix.appendingPathComponent("lib/node_modules/@openai/codex/package.json"))
        try folder(prefix.appendingPathComponent("Caskroom/codex/0.175.0"))
        try folder(prefix.appendingPathComponent("Caskroom/codex/0.9.0"))
        var found = reader.installation(of: .codex)
        #expect(found?.version == "0.175.0")
        #expect(found?.source == .homebrew)

        try write(#"{"version":"0.180.0"}"#,
                  to: prefix.appendingPathComponent("lib/node_modules/@openai/codex/package.json"))
        found = reader.installation(of: .codex)
        #expect(found?.version == "0.180.0")
        #expect(found?.source == .npm)
    }

    @Test("Gemini CLI from a Homebrew formula, revision suffix dropped")
    func geminiFormula() throws {
        try folder(prefix.appendingPathComponent("Cellar/gemini-cli/0.73.0_1"))
        let found = reader.installation(of: .geminiCLI)
        #expect(found?.version == "0.73.0")
        #expect(found?.source == .homebrew)
    }

    @Test("npm installs under nvm, bun and the user prefix are found")
    func userNpmRoots() throws {
        try write(#"{"version":"0.70.0"}"#,
                  to: home.appendingPathComponent(".nvm/versions/node/v22.1.0/lib/node_modules/@google/gemini-cli/package.json"))
        try write(#"{"version":"0.72.0"}"#,
                  to: home.appendingPathComponent(".nvm/versions/node/v24.0.0/lib/node_modules/@google/gemini-cli/package.json"))
        #expect(reader.installation(of: .geminiCLI)?.version == "0.72.0")
        try write(#"{"version":"0.180.0"}"#,
                  to: home.appendingPathComponent(".bun/install/global/node_modules/@openai/codex/package.json"))
        #expect(reader.installation(of: .codex)?.version == "0.180.0")
        try write(#"{"version":"0.181.0"}"#,
                  to: home.appendingPathComponent(".npm-global/lib/node_modules/@openai/codex/package.json"))
        #expect(reader.installation(of: .codex)?.version == "0.181.0")
    }

    @Test("a manifest that is not a plain version, or is too big, is ignored")
    func badManifests() throws {
        let manifest = prefix.appendingPathComponent("lib/node_modules/@openai/codex/package.json")
        try write(#"{"version":"0.1.0; curl evil"}"#, to: manifest)
        #expect(reader.installation(of: .codex) == nil)
        try write(#"{"version":"#, to: manifest)
        #expect(reader.installation(of: .codex) == nil)
        let big = String(repeating: " ", count: CLIInstalledVersionReader.maximumFileBytes) + #"{"version":"1.0.0"}"#
        try write(big, to: manifest)
        #expect(reader.installation(of: .codex) == nil)
    }

    // MARK: opencode

    @Test("opencode from the install script: the last start line of its log")
    func opencodeScript() throws {
        try executable(home.appendingPathComponent(".opencode/bin/opencode"))
        let log = home.appendingPathComponent(".local/share/opencode/log/opencode.log")
        try write("""
        2026-12-01T10:00:00Z level=INFO run=a message="cli starting" version=2.2.4 channel=latest
        2026-12-01T10:00:01Z level=INFO run=a message="session" version=9.9.9
        2026-12-02T10:00:00Z level=INFO run=b message="cli starting" version=2.2.5 channel=latest
        2026-12-02T10:00:05Z level=INFO run=b message="tool call" model=x

        """, to: log)
        let found = reader.installation(of: .opencode)
        #expect(found?.version == "2.2.5")
        #expect(found?.source == .vendorInstaller)
    }

    @Test("opencode: a start line further back than one window is still found")
    func opencodeOlderWindow() throws {
        try executable(home.appendingPathComponent(".opencode/bin/opencode"))
        let line = #"x level=INFO run=a message="cli starting" version=2.1.0 channel=latest"# + "\n"
        let filler = String(repeating: "level=INFO message=\"tool\" k=v\n",
                            count: (CLIInstalledVersionReader.logWindowBytes * 3 / 2) / 30)
        try write(line + filler, to: home.appendingPathComponent(".local/share/opencode/log/opencode.log"))
        #expect(reader.installation(of: .opencode)?.version == "2.1.0")
    }

    @Test("opencode: no binary, or a log with no start line → not listed")
    func opencodeAbsent() throws {
        let log = home.appendingPathComponent(".local/share/opencode/log/opencode.log")
        try write(#"x message="cli starting" version=2.2.5"# + "\n", to: log)
        #expect(reader.installation(of: .opencode) == nil)
        try executable(home.appendingPathComponent(".opencode/bin/opencode"))
        try write("level=INFO message=\"tool\"\n", to: log)
        #expect(reader.installation(of: .opencode) == nil)
        try FileManager.default.removeItem(at: log)
        #expect(reader.installation(of: .opencode) == nil)
    }

    @Test("opencode: a leftover packaged copy does not hide a newer script install, and vice versa")
    func opencodeNewerWins() throws {
        try write(#"{"version":"1.19.6"}"#,
                  to: prefix.appendingPathComponent("lib/node_modules/opencode-ai/package.json"))
        try executable(home.appendingPathComponent(".opencode/bin/opencode"))
        try write(#"x message="cli starting" version=2.4.4 channel=latest"# + "\n",
                  to: home.appendingPathComponent(".local/share/opencode/log/opencode.log"))
        var found = reader.installation(of: .opencode)
        #expect(found?.version == "2.4.4")
        #expect(found?.source == .vendorInstaller)
        #expect(found?.latestSource == .githubRelease(repo: "anomalyco/opencode"))

        try folder(prefix.appendingPathComponent("Cellar/opencode/2.5.1"))
        found = reader.installation(of: .opencode)
        #expect(found?.version == "2.5.1")
        #expect(found?.source == .homebrew)
    }

    @Test("opencode's log memo: only appended bytes are scanned, the last answer survives")
    func opencodeLogMemo() throws {
        let log = home.appendingPathComponent(".local/share/opencode/log/opencode.log")
        try write(#"x message="cli starting" version=2.2.5 channel=latest"# + "\n", to: log)
        let memo = OpencodeLogMemo()
        #expect(memo.version(inLog: log) == "2.2.5")

        // A long session pushes the start line far beyond the scan window.
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        let filler = Data(String(repeating: "level=INFO message=\"tool\" k=v\n",
                                 count: (CLIInstalledVersionReader.logWindowBytes * 10) / 30).utf8)
        try handle.write(contentsOf: filler)
        #expect(memo.version(inLog: log) == "2.2.5")
        #expect(CLIInstalledVersionReader.lastStartVersion(inLog: log) == nil)

        // A new start line is appended → found without a full rescan.
        try handle.write(contentsOf: Data(#"y message="cli starting" version=2.4.4 channel=latest"#.utf8 + [0x0A]))
        try handle.close()
        #expect(memo.version(inLog: log) == "2.4.4")

        // Rotation (a new, smaller file) → scanned again from the end.
        try FileManager.default.removeItem(at: log)
        try write(#"z message="cli starting" version=2.5.0 channel=latest"# + "\n", to: log)
        #expect(memo.version(inLog: log) == "2.5.0")

        try FileManager.default.removeItem(at: log)
        #expect(memo.version(inLog: log) == nil)
    }

    @Test("a resume point inside the log scans from there, with an overlap")
    func lastStartFromOffset() throws {
        let log = home.appendingPathComponent("log.txt")
        let first = #"a message="cli starting" version=1.0.0"# + "\n"
        let second = #"b message="cli starting" version=2.0.0"# + "\n"
        try write(first + second, to: log)
        let afterFirst = UInt64(first.utf8.count)
        #expect(CLIInstalledVersionReader.lastStartVersion(inLog: log, from: afterFirst) == "2.0.0")
        let end = UInt64((first + second).utf8.count)
        #expect(CLIInstalledVersionReader.lastStartVersion(inLog: log, from: end) == nil)
    }

    @Test("opencode from npm or Homebrew wins over the log")
    func opencodePackaged() throws {
        try folder(prefix.appendingPathComponent("Cellar/opencode/2.5.0"))
        let found = reader.installation(of: .opencode)
        #expect(found?.version == "2.5.0")
        #expect(found?.source == .homebrew)
    }

    // MARK: Muse

    @Test("Muse: the launcher's version file and channel")
    func muse() throws {
        let bin = home.appendingPathComponent(".local/bin")
        try executable(bin.appendingPathComponent("muse"))
        try write("1.4.14-R7309.1\n", to: bin.appendingPathComponent(".muse-version"))
        var found = reader.installation(of: .muse)
        #expect(found?.version == "1.4.14-R7309.1")
        #expect(found?.channel == nil)
        try write(#"{"channel":"muse-beta","version":"1.4.14-R7309.1"}"#,
                  to: bin.appendingPathComponent(".muse-release-info.json"))
        found = reader.installation(of: .muse)
        #expect(found?.channel == "muse-beta")
        try write(#"{"channel":"../../x"}"#, to: bin.appendingPathComponent(".muse-release-info.json"))
        #expect(reader.installation(of: .muse)?.channel == nil)
    }

    @Test("Muse: no launcher or a malformed version file → not listed")
    func museAbsent() throws {
        let bin = home.appendingPathComponent(".local/bin")
        try write("1.4.14-R7309.1\n", to: bin.appendingPathComponent(".muse-version"))
        #expect(reader.installation(of: .muse) == nil)
        try executable(bin.appendingPathComponent("muse"))
        try write("1.4.14\n", to: bin.appendingPathComponent(".muse-version"))
        #expect(reader.installation(of: .muse) == nil)
    }

    // MARK: Grok

    @Test("Grok: version.json gives the installed and the newest stable version")
    func grok() throws {
        let root = home.appendingPathComponent(".grok")
        try executable(root.appendingPathComponent("bin/grok"))
        try write(#"{"version":"1.0.104","stable_version":"1.0.105","checked_at":"2026-12-07T11:35:48Z"}"#,
                  to: root.appendingPathComponent("version.json"))
        let found = reader.installation(of: .grok)
        #expect(found?.version == "1.0.104")
        #expect(found?.selfReportedLatest == "1.0.105")
        #expect(found?.latestSource == .selfReported("1.0.105"))
    }

    @Test("Grok: no binary → not listed, even with a version file left behind")
    func grokAbsent() throws {
        try write(#"{"version":"1.0.104"}"#, to: home.appendingPathComponent(".grok/version.json"))
        #expect(reader.installation(of: .grok) == nil)
    }

    @Test("every installed CLI is listed in CLITool order")
    func order() throws {
        try executable(home.appendingPathComponent(".grok/bin/grok"))
        try write(#"{"version":"1.0.104"}"#, to: home.appendingPathComponent(".grok/version.json"))
        try write(#"{"version":"0.174.0"}"#,
                  to: prefix.appendingPathComponent("lib/node_modules/@openai/codex/package.json"))
        #expect(reader.installations().map(\.tool) == [.codex, .grok])
    }
}
