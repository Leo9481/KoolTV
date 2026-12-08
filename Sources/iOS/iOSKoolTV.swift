import SwiftUI

@main struct KoolTViOSApp: App {
    @StateObject private var store = Store(defaults: .standard)
    @StateObject private var epg = EPGStore(defaults: .standard)

    var body: some Scene {
        WindowGroup {
            iOSRootView()
                .environmentObject(store)
                .environmentObject(epg)
                .preferredColorScheme(.dark)
                .tint(iOSTheme.accent)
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

struct iOSRootView: View {
    @EnvironmentObject var store: Store
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            iOSChannelBrowser(favoritesOnly: true)
                .tabItem {
                    Label("Favourites", systemImage: selectedTab == 0 ? "star.fill" : "star")
                }
                .badge(store.library.favorites.count)
                .tag(0)

            iOSChannelBrowser(favoritesOnly: false)
                .tabItem {
                    Label("All channels", systemImage: "tv")
                }
                .tag(1)

            iOSSettingsScreen()
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
                .tag(2)
        }
    }
}

private struct iOSPlaybackSession: Identifiable {
    let id = UUID()
    let channels: [Channel]
    let initialChannel: Channel
}

struct iOSChannelBrowser: View {
    let favoritesOnly: Bool

    @EnvironmentObject var store: Store
    @EnvironmentObject var epg: EPGStore
    @State private var query = ""
    @AppStorage("selectedCountry") private var country: String?
    @State private var category: String?
    @State private var session: iOSPlaybackSession?
    @State private var editing: Channel?
    @State private var deleting: Channel?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    private let columns = [GridItem(.adaptive(minimum: 155, maximum: 230), spacing: 14)]

    private var visible: [Channel] {
        let library = store.library
        let activeCountry = country.flatMap { store.countries.contains($0) ? $0 : nil }
        let list = favoritesOnly ? library.favorites.compactMap { store.channelsByID[$0] } : library.channels
        return list.filter {
            $0.matches(query, country: favoritesOnly ? nil : activeCountry, category: favoritesOnly ? nil : category)
        }
    }

    private func toggleFavorite(_ channel: Channel) {
        let wasFavorite = store.favoriteSet.contains(channel.id)
        store.toggle(channel.id)
        if store.error == nil {
            showToast(wasFavorite ? "Removed \(channel.name)" : "★ Added \(channel.name)")
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { toast = message }
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }

    var body: some View {
        let list = visible
        let starred = store.favoriteSet
        let isSkySearch = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "sky"

        NavigationStack {
            ZStack(alignment: .bottom) {
                iOSTheme.background

                VStack(spacing: 12) {
                    if !favoritesOnly {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                if !store.countries.isEmpty {
                                    Menu {
                                        Button("All") { country = nil }
                                        ForEach(store.countries, id: \.self) { value in
                                            Button(value) { country = value }
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "globe")
                                            Text(country ?? "Country")
                                                .lineLimit(1)
                                            Image(systemName: "chevron.down")
                                                .font(.caption2.weight(.bold))
                                        }
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .background(
                                            Capsule()
                                                .fill(country != nil ? iOSTheme.surfaceElevated : iOSTheme.surface)
                                                .overlay(Capsule().strokeBorder(iOSTheme.border, lineWidth: 1))
                                        )
                                    }
                                }

                                Button {
                                    query = isSkySearch ? "" : "sky"
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: isSkySearch ? "xmark.circle.fill" : "magnifyingglass")
                                        Text("Sky")
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(
                                        Capsule()
                                            .fill(isSkySearch ? iOSTheme.accent : iOSTheme.surface)
                                            .overlay(Capsule().strokeBorder(isSkySearch ? iOSTheme.accent : iOSTheme.border, lineWidth: 1))
                                    )
                                }

                                if !store.categories.isEmpty {
                                    Menu {
                                        Button("All") { category = nil }
                                        ForEach(store.categories, id: \.self) { value in
                                            Button(value) { category = value }
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "tag")
                                            Text(category ?? "Category")
                                                .lineLimit(1)
                                            Image(systemName: "chevron.down")
                                                .font(.caption2.weight(.bold))
                                        }
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .background(
                                            Capsule()
                                                .fill(iOSTheme.surface)
                                                .overlay(Capsule().strokeBorder(iOSTheme.border, lineWidth: 1))
                                        )
                                    }
                                }

                                Text("\(list.count)")
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.6))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(Color.white.opacity(0.06)))
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    if let status = store.catalogueStatus ?? epg.status {
                        HStack(spacing: 8) {
                            if status.hasPrefix("Loading") { ProgressView().tint(.white) }
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(iOSTheme.surfaceElevated))
                    }

                    if list.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: favoritesOnly ? "star.slash" : "tv.slash")
                                .font(.system(size: 40))
                                .foregroundStyle(.white.opacity(0.3))
                            Text(favoritesOnly && store.library.favorites.isEmpty
                                 ? "No favourites yet"
                                 : "No matching channels")
                                .font(.headline)
                                .foregroundStyle(.white.opacity(0.9))
                            Text(favoritesOnly && store.library.favorites.isEmpty
                                 ? "Open All channels and tap the star on any poster to add it to Favourites."
                                 : "Adjust your search or country filter, or refresh the catalogue in Settings.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.55))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(list) { channel in
                                    iOSChannelCard(
                                        channel: channel,
                                        isFavorite: starred.contains(channel.id),
                                        nowNext: epg.nowNext(for: channel),
                                        onPlay: {
                                            session = iOSPlaybackSession(channels: list, initialChannel: channel)
                                        },
                                        onToggleFavorite: { toggleFavorite(channel) }
                                    )
                                    .contextMenu {
                                        Button(starred.contains(channel.id) ? "Remove favourite" : "Add favourite") {
                                            toggleFavorite(channel)
                                        }
                                        if favoritesOnly {
                                            Button("Move earlier") { store.move(channel.id, -1) }
                                            Button("Move later") { store.move(channel.id, 1) }
                                        }
                                        if channel.manual {
                                            Button("Edit channel") { editing = channel }
                                            Button("Delete channel", role: .destructive) { deleting = channel }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                    }
                }

                if let toast {
                    Text(toast)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(
                            Capsule()
                                .fill(iOSTheme.surfaceElevated.opacity(0.96))
                                .overlay(Capsule().strokeBorder(iOSTheme.gold.opacity(0.55), lineWidth: 1))
                        )
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle(favoritesOnly ? "Favourites" : "All channels")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search channels")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editing = Channel(id: "manual:" + UUID().uuidString, name: "")
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .onChange(of: store.countries) { _, next in
                if !next.isEmpty, let selected = country, !next.contains(selected) { country = nil }
            }
            .onChange(of: store.categories) { _, next in
                if let selected = category, !next.contains(selected) { category = nil }
            }
            .fullScreenCover(item: $session) { active in
                iOSPlayerScreen(channels: active.channels, initialChannel: active.initialChannel)
            }
            .sheet(item: $editing) { ch in
                iOSEditor(channel: ch)
            }
            .confirmationDialog(
                "Delete this channel and its favourite?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
            ) {
                Button("Delete", role: .destructive) {
                    if let deleting { store.delete(deleting.id) }
                }
            }
            .alert("Storage error", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                Button("OK") { store.error = nil }
            } message: {
                Text(store.error ?? "")
            }
        }
    }
}

private struct iOSChannelCard: View {
    let channel: Channel
    let isFavorite: Bool
    let nowNext: EPGNowNext?
    let onPlay: () -> Void
    let onToggleFavorite: () -> Void

    var body: some View {
        let accent = iOSTheme.accentColor(for: channel)
        let monogram = iOSTheme.monogram(for: channel.name)

        ZStack {
            // Card Background
            ZStack {
                LinearGradient(
                    colors: [accent.opacity(0.32), iOSTheme.surface, iOSTheme.canvas.opacity(0.95)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                LinearGradient(
                    colors: [Color.white.opacity(0.08), .clear],
                    startPoint: .top,
                    endPoint: .center
                )
                Text(monogram)
                    .font(.system(size: 56, weight: .black, design: .rounded))
                    .foregroundStyle(.white.opacity(0.07))
                    .offset(x: 34, y: 20)
            }

            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    if let country = channel.country {
                        Text(country)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.black.opacity(0.38)))
                    }
                    Spacer()
                    Button(action: onToggleFavorite) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isFavorite ? iOSTheme.gold : .white.opacity(0.55))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.black.opacity(0.32)))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                VStack(spacing: 4) {
                    if let logo = channel.logo {
                        AsyncImage(url: logo) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            EmptyView()
                        }
                        .frame(height: 24)
                    }
                    Text(channel.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(nowNext == nil ? 3 : 2)
                        .minimumScaleFactor(0.82)
                        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)

                    if !channel.available {
                        Text("Unavailable")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red.opacity(0.95))
                    }
                }
                .padding(.horizontal, 4)

                Spacer(minLength: 4)

                if let nowNext {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(nowNext.now.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.80))
                            .lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.16))
                                Capsule()
                                    .fill(iOSTheme.accent)
                                    .frame(width: max(3, geo.size.width * nowNext.now.progress()))
                            }
                        }
                        .frame(height: 3)
                    }
                }
            }
            .padding(10)
        }
        .frame(height: 132)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 6, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture(perform: onPlay)
    }
}

struct iOSEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let channel: Channel
    @State private var name = ""
    @State private var address = ""

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validURL: URL? {
        guard let u = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), https(u) else { return nil }
        return u
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Stream details") {
                    TextField("Channel name", text: $name)
                    TextField("Authorized HTTPS stream URL", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let error = store.error {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(iOSTheme.background)
            .navigationTitle(channel.name.isEmpty ? "Add Channel" : "Edit Channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let url = validURL, !trimmedName.isEmpty else { return }
                        store.add(Channel(id: channel.id, name: trimmedName, url: url))
                        if store.error == nil { dismiss() }
                    }
                    .disabled(trimmedName.isEmpty || validURL == nil)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            name = channel.name
            address = channel.name.isEmpty ? "" : (channel.url?.absoluteString ?? "")
        }
    }
}

struct iOSSettingsScreen: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var epg: EPGStore
    @State private var source = ""
    @State private var epgAddress = ""
    @State private var address = ""
    @State private var status = ""
    @State private var task: Task<Void, Never>?
    @State private var pending: Backup?
    @State private var confirmingReset = false

    private var sourceURL: URL? {
        guard let url = URL(string: source.trimmingCharacters(in: .whitespacesAndNewlines)), https(url) else { return nil }
        return url
    }
    private var epgURL: URL? {
        guard let url = URL(string: epgAddress.trimmingCharacters(in: .whitespacesAndNewlines)), https(url) else { return nil }
        return url
    }
    private var backupURL: URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), https(url) else { return nil }
        return url
    }

    private func run(_ operation: @escaping @MainActor () async throws -> String) {
        guard task == nil else { return }
        status = "Connecting…"
        task = Task { @MainActor in
            defer { task = nil }
            do { status = try await operation() }
            catch { status = Task.isCancelled ? "Cancelled." : (error as? LibraryError)?.localizedDescription ?? "Request failed: \(error.localizedDescription)" }
        }
    }

    private func refresh(_ url: URL) {
        run {
            let channels = try await store.provider.catalogue(at: url)
            try Task.checkCancellation()
            var next = store.library
            try next.apply(channels, from: url)
            return store.save(next) ? "Loaded \(channels.count) channels." : store.error ?? "Save failed."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Authorized Live TV provider") {
                    Button("Load Kool.to Live TV") {
                        source = KoolLive.catalogueURL.absoluteString
                        refresh(KoolLive.catalogueURL)
                    }
                    .disabled(task != nil)

                    TextField("HTTPS catalogue URL", text: $source)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Load or refresh channels") {
                        guard let url = sourceURL else { return }
                        refresh(url)
                    }
                    .disabled(task != nil || sourceURL == nil)
                }

                Section {
                    Button("Load Italy TV Guide") {
                        epgAddress = EPGStore.defaultItalyURL.absoluteString
                        run { await epg.load(from: EPGStore.defaultItalyURL) }
                    }
                    .disabled(task != nil)

                    TextField("HTTPS XMLTV URL (.xml or .xml.gz)", text: $epgAddress)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Load custom TV Guide") {
                        guard let url = epgURL else { return }
                        run { await epg.load(from: url) }
                    }
                    .disabled(task != nil || epgURL == nil)

                    if !epg.savedURLString.isEmpty || epg.loadedChannelCount > 0 {
                        Button("Clear TV Guide", role: .destructive) {
                            epg.clear()
                            epgAddress = ""
                            status = "Cleared TV Guide."
                        }
                        .disabled(task != nil)
                    }
                } header: {
                    Text(epg.loadedChannelCount > 0 ? "TV Guide (\(epg.loadedChannelCount) channels)" : "TV Guide (XMLTV EPG)")
                } footer: {
                    Text("Automatically loads the Italian XMLTV guide on launch, or enter any custom HTTPS .xml / .xml.gz URL.")
                }

                Section {
                    SecureField("HTTPS backup file URL", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Export favourites") {
                        guard let url = backupURL else { return }
                        run {
                            _ = try await Transport.request(url, upload: JSONEncoder().encode(store.library.backup))
                            return "Backup uploaded."
                        }
                    }
                    .disabled(task != nil || backupURL == nil)

                    Button("Restore…") {
                        guard let url = backupURL else { return }
                        run {
                            let data = try await Transport.request(url)
                            let backup = try JSONDecoder().decode(Backup.self, from: data)
                            try backup.validate()
                            try Task.checkCancellation()
                            pending = backup
                            return "Loaded \(backup.favourites.count) favourites."
                        }
                    }
                    .disabled(task != nil || backupURL == nil)

                    if let backup = pending {
                        Button("Merge favourites") { restore(backup, replace: false) }
                        Button("Replace favourites", role: .destructive) { restore(backup, replace: true) }
                        Button("Cancel restore") { pending = nil }
                    }
                } header: {
                    Text("Favourites backup")
                } footer: {
                    Text("Enter a private HTTPS file address you control. Export uploads your favourites list; Restore reads it back including its order.")
                }

                if store.needsRecovery {
                    Section("Storage recovery") {
                        Text("Local storage could not be read. Restore a backup above, or start fresh while keeping a copy of the unreadable file.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button("Start fresh…", role: .destructive) { confirmingReset = true }
                            .disabled(task != nil)
                    }
                }

                if !status.isEmpty || task != nil {
                    Section("Status") {
                        HStack {
                            if task != nil { ProgressView() }
                            Text(status)
                        }
                        if task != nil {
                            Button("Cancel request", role: .cancel) { task?.cancel() }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(iOSTheme.background)
            .navigationTitle("Settings")
            .onAppear {
                source = (store.library.source ?? KoolLive.catalogueURL).absoluteString
                epgAddress = epg.savedURLString
            }
            .onDisappear { task?.cancel() }
            .onChange(of: address) { _, _ in pending = nil }
            .confirmationDialog("Start a fresh library? The unreadable file will be preserved.", isPresented: $confirmingReset) {
                Button("Start fresh", role: .destructive) {
                    status = store.reset() ? "Started a fresh library. The damaged file was preserved." : store.error ?? "Reset failed."
                }
            }
        }
    }

    private func restore(_ backup: Backup, replace: Bool) {
        var next = store.library
        do {
            try next.restore(backup, replace: replace)
            status = store.save(next, recovering: replace) ? "Restored favourites." : store.error ?? "Save failed."
        } catch { status = "Invalid backup." }
        pending = nil
    }
}
