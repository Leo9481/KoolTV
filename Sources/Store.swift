import SwiftUI

@MainActor final class Store: ObservableObject {
    @Published private(set) var library = Library()
    @Published var error: String?
    @Published private(set) var catalogueStatus: String?
    private(set) var channelsByID: [String: Channel] = [:]
    private(set) var favoriteSet: Set<String> = []
    private(set) var countries: [String] = []
    private(set) var categories: [String] = []
    var needsRecovery: Bool { !readable }
    let provider: any LiveProvider
    private let disk: LibraryDisk
    private let defaults: UserDefaults?
    private static let favouritesBackupKey = "KoolTV.favouritesBackup"
    private var readable = true
    private var currentFileTrusted = false

    nonisolated static var defaultLibraryFile: URL {
        #if os(iOS)
        return URL.applicationSupportDirectory.appendingPathComponent("KoolTV/library.json")
        #else
        return URL.cachesDirectory.appendingPathComponent("KoolTV/library.json")
        #endif
    }

    init(provider: any LiveProvider = JSONProvider(),
         file: URL = Store.defaultLibraryFile,
         legacy: URL = URL.applicationSupportDirectory.appendingPathComponent("KoolTV/library.json"),
         defaults: UserDefaults? = nil) {
        self.provider = provider
        self.defaults = defaults
        disk = LibraryDisk(file: file)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-KoolTVRemoteTest") {
            let channels = [Channel(id: "test:one", name: "One"), Channel(id: "test:two", name: "Two")]
            library = Library(channels: channels, favorites: channels.map(\.id))
            rebuildIndexes()
            return
        }
        #endif
        let manager = FileManager.default
        for file in [disk.file, disk.previous, legacy] where manager.fileExists(atPath: file.path) {
            do {
                let loaded = try Library.read(Data(contentsOf: file))
                if file != disk.file { try disk.write(loaded) }
                library = loaded
                rebuildIndexes()
                if defaults?.data(forKey: Self.favouritesBackupKey) == nil && !loaded.favorites.isEmpty {
                    mirrorFavouritesToDefaults(loaded)
                }
                if file == disk.previous { error = "Recovered the previous saved library." }
                readable = true
                currentFileTrusted = true
                return
            } catch {
                readable = false
                currentFileTrusted = false
                self.error = "Local library could not be loaded. Restore a backup or start fresh in Settings."
            }
        }
        if readable, let data = defaults?.data(forKey: Self.favouritesBackupKey),
           let backup = try? JSONDecoder().decode(Backup.self, from: data),
           (try? backup.validate()) != nil, !backup.favourites.isEmpty {
            var restored = Library()
            if (try? restored.restore(backup, replace: true)) != nil {
                library = restored
                rebuildIndexes()
                try? disk.write(restored)
            }
        }
    }

    private func mirrorFavouritesToDefaults(_ value: Library) {
        guard let defaults else { return }
        guard let encoded = try? JSONEncoder().encode(value.backup), encoded.count <= 200_000 else { return }
        defaults.set(encoded, forKey: Self.favouritesBackupKey)
    }

    private func rebuildIndexes() {
        channelsByID = Dictionary(library.channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        favoriteSet = Set(library.favorites)
        countries = Array(Set(library.channels.compactMap(\.country))).sorted()
        categories = Array(Set(library.channels.compactMap(\.category))).sorted()
    }

    func loadDefaultIfNeeded() async {
        guard readable, library.source == nil, !library.channels.contains(where: { !$0.manual && $0.available }),
              catalogueStatus == nil else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-KoolTVRemoteTest") { return }
        #endif
        catalogueStatus = "Loading Kool.to live channels…"
        do {
            let channels = try await provider.catalogue(at: KoolLive.catalogueURL)
            try Task.checkCancellation()
            if library.source == nil {
                var next = library
                try next.apply(channels, from: KoolLive.catalogueURL)
                if !save(next) {
                    catalogueStatus = error ?? "Could not save Kool.to channels."
                    return
                }
                defaults?.set(Date().timeIntervalSince1970, forKey: Self.lastRefreshKey)
            }
            catalogueStatus = nil
        } catch {
            catalogueStatus = Task.isCancelled ? nil : "Could not load Kool.to. Retry in Settings."
        }
    }

    private static let lastRefreshKey = "KoolTV.lastCatalogueRefresh"

    func refreshIfStale(maxAge: TimeInterval = 6 * 3600) async {
        guard readable, let source = library.source, catalogueStatus == nil else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-KoolTVRemoteTest") { return }
        #endif
        let last = defaults?.double(forKey: Self.lastRefreshKey) ?? 0
        if last > 0 && Date().timeIntervalSince1970 - last < maxAge { return }
        do {
            let channels = try await provider.catalogue(at: source)
            try Task.checkCancellation()
            var next = library
            try next.apply(channels, from: source)
            if save(next) {
                defaults?.set(Date().timeIntervalSince1970, forKey: Self.lastRefreshKey)
            }
        } catch {
            // Silent background refresh: keep existing catalogue on transient errors.
        }
    }

    @discardableResult func reset() -> Bool {
        do {
            try disk.preserveCorrupted()
            let fresh = Library()
            try disk.write(fresh, trustedCurrent: false)
            library = fresh
            rebuildIndexes()
            defaults?.removeObject(forKey: Self.favouritesBackupKey)
            readable = true
            currentFileTrusted = true
            error = nil
            catalogueStatus = nil
            return true
        } catch {
            self.error = "Could not reset your library."
            return false
        }
    }

    @discardableResult func save(_ next: Library, recovering: Bool = false) -> Bool {
        guard readable || recovering else { error = "Restore a backup or start fresh in Settings before saving changes."; return false }
        do {
            try disk.write(next, trustedCurrent: currentFileTrusted && !recovering)
            library = next
            rebuildIndexes()
            mirrorFavouritesToDefaults(next)
            if next.source != nil { catalogueStatus = nil }
            readable = true
            currentFileTrusted = true
            error = nil
            return true
        } catch { self.error = "Could not save your library."; return false }
    }

    func add(_ channel: Channel) {
        var next = library
        if let i = next.channels.firstIndex(where: { $0.id == channel.id }) { next.channels[i] = channel }
        else { next.channels.append(channel) }
        save(next)
    }
    func delete(_ id: String) {
        var next = library
        next.channels.removeAll { $0.id == id && $0.manual }
        next.favorites.removeAll { $0 == id }
        save(next)
    }
    func toggle(_ id: String) {
        var next = library
        if next.favorites.contains(id) { next.favorites.removeAll { $0 == id } }
        else { next.favorites.append(id) }
        next.prune()
        save(next)
    }
    func move(_ id: String, _ offset: Int) {
        var next = library
        guard let i = next.favorites.firstIndex(of: id), next.favorites.indices.contains(i + offset) else { return }
        next.favorites.swapAt(i, i + offset)
        save(next)
    }
}
