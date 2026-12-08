import SwiftUI

@main struct KoolTVApp: App {
    @StateObject private var store = Store(defaults: .standard)
    @StateObject private var epg = EPGStore(defaults: .standard)
    var body: some Scene {
        WindowGroup {
            Home()
                .environmentObject(store)
                .environmentObject(epg)
                .preferredColorScheme(.dark)
                .task {
                    await store.loadDefaultIfNeeded()
                    await store.refreshIfStale()
                    await epg.refreshIfConfigured()
                }
                .task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(60))
                        guard !Task.isCancelled else { break }
                        epg.tick()
                        await store.refreshIfStale()
                        await epg.refreshIfConfigured()
                    }
                }
        }
    }
}

private struct PlaybackSession: Identifiable {
    let id = UUID()
    let channels: [Channel]
    let initialChannel: Channel
}

struct Home: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var epg: EPGStore
    @StateObject private var preview = PreviewController()
    @State private var favorites = true
    @State private var query = ""
    @State private var playing: PlaybackSession?
    @State private var editing: Channel?
    @FocusState private var focusedChannel: String?
    @State private var lastChannel: String?
    @State private var settings = false
    @AppStorage("selectedCountry") private var country: String?
    @State private var category: String?
    @State private var deleting: Channel?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @Namespace private var navigationScope

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 28), count: 4)

    var channels: [Channel] {
        let library = store.library
        let activeCountry = country.flatMap { store.countries.contains($0) ? $0 : nil }
        let list = favorites ? library.favorites.compactMap { store.channelsByID[$0] } : library.channels
        return list.filter { $0.matches(query, country: favorites ? nil : activeCountry, category: favorites ? nil : category) }
    }

    private func filter(_ title: String, icon: String, values: [String], selection: Binding<String?>) -> some View {
        Menu {
            Button("All") { selection.wrappedValue = nil }
            ForEach(values, id: \.self) { value in
                Button(value) { selection.wrappedValue = value }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.callout)
                Text(selection.wrappedValue ?? title)
                    .font(.callout.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func toggleFavorite(_ channel: Channel, visible: [Channel]) {
        let wasFavorite = store.favoriteSet.contains(channel.id)
        if favorites, let index = visible.firstIndex(where: { $0.id == channel.id }) {
            let rest = visible.filter { $0.id != channel.id }
            let target = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
            store.toggle(channel.id)
            if store.error == nil { focusedChannel = target }
        } else {
            store.toggle(channel.id)
        }
        if store.error == nil {
            showToast(wasFavorite ? "Removed \(channel.name) from Favourites" : "★ Added \(channel.name) to Favourites")
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            toast = message
        }
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                toast = nil
            }
        }
    }

    private func syncPreview(visible: [Channel]) {
        let modalOpen = playing != nil || editing != nil || settings
        let target = focusedChannel.flatMap { store.channelsByID[$0] }
        preview.schedule(channel: target, provider: store.provider, enabled: !modalOpen)
    }

    var body: some View {
        let visible = channels
        let starred = store.favoriteSet
        let heroChannel = focusedChannel.flatMap { store.channelsByID[$0] } ?? visible.first

        NavigationStack {
            ZStack(alignment: .bottom) {
                Theme.background

                HStack(alignment: .top, spacing: 36) {
                    // Left Sidebar
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Theme.accent)
                                .frame(width: 14, height: 14)
                                .shadow(color: Theme.accent.opacity(0.8), radius: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("KoolTV")
                                    .font(.title2.weight(.black))
                                    .foregroundStyle(.white)
                                Text("LIVE TV")
                                    .font(.system(size: 13, weight: .bold))
                                    .tracking(2)
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 18)

                        Button {
                            favorites = true
                            query = ""
                        } label: {
                            HStack(spacing: 8) {
                                Label("Favourites", systemImage: favorites ? "star.fill" : "star")
                                    .font(.system(size: 24, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 6)
                                Text("\(store.library.favorites.count)")
                                    .font(.system(size: 19, weight: .bold))
                                    .monospacedDigit()
                                    .fixedSize()
                                    .opacity(0.7)
                            }
                        }
                        .buttonStyle(SidebarButtonStyle(selected: favorites))

                        Button {
                            favorites = false
                            query = ""
                        } label: {
                            HStack(spacing: 8) {
                                Label("All channels", systemImage: "tv")
                                    .font(.system(size: 24, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 6)
                                Text("\(store.library.channels.count)")
                                    .font(.system(size: 19, weight: .bold))
                                    .monospacedDigit()
                                    .fixedSize()
                                    .opacity(0.7)
                            }
                        }
                        .buttonStyle(SidebarButtonStyle(selected: !favorites))
                        .prefersDefaultFocus(visible.isEmpty, in: navigationScope)

                        Divider()
                            .overlay(Theme.border)
                            .padding(.vertical, 10)

                        Button {
                            preview.stop()
                            editing = Channel(id: "manual:" + UUID().uuidString, name: "")
                        } label: {
                            Label("Add channel", systemImage: "plus.circle")
                                .font(.system(size: 24, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .buttonStyle(SidebarButtonStyle(selected: false))

                        Button {
                            preview.stop()
                            settings = true
                        } label: {
                            Label("Settings", systemImage: "gearshape")
                                .font(.system(size: 24, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .buttonStyle(SidebarButtonStyle(selected: false))

                        Spacer()

                        VStack(alignment: .leading, spacing: 6) {
                            Label("Press Select to watch", systemImage: "play.fill")
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Label(favorites ? "Hold Select for options" : "Hold Select to favourite", systemImage: "star.fill")
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.horizontal, 8)
                    }
                    .frame(width: 350)
                    .padding(.vertical, 8)
                    .focusSection()

                    // Main Content Column
                    VStack(alignment: .leading, spacing: 20) {
                        HeroPreviewBar(
                            channel: heroChannel,
                            isFavorite: heroChannel.map { starred.contains($0.id) } ?? false,
                            nowNext: heroChannel.flatMap { epg.nowNext(for: $0) },
                            preview: preview
                        )

                        // Compact Search & Filter Bar
                        let isSkySearch = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "sky"
                        HStack(spacing: 18) {
                            TextField("Search channels", text: $query)
                                .frame(maxWidth: 420)

                            if !favorites {
                                if !store.countries.isEmpty {
                                    filter("Country", icon: "globe", values: store.countries, selection: $country)
                                }
                                Button {
                                    query = isSkySearch ? "" : "sky"
                                } label: {
                                    Label("Sky", systemImage: isSkySearch ? "xmark.circle.fill" : "magnifyingglass")
                                }
                                .buttonStyle(ActionPillButtonStyle(prominent: isSkySearch))

                                if !store.categories.isEmpty {
                                    filter("Category", icon: "tag", values: store.categories, selection: $category)
                                }
                            }

                            Spacer()

                            Text("\(visible.count) \(visible.count == 1 ? "channel" : "channels")")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.55))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.white.opacity(0.06)))
                        }
                        .focusSection()

                        if let status = store.catalogueStatus ?? epg.status {
                            HStack(spacing: 10) {
                                if status.hasPrefix("Loading") { ProgressView().scaleEffect(0.7).tint(.white) }
                                Text(status).font(.caption).foregroundStyle(.white.opacity(0.85))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Theme.surfaceElevated))
                        }

                        if visible.isEmpty {
                            VStack(spacing: 14) {
                                Image(systemName: favorites ? "star.slash" : "tv.slash")
                                    .font(.system(size: 48))
                                    .foregroundStyle(.white.opacity(0.3))
                                Text(favorites && store.library.favorites.isEmpty
                                     ? "No favourites yet"
                                     : "No matching channels")
                                    .font(.title3.bold())
                                    .foregroundStyle(.white.opacity(0.85))
                                Text(favorites && store.library.favorites.isEmpty
                                     ? "Open All channels and hold Select on any poster to add it to Favourites."
                                     : "Adjust your search or country filter, or refresh the catalogue in Settings.")
                                    .font(.callout)
                                    .foregroundStyle(.white.opacity(0.55))
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollViewReader { proxy in
                                ScrollView {
                                    LazyVGrid(columns: gridColumns, spacing: 28) {
                                        ForEach(visible) { channel in
                                            ChannelPosterButton(
                                                channel: channel,
                                                isFavorite: starred.contains(channel.id),
                                                isPreviewing: preview.activeChannelID == channel.id && preview.state == .playing,
                                                nowNext: epg.nowNext(for: channel),
                                                useContextMenu: favorites || channel.manual,
                                                onSelect: {
                                                    preview.stop()
                                                    lastChannel = channel.id
                                                    playing = PlaybackSession(channels: visible, initialChannel: channel)
                                                },
                                                onDirectFavorite: {
                                                    toggleFavorite(channel, visible: visible)
                                                },
                                                onToggleFavorite: { toggleFavorite(channel, visible: visible) },
                                                onMoveUp: { store.move(channel.id, -1) },
                                                onMoveDown: { store.move(channel.id, 1) },
                                                onEdit: {
                                                    preview.stop()
                                                    editing = channel
                                                },
                                                onDelete: { deleting = channel },
                                                inFavorites: favorites
                                            )
                                            .accessibilityIdentifier("channel-" + channel.id)
                                            .prefersDefaultFocus(channel.id == visible.first?.id, in: navigationScope)
                                            .focused($focusedChannel, equals: channel.id)
                                        }
                                    }
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 28)
                                }
                                .focusSection()
                                .onChange(of: playing?.id) { before, after in
                                    if before != nil, after == nil, let id = lastChannel {
                                        proxy.scrollTo(id, anchor: .center)
                                        focusedChannel = id
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .focusScope(navigationScope)
                .padding(.horizontal, 48)
                .padding(.vertical, 36)

                if let toast {
                    Text(toast)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(
                            Capsule()
                                .fill(Theme.surfaceElevated.opacity(0.96))
                                .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.55), lineWidth: 1.5))
                        )
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
                        .padding(.bottom, 36)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: focusedChannel) { _, _ in syncPreview(visible: visible) }
            .onChange(of: playing?.id) { _, _ in syncPreview(visible: visible) }
            .onChange(of: editing?.id) { _, _ in syncPreview(visible: visible) }
            .onChange(of: settings) { _, _ in syncPreview(visible: visible) }
            .onChange(of: store.countries) { _, next in
                if !next.isEmpty, let selected = country, !next.contains(selected) { country = nil }
            }
            .onChange(of: store.categories) { _, next in
                if let selected = category, !next.contains(selected) { category = nil }
            }
            .onDisappear { preview.stop() }
            .fullScreenCover(item: $playing, onDismiss: { focusedChannel = lastChannel }) { session in
                PlayerScreen(channels: session.channels, initialChannel: session.initialChannel) { zapped in
                    lastChannel = zapped.id
                }
            }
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

private struct ChannelPosterButton: View {
    let channel: Channel
    let isFavorite: Bool
    let isPreviewing: Bool
    let nowNext: EPGNowNext?
    let useContextMenu: Bool
    let onSelect: () -> Void
    let onDirectFavorite: () -> Void
    let onToggleFavorite: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let inFavorites: Bool

    @Environment(\.isFocused) private var isFocused
    @State private var suppressNextSelect = false

    var body: some View {
        let accent = Theme.accentColor(for: channel)
        let monogram = Theme.monogram(for: channel.name)

        let button = Button {
            if suppressNextSelect {
                suppressNextSelect = false
                return
            }
            onSelect()
        } label: {
            ZStack {
                // Subtle broadcast monogram watermark
                Text(monogram)
                    .font(.system(size: 86, weight: .black, design: .rounded))
                    .foregroundStyle(.white.opacity(0.06))
                    .offset(x: 56, y: 34)

                VStack(spacing: 0) {
                    // Top metadata row
                    HStack {
                        if isPreviewing {
                            HStack(spacing: 5) {
                                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                                Text("LIVE")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                        } else if let country = channel.country {
                            Text(country)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.black.opacity(0.35)))
                        }

                        Spacer()

                        if isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.gold)
                                .shadow(color: Theme.gold.opacity(0.6), radius: 6)
                        }
                    }

                    Spacer(minLength: 6)

                    // Centered channel title (or logo + title)
                    VStack(spacing: 6) {
                        if let logo = channel.logo {
                            AsyncImage(url: logo) { image in
                                image.resizable().scaledToFit()
                            } placeholder: {
                                EmptyView()
                            }
                            .frame(height: 40)
                        }

                        Text(channel.name)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(nowNext == nil ? 3 : 2)
                            .minimumScaleFactor(0.82)
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)

                        if !channel.available {
                            Text("Unavailable")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.red.opacity(0.95))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.black.opacity(0.45)))
                        }
                    }
                    .padding(.horizontal, 6)

                    Spacer(minLength: 6)

                    if let nowNext {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(nowNext.now.title)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.16))
                                    Capsule()
                                        .fill(Theme.accent)
                                        .frame(width: max(4, geo.size.width * nowNext.now.progress()))
                                }
                            }
                            .frame(height: 4)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 190)
        }
        .buttonStyle(PosterCardButtonStyle(accent: accent))

        Group {
            if useContextMenu {
                button.contextMenu {
                    Button(isFavorite ? "Remove favourite" : "Add favourite", action: onToggleFavorite)
                    if inFavorites {
                        Button("Move up", action: onMoveUp)
                        Button("Move down", action: onMoveDown)
                    }
                    if channel.manual {
                        Button("Edit channel", action: onEdit)
                        Button("Delete channel", action: onDelete)
                    }
                }
            } else {
                button.simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.55).onEnded { _ in
                        suppressNextSelect = true
                        onDirectFavorite()
                    }
                )
            }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { suppressNextSelect = false }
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
        ZStack {
            Theme.background

            VStack(alignment: .leading, spacing: 26) {
                Text(channel.name.isEmpty ? "Add Channel" : "Edit Channel")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)

                VStack(alignment: .leading, spacing: 18) {
                    Text("Stream details")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.7))
                    TextField("Channel name", text: $name)
                    TextField("Authorized HTTPS stream URL", text: $address)
                    if let error = store.error {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
                .padding(32)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Theme.surface)
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                )

                HStack(spacing: 20) {
                    Button("Save") {
                        guard let url = validURL, !trimmedName.isEmpty else { return }
                        store.add(Channel(id: channel.id, name: trimmedName, url: url))
                        if store.error == nil { dismiss() }
                    }
                    .buttonStyle(ActionPillButtonStyle(prominent: true))
                    .disabled(trimmedName.isEmpty || validURL == nil)

                    Button("Cancel") { dismiss() }
                        .buttonStyle(ActionPillButtonStyle())
                }
            }
            .frame(maxWidth: 960)
            .padding(64)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            name = channel.name
            address = channel.name.isEmpty ? "" : (channel.url?.absoluteString ?? "")
        }
    }
}
