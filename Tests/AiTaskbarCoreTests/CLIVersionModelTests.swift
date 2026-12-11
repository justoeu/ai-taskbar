import Testing
import Foundation
@testable import AiTaskbarCore

@Suite("CLI version model")
struct CLIVersionModelTests {
    private func install(_ tool: CLITool, _ version: String, _ source: CLIInstallSource = .npm,
                         channel: String? = nil, selfReported: String? = nil) -> CLIInstallation {
        CLIInstallation(tool: tool, version: version, source: source,
                        channel: channel, selfReportedLatest: selfReported)
    }

    @Test("a version is normalized and anything but a plain version refused")
    func normalized() {
        #expect(CLIVersionText.normalized("v2.5.1") == "2.5.1")
        #expect(CLIVersionText.normalized("1.4.28-R10562.1") == "1.4.28-R10562.1")
        #expect(CLIVersionText.normalized("0.178.0-alpha.2") == "0.178.0-alpha.2")
        #expect(CLIVersionText.normalized(nil) == nil)
        #expect(CLIVersionText.normalized("") == nil)
        #expect(CLIVersionText.normalized("latest") == nil)
        #expect(CLIVersionText.normalized("1.0; rm -rf ~") == nil)
        #expect(CLIVersionText.normalized("1.0\n") == nil)
        #expect(CLIVersionText.normalized(String(repeating: "1", count: 65)) == nil)
        #expect(CLIVersionText.normalized(String(repeating: "1", count: 64))?.count == 64)
    }

    @Test("Muse version and channel shapes follow its launcher")
    func museShapes() {
        expectTrue(CLIVersionText.isMuseVersion("1.4.28-R10562.1"))
        expectTrue(CLIVersionText.isMuseVersion("1.4.14-R7309"))
        expectFalse(CLIVersionText.isMuseVersion("1.4.28"))
        expectFalse(CLIVersionText.isMuseVersion("1.4.28-R1\n"))
        expectTrue(CLIVersionText.isMuseChannel("muse-stable"))
        expectFalse(CLIVersionText.isMuseChannel("../evil"))
        expectFalse(CLIVersionText.isMuseChannel("Muse"))
        expectFalse(CLIVersionText.isMuseChannel(""))
    }

    @Test("an update is flagged only when the published version is strictly newer")
    func updateAvailable() {
        let codex = CLIVersionStatus(installation: install(.codex, "0.174.0"), latest: "0.177.0")
        expectTrue(codex.isUpdateAvailable)
        // A build ahead of its channel (Claude Code `next`) is not outdated.
        let ahead = CLIVersionStatus(installation: install(.claudeCode, "2.1.345"), latest: "2.1.341")
        expectFalse(ahead.isUpdateAvailable)
        let same = CLIVersionStatus(installation: install(.grok, "1.0.104"), latest: "1.0.104")
        expectFalse(same.isUpdateAvailable)
        let unknown = CLIVersionStatus(installation: install(.codex, "0.174.0"), latest: nil)
        expectFalse(unknown.isUpdateAvailable)
        let alpha = CLIVersionStatus(installation: install(.codex, "0.178.0-alpha.2"), latest: "0.177.0")
        expectFalse(alpha.isUpdateAvailable)
        let muse = CLIVersionStatus(installation: install(.muse, "1.4.14-R7309.1"), latest: "1.4.28-R10562.1")
        expectTrue(muse.isUpdateAvailable)
        let museBuild = CLIVersionStatus(installation: install(.muse, "1.4.28-R9.1"), latest: "1.4.28-R10562.1")
        expectTrue(museBuild.isUpdateAvailable)
    }

    @Test("each CLI is shown on its vendor's card; opencode on none")
    func vendors() {
        #expect(CLITool.claudeCode.vendor == .anthropic)
        #expect(CLITool.codex.vendor == .openai)
        #expect(CLITool.geminiCLI.vendor == .gemini)
        #expect(CLITool.muse.vendor == .meta)
        #expect(CLITool.grok.vendor == .xai)
        #expect(CLITool.opencode.vendor == nil)
        expectTrue(CLITool.muse.updatesItself)
        expectFalse(CLITool.codex.updatesItself)
        #expect(Set(CLITool.allCases.map(\.displayName)).count == CLITool.allCases.count)
    }

    @Test("the update command follows how the CLI was installed")
    func updateCommands() {
        #expect(install(.claudeCode, "2.1.0", .vendorInstaller).updateCommand == "claude update")
        #expect(install(.claudeCode, "2.1.0", .npm).updateCommand == "claude update")
        #expect(install(.claudeCode, "2.1.0", .homebrew).updateCommand == "brew upgrade --cask claude-code")
        #expect(install(.codex, "1.0.0", .npm).updateCommand == "npm install -g @openai/codex@latest")
        #expect(install(.codex, "1.0.0", .homebrew).updateCommand == "brew upgrade --cask codex")
        #expect(install(.geminiCLI, "1.0.0", .npm).updateCommand == "npm install -g @google/gemini-cli@latest")
        #expect(install(.geminiCLI, "1.0.0", .homebrew).updateCommand == "brew upgrade gemini-cli")
        #expect(install(.opencode, "1.0.0", .vendorInstaller).updateCommand == "opencode upgrade")
        #expect(install(.opencode, "1.0.0", .homebrew).updateCommand == "brew upgrade opencode")
        #expect(install(.muse, "1.4.28-R1", .vendorInstaller).updateCommand == nil)
        #expect(install(.grok, "1.0.0", .vendorInstaller).updateCommand == nil)
    }

    @Test("the feed follows the install source: Homebrew with Homebrew, npm with npm")
    func latestSourcesFollowInstall() {
        #expect(install(.claudeCode, "2.1.0", .homebrew).latestSource == .homebrewCask("claude-code"))
        #expect(install(.claudeCode, "2.1.0", .homebrew, channel: "stable").latestSource
                == .homebrewCask("claude-code"))
        #expect(install(.claudeCode, "2.1.0", .npm).latestSource
                == .npm(package: "@anthropic-ai/claude-code", distTag: "latest"))
        #expect(install(.codex, "1.0.0", .homebrew).latestSource == .homebrewCask("codex"))
        #expect(install(.geminiCLI, "1.0.0", .homebrew).latestSource == .homebrewFormula("gemini-cli"))
        #expect(install(.opencode, "1.19.6", .npm).latestSource == .npm(package: "opencode-ai", distTag: "latest"))
        #expect(install(.opencode, "2.5.0", .homebrew).latestSource == .homebrewFormula("opencode"))
        #expect(install(.opencode, "2.4.4", .vendorInstaller).latestSource == .githubRelease(repo: "anomalyco/opencode"))
    }

    @Test("each CLI's newest version comes from a fixed public feed")
    func latestSources() {
        #expect(install(.claudeCode, "2.1.0").latestSource
                == .npm(package: "@anthropic-ai/claude-code", distTag: "latest"))
        #expect(install(.claudeCode, "2.1.0", channel: "stable").latestSource
                == .npm(package: "@anthropic-ai/claude-code", distTag: "stable"))
        #expect(install(.codex, "1.0.0").latestSource == .npm(package: "@openai/codex", distTag: "latest"))
        #expect(install(.geminiCLI, "1.0.0").latestSource == .npm(package: "@google/gemini-cli", distTag: "latest"))
        #expect(install(.muse, "1.4.28-R1").latestSource == .museChannel("muse-stable"))
        #expect(install(.muse, "1.4.28-R1", channel: "muse-beta").latestSource == .museChannel("muse-beta"))
        #expect(install(.grok, "1.0.0", selfReported: "1.0.105").latestSource == .selfReported("1.0.105"))
    }

    @Test("a cache key separates channels and is absent for self-reported values")
    func cacheKeys() {
        #expect(CLILatestSource.npm(package: "@openai/codex", distTag: "latest").cacheKey == "npm:@openai/codex@latest")
        #expect(CLILatestSource.npm(package: "@anthropic-ai/claude-code", distTag: "stable").cacheKey
                != CLILatestSource.npm(package: "@anthropic-ai/claude-code", distTag: "latest").cacheKey)
        #expect(CLILatestSource.githubRelease(repo: "anomalyco/opencode").cacheKey == "github:anomalyco/opencode")
        #expect(CLILatestSource.museChannel("muse-stable").cacheKey == "muse:muse-stable")
        #expect(CLILatestSource.homebrewCask("codex").cacheKey == "brew-cask:codex")
        #expect(CLILatestSource.homebrewFormula("gemini-cli").cacheKey == "brew-formula:gemini-cli")
        #expect(CLILatestSource.selfReported("1.0").cacheKey == nil)
    }
}
