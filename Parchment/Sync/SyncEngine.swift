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
    /// The notebooks open on screen, by the editor showing each (one per window). Sync never
    /// replaces an open notebook under your hands: changes made to it elsewhere are taken in
    /// once it is closed. What you have written in it is sent when you leave the app or ask
    /// for a sync, and on a Mac also when you stop writing for a while.
    private var openEditors: [UUID: UUID] = [:]
    /// Open notebooks that have a newer copy in the cloud, waiting for them to be closed. The
    /// editor says so: writing more there would leave two versions to sort out.
    @Published private(set) var notebooksChangedElsewhere: Set<UUID> = []
    /// Whether the pass that is running sends open notebooks, and whether the next one must.
    private var sendsOpenNotebook = false
    private var nextPassSendsOpenNotebook = false
    /// Extra time asked of iPadOS to finish a sync that was begun as the app was left.
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    /// How long after listing a folder a pass still trusts what it saw there.
    private static let listingGoesStaleAfter: TimeInterval = 60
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
        if Platform.isMac {
            // A Mac window stays open for days, so work left on screen is also sent after a
            // pause, and whenever the app stops being the one in front. (On iPad, leaving the
            // app does this; packing a whole notebook while you write there would get in the way.)
            self.store.userDidEdit
                .debounce(for: .seconds(30), scheduler: RunLoop.main)
                .sink { [weak self] _ in self?.syncIfAutomatic(includingOpenNotebook: true) }
                .store(in: &cancellables)
            for name in ["NSApplicationDidResignActiveNotification", "NSApplicationDidBecomeActiveNotification"] {
                NotificationCenter.default.publisher(for: Notification.Name(name))
                    .sink { [weak self] _ in self?.syncIfAutomatic(includingOpenNotebook: true) }
                    .store(in: &cancellables)
            }
        }
        // While the app stays open, look every few minutes for changes made elsewhere (but
        // not in the middle of a stroke: the default run-loop mode waits for it to end).
        Timer.publish(every: 300, on: .main, in: .default)
            .autoconnect()
            .sink { [weak self] _ in self?.syncIfAutomatic() }
            .store(in: &cancellables)
        // A window that closes without its editor saying goodbye must not leave its notebook
        // marked as open for good.
        NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)
            .sink { [weak self] note in
                let closing = note.object as? UIScene
                if !UIApplication.shared.connectedScenes.contains(where: { $0 !== closing }) { self?.forgetOpenEditors() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Notebooks open on screen

    /// An editor says which notebook it is showing. Safe to call again for the same editor.
    func beginUsing(_ notebookID: UUID, editor: UUID) {
        openEditors[editor] = notebookID
    }

    func endUsing(editor: UUID) {
        guard let notebookID = openEditors.removeValue(forKey: editor) else { return }
        if !isOpen(notebookID) { notebooksChangedElsewhere.remove(notebookID) }
    }

    private func isOpen(_ notebookID: UUID) -> Bool {
        openEditors.values.contains(notebookID)
    }

    private func forgetOpenEditors() {
        openEditors = [:]
        notebooksChangedElsewhere = []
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

    /// Call when a service's folder has been changed for another one: what was known about the
    /// old folder's files says nothing about the new one's. With that forgotten, the first sync
    /// with the new folder compares and merges, as a first sync does.
    func forgetFiles(of service: CloudService) {
        for connection in connections where connection.service == service { allRecords[connection.id] = nil }
        persist()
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
        beginBackgroundTime()
        defer {
            isSyncing = false
            activeConnectionID = nil
            endBackgroundTime()
        }

        var passes = 0
        repeat {
            syncAgain = false
            sendsOpenNotebook = nextPassSendsOpenNotebook
            nextPassSendsOpenNotebook = false
            passes += 1
            var failures: [String] = []
            for connection in connections {
                activeConnectionID = connection.id
                do {
                    try await sync(with: provider(for: connection.service), folder: connection.folder)
                } catch is RemoteFileChanged where passes < 4 {
                    // Another device wrote to the folder while this pass was at work. Nothing
                    // of its was replaced; look at the folder again.
                    syncAgain = true
                } catch {
                    failures.append("\(connection.service.title): \(error.localizedDescription)")
                }
            }
            persist()
            status = failures.isEmpty ? .synced(Date()) : .failed(failures.joined(separator: "\n"))
        } while syncAgain
    }

    /// iPadOS freezes an app soon after it is left. This asks for the half minute or so it
    /// allows to finish, so a sync begun on the way out is not cut off halfway.
    private func beginBackgroundTime() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "BelloBook Sync") { [weak self] in
            self?.endBackgroundTime()
        }
    }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// True when the pass has been asleep since it listed the folder (the iPad app frozen in
    /// the background, the Mac's lid shut): what it saw then may no longer be so, and writing on
    /// the strength of it could wipe out what another device has saved since. The pass stops
    /// and another begins with a fresh look.
    private func isStale(_ listed: Date) -> Bool {
        guard Date().timeIntervalSince(listed) > Self.listingGoesStaleAfter else { return false }
        syncAgain = true
        nextPassSendsOpenNotebook = nextPassSendsOpenNotebook || sendsOpenNotebook
        return true
    }

    private func sync(with provider: CloudProvider, folder: RemoteFolder) async throws {
        status = .syncing("Checking \(provider.service.title)…")
        let remoteItems = try await provider.list(folder)
        let listed = Date()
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
            if isStale(listed) { return }
            let record = records[notebook.id]
            let remote = record.flatMap { remoteByID[$0.remoteID] }
            let localChanged = record.map { notebook.modified.timeIntervalSince($0.localModified) > 0.5 } ?? true
            let remoteChanged = remote.map { remoteModified($0).timeIntervalSince(record?.remoteModified ?? .distantPast) > 1 } ?? false

            if let remote { handled.insert(remote.id) }

            if isOpen(notebook.id) {
                // A newer copy elsewhere waits until the notebook is closed (then it is taken
                // in, or kept beside this one if both changed). Until then it is only noted.
                if remoteChanged { notebooksChangedElsewhere.insert(notebook.id) }
                if remoteChanged || !sendsOpenNotebook { continue }
            }

            switch (remote, localChanged, remoteChanged) {
            case (nil, _, _):
                if record == nil {
                    // A file with this notebook's own name that hasn't been looked at yet may
                    // be this very notebook, put there by another device. Step 2 compares the
                    // two; uploading a second file now would have them take turns replacing it.
                    let usual = store.archiveFileName(for: notebook)
                    if remoteFiles.contains(where: { !handled.contains($0.id) && $0.name.caseInsensitiveCompare(usual) == .orderedSame }) {
                        continue
                    }
                }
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
                let current = store.notebook(notebook.id) ?? notebook
                if let theirs = try? NotebookArchive.decode(data), theirs.notebook.id == current.id,
                   abs(theirs.notebook.modified.timeIntervalSince(current.modified)) < 0.5 {
                    // The copy in the folder is this very version: an upload of ours that was
                    // never noted down (the app was stopped just then). Nothing to keep twice.
                    records[notebook.id] = Record(remoteID: remote.id, localModified: current.modified, remoteModified: remoteModified(remote))
                    persist()
                    break
                }
                try store.importArchive(data, asCopy: true, titleSuffix: "(conflict)")
                syncAgain = true // so the copy reaches the folder now, not at some later sync
                try await upload(notebook, named: remote.name, replacing: remote, with: provider, folder: folder)
            default:
                break // already in sync
            }
        }

        // 2. Files we haven't seen yet (made on another device).
        for item in remoteFiles where !handled.contains(item.id) {
            if isStale(listed) { return }
            status = .syncing("Downloading \(item.name)…")
            try await download(item, with: provider)
        }
        if isStale(listed) { return }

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
        where !isOpen(notebook.id) && notebook.isTutorial != true && !notebook.isPersonalizationKit {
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
        // Noted down at once: if the app is stopped before the pass ends, the next one must not
        // take its own upload for another device's change.
        persist()

        // A PDF copy means drawing every page, which would stall the editor: an open notebook
        // gets its copy once it is closed.
        if savePDFCopies, !isOpen(notebook.id), let pdf = try? store.exportPDF(notebook.id), let pdfData = try? Data(contentsOf: pdf) {
            let pdfName = (name as NSString).deletingPathExtension + ".pdf"
            _ = try? await provider.upload(pdfData, named: pdfName, to: folder, replacing: nil)
        }
    }

    private func download(_ item: RemoteItem, with provider: CloudProvider) async throws {
        let data = try await provider.download(item)
        let archive = try NotebookArchive.decode(data)
        // Never replace a notebook that is open on screen (it may have been opened while this
        // file was on its way). With no record made, the next sync after it closes looks again.
        if isOpen(archive.notebook.id) { return }
        if let local = store.notebook(archive.notebook.id) {
            if let record = records[local.id] {
                if record.remoteID != item.id {
                    // This notebook already has its file in the folder, and this is a second one
                    // (two devices each uploaded it, or iCloud kept both sides of a clash). If
                    // it is a different version it is kept as a copy; either way it is not
                    // looked at again, or the two files would take turns replacing the notebook.
                    if abs(archive.notebook.modified.timeIntervalSince(local.modified)) > 0.5 {
                        try store.importArchive(data, asCopy: true, titleSuffix: "(conflict)")
                        syncAgain = true
                    }
                    records[UUID()] = Record(remoteID: item.id, localModified: .distantPast, remoteModified: remoteModified(item))
                    persist()
                    return
                }
                // Written in while this file was on its way: leave it be. The next pass sees
                // both sides changed and keeps both versions.
                if local.modified.timeIntervalSince(record.localModified) > 0.5 { return }
            } else if local.modified > archive.notebook.modified {
                // Never synced, and newer than the cloud copy: the next pass uploads it.
                records[local.id] = Record(remoteID: item.id, localModified: .distantPast, remoteModified: remoteModified(item))
                return
            }
        }
        let notebook = try store.importArchive(data)
        records[notebook.id] = Record(remoteID: item.id, localModified: notebook.modified, remoteModified: remoteModified(item))
        persist()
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
