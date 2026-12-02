import SwiftUI

@main struct KoolTVApp: App {
    @StateObject private var store = Store()
    var body: some Scene { WindowGroup { Home().environmentObject(store).task { await store.loadDefaultIfNeeded() } } }
}
struct Home: View {
    @EnvironmentObject var store: Store
    @State private var favorites = true
    @State private var query = ""
    @State private var playing: Channel?
    @State private var editing: Channel?
    @FocusState private var focusedChannel: String?
    @State private var lastChannel: String?
    @State private var settings = false
    @AppStorage("selectedCountry") private var country: String?
    @State private var category: String?
    @State private var deleting: Channel?
    @Namespace private var navigationScope
    var channels: [Channel] {
        let library = store.library
        let activeCountry = country.flatMap { store.countries.contains($0) ? $0 : nil }
        let list = favorites ? library.favorites.compactMap { store.channelsByID[$0] } : library.channels
        return list.filter { $0.matches(query, country: favorites ? nil : activeCountry, category: favorites ? nil : category) }
    }
    func filter(_ title: String, values: [String], selection: Binding<String?>) -> some View {
        Menu(selection.wrappedValue ?? title) {
            Button("All") { selection.wrappedValue = nil }
            ForEach(values, id: \.self) { value in
                Button(value) { selection.wrappedValue = value }
            }
        }
    }
    var body: some View {
        let visible = channels
        let starred = store.favoriteSet
        NavigationStack {
            HStack(alignment: .top, spacing: 60) {
                VStack(alignment: .leading, spacing: 28) {
                    Text("KoolTV").font(.largeTitle.bold())
                    Button { favorites = true; query = "" } label: { Label("Favourites", systemImage: favorites ? "star.fill" : "star") }
                    Button { favorites = false; query = "" } label: { Label("All channels", systemImage: "tv") }
                        .prefersDefaultFocus(visible.isEmpty, in: navigationScope)
                    Button { editing = Channel(id: "manual:" + UUID().uuidString, name: "") } label: { Label("Add channel", systemImage: "plus") }
                    Button("Settings") { settings = true }
                    Spacer()
                }.frame(width: 380).focusSection()
                VStack(alignment: .leading, spacing: 24) {
                    Text(favorites ? "Favourites" : "All channels").font(.largeTitle.bold())
                    TextField("Search channels", text: $query)
                    if !favorites && (!store.countries.isEmpty || !store.categories.isEmpty) {
                        HStack {
                            if !store.countries.isEmpty { filter("Country", values: store.countries, selection: $country) }
                            if !store.categories.isEmpty { filter("Category", values: store.categories, selection: $category) }
                        }
                    }
                    if let status = store.catalogueStatus { Text(status).font(.caption) }
                    if visible.isEmpty {
                        Text(favorites && store.library.favorites.isEmpty
                             ? "Browse All channels and hold Select on a channel to add a favourite."
                             : "No matching channels. Adjust the filters or load a catalogue in Settings.")
                            .foregroundStyle(.secondary)
                    }
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 20) {
                                ForEach(visible) { channel in
                                    Button {
                                        lastChannel = channel.id
                                        playing = channel
                                    } label: {
                                        HStack {
                                            if let logo = channel.logo {
                                                AsyncImage(url: logo) { image in image.resizable().scaledToFit() }
                                                    placeholder: { Image(systemName: "play.tv") }
                                                    .frame(width: 76, height: 48)
                                            } else {
                                                Image(systemName: "play.tv").frame(width: 76, height: 48)
                                            }
                                            Text(channel.name)
                                            if !channel.available { Text("Unavailable").font(.caption) }
                                            Spacer()
                                            if starred.contains(channel.id) { Image(systemName: "star.fill") }
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .accessibilityIdentifier("channel-" + channel.id)
                                    .prefersDefaultFocus(channel.id == visible.first?.id, in: navigationScope)
                                    .focused($focusedChannel, equals: channel.id)
                                    .contextMenu {
                                        Button(starred.contains(channel.id) ? "Remove favourite" : "Add favourite") {
                                            if favorites, let index = visible.firstIndex(where: { $0.id == channel.id }) {
                                                let rest = visible.filter { $0.id != channel.id }
                                                let target = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
                                                store.toggle(channel.id)
                                                if store.error == nil { focusedChannel = target }
                                            } else { store.toggle(channel.id) }
                                        }
                                        if favorites {
                                            Button("Move up") { store.move(channel.id, -1) }
                                            Button("Move down") { store.move(channel.id, 1) }
                                        }
                                        if channel.manual {
                                            Button("Edit channel") { editing = channel }
                                            Button("Delete channel") { deleting = channel }
                                        }
                                    }
                                }
                            }.padding(16)
                        }.focusSection()
                        .onChange(of: playing?.id) { before, after in
                            if before != nil, after == nil, let id = lastChannel {
                                proxy.scrollTo(id, anchor: .center)
                                focusedChannel = id
                            }
                        }
                    }
                    Text("Hold Select for channel options").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
            }.focusScope(navigationScope).padding(60)
            .onChange(of: store.countries) { _, next in
                if !next.isEmpty, let selected = country, !next.contains(selected) { country = nil }
            }
            .onChange(of: store.categories) { _, next in
                if let selected = category, !next.contains(selected) { category = nil }
            }
            .fullScreenCover(item: $playing, onDismiss: { focusedChannel = lastChannel }) { PlayerScreen(channel: $0) }
            .fullScreenCover(item: $editing) { Editor(channel: $0) }
            .fullScreenCover(isPresented: $settings) { SettingsScreen() }
            .confirmationDialog("Delete this channel and its favourite?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Delete", role: .destructive) { if let deleting { store.delete(deleting.id) } }
            }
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
    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var validURL: URL? {
        guard let u = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), https(u) else { return nil }
        return u
    }
    var body: some View {
        VStack(spacing: 30) {
            Text("Channel details").font(.largeTitle)
            TextField("Channel name", text: $name)
            TextField("Authorized HTTPS stream URL", text: $address)
            if let error = store.error { Text(error).foregroundStyle(.red) }
            Button("Save") {
                guard let url = validURL, !trimmedName.isEmpty else { return }
                store.add(Channel(id: channel.id, name: trimmedName, url: url))
                if store.error == nil { dismiss() }
            }.disabled(trimmedName.isEmpty || validURL == nil)
            Button("Cancel") { dismiss() }
        }.padding(80).onAppear { name = channel.name; address = channel.name.isEmpty ? "" : (channel.url?.absoluteString ?? "") }
    }
}
