import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var epg: EPGStore
    @Environment(\.dismiss) private var dismiss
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

    func run(_ operation: @escaping @MainActor () async throws -> String) {
        guard task == nil else { return }
        status = "Connecting…"
        task = Task { @MainActor in
            defer { task = nil }
            do { status = try await operation() }
            catch { status = Task.isCancelled ? "Cancelled." : (error as? LibraryError)?.localizedDescription ?? "Request failed. Check the address, server permissions and file format." }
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
        ZStack {
            Theme.background

            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack {
                        Text("Settings")
                            .font(.largeTitle.bold())
                            .foregroundStyle(.white)
                        Spacer()
                        Button("Done") { dismiss() }
                            .buttonStyle(ActionPillButtonStyle())
                    }

                    // Live TV Provider section
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Authorized Live TV provider")
                            .font(.title3.bold())
                            .foregroundStyle(.white)

                        Button("Load Kool.to Live TV") {
                            source = KoolLive.catalogueURL.absoluteString
                            refresh(KoolLive.catalogueURL)
                        }
                        .buttonStyle(ActionPillButtonStyle(prominent: true))
                        .disabled(task != nil)

                        TextField("HTTPS catalogue URL", text: $source)

                        Button("Load or refresh channels") {
                            guard let url = sourceURL else { return }
                            refresh(url)
                        }
                        .buttonStyle(ActionPillButtonStyle())
                        .disabled(task != nil || sourceURL == nil)
                    }
                    .padding(30)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Theme.surface)
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                    )

                    // TV Guide (XMLTV EPG) section
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Text("TV Guide (XMLTV EPG)")
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                            Spacer()
                            if epg.loadedChannelCount > 0 {
                                Text("\(epg.loadedChannelCount) channels matched")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                        Text("Automatically loads the Italian XMLTV guide on launch, or paste any custom HTTPS .xml / .xml.gz URL below.")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.65))
                        Button("Load Italy TV Guide") {
                            epgAddress = EPGStore.defaultItalyURL.absoluteString
                            run { await epg.load(from: EPGStore.defaultItalyURL) }
                        }
                        .buttonStyle(ActionPillButtonStyle(prominent: true))
                        .disabled(task != nil)

                        TextField("HTTPS XMLTV URL (.xml or .xml.gz)", text: $epgAddress)
                        HStack(spacing: 18) {
                            Button("Load custom TV Guide") {
                                guard let url = epgURL else { return }
                                run { await epg.load(from: url) }
                            }
                            .buttonStyle(ActionPillButtonStyle())
                            .disabled(task != nil || epgURL == nil)

                            if !epg.savedURLString.isEmpty || epg.loadedChannelCount > 0 {
                                Button("Clear TV Guide") {
                                    epg.clear()
                                    epgAddress = ""
                                    status = "Cleared TV Guide."
                                }
                                .buttonStyle(ActionPillButtonStyle(destructive: true))
                                .disabled(task != nil)
                            }
                        }
                    }
                    .padding(30)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Theme.surface)
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                    )

                    // Favourites Backup section
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Favourites backup")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                        Text("Enter a private HTTPS file address you control. Export to a new file. Restore reads a saved file, including its order.")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.65))
                        SecureField("HTTPS backup file URL", text: $address)
                        HStack(spacing: 18) {
                            Button("Export") {
                                guard let url = backupURL else { return }
                                run {
                                    _ = try await Transport.request(url, upload: JSONEncoder().encode(store.library.backup))
                                    return "Backup uploaded."
                                }
                            }
                            .buttonStyle(ActionPillButtonStyle())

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
                            .buttonStyle(ActionPillButtonStyle())
                        }
                        .disabled(task != nil || backupURL == nil)

                        if let backup = pending {
                            Text("Merge adds missing favourites at the end. Replace uses only the saved list and order.")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.75))
                            HStack(spacing: 18) {
                                Button("Merge") { restore(backup, replace: false) }
                                    .buttonStyle(ActionPillButtonStyle(prominent: true))
                                Button("Replace favourites") { restore(backup, replace: true) }
                                    .buttonStyle(ActionPillButtonStyle(destructive: true))
                                Button("Cancel restore") { pending = nil }
                                    .buttonStyle(ActionPillButtonStyle())
                            }
                        }
                    }
                    .padding(30)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Theme.surface)
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                    )

                    if store.needsRecovery {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Storage recovery")
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                            Text("Local storage could not be read. Restore a backup above, or start fresh while keeping a copy of the unreadable file.")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.7))
                            Button("Start fresh…", role: .destructive) { confirmingReset = true }
                                .buttonStyle(ActionPillButtonStyle(destructive: true))
                                .disabled(task != nil)
                        }
                        .padding(30)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Theme.surface)
                                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.red.opacity(0.35), lineWidth: 1))
                        )
                    }

                    if !status.isEmpty || task != nil {
                        HStack(spacing: 18) {
                            if task != nil { ProgressView().tint(.white) }
                            if !status.isEmpty {
                                Text(status)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                            Spacer()
                            if task != nil {
                                Button("Cancel request") { task?.cancel() }
                                    .buttonStyle(ActionPillButtonStyle())
                            }
                        }
                        .padding(24)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Theme.surfaceElevated)
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                        )
                    }
                }
                .frame(maxWidth: 1080)
                .padding(64)
            }
        }
        .preferredColorScheme(.dark)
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

    private func restore(_ backup: Backup, replace: Bool) {
        var next = store.library
        do {
            try next.restore(backup, replace: replace)
            status = store.save(next, recovering: replace) ? "Restored favourites." : store.error ?? "Save failed."
        } catch { status = "Invalid backup." }
        pending = nil
    }
}
