import Foundation

// The browser pane's data: tabs (with their tree), bookmarks, highlights and settings.
// Everything in this file is plain values with no UI in it, so it can be tested on its own
// (Tools/test_browser.swift).

// MARK: - Settings

/// How the tabs are laid out in the browser pane.
enum BrowserTabLayout: String, Codable, CaseIterable, Identifiable {
    /// A strip of tabs above the page.
    case top
    /// A list of tabs down the side.
    case side
    /// A list down the side where a tab opened from another tab sits under it.
    case tree

    var id: String { rawValue }

    var title: String {
        switch self {
        case .top: return "Top"
        case .side: return "Vertical"
        case .tree: return "Tree"
        }
    }

    var isVertical: Bool { self != .top }
}

/// Which side of the page the browser pane (or, inside it, the tab list) sits on.
enum BrowserSide: String, Codable, CaseIterable, Identifiable {
    case leading, trailing

    var id: String { rawValue }
    var title: String { self == .leading ? "Left" : "Right" }
}

enum BrowserTabShape: String, Codable, CaseIterable, Identifiable {
    case rounded, pill, square

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rounded: return "Rounded"
        case .pill: return "Pill"
        case .square: return "Square"
        }
    }
}

/// How a tree of tabs shows which tab belongs under which.
enum BrowserTreeGuide: String, Codable, CaseIterable, Identifiable {
    case lines, dots, indentOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lines: return "Lines"
        case .dots: return "Dots"
        case .indentOnly: return "Indent Only"
        }
    }
}

enum BrowserDensity: String, Codable, CaseIterable, Identifiable {
    case compact, comfortable

    var id: String { rawValue }
    var title: String { self == .compact ? "Compact" : "Comfortable" }
}

/// Where a search typed into the address bar goes.
enum SearchEngine: String, Codable, CaseIterable, Identifiable {
    case google, duckDuckGo, bing, brave, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .google: return "Google"
        case .duckDuckGo: return "DuckDuckGo"
        case .bing: return "Bing"
        case .brave: return "Brave Search"
        case .custom: return "Custom"
        }
    }

    /// The search address, with `{query}` where the words go. Empty for `.custom`.
    var template: String {
        switch self {
        case .google: return "https://www.google.com/search?q={query}"
        case .duckDuckGo: return "https://duckduckgo.com/?q={query}"
        case .bing: return "https://www.bing.com/search?q={query}"
        case .brave: return "https://search.brave.com/search?q={query}"
        case .custom: return ""
        }
    }
}

/// Where a clipped page is sent.
enum ClipDestination: String, Codable, CaseIterable, Identifiable {
    /// Handed to the Obsidian app, the way Obsidian Web Clipper does it.
    case obsidianApp
    /// Written straight into the vault folder BelloBook syncs with.
    case vaultFolder
    /// Typed onto the notebook page that is open beside the browser.
    case notebookPage
    /// The share sheet (Files, AirDrop, any app that takes Markdown).
    case share

    var id: String { rawValue }

    var title: String {
        switch self {
        case .obsidianApp: return "Obsidian App"
        case .vaultFolder: return "Vault Folder"
        case .notebookPage: return "This Page"
        case .share: return "Share…"
        }
    }
}

/// Everything about the browser pane the user can change.
struct BrowserSettings: Codable, Equatable {
    var tabLayout: BrowserTabLayout = .top
    /// Which side of the page the pane sits on.
    var paneSide: BrowserSide = .trailing
    /// Which side of the pane a vertical or tree tab list sits on.
    var tabListSide: BrowserSide = .leading
    var tabShape: BrowserTabShape = .rounded
    var treeGuide: BrowserTreeGuide = .lines
    var density: BrowserDensity = .comfortable
    /// Width of a vertical or tree tab list, in points.
    var tabListWidth: Double = 180
    /// How much of the editor's width the pane takes (0.25 … 0.7).
    var paneFraction: Double = 0.45
    var toolbarAtBottom = false
    var showFavicons = true
    /// Ask sites for their desktop layout. Off by default: the pane is narrow.
    var requestDesktopSites = false

    var searchEngine: SearchEngine = .google
    /// Used when `searchEngine` is `.custom`; `{query}` marks where the words go.
    var customSearchTemplate = ""
    /// The page a new tab opens. Empty shows BelloBook's start page.
    var homePage = ""

    /// Colors as "RRGGBB". Empty means "use BelloBook's own".
    var accentHex = ""
    var toolbarHex = ""
    var activeTabHex = ""
    /// Use the icons drawn in the theme studio in place of the standard ones.
    var useDrawnIcons = true
    /// Show drawn icons in the ink colors they were drawn with, not tinted.
    var keepInkColors = false

    /// The Obsidian vault clippings go to. Empty lets Obsidian pick its open vault.
    var obsidianVault = ""
    var clipDestination: ClipDestination = .obsidianApp
    /// Adds a link back to the notebook that was open when the page was clipped.
    var linkClippingsToNotebook = true
    /// Hands the note to Obsidian on the clipboard, as Obsidian Web Clipper does. Off sends it
    /// inside the link instead, which needs no paste permission but only suits short notes.
    var obsidianUsesClipboard = true
    /// Saves the note in Obsidian without opening it there.
    var obsidianSavesSilently = false
    /// Lists this browser's open tabs in the file shared with other browsers.
    var shareOpenTabs = true

    init() {}

    // New settings are added over time, and a file saved by an older build must still open,
    // so every key is optional when reading.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BrowserSettings()
        tabLayout = (try? c.decodeIfPresent(BrowserTabLayout.self, forKey: .tabLayout)) ?? d.tabLayout
        paneSide = (try? c.decodeIfPresent(BrowserSide.self, forKey: .paneSide)) ?? d.paneSide
        tabListSide = (try? c.decodeIfPresent(BrowserSide.self, forKey: .tabListSide)) ?? d.tabListSide
        tabShape = (try? c.decodeIfPresent(BrowserTabShape.self, forKey: .tabShape)) ?? d.tabShape
        treeGuide = (try? c.decodeIfPresent(BrowserTreeGuide.self, forKey: .treeGuide)) ?? d.treeGuide
        density = (try? c.decodeIfPresent(BrowserDensity.self, forKey: .density)) ?? d.density
        tabListWidth = (try? c.decodeIfPresent(Double.self, forKey: .tabListWidth)) ?? d.tabListWidth
        paneFraction = (try? c.decodeIfPresent(Double.self, forKey: .paneFraction)) ?? d.paneFraction
        toolbarAtBottom = (try? c.decodeIfPresent(Bool.self, forKey: .toolbarAtBottom)) ?? d.toolbarAtBottom
        showFavicons = (try? c.decodeIfPresent(Bool.self, forKey: .showFavicons)) ?? d.showFavicons
        requestDesktopSites = (try? c.decodeIfPresent(Bool.self, forKey: .requestDesktopSites)) ?? d.requestDesktopSites
        searchEngine = (try? c.decodeIfPresent(SearchEngine.self, forKey: .searchEngine)) ?? d.searchEngine
        customSearchTemplate = (try? c.decodeIfPresent(String.self, forKey: .customSearchTemplate)) ?? d.customSearchTemplate
        homePage = (try? c.decodeIfPresent(String.self, forKey: .homePage)) ?? d.homePage
        accentHex = (try? c.decodeIfPresent(String.self, forKey: .accentHex)) ?? d.accentHex
        toolbarHex = (try? c.decodeIfPresent(String.self, forKey: .toolbarHex)) ?? d.toolbarHex
        activeTabHex = (try? c.decodeIfPresent(String.self, forKey: .activeTabHex)) ?? d.activeTabHex
        useDrawnIcons = (try? c.decodeIfPresent(Bool.self, forKey: .useDrawnIcons)) ?? d.useDrawnIcons
        keepInkColors = (try? c.decodeIfPresent(Bool.self, forKey: .keepInkColors)) ?? d.keepInkColors
        obsidianVault = (try? c.decodeIfPresent(String.self, forKey: .obsidianVault)) ?? d.obsidianVault
        clipDestination = (try? c.decodeIfPresent(ClipDestination.self, forKey: .clipDestination)) ?? d.clipDestination
        linkClippingsToNotebook = (try? c.decodeIfPresent(Bool.self, forKey: .linkClippingsToNotebook)) ?? d.linkClippingsToNotebook
        obsidianUsesClipboard = (try? c.decodeIfPresent(Bool.self, forKey: .obsidianUsesClipboard)) ?? d.obsidianUsesClipboard
        obsidianSavesSilently = (try? c.decodeIfPresent(Bool.self, forKey: .obsidianSavesSilently)) ?? d.obsidianSavesSilently
        shareOpenTabs = (try? c.decodeIfPresent(Bool.self, forKey: .shareOpenTabs)) ?? d.shareOpenTabs
    }

    /// The pane's share of the editor, kept inside sensible limits.
    var clampedPaneFraction: Double { min(0.7, max(0.25, paneFraction)) }
    var clampedTabListWidth: Double { min(320, max(120, tabListWidth)) }
}

// MARK: - Tabs

struct BrowserTab: Codable, Identifiable, Equatable {
    var id = UUID()
    /// The tab this one was opened from, if any. This is what makes the tree.
    var parentID: UUID?
    /// The page's address. Empty is the start page.
    var url = ""
    var title = ""
    /// Tree layout: this tab's children are folded away.
    var isCollapsed = false
    var isPinned = false
    var lastVisited = Date()

    init(id: UUID = UUID(), parentID: UUID? = nil, url: String = "", title: String = "") {
        self.id = id
        self.parentID = parentID
        self.url = url
        self.title = title
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        parentID = try? c.decodeIfPresent(UUID.self, forKey: .parentID)
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        isCollapsed = (try? c.decodeIfPresent(Bool.self, forKey: .isCollapsed)) ?? false
        isPinned = (try? c.decodeIfPresent(Bool.self, forKey: .isPinned)) ?? false
        lastVisited = (try? c.decodeIfPresent(Date.self, forKey: .lastVisited)) ?? Date()
    }

    /// What to show for the tab: its title, or its site while the title isn't known.
    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if url.isEmpty { return "New Tab" }
        return AddressResolver.displayText(for: url)
    }
}

/// One row of the tab list: a tab and where it sits in the tree.
struct BrowserTabRow: Identifiable, Equatable {
    var tab: BrowserTab
    /// 0 for a top-level tab, 1 for a tab opened from it, and so on.
    var depth: Int
    var hasChildren: Bool
    /// How many tabs are folded away under this one.
    var hiddenCount: Int
    /// The last of its parent's children, so its guide line stops here.
    var isLastChild: Bool
    /// For each level above this row, whether that ancestor has more children still to come
    /// (so a guide line carries on down past this row at that level).
    var ancestorContinues: [Bool]

    var id: UUID { tab.id }
}

// MARK: - Bookmarks, highlights, history

struct BrowserBookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    /// Nil for a folder.
    var url: String?
    var children: [BrowserBookmark] = []
    var added = Date()
    /// When this bookmark last changed: sync keeps whichever side changed it most recently.
    var modified = Date()

    var isFolder: Bool { url == nil }

    init(id: UUID = UUID(), title: String, url: String?, children: [BrowserBookmark] = [],
         added: Date = Date(), modified: Date? = nil) {
        self.id = id
        self.title = title
        self.url = url
        self.children = children
        self.added = added
        self.modified = modified ?? added
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        children = (try? c.decodeIfPresent([BrowserBookmark].self, forKey: .children)) ?? []
        added = (try? c.decodeIfPresent(Date.self, forKey: .added)) ?? Date()
        modified = (try? c.decodeIfPresent(Date.self, forKey: .modified)) ?? added
    }
}

/// A passage marked on a web page, kept so it can be shown again and clipped.
struct BrowserHighlight: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var created = Date()
}

struct BrowserVisit: Codable, Equatable {
    var url: String
    var title: String
    var date = Date()
}

/// Tabs open in another browser (Chrome with the BelloBook companion, or another iPad).
struct BrowserRemoteDevice: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var updated: Date
    var tabs: [BrowserVisit]
}

// MARK: - State

/// Everything the browser remembers between launches.
struct BrowserState: Codable, Equatable {
    /// In tree order: every tab comes after its parent, with its own children right behind it.
    var tabs: [BrowserTab] = []
    var selectedTabID: UUID?
    var recentlyClosed: [BrowserTab] = []
    var bookmarks: [BrowserBookmark] = []
    /// Bookmarks removed here, by address, so sync removes them elsewhere too.
    var removedBookmarks: [String: Date] = [:]
    /// Highlights by page address.
    var highlights: [String: [BrowserHighlight]] = [:]
    var history: [BrowserVisit] = []
    var remoteDevices: [BrowserRemoteDevice] = []
    var settings = BrowserSettings()
    var templates: [WebClipTemplate] = []
    /// The template used last, so the next clip starts with it.
    var lastTemplateName = ""

    static let historyLimit = 300
    static let recentlyClosedLimit = 12

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tabs = (try? c.decodeIfPresent([BrowserTab].self, forKey: .tabs)) ?? []
        selectedTabID = try? c.decodeIfPresent(UUID.self, forKey: .selectedTabID)
        recentlyClosed = (try? c.decodeIfPresent([BrowserTab].self, forKey: .recentlyClosed)) ?? []
        bookmarks = (try? c.decodeIfPresent([BrowserBookmark].self, forKey: .bookmarks)) ?? []
        removedBookmarks = (try? c.decodeIfPresent([String: Date].self, forKey: .removedBookmarks)) ?? [:]
        highlights = (try? c.decodeIfPresent([String: [BrowserHighlight]].self, forKey: .highlights)) ?? [:]
        history = (try? c.decodeIfPresent([BrowserVisit].self, forKey: .history)) ?? []
        remoteDevices = (try? c.decodeIfPresent([BrowserRemoteDevice].self, forKey: .remoteDevices)) ?? []
        settings = (try? c.decodeIfPresent(BrowserSettings.self, forKey: .settings)) ?? BrowserSettings()
        templates = (try? c.decodeIfPresent([WebClipTemplate].self, forKey: .templates)) ?? []
        lastTemplateName = (try? c.decodeIfPresent(String.self, forKey: .lastTemplateName)) ?? ""
        normalizeTabs()
    }

    var selectedTab: BrowserTab? {
        tabs.first { $0.id == selectedTabID }
    }

    func tab(_ id: UUID) -> BrowserTab? {
        tabs.first { $0.id == id }
    }

    // MARK: Tab tree

    /// The tabs opened from `id`, and from those, and so on.
    func descendants(of id: UUID) -> [BrowserTab] {
        guard let start = tabs.firstIndex(where: { $0.id == id }) else { return [] }
        var family: Set<UUID> = [id]
        var result: [BrowserTab] = []
        // Tabs are kept in tree order, so a tab's descendants all come after it.
        for tab in tabs[(start + 1)...] {
            guard let parent = tab.parentID, family.contains(parent) else { continue }
            family.insert(tab.id)
            result.append(tab)
        }
        return result
    }

    func depth(of id: UUID) -> Int {
        var depth = 0
        var current = tab(id)?.parentID
        var seen: Set<UUID> = [id]
        while let parent = current, !seen.contains(parent), let tab = tab(parent) {
            seen.insert(parent)
            depth += 1
            current = tab.parentID
        }
        return depth
    }

    /// Puts the tabs back in tree order and repairs anything that can't be a tree: a parent that
    /// no longer exists, or tabs that are each other's parent.
    mutating func normalizeTabs() {
        let ids = Set(tabs.map(\.id))
        for index in tabs.indices {
            guard let parent = tabs[index].parentID else { continue }
            if !ids.contains(parent) || parent == tabs[index].id { tabs[index].parentID = nil }
        }
        // A tab whose chain of parents loops back on itself becomes a top-level tab.
        for index in tabs.indices {
            var seen: Set<UUID> = [tabs[index].id]
            var current = tabs[index].parentID
            while let parent = current {
                if seen.contains(parent) {
                    tabs[index].parentID = nil
                    break
                }
                seen.insert(parent)
                current = tabs.first { $0.id == parent }?.parentID
            }
        }

        var children: [UUID?: [BrowserTab]] = [:]
        for tab in tabs { children[tab.parentID, default: []].append(tab) }
        var ordered: [BrowserTab] = []
        func visit(_ parent: UUID?) {
            // Pinned tabs lead the top level.
            let group = children[parent] ?? []
            let sorted = parent == nil ? group.filter(\.isPinned) + group.filter { !$0.isPinned } : group
            for tab in sorted {
                ordered.append(tab)
                visit(tab.id)
            }
        }
        visit(nil)
        tabs = ordered

        if selectedTabID == nil || !tabs.contains(where: { $0.id == selectedTabID }) {
            selectedTabID = tabs.first?.id
        }
    }

    /// Opens a tab. With `parent`, the tab goes under that tab, after the tabs already there.
    @discardableResult
    mutating func openTab(url: String = "", title: String = "", parent: UUID? = nil, select: Bool = true) -> UUID {
        var tab = BrowserTab(url: url, title: title)
        if let parent, let parentIndex = tabs.firstIndex(where: { $0.id == parent }) {
            tab.parentID = parent
            tabs.insert(tab, at: parentIndex + 1 + descendants(of: parent).count)
            // A folded parent would hide the tab that was just asked for.
            tabs[parentIndex].isCollapsed = false
        } else {
            tabs.append(tab)
        }
        if select { selectedTabID = tab.id }
        return tab.id
    }

    /// Closes one tab. The tabs under it move up to where it was.
    mutating func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closed = tabs[index]
        let rowsBefore = visibleRows(tree: true).map(\.id)

        for childIndex in tabs.indices where tabs[childIndex].parentID == id {
            tabs[childIndex].parentID = closed.parentID
        }
        tabs.remove(at: index)
        remember(closed)

        if selectedTabID == id {
            // Prefer the row that was right below, then the one above.
            let position = rowsBefore.firstIndex(of: id) ?? 0
            let after = rowsBefore.dropFirst(position + 1).first { candidate in tabs.contains { $0.id == candidate } }
            let before = rowsBefore.prefix(position).last { candidate in tabs.contains { $0.id == candidate } }
            selectedTabID = after ?? before
        }
        normalizeTabs()
        if tabs.isEmpty { openTab() }
    }

    /// Closes a tab together with every tab under it.
    mutating func closeTree(_ id: UUID) {
        let family = [id] + descendants(of: id).map(\.id)
        for member in family.reversed() {
            guard let index = tabs.firstIndex(where: { $0.id == member }) else { continue }
            remember(tabs[index])
            tabs.remove(at: index)
        }
        if let selected = selectedTabID, family.contains(selected) { selectedTabID = nil }
        normalizeTabs()
        if tabs.isEmpty { openTab() }
    }

    mutating func closeOtherTabs(keeping id: UUID) {
        for tab in tabs where tab.id != id && !tab.isPinned { remember(tab) }
        tabs.removeAll { $0.id != id && !$0.isPinned }
        selectedTabID = id
        normalizeTabs()
        if tabs.isEmpty { openTab() }
    }

    private mutating func remember(_ tab: BrowserTab) {
        guard !tab.url.isEmpty else { return }
        recentlyClosed.insert(tab, at: 0)
        if recentlyClosed.count > Self.recentlyClosedLimit {
            recentlyClosed.removeLast(recentlyClosed.count - Self.recentlyClosedLimit)
        }
    }

    @discardableResult
    mutating func reopenClosedTab() -> UUID? {
        guard !recentlyClosed.isEmpty else { return nil }
        let tab = recentlyClosed.removeFirst()
        let parent = tab.parentID.flatMap { id in tabs.contains { $0.id == id } ? id : nil }
        return openTab(url: tab.url, title: tab.title, parent: parent)
    }

    mutating func toggleCollapsed(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].isCollapsed.toggle()
        // Folding a tab away while one of its children is showing would leave nothing selected on screen.
        if tabs[index].isCollapsed, let selected = selectedTabID,
           descendants(of: id).contains(where: { $0.id == selected }) {
            selectedTabID = id
        }
    }

    mutating func togglePinned(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].isPinned.toggle()
        if tabs[index].isPinned { tabs[index].parentID = nil } // pinned tabs sit at the top level
        normalizeTabs()
    }

    /// Moves a tab under the tab just above it at the same level.
    mutating func indentTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }), !tabs[index].isPinned else { return }
        let parent = tabs[index].parentID
        guard let sibling = tabs[..<index].last(where: { $0.parentID == parent && !$0.isPinned }) else { return }
        tabs[index].parentID = sibling.id
        if let siblingIndex = tabs.firstIndex(where: { $0.id == sibling.id }) { tabs[siblingIndex].isCollapsed = false }
        normalizeTabs()
    }

    /// Moves a tab out one level, to sit right after the tab it was under.
    mutating func outdentTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }),
              let parentID = tabs[index].parentID,
              let parent = tab(parentID) else { return }
        var moving = [tabs[index]] + descendants(of: id)
        moving[0].parentID = parent.parentID
        let movingIDs = Set(moving.map(\.id))
        tabs.removeAll { movingIDs.contains($0.id) }
        guard let parentIndex = tabs.firstIndex(where: { $0.id == parentID }) else { return }
        tabs.insert(contentsOf: moving, at: parentIndex + 1 + descendants(of: parentID).count)
        normalizeTabs()
    }

    mutating func updateTab(_ id: UUID, url: String? = nil, title: String? = nil) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if let url { tabs[index].url = url }
        if let title { tabs[index].title = title }
        tabs[index].lastVisited = Date()
    }

    /// The rows to show. In a tree, tabs under a folded tab are left out and every row knows
    /// how deep it sits; otherwise every tab is a row at the top level.
    func visibleRows(tree: Bool) -> [BrowserTabRow] {
        guard tree else {
            return tabs.map {
                BrowserTabRow(tab: $0, depth: 0, hasChildren: false, hiddenCount: 0, isLastChild: true, ancestorContinues: [])
            }
        }
        var childIDs: [UUID?: [UUID]] = [:]
        for tab in tabs { childIDs[tab.parentID, default: []].append(tab.id) }

        var rows: [BrowserTabRow] = []
        func visit(_ parent: UUID?, depth: Int, continues: [Bool]) {
            let ids = childIDs[parent] ?? []
            for (position, id) in ids.enumerated() {
                guard let tab = tab(id) else { continue }
                let isLast = position == ids.count - 1
                let kids = childIDs[id] ?? []
                rows.append(BrowserTabRow(tab: tab, depth: depth, hasChildren: !kids.isEmpty,
                                          hiddenCount: tab.isCollapsed ? descendants(of: id).count : 0,
                                          isLastChild: isLast, ancestorContinues: continues))
                if !tab.isCollapsed {
                    visit(id, depth: depth + 1, continues: continues + [!isLast])
                }
            }
        }
        visit(nil, depth: 0, continues: [])
        return rows
    }

    // MARK: History

    mutating func recordVisit(url: String, title: String) {
        guard url.hasPrefix("http") else { return }
        history.removeAll { $0.url == url }
        history.insert(BrowserVisit(url: url, title: title), at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
    }

    /// Bookmarks, open tabs and visited pages that match what is being typed, best first.
    func suggestions(for typed: String, limit: Int = 6) -> [BrowserVisit] {
        let query = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }
        var seen: Set<String> = []
        var result: [BrowserVisit] = []
        func consider(url: String, title: String) {
            guard result.count < limit, !url.isEmpty, !seen.contains(url) else { return }
            guard url.lowercased().contains(query) || title.lowercased().contains(query) else { return }
            seen.insert(url)
            result.append(BrowserVisit(url: url, title: title))
        }
        for bookmark in allBookmarks() { consider(url: bookmark.url ?? "", title: bookmark.title) }
        for tab in tabs { consider(url: tab.url, title: tab.title) }
        for visit in history { consider(url: visit.url, title: visit.title) }
        return result
    }

    // MARK: Bookmarks

    /// Every bookmark (not folders), in the order they appear.
    func allBookmarks() -> [BrowserBookmark] {
        var result: [BrowserBookmark] = []
        func walk(_ nodes: [BrowserBookmark]) {
            for node in nodes {
                if node.isFolder { walk(node.children) } else { result.append(node) }
            }
        }
        walk(bookmarks)
        return result
    }

    func isBookmarked(_ url: String) -> Bool {
        guard !url.isEmpty else { return false }
        return allBookmarks().contains { $0.url == url }
    }

    /// Adds a bookmark at the top level, or inside the folder with the given path.
    mutating func addBookmark(title: String, url: String, folder: [String] = [], now: Date = Date()) {
        guard !url.isEmpty, !isBookmarked(url) else { return }
        let bookmark = BrowserBookmark(title: title.isEmpty ? AddressResolver.displayText(for: url) : title, url: url, added: now)
        Self.insert(bookmark, into: &bookmarks, folder: folder)
        removedBookmarks[url] = nil
    }

    mutating func removeBookmark(url: String, now: Date = Date()) {
        guard isBookmarked(url) else { return }
        bookmarks = Self.removing(url: url, from: bookmarks)
        removedBookmarks[url] = now
    }

    mutating func toggleBookmark(title: String, url: String) {
        if isBookmarked(url) { removeBookmark(url: url) } else { addBookmark(title: title, url: url) }
    }

    static func insert(_ bookmark: BrowserBookmark, into nodes: inout [BrowserBookmark], folder: [String]) {
        guard let name = folder.first else {
            nodes.append(bookmark)
            return
        }
        if let index = nodes.firstIndex(where: { $0.isFolder && $0.title == name }) {
            insert(bookmark, into: &nodes[index].children, folder: Array(folder.dropFirst()))
        } else {
            var created = BrowserBookmark(title: name, url: nil, added: bookmark.added)
            insert(bookmark, into: &created.children, folder: Array(folder.dropFirst()))
            nodes.append(created)
        }
    }

    /// The tree without the bookmark at this address. A folder emptied by the removal goes too;
    /// one that was already empty stays.
    static func removing(url: String, from nodes: [BrowserBookmark]) -> [BrowserBookmark] {
        nodes.compactMap { node in
            if node.url == url { return nil }
            guard node.isFolder else { return node }
            var folder = node
            folder.children = removing(url: url, from: node.children)
            return folder.children.isEmpty && !node.children.isEmpty ? nil : folder
        }
    }

    // MARK: Highlights

    func highlights(for url: String) -> [BrowserHighlight] {
        highlights[Self.highlightKey(url)] ?? []
    }

    mutating func addHighlight(_ text: String, to url: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !url.isEmpty else { return }
        let key = Self.highlightKey(url)
        guard !(highlights[key] ?? []).contains(where: { $0.text == trimmed }) else { return }
        highlights[key, default: []].append(BrowserHighlight(text: trimmed))
    }

    mutating func removeHighlight(_ id: UUID, from url: String) {
        let key = Self.highlightKey(url)
        highlights[key]?.removeAll { $0.id == id }
        if highlights[key]?.isEmpty == true { highlights[key] = nil }
    }

    /// A page's highlights are filed under its address without the #fragment, so they are found
    /// again whichever part of the page a link pointed at.
    static func highlightKey(_ url: String) -> String {
        guard let hash = url.firstIndex(of: "#") else { return url }
        return String(url[..<hash])
    }
}
