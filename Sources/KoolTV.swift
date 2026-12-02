import SwiftUI
import AVKit

struct Channel: Codable, Identifiable {
    var id = UUID()
    var name: String
    var url: URL
}
struct Library: Codable {
    var channels: [Channel] = []
    var favorites: [UUID] = []
}
@MainActor final class Store: ObservableObject {
    @Published private(set) var library = Library()
    @Published var error: String?
    private let file = URL.applicationSupportDirectory.appendingPathComponent("KoolTV/library.json")
    private var readable = true
    init() {
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: file))
            }
        } catch { readable = false; self.error = error.localizedDescription }
    }
    func save(_ next: Library) {
        guard readable else { error = "Existing library unreadable; refusing to overwrite."; return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            library = next
        } catch { self.error = error.localizedDescription }
    }
    func add(_ channel: Channel) {
        var next = library
        if let i = next.channels.firstIndex(where: { $0.id == channel.id }) { next.channels[i] = channel }
        else { next.channels.append(channel) }
        save(next)
    }
    func toggle(_ id: UUID) {
        var next = library
        if next.favorites.contains(id) { next.favorites.removeAll { $0 == id } }
        else { next.favorites.append(id) }
        save(next)
    }
    func move(_ id: UUID, _ offset: Int) {
        var next = library
        guard let i = next.favorites.firstIndex(of: id), next.favorites.indices.contains(i + offset) else { return }
        next.favorites.swapAt(i, i + offset)
        save(next)
    }
}
@main struct KoolTVApp: App {
    @StateObject private var store = Store()
    var body: some Scene { WindowGroup { Home().environmentObject(store) } }
}
struct Home: View {
    @EnvironmentObject var store: Store
    @State private var favorites = true
    @State private var query = ""
    @State private var playing: Channel?
    @State private var editing: Channel?
    @FocusState private var focusedChannel: UUID?
    @State private var lastChannel: UUID?
    var channels: [Channel] {
        let list = favorites ? store.library.favorites.compactMap { id in store.library.channels.first { $0.id == id } } : store.library.channels
        return query.isEmpty ? list : list.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        NavigationStack {
            HStack(alignment: .top, spacing: 60) {
                VStack(alignment: .leading, spacing: 28) {
                    Text("KoolTV").font(.largeTitle.bold())
                    Button { favorites = true; query = "" } label: { Label("Favourites", systemImage: favorites ? "star.fill" : "star") }
                    Button { favorites = false; query = "" } label: { Label("All channels", systemImage: "tv") }
                    Button { editing = Channel(name: "", url: URL(string: "https://example.com")!) } label: { Label("Add channel", systemImage: "plus") }
                    Spacer()
                }.frame(width: 380).focusSection()
                VStack(alignment: .leading, spacing: 24) {
                    Text(favorites ? "Favourites" : "All channels").font(.largeTitle.bold())
                    TextField("Search channels", text: $query)
                    if channels.isEmpty { Text("No channels. Add an authorized stream to get started.").foregroundStyle(.secondary) }
                    ScrollView {
                        LazyVStack(spacing: 20) {
                            ForEach(channels) { channel in
                                Button {
                                    lastChannel = channel.id
                                    playing = channel
                                } label: {
                                    HStack {
                                        Image(systemName: "play.tv")
                                        Text(channel.name)
                                        Spacer()
                                        if store.library.favorites.contains(channel.id) { Image(systemName: "star.fill") }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .focused($focusedChannel, equals: channel.id)
                                .contextMenu {
                                    Button(store.library.favorites.contains(channel.id) ? "Remove favourite" : "Add favourite") { store.toggle(channel.id) }
                                    if favorites {
                                        Button("Move up") { store.move(channel.id, -1) }
                                        Button("Move down") { store.move(channel.id, 1) }
                                    }
                                    Button("Edit channel") { editing = channel }
                                }
                            }
                        }.padding(16)
                    }.focusSection()
                    Text("Hold Select for channel options").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
            }.padding(60)
            .fullScreenCover(item: $playing, onDismiss: { focusedChannel = lastChannel }) { PlayerScreen(channel: $0) }
            .fullScreenCover(item: $editing) { Editor(channel: $0) }
            .alert("Storage error", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                Button("OK") { store.error = nil }
            } message: { Text(store.error ?? "") }
        }
    }
}
struct Editor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let channel: Channel
    @State private var name = ""
    @State private var address = ""
    var validURL: URL? {
        guard let u = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), u.scheme == "https", u.host != nil else { return nil }
        return u
    }
    var body: some View {
        VStack(spacing: 30) {
            Text("Channel details").font(.largeTitle)
            TextField("Channel name", text: $name)
            TextField("Authorized HTTPS stream URL", text: $address)
            Button("Save") {
                guard let url = validURL else { return }
                store.add(Channel(id: channel.id, name: name, url: url))
                if store.error == nil { dismiss() }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || validURL == nil)
            Button("Cancel") { dismiss() }
        }.padding(80).onAppear { name = channel.name; address = channel.name.isEmpty ? "" : channel.url.absoluteString }
    }
}
struct PlayerScreen: View {
    let channel: Channel
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player: player).ignoresSafeArea()
            .onAppear { let p = AVPlayer(url: channel.url); player = p; p.play() }
            .onDisappear { player?.pause(); player = nil }
    }
}
