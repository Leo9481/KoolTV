import Foundation

enum LibraryError: String, LocalizedError {
    case invalid = "Invalid or unsupported library, catalogue, or backup."
    case empty = "This catalogue is empty. Your previous channels have been kept."
    case unavailable = "This channel is currently unavailable. Refresh the catalogue or check its settings."
    case network = "The server could not complete the request. Check the HTTPS address and try again."
    var errorDescription: String? { rawValue }
}

func https(_ url: URL?) -> Bool {
    guard let url else { return false }
    return url.scheme?.lowercased() == "https" && !(url.host ?? "").isEmpty && url.user == nil && url.password == nil
}

func token(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 120 && value.utf8.allSatisfy {
        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,95].contains($0)
    }
}

struct Channel: Codable, Identifiable {
    var id: String
    var name: String
    var country: String?
    var category: String?
    var logo: URL?
    var url: URL?
    var resolver: URL?
    var manual: Bool { id.hasPrefix("manual:") }
    var available: Bool { url != nil || resolver != nil }
    func matches(_ query: String, country: String?, category: String?) -> Bool {
        (query.isEmpty || name.localizedCaseInsensitiveContains(query)) &&
        (country == nil || self.country == country) && (category == nil || self.category == category)
    }
}

struct Bookmark: Codable {
    let id: String
    let name: String
    init(_ channel: Channel) { id = channel.id; name = channel.name }
}

struct Backup: Codable {
    var version = 1
    var favourites: [Bookmark]
    func validate() throws {
        guard version == 1, Set(favourites.map(\.id)).count == favourites.count,
              favourites.allSatisfy({ item in
                  let parts = item.id.components(separatedBy: ":")
                  return parts.count == 2 && parts.allSatisfy(token) && !item.name.isEmpty &&
                      (parts[0] != "manual" || UUID(uuidString: parts[1]) != nil)
              }) else { throw LibraryError.invalid }
    }
}

struct Library: Codable {
    var version = 2
    var channels: [Channel] = []
    var favorites: [String] = []
    var source: URL?

    var backup: Backup {
        let index = Dictionary(channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Backup(favourites: favorites.compactMap { index[$0].map(Bookmark.init) })
    }

    mutating func restore(_ backup: Backup, replace: Bool) throws {
        try backup.validate()
        var ids = Set(channels.map(\.id))
        if replace { favorites = [] }
        var selected = Set(favorites)
        for item in backup.favourites {
            if ids.insert(item.id).inserted { channels.append(Channel(id: item.id, name: item.name)) }
            if selected.insert(item.id).inserted { favorites.append(item.id) }
        }
        prune()
    }

    mutating func prune() {
        let kept = Set(favorites)
        channels.removeAll { !$0.available && !kept.contains($0.id) }
    }

    mutating func apply(_ catalogue: [Channel], from address: URL) throws {
        var seen = Set<String>()
        let unique = catalogue.filter { seen.insert($0.id).inserted }
        guard !unique.isEmpty else { throw LibraryError.empty }
        let incoming = Set(unique.map(\.id))
        let kept = Set(favorites)
        channels = channels.compactMap { old in
            if old.manual { return old }
            guard kept.contains(old.id), !incoming.contains(old.id) else { return nil }
            return Channel(id: old.id, name: old.name, country: old.country, category: old.category)
        } + unique
        source = address
    }

    func validate() throws {
        let ids = Set(channels.map(\.id))
        guard ids.count == channels.count, Set(favorites).isSubset(of: ids),
              Set(favorites).count == favorites.count else { throw LibraryError.invalid }
        try Backup(favourites: channels.map(Bookmark.init)).validate()
    }

    static func read(_ data: Data) throws -> Library {
        struct Header: Decodable { let version: Int? }
        struct Legacy: Decodable {
            struct Entry: Decodable { let id: UUID; let name: String; let url: URL }
            let channels: [Entry]
            let favorites: [UUID]
        }
        let decoder = JSONDecoder()
        let value: Library
        if let version = try decoder.decode(Header.self, from: data).version {
            guard version == 2 else { throw LibraryError.invalid }
            value = try decoder.decode(Self.self, from: data)
        } else {
            let old = try decoder.decode(Legacy.self, from: data)
            value = Library(channels: old.channels.map {
                Channel(id: "manual:" + $0.id.uuidString, name: $0.name, url: $0.url)
            }, favorites: old.favorites.map { "manual:" + $0.uuidString })
        }
        try value.validate()
        return value
    }
}

struct LibraryDisk {
    let file: URL
    var previous: URL { file.appendingPathExtension("previous") }
    var corrupted: URL { file.appendingPathExtension("corrupted") }

    func preserveCorrupted() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        for candidate in [file, previous] where manager.fileExists(atPath: candidate.path) {
            let destination = candidate == file ? corrupted : previous.appendingPathExtension("corrupted")
            let data = try Data(contentsOf: candidate)
            try data.write(to: destination, options: .atomic)
        }
    }

    func write(_ value: Library, trustedCurrent: Bool = false) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try value.validate()
        let bytes = try JSONEncoder().encode(value)
        if manager.fileExists(atPath: file.path) {
            let current = try Data(contentsOf: file)
            if trustedCurrent || (try? Library.read(current)) != nil {
                try current.write(to: previous, options: .atomic)
            }
        }
        try bytes.write(to: file, options: .atomic)
    }
}
