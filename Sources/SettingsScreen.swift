import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var address = ""
    @State private var status = ""
    @State private var task: Task<Void, Never>?
    @State private var pending: Backup?
    @State private var confirmingReset = false

    private var sourceURL: URL? {
        guard let url = URL(string: source.trimmingCharacters(in: .whitespacesAndNewlines)), https(url) else { return nil }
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
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Settings").font(.largeTitle.bold())
                Text("Authorized Live TV provider").font(.title2)
                Button("Load Kool.to Live TV") {
                    source = KoolLive.catalogueURL.absoluteString
                    refresh(KoolLive.catalogueURL)
                }.disabled(task != nil)
                TextField("HTTPS catalogue URL", text: $source)
                Button("Load or refresh channels") {
                    guard let url = sourceURL else { return }
                    refresh(url)
                }.disabled(task != nil || sourceURL == nil)
                Text("Favourites backup").font(.title2)
                Text("Enter a private HTTPS file address you control. Export to a new file. Restore reads a saved file, including its order.")
                SecureField("HTTPS backup file URL", text: $address)
                HStack {
                    Button("Export") {
                        guard let url = backupURL else { return }
                        run {
                            _ = try await Transport.request(url, upload: JSONEncoder().encode(store.library.backup))
                            return "Backup uploaded."
                        }
                    }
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
                }.disabled(task != nil || backupURL == nil)
                if let backup = pending {
                    Text("Merge adds missing favourites at the end. Replace uses only the saved list and order.")
                    HStack {
                        Button("Merge") { restore(backup, replace: false) }
                        Button("Replace favourites") { restore(backup, replace: true) }
                        Button("Cancel restore") { pending = nil }
                    }
                }
                if store.needsRecovery {
                    Text("Local storage could not be read. Restore a backup above, or start fresh while keeping a copy of the unreadable file.")
                    Button("Start fresh…", role: .destructive) { confirmingReset = true }
                        .disabled(task != nil)
                }
                Text(status)
                if task != nil { Button("Cancel request") { task?.cancel() } }
                Button("Done") { dismiss() }
            }.padding(64)
        }.onAppear { source = (store.library.source ?? KoolLive.catalogueURL).absoluteString }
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
