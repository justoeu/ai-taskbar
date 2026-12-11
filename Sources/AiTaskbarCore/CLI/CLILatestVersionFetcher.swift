import Foundation

/// npm's `GET /-/package/<name>/dist-tags`: tag → version, nothing else.
public struct NpmDistTags: Decodable, Equatable, Sendable {
    public let tags: [String: String]

    public init(from decoder: Decoder) throws {
        tags = try decoder.singleValueContainer().decode([String: String].self)
    }
}

/// Homebrew's cask API: only `version` is read.
public struct HomebrewCaskSummary: Decodable, Equatable, Sendable {
    public let version: String
}

/// Homebrew's formula API: only `versions.stable` is read.
public struct HomebrewFormulaSummary: Decodable, Equatable, Sendable {
    public struct Versions: Decodable, Equatable, Sendable {
        public let stable: String?
    }
    public let versions: Versions
}

/// The three fields of a GitHub release this feature reads.
public struct GitHubReleaseSummary: Decodable, Equatable, Sendable {
    public let tagName: String
    public let draft: Bool?
    public let prerelease: Bool?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft
        case prerelease
    }
}

/// Muse's public channel manifest (`api.meta.ai/muse-code/channels/<c>`), the
/// same document its launcher polls. Only the channel and version are read;
/// the download URL is never followed.
public struct MuseChannelManifest: Decodable, Equatable, Sendable {
    public let channel: String
    public let version: String
}

/// Reads the newest published version of a CLI from its public feed. Fixed
/// hosts, no credentials, bounded reads, same-origin redirects only.
public struct CLILatestVersionFetcher: Sendable {
    static let npmMaximumBytes = 512 * 1024
    static let homebrewMaximumBytes = 512 * 1024
    static let githubMaximumBytes = 2 * 1024 * 1024
    static let museMaximumBytes = 64 * 1024

    private let http: HTTPClient
    private let userAgent: String

    public init(http: HTTPClient, userAgent: String) {
        self.http = http
        self.userAgent = userAgent
    }

    /// The request for a source, or nil for one that needs no lookup.
    /// Internal so tests can pin the exact URLs.
    func request(for source: CLILatestSource) -> URLRequest? {
        let url: URL?
        switch source {
        case let .npm(package, _):
            guard Self.isPackageName(package) else { return nil }
            url = URL(string: "https://registry.npmjs.org/-/package/\(package)/dist-tags")
        case let .homebrewCask(name):
            guard Self.isHomebrewName(name) else { return nil }
            url = URL(string: "https://formulae.brew.sh/api/cask/\(name).json")
        case let .homebrewFormula(name):
            guard Self.isHomebrewName(name) else { return nil }
            url = URL(string: "https://formulae.brew.sh/api/formula/\(name).json")
        case let .githubRelease(repo):
            guard Self.isRepo(repo) else { return nil }
            url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")
        case let .museChannel(channel):
            guard CLIVersionText.isMuseChannel(channel) else { return nil }
            url = URL(string: "https://api.meta.ai/muse-code/channels/\(channel)")
        case .selfReported:
            url = nil
        }
        guard let url else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if case .githubRelease = source {
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        } else {
            req.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        return req
    }

    /// The newest version, normalized; nil when the source has none.
    /// Throws on a transport error, a non-2xx answer or a reshaped payload.
    public func latest(_ source: CLILatestSource) async throws -> String? {
        try Task.checkCancellation()
        if case let .selfReported(value) = source {
            return CLIVersionText.normalized(value)
        }
        guard let req = request(for: source) else {
            throw AppError.schema("CLI version source refused: \(source)")
        }
        let cap: Int
        switch source {
        case .npm: cap = Self.npmMaximumBytes
        case .homebrewCask, .homebrewFormula: cap = Self.homebrewMaximumBytes
        case .githubRelease: cap = Self.githubMaximumBytes
        case .museChannel, .selfReported: cap = Self.museMaximumBytes
        }
        let (data, response) = try await http.sendBounded(req, maximumResponseBytes: cap)
        try Task.checkCancellation()
        guard (200..<300).contains(response.statusCode) else {
            throw AppError.http(status: response.statusCode, body: "")
        }
        return try Self.parse(data, for: source)
    }

    /// Pure decode step, shared by `latest` and the golden tests.
    public static func parse(_ data: Data, for source: CLILatestSource) throws -> String? {
        let decoder = JSONDecoder()
        do {
            switch source {
            case let .npm(_, tag):
                let tags = try decoder.decode(NpmDistTags.self, from: data)
                guard let version = CLIVersionText.normalized(tags.tags[tag]) else {
                    throw AppError.schema("npm dist-tag \(tag) missing or not a version")
                }
                return version
            case .homebrewCask:
                let cask = try decoder.decode(HomebrewCaskSummary.self, from: data)
                // A cask version can carry a build after a comma; not a version.
                guard let version = CLIVersionText.normalized(cask.version) else {
                    throw AppError.schema("Homebrew cask version is not a version")
                }
                return version
            case .homebrewFormula:
                let formula = try decoder.decode(HomebrewFormulaSummary.self, from: data)
                guard let version = CLIVersionText.normalized(formula.versions.stable) else {
                    throw AppError.schema("Homebrew formula has no stable version")
                }
                return version
            case .githubRelease:
                let release = try decoder.decode(GitHubReleaseSummary.self, from: data)
                // `/releases/latest` never returns these; refuse them anyway.
                guard release.draft != true, release.prerelease != true,
                      let version = CLIVersionText.normalized(release.tagName) else {
                    throw AppError.schema("GitHub release is not a stable version")
                }
                return version
            case let .museChannel(channel):
                let manifest = try decoder.decode(MuseChannelManifest.self, from: data)
                guard manifest.channel == channel, CLIVersionText.isMuseVersion(manifest.version),
                      let version = CLIVersionText.normalized(manifest.version) else {
                    throw AppError.schema("Muse channel manifest is not a version of \(channel)")
                }
                return version
            case let .selfReported(value):
                return CLIVersionText.normalized(value)
            }
        } catch let error as AppError {
            throw error
        } catch {
            throw AppError.schema("CLI version payload: \(error)")
        }
    }

    static func isPackageName(_ s: String) -> Bool {
        s.range(of: #"^(@[a-z0-9-]+/)?[a-z0-9][a-z0-9._-]{0,99}$"#, options: .regularExpression) != nil
    }

    static func isHomebrewName(_ s: String) -> Bool {
        s.range(of: #"^[a-z0-9][a-z0-9@._+-]{0,99}$"#, options: .regularExpression) != nil
            && !s.contains("..")
    }

    static func isRepo(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z0-9-]{1,39}/[A-Za-z0-9._-]{1,100}$"#, options: .regularExpression) != nil
    }
}
