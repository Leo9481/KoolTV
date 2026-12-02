import Foundation

protocol LiveProvider {
    func catalogue(at address: URL) async throws -> [Channel]
    func playback(for channel: Channel) async throws -> URL
}

enum Transport {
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
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, https(http.url), (200..<300).contains(http.statusCode),
              data.count <= 8_000_000 else { throw LibraryError.network }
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
        guard feed.version == 1, token(feed.provider), feed.provider != "manual" else { throw LibraryError.invalid }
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
        try Self.parse(await Transport.request(address))
    }
    func playback(for channel: Channel) async throws -> URL {
        struct Resolution: Decodable { let url: URL }
        if let resolver = channel.resolver {
            let data = try await Transport.request(resolver)
            let url = try JSONDecoder().decode(Resolution.self, from: data).url
            guard https(url) else { throw LibraryError.invalid }
            return url
        }
        guard let url = channel.url, https(url) else { throw LibraryError.unavailable }
        return url
    }
}
