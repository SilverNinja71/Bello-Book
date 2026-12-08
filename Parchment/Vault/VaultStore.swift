import SwiftUI
import UIKit
#if canImport(ImageIO)
import ImageIO
#endif

/// Pwedo's files: a folder of Markdown notes on this device, kept in step with the same folder
/// in every place BelloBook syncs with.
///
/// The notes are ordinary `.md` files in the app's Documents folder ("Pwedo"), so the Files
/// app and Finder see them too. With an Obsidian vault as a sync place, the vault's own notes
/// are the notes here: both apps open the very same files. Every other place (iCloud Drive,
/// Google Drive, OneDrive, Dropbox, WebDAV, your own server) gets them in a "BelloBook Vault"
/// folder beside the notebooks.
@MainActor
final class VaultStore: ObservableObject {
    static let shared = VaultStore()

    enum SyncState: Equatable {
        case idle
        case syncing(String)
        case synced(Date)
        case failed(String)
    }

    enum ExportKind: String, CaseIterable, Identifiable {
        case markdown, text, html, pdf, csv
        var id: String { rawValue }
        var title: String {
            switch self {
            case .markdown: return "Markdown (.md)"
            case .text: return "Plain Text (.txt)"
            case .html: return "Web Page (.html)"
            case .pdf: return "PDF"
            case .csv: return "Tables as Spreadsheet (.csv)"
            }
        }
        var fileExtension: String { self == .markdown ? "md" : self == .text ? "txt" : rawValue }
    }

    /// Every note's path inside the vault ("Projects/Plan.md").
    @Published private(set) var notes: [String] = []
    /// Every picture's path inside the vault ("Attachments/Photo.jpg").
    @Published private(set) var attachments: [String] = []
    @Published private(set) var folders: [String] = []
    @Published private(set) var index = VaultIndex()
    @Published private(set) var syncState = SyncState.idle
    /// Goes up whenever a sync changes files here, so an open note knows to read itself again.
    @Published private(set) var revision = 0

    let root: URL
    private let recordsURL: URL
    private var records: [String: [String: VaultSyncPlan.Record]] = [:]
    private var isSyncing = false
    private var syncAgain = false
    private var pendingSync: Task<Void, Never>?
    private let files = FileManager.default
    private let pictures = NSCache<NSString, UIImage>()

    private init() {
        root = files.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(Vault.name, isDirectory: true)
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Vault", isDirectory: true)
        try? files.createDirectory(at: support, withIntermediateDirectories: true)
        recordsURL = support.appendingPathComponent("sync.json")
        records = (try? Data(contentsOf: recordsURL)).flatMap { try? JSONDecoder().decode([String: [String: VaultSyncPlan.Record]].self, from: $0) } ?? [:]

        let isNew = !files.fileExists(atPath: root.path)
        try? files.createDirectory(at: root, withIntermediateDirectories: true)
        if isNew { try? Self.welcome.write(to: root.appendingPathComponent("Welcome to \(Vault.name).md"), atomically: true, encoding: .utf8) }
        reload()
    }

    // MARK: - Reading the folder

    private func url(_ path: String) -> URL {
        root.appendingPathComponent(path)
    }

    /// Whether a path stays inside the vault and out of its hidden folders.
    private func isAllowed(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") && $0 != ".." }
    }

    /// Looks at the folder again: which notes and folders there are, and what each note says.
    func reload() {
        var foundNotes: [String] = []
        var foundPictures: [String] = []
        var foundFolders: [String] = []
        var fresh = VaultIndex()
        let base = root.resolvingSymlinksInPath().path
        if let walker = files.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) {
            for case let file as URL in walker {
                let full = file.resolvingSymlinksInPath().path
                guard full.hasPrefix(base + "/") else { continue }
                let path = String(full.dropFirst(base.count + 1))
                let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                if values?.isDirectory == true {
                    foundFolders.append(path)
                } else if Vault.isNote(path) {
                    foundNotes.append(path)
                    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                    fresh.update(path: path, text: text, modified: values?.contentModificationDate ?? Date())
                } else if Vault.isImage(path) {
                    foundPictures.append(path)
                }
            }
        }
        notes = foundNotes.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        attachments = foundPictures.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        folders = foundFolders.sorted()
        index = fresh
    }

    func exists(_ path: String) -> Bool {
        files.fileExists(atPath: url(path).path)
    }

    func text(of path: String) -> String {
        (try? String(contentsOf: url(path), encoding: .utf8)) ?? ""
    }

    private func modified(_ path: String) -> Date {
        ((try? files.attributesOfItem(atPath: url(path).path))?[.modificationDate] as? Date) ?? Date()
    }

    // MARK: - Changing notes

    /// Writes a note. Nothing is written when the text is what the file already says, so a
    /// note that was only looked at doesn't count as changed.
    func save(_ text: String, to path: String) {
        guard isAllowed(path), text != self.text(of: path) || !exists(path) else { return }
        try? files.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? text.write(to: url(path), atomically: true, encoding: .utf8)) != nil else { return }
        index.update(path: path, text: text, modified: modified(path))
        if !notes.contains(path) { reload() }
        syncSoon()
    }

    /// Makes a new note and gives its path. A name that is taken gets a number.
    @discardableResult
    func createNote(named name: String = "Untitled", in folder: String = "", text: String = "") -> String {
        let file = Vault.freeName(Vault.safeName(name), extension: "md") { exists(Vault.join(folder, $0)) }
        let path = Vault.join(folder, file)
        save(text, to: path)
        return path
    }

    @discardableResult
    func createFolder(named name: String, in folder: String = "") -> String {
        let path = Vault.join(folder, Vault.safeName(name))
        try? files.createDirectory(at: url(path), withIntermediateDirectories: true)
        reload()
        return path
    }

    /// Renames a note or a folder, staying where it is. Gives the new path, or nil if the name
    /// is taken.
    func rename(_ path: String, to name: String) -> String? {
        let isFolder = folders.contains(path)
        let ext = (path as NSString).pathExtension
        let file = isFolder ? Vault.safeName(name) : Vault.safeName(name) + "." + (ext.isEmpty ? "md" : ext)
        return move(path, to: Vault.join(Vault.folder(of: path), file))
    }

    /// Moves a note or a folder to a new path. Nil if something is already there.
    func move(_ path: String, to destination: String) -> String? {
        guard path != destination, isAllowed(destination), !exists(destination) else { return nil }
        try? files.createDirectory(at: url(destination).deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? files.moveItem(at: url(path), to: url(destination))) != nil else { return nil }
        reload()
        syncSoon()
        return destination
    }

    /// Takes a note or a folder out of the vault. It is kept in a hidden ".trash" folder inside
    /// the vault, in case it was a mistake.
    func delete(_ path: String) {
        trash(path)
        reload()
        syncSoon()
    }

    private func trash(_ path: String) {
        let bin = root.appendingPathComponent(".trash", isDirectory: true)
        try? files.createDirectory(at: bin, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let kept = bin.appendingPathComponent("\(stamp) " + (path as NSString).lastPathComponent)
        if (try? files.moveItem(at: url(path), to: kept)) == nil { try? files.removeItem(at: url(path)) }
    }

    /// Copies files picked elsewhere (Markdown, text, CSV, pictures) into a folder of the
    /// vault. Gives the notes that were added.
    func importFiles(_ urls: [URL], into folder: String) -> [String] {
        var added: [String] = []
        for source in urls {
            let accessing = source.startAccessingSecurityScopedResource()
            defer { if accessing { source.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: source) else { continue }
            if Vault.isImage(source.lastPathComponent) {
                addPicture(data, named: source.deletingPathExtension().lastPathComponent, in: folder)
                continue
            }
            guard let text = String(data: data, encoding: .utf8) else { continue }
            let ext = Vault.isNote(source.lastPathComponent) ? source.pathExtension.lowercased() : "md"
            let file = Vault.freeName(Vault.safeName(source.deletingPathExtension().lastPathComponent), extension: ext) { exists(Vault.join(folder, $0)) }
            save(text, to: Vault.join(folder, file))
            added.append(Vault.join(folder, file))
        }
        return added
    }

    // MARK: - Pictures

    /// The picture file a note means by `![[name.png]]`, if it is in the vault.
    func attachment(_ target: String, from source: String) -> String? {
        Vault.resolveAttachment(target, from: source, in: attachments)
    }

    /// A picture from the vault, made no bigger than a screen needs.
    func picture(at path: String) -> UIImage? {
        guard isAllowed(path) else { return nil }
        let key = "\(path)|\(modified(path).timeIntervalSince1970)" as NSString
        if let kept = pictures.object(forKey: key) { return kept }
        guard let image = Self.loadPicture(url(path)) else { return nil }
        pictures.setObject(image, forKey: key)
        return image
    }

    private static func loadPicture(_ file: URL) -> UIImage? {
        #if canImport(ImageIO)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2000]
        if let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return UIImage(cgImage: small)
        }
        #endif
        return UIImage(contentsOfFile: file.path)
    }

    /// Puts a picture into the vault and gives its path. PNGs and GIFs of a sensible size are
    /// kept as they are; anything else (a camera's HEIC, a huge photo) becomes a JPEG no more
    /// than 2400 points across, so the vault stays quick to sync.
    @discardableResult
    func addPicture(_ data: Data, named name: String? = nil, in folder: String = Vault.attachmentsFolder) -> String? {
        let bytes = [UInt8](data.prefix(4))
        var kind = bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "png" : bytes.starts(with: [0x47, 0x49, 0x46]) ? "gif" : "jpg"
        var saved = data
        if kind == "jpg" || data.count > 3_000_000 {
            guard let image = UIImage(data: data) else { return nil }
            let longest = max(image.size.width, image.size.height)
            let scale = longest > 2400 ? 2400 / longest : 1
            let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let drawn = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let jpeg = drawn.jpegData(compressionQuality: 0.85) else { return nil }
            saved = jpeg
            kind = "jpg"
        }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HHmmss"
        let wanted = Vault.safeName(name ?? "Picture \(stamp.string(from: Date()))")
        let file = Vault.freeName(wanted, extension: kind) { exists(Vault.join(folder, $0)) }
        let path = Vault.join(folder, file)
        guard isAllowed(path) else { return nil }
        try? files.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? saved.write(to: url(path), options: .atomic)) != nil else { return nil }
        reload()
        syncSoon()
        return path
    }

    /// A vault picture as an address that carries the picture itself, for a page that leaves
    /// the vault.
    private func dataAddress(for target: String, from source: String) -> String? {
        guard let path = attachment(target, from: source), let data = try? Data(contentsOf: url(path)) else { return nil }
        let ext = (path as NSString).pathExtension.lowercased()
        let type = ext == "jpg" ? "jpeg" : ext == "tif" ? "tiff" : ext
        return "data:image/\(type);base64," + data.base64EncodedString()
    }

    // MARK: - Saving as other kinds of file

    /// Writes the note as another kind of file in a temporary place, ready to share or save.
    func export(_ path: String, as kind: ExportKind) throws -> URL {
        let title = Vault.title(of: path)
        let markdown = text(of: path)
        let folder = files.temporaryDirectory.appendingPathComponent("Pwedo Export", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(Vault.safeName(title) + "." + kind.fileExtension)
        try? files.removeItem(at: file)
        var page: String {
            VaultExport.embeddingImages(in: VaultExport.html(title: title, markdown: markdown)) { dataAddress(for: $0, from: path) }
        }
        switch kind {
        case .markdown:
            try markdown.write(to: file, atomically: true, encoding: .utf8)
        case .text:
            try VaultExport.plainText(markdown).write(to: file, atomically: true, encoding: .utf8)
        case .html:
            try page.write(to: file, atomically: true, encoding: .utf8)
        case .csv:
            guard let csv = VaultExport.csv(markdown) else { throw ParchmentError.invalidFile("This note has no tables to save as a spreadsheet.") }
            try csv.write(to: file, atomically: true, encoding: .utf8)
        case .pdf:
            try Self.pdf(fromHTML: page).write(to: file, options: .atomic)
        }
        return file
    }

    /// Lays a web page out on US Letter pages, the way printing it would.
    private static func pdf(fromHTML html: String) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(UIMarkupTextPrintFormatter(markupText: html), startingAtPageAt: 0)
        renderer.setValue(NSValue(cgRect: page), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: page.insetBy(dx: 40, dy: 44)), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, page, nil)
        for number in 0..<max(renderer.numberOfPages, 1) {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: number, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }

    // MARK: - Sync

    /// Syncs a little after the last change, so a burst of typing is one sync.
    func syncSoon() {
        guard SyncEngine.shared.autoSync, !SyncEngine.shared.connections.isEmpty else { return }
        pendingSync?.cancel()
        pendingSync = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    /// Brings the vault here and the vault in every sync place into step.
    func syncNow() async {
        let connections = SyncEngine.shared.connections
        guard !connections.isEmpty else {
            syncState = .idle
            return
        }
        if isSyncing {
            syncAgain = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }

        var passes = 0
        repeat {
            syncAgain = false
            passes += 1
            var failures: [String] = []
            for connection in connections {
                do {
                    try await sync(with: SyncEngine.shared.provider(for: connection.service), connection: connection)
                } catch is RemoteFileChanged {
                    syncAgain = true // another device wrote just then; look again
                } catch {
                    failures.append("\(connection.service.title): \(error.localizedDescription)")
                }
            }
            persist()
            syncState = failures.isEmpty ? .synced(Date()) : .failed(failures.joined(separator: "\n"))
            if !failures.isEmpty || passes >= 4 { syncAgain = false }
        } while syncAgain
    }

    private func persist() {
        try? JSONEncoder().encode(records).write(to: recordsURL, options: .atomic)
    }

    /// The vault's folder in a sync place: an Obsidian vault itself, or "BelloBook Vault"
    /// inside any other place.
    private func remoteRoot(for connection: SyncEngine.Connection, provider: CloudProvider) async throws -> RemoteFolder {
        if connection.service == .obsidianVault { return connection.folder }
        let items = try await provider.list(connection.folder)
        if let found = items.first(where: { $0.isFolder && $0.name == Vault.remoteFolderName }) { return connection.folder.child(found) }
        return try await provider.createFolder(named: Vault.remoteFolderName, in: connection.folder)
    }

    private func sync(with provider: CloudProvider, connection: SyncEngine.Connection) async throws {
        syncState = .syncing("Checking \(connection.service.title)…")
        let base = try await remoteRoot(for: connection, provider: provider)

        // What is there: every note and picture, and every folder one could go in.
        var remoteItems: [String: RemoteItem] = [:]
        var remoteFolders: [String: RemoteFolder] = ["": base]
        var toVisit = [""]
        while let folderPath = toVisit.popLast() {
            guard let folder = remoteFolders[folderPath], folderPath.split(separator: "/").count < 12 else { continue }
            for item in try await provider.list(folder) where !item.name.hasPrefix(".") {
                let path = Vault.join(folderPath, item.name)
                if item.isFolder {
                    remoteFolders[path] = folder.child(item)
                    toVisit.append(path)
                } else if Vault.isVaultFile(item.name) {
                    remoteItems[path] = item
                }
            }
        }

        reload()
        let local = Dictionary(uniqueKeysWithValues: (notes + attachments).map { ($0, VaultSyncPlan.FileState(modified: modified($0))) })
        let remote = remoteItems.mapValues { VaultSyncPlan.FileState(modified: $0.modified ?? .distantPast) }
        var known = records[connection.id] ?? [:]
        defer { records[connection.id] = known }
        var changedHere = false

        func folder(for path: String) async throws -> RemoteFolder {
            var current = ""
            var found = base
            for name in Vault.folder(of: path).split(separator: "/").map(String.init) {
                let next = Vault.join(current, name)
                if let existing = remoteFolders[next] {
                    found = existing
                } else {
                    found = try await provider.createFolder(named: name, in: found)
                    remoteFolders[next] = found
                }
                current = next
            }
            return found
        }

        func upload(_ path: String) async throws {
            syncState = .syncing("Uploading \(Vault.title(of: path))…")
            let sentAt = modified(path)
            let data = try Data(contentsOf: url(path))
            let item = try await provider.upload(data, named: (path as NSString).lastPathComponent, to: try await folder(for: path), replacing: remoteItems[path])
            known[path] = VaultSyncPlan.Record(localModified: sentAt, remoteModified: item.modified ?? Date())
        }

        func write(_ data: Data, to path: String) throws {
            try files.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url(path), options: .atomic)
            changedHere = true
        }

        for action in VaultSyncPlan.actions(local: local, remote: remote, records: known) {
            switch action {
            case .upload(let path):
                try await upload(path)
            case .download(let path):
                guard let item = remoteItems[path] else { continue }
                syncState = .syncing("Downloading \(Vault.title(of: path))…")
                let data = try await provider.download(item)
                // Written in here while the file was on its way: leave both for the next pass.
                if let before = local[path], modified(path).timeIntervalSince(before.modified) > 0.5 { continue }
                try write(data, to: path)
                known[path] = VaultSyncPlan.Record(localModified: modified(path), remoteModified: item.modified ?? .distantPast)
            case .keepBoth(let path), .compare(let path):
                guard let item = remoteItems[path] else { continue }
                let theirs = try await provider.download(item)
                if theirs == (try? Data(contentsOf: url(path))) {
                    known[path] = VaultSyncPlan.Record(localModified: modified(path), remoteModified: item.modified ?? .distantPast)
                    continue
                }
                // Two versions: the other device's is kept beside ours as its own note.
                try write(theirs, to: VaultSyncPlan.conflictName(for: path) { exists($0) })
                try await upload(path)
                syncAgain = true
            case .removeLocal(let path):
                trash(path)
                known[path] = nil
                changedHere = true
            case .removeRemote(let path):
                guard let item = remoteItems[path] else { continue }
                do {
                    try await provider.delete(item)
                    known[path] = nil
                } catch is RemoteDeleteUnsupported {
                    // This place can't delete. The file stays there, and the record keeps it
                    // from coming back here.
                }
            case .forget(let path):
                known[path] = nil
            }
        }
        if changedHere {
            reload()
            revision += 1
        }
    }

    // MARK: - The first note

    private static let welcome = """
    # Welcome to \(Vault.name)

    \(Vault.name) is BelloBook's vault: a folder of plain **Markdown** notes that are yours to keep, open in any app, and sync anywhere.

    ## Try these
    - [ ] Tap this paragraph to edit it, then tap **Done**
    - [ ] Switch between **Rich** and **Markdown** at the top to see the same note both ways
    - [ ] Link notes with double brackets, like [[My first note]] (tap it to make the note)
    - [ ] Tag things: #welcome
    - [ ] Tick these boxes
    - [ ] Add a picture with the photo button in the bar above
    - [ ] Open the graph (the dots button at the top) to see how your notes connect

    ## Tables work like a small spreadsheet
    Tap a cell to type. A cell that starts with `=` is a formula.

    | Item  | Price | Qty | Total  |
    | :---- | ----: | --: | -----: |
    | Tea   | 2.50  | 4   | =B2*C2 |
    | Cake  | 3     | 2   | =B3*C3 |
    | Total |       |     | =SUM(D2:D3) |

    > [!tip] Syncing
    > Connect a place under Settings → Sync and this vault goes there too. Connect an Obsidian vault and both apps open the very same notes.

    """
}
