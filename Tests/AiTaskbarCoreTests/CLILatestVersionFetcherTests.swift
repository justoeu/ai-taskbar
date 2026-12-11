import Testing
import Foundation
@testable import AiTaskbarCore
import AiTaskbarTesting

/// Golden tests for the three release-feed payloads (fixtures measured
/// 2026-12-10) plus the request/transport contract.
@Suite("CLI latest-version feeds", .serialized)
struct CLILatestVersionFetcherTests {
    init() { StubURLProtocol.reset() }

    private let claude = CLILatestSource.npm(package: "@anthropic-ai/claude-code", distTag: "latest")
    private let opencode = CLILatestSource.githubRelease(repo: "anomalyco/opencode")
    private let muse = CLILatestSource.museChannel("muse-stable")

    private func fetcher() -> CLILatestVersionFetcher {
        CLILatestVersionFetcher(http: HTTPClient.stubbed(protocols: [StubURLProtocol.self]),
                                userAgent: "ai-taskbar/test")
    }

    // MARK: Golden decode

    @Test("npm dist-tags: the requested tag, each channel its own")
    func npmGolden() throws {
        let data = Fixtures.data(Fixtures.npmClaudeCodeDistTags)
        #expect(try CLILatestVersionFetcher.parse(data, for: claude) == "2.1.341")
        let stable = CLILatestSource.npm(package: "@anthropic-ai/claude-code", distTag: "stable")
        #expect(try CLILatestVersionFetcher.parse(data, for: stable) == "2.1.332")
        let codex = CLILatestSource.npm(package: "@openai/codex", distTag: "latest")
        #expect(try CLILatestVersionFetcher.parse(Fixtures.data(Fixtures.npmCodexDistTags), for: codex) == "0.177.0")
        let decoded = try JSONDecoder().decode(NpmDistTags.self, from: Fixtures.data(Fixtures.npmCodexDistTags))
        #expect(decoded.tags.count == 5)
        #expect(decoded.tags["alpha"] == "0.178.0-alpha.2")
    }

    @Test("npm dist-tags without the tag, or with a non-version, is a schema error")
    func npmDrift() {
        let missing = CLILatestSource.npm(package: "@openai/codex", distTag: "stable")
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(Fixtures.data(Fixtures.npmCodexDistTags), for: missing)
        }
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(Data(#"{"latest":"<script>"}"#.utf8), for: self.claude)
        }
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(Data(#"{"latest":1}"#.utf8), for: self.claude)
        }
    }

    @Test("GitHub release: tag without the leading v")
    func githubGolden() throws {
        let data = Fixtures.data(Fixtures.githubOpencodeRelease)
        #expect(try CLILatestVersionFetcher.parse(data, for: opencode) == "2.5.1")
        let decoded = try JSONDecoder().decode(GitHubReleaseSummary.self, from: data)
        #expect(decoded == GitHubReleaseSummary(tagName: "v2.5.1", draft: false, prerelease: false))
    }

    @Test("GitHub draft or prerelease is refused")
    func githubRefused() {
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(Data(#"{"tag_name":"v3.0.0","draft":true}"#.utf8), for: self.opencode)
        }
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(Data(#"{"tag_name":"v3.0.0-rc1","prerelease":true}"#.utf8),
                                              for: self.opencode)
        }
    }

    @Test("Muse channel: version of the requested channel only")
    func museGolden() throws {
        let data = Fixtures.data(Fixtures.museStableChannel)
        #expect(try CLILatestVersionFetcher.parse(data, for: muse) == "1.4.28-R10562.1")
        let decoded = try JSONDecoder().decode(MuseChannelManifest.self, from: data)
        #expect(decoded == MuseChannelManifest(channel: "muse-stable", version: "1.4.28-R10562.1"))
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(data, for: .museChannel("muse-beta"))
        }
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(Data(#"{"channel":"muse-stable","version":"2.0"}"#.utf8), for: self.muse)
        }
    }

    @Test("Homebrew cask and formula: the published version only")
    func homebrewGolden() throws {
        let cask = Fixtures.data(Fixtures.homebrewCodexCask)
        #expect(try CLILatestVersionFetcher.parse(cask, for: .homebrewCask("codex")) == "0.176.0")
        #expect(try JSONDecoder().decode(HomebrewCaskSummary.self, from: cask) == HomebrewCaskSummary(version: "0.176.0"))
        let formula = Fixtures.data(Fixtures.homebrewGeminiFormula)
        #expect(try CLILatestVersionFetcher.parse(formula, for: .homebrewFormula("gemini-cli")) == "0.73.0")
        #expect(try JSONDecoder().decode(HomebrewFormulaSummary.self, from: formula).versions.stable == "0.73.0")
    }

    @Test("a Homebrew version that is not plain, or a formula without stable, is a schema error")
    func homebrewDrift() {
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(Data(#"{"version":"1.2.3,456"}"#.utf8), for: .homebrewCask("x"))
        }
        #expect(throws: AppError.self) {
            try CLILatestVersionFetcher.parse(Data(#"{"versions":{"head":"HEAD"}}"#.utf8), for: .homebrewFormula("x"))
        }
    }

    @Test("a self-reported value needs no payload")
    func selfReported() throws {
        #expect(try CLILatestVersionFetcher.parse(Data(), for: .selfReported("v1.0.105")) == "1.0.105")
        #expect(try CLILatestVersionFetcher.parse(Data(), for: .selfReported(nil)) == nil)
    }

    // MARK: Requests

    @Test("requests go to the fixed public hosts with the app's User-Agent")
    func requests() throws {
        let f = fetcher()
        let npm = try #require(f.request(for: claude))
        #expect(npm.url?.absoluteString == "https://registry.npmjs.org/-/package/@anthropic-ai/claude-code/dist-tags")
        #expect(npm.value(forHTTPHeaderField: "User-Agent") == "ai-taskbar/test")
        #expect(npm.value(forHTTPHeaderField: "Authorization") == nil)
        let gh = try #require(f.request(for: opencode))
        #expect(gh.url?.absoluteString == "https://api.github.com/repos/anomalyco/opencode/releases/latest")
        #expect(gh.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        let cask = try #require(f.request(for: .homebrewCask("claude-code")))
        #expect(cask.url?.absoluteString == "https://formulae.brew.sh/api/cask/claude-code.json")
        let formula = try #require(f.request(for: .homebrewFormula("gemini-cli")))
        #expect(formula.url?.absoluteString == "https://formulae.brew.sh/api/formula/gemini-cli.json")
        let museReq = try #require(f.request(for: muse))
        #expect(museReq.url?.absoluteString == "https://api.meta.ai/muse-code/channels/muse-stable")
        #expect(f.request(for: .selfReported("1.0")) == nil)
    }

    @Test("names that could reshape the URL build no request")
    func refusedNames() {
        let f = fetcher()
        #expect(f.request(for: .npm(package: "../../evil", distTag: "latest")) == nil)
        #expect(f.request(for: .npm(package: "@x/y?z=1", distTag: "latest")) == nil)
        #expect(f.request(for: .githubRelease(repo: "a/b/../c")) == nil)
        #expect(f.request(for: .githubRelease(repo: "noslash")) == nil)
        #expect(f.request(for: .museChannel("muse-stable/../x")) == nil)
        #expect(f.request(for: .homebrewCask("../x")) == nil)
        #expect(f.request(for: .homebrewFormula("a/b")) == nil)
        #expect(f.request(for: .homebrewFormula("a..b")) == nil)
    }

    // MARK: Transport

    @Test("a 200 answer is decoded")
    func fetchesOK() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, data: Fixtures.data(Fixtures.npmClaudeCodeDistTags)) }
        defer { StubURLProtocol.reset() }
        #expect(try await fetcher().latest(claude) == "2.1.341")
        #expect(StubURLProtocol.captured.count == 1)
    }

    @Test("a non-2xx answer is an HTTP error")
    func httpError() async {
        StubURLProtocol.handler = { _ in .init(status: 404, data: Data("{}".utf8)) }
        defer { StubURLProtocol.reset() }
        await #expect(throws: AppError.http(status: 404, body: "")) {
            _ = try await self.fetcher().latest(self.opencode)
        }
    }

    @Test("a body over the cap is refused before decoding")
    func oversized() async {
        let big = Data(repeating: 0x20, count: CLILatestVersionFetcher.museMaximumBytes + 1)
        StubURLProtocol.handler = { _ in .init(status: 200, data: big) }
        defer { StubURLProtocol.reset() }
        await #expect(throws: AppError.self) {
            _ = try await self.fetcher().latest(self.muse)
        }
    }

    @Test("a self-reported source makes no request; a refused name throws")
    func noRequest() async throws {
        StubURLProtocol.handler = { _ in .init(status: 500, data: Data()) }
        defer { StubURLProtocol.reset() }
        #expect(try await fetcher().latest(.selfReported("1.0.105")) == "1.0.105")
        await #expect(throws: AppError.self) {
            _ = try await self.fetcher().latest(.githubRelease(repo: "bad"))
        }
        #expect(StubURLProtocol.captured.isEmpty)
    }
}
