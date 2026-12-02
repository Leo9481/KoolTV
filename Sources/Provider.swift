import Foundation

protocol LiveProvider {
    func catalogue(at address: URL) async throws -> [Channel]
    func playback(for channel: Channel) async throws -> URL
}

enum Transport {
    static let maxBytes = 8_000_000
    private static let session = URLSession(configuration: .ephemeral)

    static func request(_ address: URL, upload: Data? = nil) async throws -> Data {
        guard https(address) else { throw LibraryError.invalid }
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if let upload {
            request.httpMethod = "PUT"
            request.httpBody = upload
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("*", forHTTPHeaderField: "If-None-Match")
        }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, https(http.url), (200..<300).contains(http.statusCode),
              http.expectedContentLength <= Int64(maxBytes) else { throw LibraryError.network }
        var data = Data()
        if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
        for try await byte in bytes {
            if data.count >= maxBytes { throw LibraryError.network }
            data.append(byte)
        }
        return data
    }
}

struct JSONProvider: LiveProvider {
    struct Feed: Decodable {
        struct Entry: Decodable {
            let id, name: String
            let country, category: String?
            let logo, stream, resolver: URL?
        }
        let version: Int
        let provider: String
        let channels: [Entry]
    }
    static func parse(_ data: Data) throws -> [Channel] {
        let feed = try JSONDecoder().decode(Feed.self, from: data)
        guard feed.version == 1, token(feed.provider), !["manual", "kool-live"].contains(feed.provider) else { throw LibraryError.invalid }
        guard !feed.channels.isEmpty else { throw LibraryError.empty }
        var ids = Set<String>()
        return try feed.channels.map { entry in
            guard token(entry.id), ids.insert(entry.id).inserted, !entry.name.isEmpty,
                  (entry.stream == nil) != (entry.resolver == nil), https(entry.stream ?? entry.resolver),
                  entry.logo == nil || https(entry.logo) else { throw LibraryError.invalid }
            return Channel(id: feed.provider + ":" + entry.id, name: entry.name, country: entry.country,
                           category: entry.category, logo: entry.logo, url: entry.stream, resolver: entry.resolver)
        }
    }
    func catalogue(at address: URL) async throws -> [Channel] {
        if address == KoolLive.catalogueURL { return try await KoolLive.load() }
        return try Self.parse(await Transport.request(address))
    }
    func playback(for channel: Channel) async throws -> URL {
        struct Resolution: Decodable { let url: URL }
        if let resolver = channel.resolver {
            let data = try await Transport.request(resolver)
            let url = try JSONDecoder().decode(Resolution.self, from: data).url
            let providerMedia = channel.id.hasPrefix("kool-live:") &&
                KoolLive.isResolver(resolver) && url.scheme?.lowercased() == "http" &&
                !(url.host ?? "").isEmpty && url.user == nil && url.password == nil
            guard https(url) || providerMedia else { throw LibraryError.invalid }
            return url
        }
        guard let url = channel.url, https(url) else { throw LibraryError.unavailable }
        return url
    }
}

enum KoolLive {
    static let catalogueURL = URL(string: "https://kool.to/live/catalog/live/channels.json")!
    static let maxPages = 500
    private static let resolveURL = URL(string: "https://kool.to/live/resolve")!

    static func isResolver(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "kool.to" &&
            url.port == nil && url.path == resolveURL.path
    }

    private struct Page: Decodable {
        struct Item: Decodable {
            let id, name, type, url: String?
            let tags: [String]?
        }
        let items: [Item]
        let nextCursor: String?
    }

    static func load(fetch: (URL) async throws -> Data = { try await Transport.request($0) }) async throws -> [Channel] {
        var address = catalogueURL
        var cursors = Set<String>()
        var ids = Set<String>()
        var channels: [Channel] = []
        while true {
            try Task.checkCancellation()
            let page = try JSONDecoder().decode(Page.self, from: await fetch(address))
            for item in page.items where item.type == "live" {
                guard let id = item.id, token(id),
                      let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                      let rawURL = item.url, let url = URL(string: rawURL),
                      https(url), url.host?.lowercased() == "kool.to",
                      url.path.hasPrefix("/live/play/") else { continue }
                if ids.insert(id).inserted {
                    let resolver = resolveURL.appending(queryItems: [URLQueryItem(name: "url", value: url.absoluteString)])
                    channels.append(Channel(id: "kool-live:" + id, name: name, country: item.tags?.first,
                                            resolver: resolver))
                }
            }
            guard let cursor = page.nextCursor, !cursor.isEmpty else { break }
            guard cursors.count < maxPages, cursors.insert(cursor).inserted, !page.items.isEmpty else { throw LibraryError.invalid }
            address = catalogueURL.appending(queryItems: [URLQueryItem(name: "cursor", value: cursor)])
        }
        guard !channels.isEmpty else { throw LibraryError.empty }
        return channels
    }
}
