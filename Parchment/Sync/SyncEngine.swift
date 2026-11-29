import Foundation
import Combine
import SwiftUI

/// Two-way sync between this device (an iPad or a Mac) and the folder the user picked in their
/// cloud. Two devices sync with each other by syncing with the same folder.
///
/// Each notebook is stored remotely as one `.parchment` file. On every sync:
/// - notebooks edited here are uploaded,
/// - files edited elsewhere are downloaded,
/// - if both changed, the cloud version is kept as a "(conflict)" copy so nothing is lost,
/// - new files in the folder (from another device) are added to the library.
/// Deleting a notebook never deletes the cloud copy.
@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    enum Status: Equatable {
        case idle
        case syncing(String)
        case synced(Date)
        case failed(String)
    }

    struct Connection: Codable, Equatable, Identifiable {
        var service: CloudService
        var folder: RemoteFolder
        var accountName: String
        /// One place = one service + one folder.
        var id: String { "\(service.rawValue):\(folder.id)" }
    }

    /// What we know about each notebook's cloud copy since the last successful sync.
    private struct Record: Codable {
        var remoteID: String
        var localModified: Date
        var remoteModified: Date
    }

    /// Every place notes are synced to. Each one gets a full copy of every notebook.
    @Published private(set) var connections: [Connection] = []
    /// The place currently syncing, while a sync is running.
    @Published private(set) var activeConnectionID: String?
    @Published private(set) var status: Status = .idle
    @Published var autoSync: Bool { didSet { defaults.set(autoSync, forKey: Keys.autoSync) } }
    @Published var savePDFCopies: Bool { didSet { defaults.set(savePDFCopies, forKey: Keys.pdfCopies) } }

    /// Sync records per place (connection ID → notebook ID → record).
    private var allRecords: [String: [UUID: Record]] = [:]
    /// The notebook open on screen. Sync never replaces it under your hands: changes made to
    /// it elsewhere are taken in once it is closed. What you have written in it is sent when
    /// you leave the app, ask for a sync, or stop writing for a minute.
    var notebookInUse: UUID? {
        didSet { if notebookInUse != oldValue { openNotebookChangedElsewhere = false } }
    }
    /// True while the open notebook has a newer copy in the cloud, waiting for it to be closed.
    /// The editor says so: writing more here would leave two versions to sort out.
    @Published private(set) var openNotebookChangedElsewhere = false
    /// Whether the pass that is running sends the open notebook, and whether the next one must.
    private var sendsOpenNotebook = false
    private var nextPassSendsOpenNotebook = false
    /// The records of the place being synced right now.
    private var records: [UUID: Record] {
        get { allRecords[activeConnectionID ?? ""] ?? [:] }
        set { allRecords[activeConnectionID ?? ""] = newValue }
    }
    private var providers: [CloudService: CloudProvider] = [:]
    private var isSyncing = false
    private var syncAgain = false
    private var cancellables = Set<AnyCancellable>()
    private let defaults = UserDefaults.standard
    private let store: NotebookStore

    private enum Keys {
        static let connections = "sync.connections"
        static let records = "sync.recordsByPlace"
        static let legacyConnection = "sync.connection"
        static let legacyRecords = "sync.records"
        static let autoSync = "sync.auto"
        static let pdfCopies = "sync.pdfCopies"
    }

    init(store: NotebookStore? = nil) {
        self.store = store ?? .shared
        autoSync = defaults.object(forKey: Keys.autoSync) as? Bool ?? true
        savePDFCopies = defaults.bool(forKey: Keys.pdfCopies)
        connections = defaults.data(forKey: Keys.connections).flatMap { try? JSONDecoder().decode([Connection].self, from: $0) } ?? []
        allRecords = defaults.data(forKey: Keys.records).flatMap { try? JSONDecoder().decode([String: [UUID: Record]].self, from: $0) } ?? [:]
        // Move over the single sync place from earlier versions.
        if connections.isEmpty, let legacy = defaults.data(forKey: Keys.legacyConnection)
            .flatMap({ try? JSONDecoder().decode(Connection.self, from: $0) }) {
            connections = [legacy]
            allRecords[legacy.id] = defaults.data(forKey: Keys.legacyRecords)
                .flatMap { try? JSONDecoder().decode([UUID: Record].self, from: $0) } ?? [:]
            defaults.removeObject(forKey: Keys.legacyConnection)
            defaults.removeObject(forKey: Keys.legacyRecords)
            persist()
        }

        // Sync a little while after the user stops writing.
        self.store.userDidEdit
            .debounce(for: .seconds(15), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.syncIfAutomatic() }
            .store(in: &cancellables)
        // After a longer pause, send the open notebook too, so that work left on screen (a Mac
        // window stays open for days) is there when you pick up another device.
        self.store.userDidEdit
            .debounce(for: .seconds(60), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.syncIfAutomatic(includingOpenNotebook: true) }
            .store(in: &cancellables)
        // And while the app stays open, look every few minutes for changes made elsewhere.
        Timer.publish(every: 300, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.syncIfAutomatic() }
            .store(in: &cancellables)
    }

    // MARK: - Providers

    func provider(for service: CloudService) -> CloudProvider {
        if let provider = providers[service] { return provider }
        let provider: CloudProvider
        switch service {
        case .iCloudDrive, .obsidianVault, .otherApp: provider = FolderProvider(service: service)
        case .amphiServer: provider = AmphiServerProvider()
        case .oneDrive: provider = OneDriveProvider()
        case .googleDrive: provider = GoogleDriveProvider()
        case .dropbox: provider = DropboxProvider()
        case .webDAV: provider = WebDAVProvider()
        }
        providers[service] = provider
        return provider
    }

    /// Whether the developer has filled in the app ID this service needs (see CloudCredentials.swift).
    func isConfigured(_ service: CloudService) -> Bool {
        switch service {
        case .oneDrive: return CloudCredentials.isConfigured(CloudCredentials.oneDriveClientID)
        case .googleDrive: return CloudCredentials.isConfigured(CloudCredentials.googleClientID)
        case .dropbox: return CloudCredentials.isConfigured(CloudCredentials.dropboxAppKey)
        case .iCloudDrive, .obsidianVault, .amphiServer, .webDAV, .otherApp: return true
        }
    }

    // MARK: - Connecting

    /// Adds a place (or updates one with the same folder) once the user has signed in and picked a folder.
    func connect(_ service: CloudService, folder: RemoteFolder) async {
        let provider = provider(for: service)
        let account = (try? await provider.accountName()) ?? service.title
        let connection = Connection(service: service, folder: folder, accountName: account)
        if let index = connections.firstIndex(where: { $0.id == connection.id }) {
            connections[index] = connection
        } else {
            connections.append(connection)
        }
        persist()
        await syncNow()
    }

    /// Stops syncing to one place. Notebooks stay on this device and in that folder.
    func disconnect(_ connection: Connection, signOut: Bool) {
        connections.removeAll { $0.id == connection.id }
        allRecords[connection.id] = nil
        // Only sign out if no other place uses the same account.
        if signOut, !connections.contains(where: { $0.service == connection.service }) {
            provider(for: connection.service).signOut()
        }
        if connections.isEmpty { status = .idle }
        persist()
    }

    // MARK: - Syncing

    func syncIfAutomatic(includingOpenNotebook: Bool = false) {
        guard autoSync, !connections.isEmpty else { return }
        Task { await syncNow(includingOpenNotebook: includingOpenNotebook) }
    }

    /// Syncs with every place, one after another. Notebooks downloaded from one place
    /// are uploaded to the others, so every place ends up with everything.
    ///
    /// `includingOpenNotebook` also sends what has been written in the notebook open on screen.
    func syncNow(includingOpenNotebook: Bool = true) async {
        guard !connections.isEmpty else { return }
        if isSyncing {
            syncAgain = true
            nextPassSendsOpenNotebook = nextPassSendsOpenNotebook || includingOpenNotebook
            return
        }
        isSyncing = true
        nextPassSendsOpenNotebook = includingOpenNotebook
        defer {
            isSyncing = false
            activeConnectionID = nil
        }

        repeat {
            syncAgain = false
            sendsOpenNotebook = nextPassSendsOpenNotebook
            nextPassSendsOpenNotebook = false
            var failures: [String] = []
            for connection in connections {
                activeConnectionID = connection.id
                do {
                    try await sync(with: provider(for: connection.service), folder: connection.folder)
                } catch {
                    failures.append("\(connection.service.title): \(error.localizedDescription)")
                }
            }
            persist()
            status = failures.isEmpty ? .synced(Date()) : .failed(failures.joined(separator: "\n"))
        } while syncAgain
    }

    private func sync(with provider: CloudProvider, folder: RemoteFolder) async throws {
        status = .syncing("Checking \(provider.service.title)…")
        let remoteItems = try await provider.list(folder)
        let remoteFiles = remoteItems.filter { !$0.isFolder && $0.name.hasSuffix(".\(NotebookArchive.fileExtension)") }
        let remoteByID = Dictionary(remoteFiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var takenNames = Set(remoteItems.map { $0.name.lowercased() })
        // Files we've synced before aren't "new". This also keeps a notebook you deleted
        // here from coming back, while its cloud copy stays safe.
        var handled = Set(records.values.map(\.remoteID))

        // 1. Every local notebook: push, pull or resolve a conflict. The built-in tutorial
        // stays local. The notebook open on screen is only ever sent, never replaced, and only
        // on the passes that ask for it.
        for notebook in store.notebooks where notebook.isTutorial != true {
            let record = records[notebook.id]
            let remote = record.flatMap { remoteByID[$0.remoteID] }
            let localChanged = record.map { notebook.modified.timeIntervalSince($0.localModified) > 0.5 } ?? true
            let remoteChanged = remote.map { remoteModified($0).timeIntervalSince(record?.remoteModified ?? .distantPast) > 1 } ?? false

            if let remote { handled.insert(remote.id) }

            if notebook.id == notebookInUse {
                // A newer copy elsewhere waits until the notebook is closed (then it is taken
                // in, or kept beside this one if both changed). Until then it is only noted.
                if remoteChanged { openNotebookChangedElsewhere = true }
                if remoteChanged || !sendsOpenNotebook { continue }
            }

            switch (remote, localChanged, remoteChanged) {
            case (nil, _, _):
                // Never uploaded, or the cloud copy was removed: upload it.
                status = .syncing("Uploading \(notebook.title)…")
                let name = uniqueName(for: notebook, taken: &takenNames)
                try await upload(notebook, named: name, replacing: nil, with: provider, folder: folder)
            case (let remote?, true, false):
                status = .syncing("Uploading \(notebook.title)…")
                try await upload(notebook, named: remote.name, replacing: remote, with: provider, folder: folder)
            case (let remote?, false, true):
                status = .syncing("Downloading \(notebook.title)…")
                try await download(remote, with: provider)
            case (let remote?, true, true):
                // Edited in both places: keep the cloud version as a copy, then upload ours.
                status = .syncing("Saving both versions of \(notebook.title)…")
                let data = try await provider.download(remote)
                try store.importArchive(data, asCopy: true, titleSuffix: "(conflict)")
                try await upload(notebook, named: remote.name, replacing: remote, with: provider, folder: folder)
            default:
                break // already in sync
            }
        }

        // 2. Files we haven't seen yet (made on another device).
        for item in remoteFiles where !handled.contains(item.id) {
            status = .syncing("Downloading \(item.name)…")
            try await download(item, with: provider)
        }

        // 3. An Obsidian vault also gets each notebook's typed text as a Markdown note.
        if provider.service == .obsidianVault {
            try await writeMarkdownNotes(in: remoteItems, with: provider, folder: folder)
        }

        // 4. Flashcards, study progress, subjects and the drawn theme.
        status = .syncing("Backing up your study data…")
        try await syncLibrary(in: remoteItems, with: provider, folder: folder)

        // 5. The browser's bookmarks and open tabs. A problem here is reported in the browser's
        //    own settings and never holds up the notebooks.
        do {
            try await syncBrowser(in: remoteItems, with: provider, folder: folder)
            BrowserStore.shared.syncProblem = nil
        } catch {
            BrowserStore.shared.syncProblem = "Bookmarks didn't sync with \(provider.service.title): \(error.localizedDescription)"
        }
        persist()
    }

    /// Shares bookmarks and open tabs through one small file, "BelloBook Browser.json". The
    /// Chrome companion extension reads and writes the same file.
    private func syncBrowser(in remoteItems: [RemoteItem], with provider: CloudProvider, folder: RemoteFolder) async throws {
        let browser = BrowserStore.shared
        let remote = remoteItems.first { !$0.isFolder && $0.name == BrowserSyncDocument.fileName }
        guard remote != nil || browser.hasSomethingToSync else { return }

        var existing: Data?
        if let remote { existing = try await provider.download(remote) }
        guard let changed = browser.sync(remote: existing) else { return }
        status = .syncing("Syncing bookmarks…")
        _ = try await provider.upload(changed, named: BrowserSyncDocument.fileName, to: folder, replacing: remote)
    }

    /// Writes a clipped web page into the Obsidian vault folder BelloBook syncs with, in the
    /// folder its template names. Returns the file name it was saved under.
    @discardableResult
    func saveClipping(_ clip: RenderedClip) async throws -> String {
        guard let connection = connections.first(where: { $0.service == .obsidianVault }) else {
            throw ParchmentError.notConfigured("Connect an Obsidian Vault in Settings → Account & Backup first.")
        }
        guard !clip.behavior.isDaily else {
            throw ParchmentError.sync("Daily notes need the Obsidian app, which knows where they live. Choose Obsidian App for this template.")
        }
        let vault = provider(for: .obsidianVault)

        // Walk down the template's folder ("Clippings/Science"), making what isn't there yet.
        var folder = connection.folder
        for name in clip.path.split(separator: "/").map(String.init) where name != "." && name != ".." {
            let safeName = NotebookStore.safeFileName(name)
            let items = try await vault.list(folder)
            if let found = items.first(where: { $0.isFolder && $0.name.caseInsensitiveCompare(safeName) == .orderedSame }) {
                folder = folder.child(found)
            } else {
                folder = try await vault.createFolder(named: safeName, in: folder)
            }
        }

        let items = try await vault.list(folder).filter { !$0.isFolder }
        func item(named name: String) -> RemoteItem? {
            items.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        }
        var name = clip.noteName + ".md"
        let existing = item(named: name)

        switch clip.behavior {
        case .create:
            // A new note never replaces one with the same name: it gets a number, as in Obsidian.
            var counter = 1
            while item(named: name) != nil {
                name = "\(clip.noteName) \(counter).md"
                counter += 1
            }
            _ = try await vault.upload(Data(clip.fullContent.utf8), named: name, to: folder, replacing: nil)
        case .overwrite:
            _ = try await vault.upload(Data(clip.fullContent.utf8), named: name, to: folder, replacing: existing)
        case .appendSpecific, .prependSpecific, .appendDaily, .prependDaily:
            var text = clip.fullContent
            if let existing {
                text = clip.combined(withExisting: String(decoding: try await vault.download(existing), as: UTF8.self))
            }
            _ = try await vault.upload(Data(text.utf8), named: name, to: folder, replacing: existing)
        }
        return name
    }

    private static let markdownNotesKey = "sync.obsidianNotes"

    /// Writes each notebook's typed text into an Obsidian vault as "<title>.md", next to its
    /// `.parchment` backup. This is one way: a note is rewritten when its notebook changes.
    /// Only notes BelloBook wrote are ever replaced, so a note of your own that happens to share
    /// a notebook's name is left alone.
    private func writeMarkdownNotes(in remoteItems: [RemoteItem], with provider: CloudProvider, folder: RemoteFolder) async throws {
        let notes = remoteItems.filter { !$0.isFolder && $0.name.lowercased().hasSuffix(".md") }
        var taken = Set(remoteItems.map { $0.name.lowercased() })
        // Notebook ID → the note this device wrote for it.
        var written = UserDefaults.standard.dictionary(forKey: Self.markdownNotesKey) as? [String: String] ?? [:]
        defer { UserDefaults.standard.set(written, forKey: Self.markdownNotesKey) }

        for notebook in store.notebooks
        where notebook.id != notebookInUse && notebook.isTutorial != true && !notebook.isPersonalizationKit {
            let key = notebook.id.uuidString
            let baseName = NotebookStore.safeFileName(notebook.title)
            var existing = written[key].flatMap { name in notes.first { $0.name == name } }
            if existing == nil,
               let candidate = notes.first(where: { $0.name.caseInsensitiveCompare("\(baseName).md") == .orderedSame }),
               let data = try? await provider.download(candidate),
               ObsidianVaultSync.notebookID(inFrontmatterOf: String(decoding: data, as: UTF8.self)) == notebook.id {
                // Written for this notebook before (by another device, or before a reinstall).
                existing = candidate
            }
            if let existing, let modified = existing.modified, modified.timeIntervalSince(notebook.modified) > -1 {
                written[key] = existing.name
                continue // the note is already up to date
            }

            var name = existing?.name ?? "\(baseName).md"
            if existing == nil {
                var counter = 2
                while taken.contains(name.lowercased()) {
                    name = "\(baseName) \(counter).md"
                    counter += 1
                }
            }
            status = .syncing("Writing \(name)…")
            let data = Data(ObsidianVaultSync.markdown(for: notebook).utf8)
            let item = try await provider.upload(data, named: name, to: folder, replacing: existing)
            taken.insert(name.lowercased())
            written[key] = item.name
        }
    }

    private func syncLibrary(in remoteItems: [RemoteItem], with provider: CloudProvider, folder: RemoteFolder) async throws {
        let remote = remoteItems.first { !$0.isFolder && $0.name == LibraryBackup.fileName }
        let record = records[LibraryBackup.recordID]
        let changed = LibraryBackup.changedAt
        // The first sync with a place has no common starting point, so it merges: flashcards
        // and study progress made before this device ever synced are kept, not replaced.
        let localChanged = record == nil
            || (changed.map { $0.timeIntervalSince(record?.localModified ?? .distantPast) > 0.5 } ?? false)
        let remoteChanged = remote.map { remoteModified($0).timeIntervalSince(record?.remoteModified ?? .distantPast) > 1 } ?? false

        if let remote, remoteChanged {
            let backup = try LibraryBackup.decode(try await provider.download(remote))
            backup.restore(store: store, merging: localChanged)
            if !localChanged {
                // Took the cloud version as-is, so there's nothing new to send back.
                LibraryBackup.changedAt = backup.modified
                records[LibraryBackup.recordID] = Record(remoteID: remote.id, localModified: backup.modified,
                                                         remoteModified: remoteModified(remote))
                return
            }
            LibraryBackup.touch() // merged: send the combined library back up
        } else if !localChanged, remote != nil {
            return // already in sync
        }

        guard let backup = LibraryBackup.current(store: store) else { return }
        let item = try await provider.upload(try backup.encoded(), named: LibraryBackup.fileName, to: folder, replacing: remote)
        records[LibraryBackup.recordID] = Record(remoteID: item.id, localModified: backup.modified, remoteModified: remoteModified(item))
    }

    private func upload(_ notebook: Notebook, named name: String, replacing existing: RemoteItem?,
                        with provider: CloudProvider, folder: RemoteFolder) async throws {
        // The notebook may have been written in since this pass began (it can be the one open on
        // screen): what is archived, and remembered as sent, is the notebook as it is now.
        let sent = store.notebook(notebook.id) ?? notebook
        let data = try store.archive(notebook.id)
        let item = try await provider.upload(data, named: name, to: folder, replacing: existing)
        records[notebook.id] = Record(remoteID: item.id, localModified: sent.modified, remoteModified: remoteModified(item))

        if savePDFCopies, let pdf = try? store.exportPDF(notebook.id), let pdfData = try? Data(contentsOf: pdf) {
            let pdfName = (name as NSString).deletingPathExtension + ".pdf"
            _ = try? await provider.upload(pdfData, named: pdfName, to: folder, replacing: nil)
        }
    }

    private func download(_ item: RemoteItem, with provider: CloudProvider) async throws {
        let data = try await provider.download(item)
        let archive = try NotebookArchive.decode(data)
        // Never replace the notebook that is open on screen (it may have been opened while this
        // file was on its way). With no record made, the next sync after it closes looks again.
        if archive.notebook.id == notebookInUse { return }
        // Only replace a local notebook if the cloud copy is newer.
        if let local = store.notebook(archive.notebook.id), local.modified > archive.notebook.modified,
           records[local.id] == nil {
            records[local.id] = Record(remoteID: item.id, localModified: .distantPast, remoteModified: remoteModified(item))
            return // the next pass uploads the newer local copy
        }
        let notebook = try store.importArchive(data)
        records[notebook.id] = Record(remoteID: item.id, localModified: notebook.modified, remoteModified: remoteModified(item))
    }

    private func remoteModified(_ item: RemoteItem) -> Date { item.modified ?? .distantPast }

    private func uniqueName(for notebook: Notebook, taken: inout Set<String>) -> String {
        var name = store.archiveFileName(for: notebook)
        if taken.contains(name.lowercased()) {
            name = "\(NotebookStore.safeFileName(notebook.title)) \(notebook.id.uuidString.prefix(4)).\(NotebookArchive.fileExtension)"
        }
        taken.insert(name.lowercased())
        return name
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(connections), forKey: Keys.connections)
        defaults.set(try? JSONEncoder().encode(allRecords), forKey: Keys.records)
    }
}
