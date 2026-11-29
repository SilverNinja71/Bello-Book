import Foundation

/// The file BelloBook's browser shares with other browsers: "BelloBook Browser.json", kept in
/// the same folder as the notebooks. The Chrome companion extension (Tools/ChromeCompanion)
/// reads and writes the same file, which is how bookmarks and open tabs travel between
/// BelloBook and Chrome.
///
/// Every bookmark carries the time it last changed, and a removed bookmark stays in the file
/// as a marker. Merging two copies keeps, for each address, whichever side changed it last, so
/// it doesn't matter which browser syncs first or how often. The companion's `sync-core.js`
/// implements the same rules; Tools/browser_sync_cases.json holds cases both must pass.
struct BrowserSyncDocument: Codable, Equatable {
    static let fileName = "BelloBook Browser.json"

    /// Removal markers and idle devices older than this are dropped.
    static let keepRemovedFor: Double = 90 * 86_400
    static let keepDevicesFor: Double = 30 * 86_400

    struct Entry: Codable, Equatable {
        var url: String
        var title: String
        /// The folders the bookmark sits in, outermost first.
        var folder: [String]
        /// Unix time, in seconds.
        var added: Double
        var modified: Double
        var deleted: Bool
    }

    struct Tab: Codable, Equatable {
        var url: String
        var title: String
    }

    struct Device: Codable, Equatable {
        var name: String
        /// "bellobook" or "chrome".
        var kind: String
        var updated: Double
        var tabs: [Tab]
    }

    var app = "BelloBook"
    var version = 1
    var bookmarks: [Entry] = []
    var devices: [String: Device] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = (try? c.decodeIfPresent(String.self, forKey: .app)) ?? "BelloBook"
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        bookmarks = (try? c.decodeIfPresent([Entry].self, forKey: .bookmarks)) ?? []
        devices = (try? c.decodeIfPresent([String: Device].self, forKey: .devices)) ?? [:]
    }

    static func decode(_ data: Data) -> BrowserSyncDocument? {
        try? JSONDecoder().decode(BrowserSyncDocument.self, from: data)
    }

    /// Stable JSON: the same document always encodes to the same bytes, so "did anything
    /// change?" is a comparison.
    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return (try? encoder.encode(self)) ?? Data()
    }

    // MARK: - Merging

    /// Both documents combined. For each address the side that changed it last wins; for each
    /// device its latest report wins. With `now`, old removal markers and idle devices are dropped.
    func merged(with other: BrowserSyncDocument, now: Double? = nil) -> BrowserSyncDocument {
        var byURL: [String: Entry] = [:]
        for entry in bookmarks + other.bookmarks where !entry.url.isEmpty {
            if let existing = byURL[entry.url] {
                byURL[entry.url] = Self.newer(existing, entry)
            } else {
                byURL[entry.url] = entry
            }
        }
        var result = BrowserSyncDocument()
        result.bookmarks = byURL.values
            .filter { entry in
                guard let now, entry.deleted else { return true }
                return now - entry.modified < Self.keepRemovedFor
            }
            .sorted(by: Self.inOrder)

        for (id, device) in devices.merging(other.devices, uniquingKeysWith: { a, b in a.updated >= b.updated ? a : b }) {
            if let now, now - device.updated >= Self.keepDevicesFor { continue }
            result.devices[id] = device
        }
        return result
    }

    /// The entry that changed last. A tie goes to the one that still exists, then to the
    /// earlier title, so both sides of a sync always pick the same one.
    static func newer(_ a: Entry, _ b: Entry) -> Entry {
        if a.modified != b.modified { return a.modified > b.modified ? a : b }
        if a.deleted != b.deleted { return a.deleted ? b : a }
        if a.title != b.title { return a.title < b.title ? a : b }
        let folderA = a.folder.joined(separator: "/"), folderB = b.folder.joined(separator: "/")
        if folderA != folderB { return folderA < folderB ? a : b }
        // Each browser dates a bookmark from when it made its own copy: keep the earliest.
        return a.added <= b.added ? a : b
    }

    /// A fixed order for the file: by folder, then by when the bookmark was added, then by address.
    static func inOrder(_ a: Entry, _ b: Entry) -> Bool {
        let folderA = a.folder.joined(separator: "/"), folderB = b.folder.joined(separator: "/")
        if folderA != folderB { return folderA < folderB }
        if a.added != b.added { return a.added < b.added }
        return a.url < b.url
    }

    // MARK: - To and from the browser's own state

    /// This device's bookmarks, removals and open tabs as a document.
    init(state: BrowserState, deviceID: String, deviceName: String, now: Date = Date()) {
        func walk(_ nodes: [BrowserBookmark], folder: [String]) {
            for node in nodes {
                if let url = node.url {
                    bookmarks.append(Entry(url: url, title: node.title, folder: folder,
                                           added: node.added.timeIntervalSince1970.rounded(),
                                           modified: node.modified.timeIntervalSince1970.rounded(), deleted: false))
                } else {
                    walk(node.children, folder: folder + [node.title])
                }
            }
        }
        walk(state.bookmarks, folder: [])
        for (url, date) in state.removedBookmarks where !state.isBookmarked(url) {
            let stamp = date.timeIntervalSince1970.rounded()
            bookmarks.append(Entry(url: url, title: "", folder: [], added: stamp, modified: stamp, deleted: true))
        }
        bookmarks.sort(by: Self.inOrder)

        let tabs = state.settings.shareOpenTabs
            ? state.tabs.filter { $0.url.hasPrefix("http") }.map { Tab(url: $0.url, title: $0.displayTitle) }
            : []
        devices[deviceID] = Device(name: deviceName, kind: "bellobook",
                                   updated: now.timeIntervalSince1970.rounded(), tabs: tabs)
    }

    /// Brings a merged document into the browser: bookmarks removed elsewhere go, new ones
    /// arrive in their folders, renamed and moved ones follow, and the other devices' tabs are
    /// listed. Bookmarks that didn't change keep their place.
    func apply(to state: inout BrowserState, deviceID: String) {
        let live = Dictionary(bookmarks.filter { !$0.deleted }.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })

        // 1. Take out what was removed elsewhere, and anything whose folder changed (it is
        //    put back in the right folder below).
        var folders: [String: [String]] = [:]
        func record(_ nodes: [BrowserBookmark], folder: [String]) {
            for node in nodes {
                if let url = node.url { folders[url] = folder } else { record(node.children, folder: folder + [node.title]) }
            }
        }
        record(state.bookmarks, folder: [])
        for (url, folder) in folders {
            if let entry = live[url], entry.folder == folder { continue }
            state.bookmarks = BrowserState.removing(url: url, from: state.bookmarks)
        }

        // 2. Rename the ones that stayed, where the other side renamed them later.
        func rename(_ nodes: inout [BrowserBookmark]) {
            for index in nodes.indices {
                if let url = nodes[index].url {
                    guard let entry = live[url] else { continue }
                    let modified = Date(timeIntervalSince1970: entry.modified)
                    if modified > nodes[index].modified {
                        nodes[index].title = entry.title
                        nodes[index].modified = modified
                    }
                } else {
                    rename(&nodes[index].children)
                }
            }
        }
        rename(&state.bookmarks)

        // 3. Add what is new here (or was just taken out to be moved).
        let present = Set(state.allBookmarks().compactMap(\.url))
        for entry in bookmarks where !entry.deleted && !present.contains(entry.url) {
            let bookmark = BrowserBookmark(title: entry.title, url: entry.url,
                                           added: Date(timeIntervalSince1970: entry.added),
                                           modified: Date(timeIntervalSince1970: entry.modified))
            BrowserState.insert(bookmark, into: &state.bookmarks, folder: entry.folder)
        }

        state.removedBookmarks = Dictionary(
            bookmarks.filter(\.deleted).map { ($0.url, Date(timeIntervalSince1970: $0.modified)) },
            uniquingKeysWith: { a, _ in a })

        state.remoteDevices = devices
            .filter { $0.key != deviceID }
            .map { id, device in
                BrowserRemoteDevice(id: id, name: device.name,
                                    updated: Date(timeIntervalSince1970: device.updated),
                                    tabs: device.tabs.map { BrowserVisit(url: $0.url, title: $0.title, date: Date(timeIntervalSince1970: device.updated)) })
            }
            .sorted { $0.updated > $1.updated }
    }

    /// One step of sync for this device: combine what is here with what is in the shared file,
    /// take the result on board, and say what to write back (nil when the file is already right).
    static func sync(state: inout BrowserState, remote: Data?, deviceID: String, deviceName: String,
                     now: Date = Date()) -> Data? {
        let local = BrowserSyncDocument(state: state, deviceID: deviceID, deviceName: deviceName, now: now)
        let remoteDocument = remote.flatMap(decode)
        let merged = local.merged(with: remoteDocument ?? BrowserSyncDocument(), now: now.timeIntervalSince1970)
        merged.apply(to: &state, deviceID: deviceID)

        // Writing back just because this device's "last seen" time moved on would make every
        // sync an upload. Only real changes are worth it: bookmarks, or this device's tabs.
        if let remoteDocument,
           remoteDocument.bookmarks.sorted(by: inOrder) == merged.bookmarks,
           remoteDocument.devices[deviceID]?.tabs == merged.devices[deviceID]?.tabs,
           Set(remoteDocument.devices.keys) == Set(merged.devices.keys) {
            return nil
        }
        return merged.encoded()
    }
}
