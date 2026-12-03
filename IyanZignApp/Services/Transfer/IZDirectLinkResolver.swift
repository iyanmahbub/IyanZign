//
//  IZDirectLinkResolver.swift
//  IyanZign
//
//  Turns a pasted address into a package, source feed, or beta invitation. Web
//  release pages are resolved to their latest installable asset, while ordinary
//  addresses are classified by extension and response metadata.
//

import Foundation

/// Resolves direct links without letting the caller care which shape they have.
actor IZDirectLinkResolver {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Resolve `text`, throwing only when a web request itself fails.
    func resolve(_ text: String) async throws -> IZDirectLinkResolution {
        guard let url = Self.normalizedURL(text) else {
            return .unknown
        }
        if let beta = Self.betaURL(for: url) {
            return .beta(beta)
        }
        if let release = try await Self.releaseAsset(for: url, session: session) {
            return .package(release)
        }
        if Self.looksLikeSource(url) {
            return .source(url)
        }
        if Self.looksLikePackage(url) {
            return .package(url)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .source(url)
            }
            let mime = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if mime.contains("json") {
                return .source(url)
            }
            if mime.contains("octet-stream") || mime.contains("zip") || mime.contains("ipa") {
                return .package(url)
            }
        } catch {
            if Self.looksLikePackage(url) {
                return .package(url)
            }
        }
        return .source(url)
    }

    /// A normalized address, accepting the same shorthand as the source field.
    static func normalizedURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host() != nil else {
            return nil
        }
        return url
    }

    /// Classify an address without performing a request.
    static func classify(_ url: URL) -> IZDirectLinkResolution {
        if let beta = betaURL(for: url) {
            return .beta(beta)
        }
        if looksLikeSource(url) {
            return .source(url)
        }
        if looksLikePackage(url) {
            return .package(url)
        }
        return .unknown
    }

    // MARK: - Private

    private static func looksLikeSource(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        // A catalog feed is recognised by its extension or by the conventional
        // path segment; a client-specific scheme name is not part of the rule.
        return path.hasSuffix(".json") || path.contains("feed") || path.contains("source")
    }

    private static func looksLikePackage(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return path.hasSuffix(".ipa") || path.hasSuffix(".zip") || path.hasSuffix(".izbackup")
    }

    private static func betaURL(for url: URL) -> URL? {
        guard let host = url.host()?.lowercased() else {
            return nil
        }
        return host.contains("testflight") ? url : nil
    }

    private static func releaseAsset(for url: URL, session: URLSession) async throws -> URL? {
        guard let host = url.host()?.lowercased(), host == "github.com" else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[2] == "releases" else {
            return nil
        }
        let owner = parts[0]
        let repository = parts[1]
        let endpoint: String
        if parts.count >= 5, parts[3] == "tag" {
            let tag = parts[4].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[4]
            endpoint = "https://api.github.com/repos/\(owner)/\(repository)/releases/tags/\(tag)"
        } else {
            endpoint = "https://api.github.com/repos/\(owner)/\(repository)/releases/latest"
        }
        guard let apiURL = URL(string: endpoint) else {
            return nil
        }
        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = object["assets"] as? [[String: Any]] else {
            return nil
        }
        let links = assets.compactMap { asset -> URL? in
            guard let raw = asset["browser_download_url"] as? String else {
                return nil
            }
            return URL(string: raw)
        }
        return links.first { $0.path.lowercased().hasSuffix(".ipa") } ?? links.first
    }
}
