import SwiftUI

@MainActor final class Store: ObservableObject {
    @Published private(set) var library = Library()
    @Published var error: String?
    @Published private(set) var catalogueStatus: String?
    let provider: any LiveProvider
    private let disk: LibraryDisk
    private var readable = true

    init(provider: any LiveProvider = JSONProvider(),
         file: URL = URL.cachesDirectory.appendingPathComponent("KoolTV/library.json"),
         legacy: URL = URL.applicationSupportDirectory.appendingPathComponent("KoolTV/library.json")) {
        self.provider = provider
        disk = LibraryDisk(file: file)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-KoolTVRemoteTest") {
            let channels = [Channel(id: "test:one", name: "One"), Channel(id: "test:two", name: "Two")]
            library = Library(channels: channels, favorites: channels.map(\.id))
            return
        }
        #endif
        let manager = FileManager.default
        for file in [disk.file, disk.previous, legacy] where manager.fileExists(atPath: file.path) {
            do {
                library = try Library.read(Data(contentsOf: file))
                if file != disk.file { try disk.write(library) }
                if file == disk.previous { error = "Recovered the previous saved library." }
                readable = true
                return
            } catch { readable = false; self.error = "Local library could not be loaded. Restore a backup in Settings." }
        }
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
                save(next)
            }
            catalogueStatus = nil
        } catch {
            catalogueStatus = Task.isCancelled ? nil : "Could not load Kool.to. Retry in Settings."
        }
    }

    @discardableResult func save(_ next: Library, recovering: Bool = false) -> Bool {
        guard readable || recovering else { error = "Restore a backup before saving changes."; return false }
        do {
            try disk.write(next)
            library = next
            if next.source != nil { catalogueStatus = nil }
            readable = true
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
