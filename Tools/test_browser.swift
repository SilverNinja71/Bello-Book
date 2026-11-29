import Foundation

// Tests for the browser pane's logic: the tab tree, the address bar, Chrome's bookmark file,
// sync with other browsers, and the Obsidian Web Clipper template engine. None of it needs
// UIKit, so this runs on a Mac (and on Linux) straight from the command line:
//
//   swiftc -parse-as-library -o /tmp/browser_test Tools/test_browser.swift Parchment/Browser/BrowserModels.swift \
//     Parchment/Browser/AddressResolver.swift Parchment/Browser/ChromeBookmarks.swift \
//     Parchment/Browser/BrowserSyncDocument.swift Parchment/Browser/WebClipTemplate.swift \
//     Parchment/Browser/ClipScriptEngine.swift Parchment/Browser/ClipEngineBundle.swift \
//     Parchment/Browser/PageExtractorScript.swift && /tmp/browser_test
//
// On Linux, add `-I Tools/CJavaScriptCore -Xcc -I/usr/include/webkitgtk-4.1` after `swiftc`
// (see Tools/CJavaScriptCore/module.modulemap). Run it from the repository's top folder: it
// reads Tools/clip_engine_cases.json.

var failures = 0
var checks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("✗ line \(line): \(message())")
    }
}

func equal<T: Equatable>(_ actual: T, _ expected: T, _ what: String = "", line: UInt = #line) {
    check(actual == expected, "\(what.isEmpty ? "" : what + ": ")expected \(expected), got \(actual)", line: line)
}

@main
struct BrowserTests {
    static let zone = TimeZone(secondsFromGMT: -8 * 3600)!
    static let noon: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 14, minute: 5, second: 9))!
    }()

    static func main() {
        // Templates write times in the device's own zone, so the tests pin one (UTC−8).
        setenv("TZ", "Etc/GMT+8", 1)
        tabTree()
        addressBar()
        chromeBookmarks()
        browserSync()
        clipTemplates()
        clipFilters()
        clipEngineCases()
        print(failures == 0 ? "✓ Browser: all \(checks) checks pass." : "✗ Browser: \(failures) of \(checks) checks failed.")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Tabs

    static func tabTree() {
        var state = BrowserState()
        let a = state.openTab(url: "https://a.example/", title: "A")
        let b = state.openTab(url: "https://b.example/", title: "B")
        let a1 = state.openTab(url: "https://a.example/1", title: "A1", parent: a)
        state.openTab(url: "https://a.example/2", title: "A2", parent: a)
        let a1a = state.openTab(url: "https://a.example/1/a", title: "A1a", parent: a1)
        func titles(_ s: BrowserState) -> String { s.tabs.map(\.title).joined(separator: " ") }

        equal(titles(state), "A A1 A1a A2 B", "a tab opens under its parent, after the tabs already there")
        equal(state.selectedTabID, a1a, "a new tab is selected")
        let rows = state.visibleRows(tree: true)
        equal(rows.map(\.depth), [0, 1, 2, 1, 0], "depths")
        equal(rows.map(\.hasChildren), [true, true, false, false, false], "which rows have children")
        equal(rows.map(\.isLastChild), [false, false, true, true, true], "last children")
        equal(rows[2].ancestorContinues, [true, true], "above A1a, both A (B follows) and A1 (A2 follows) have more to come")
        equal(rows[3].ancestorContinues, [true], "A2")
        equal(state.visibleRows(tree: false).map(\.depth), [0, 0, 0, 0, 0], "a flat list has no depth")
        equal(state.depth(of: a1a), 2)
        equal(state.descendants(of: a).map(\.title), ["A1", "A1a", "A2"])

        // Folding a tab away hides what is under it and never leaves the selection hidden.
        state.toggleCollapsed(a)
        equal(state.visibleRows(tree: true).map(\.tab.title), ["A", "B"], "folded")
        equal(state.visibleRows(tree: true)[0].hiddenCount, 3)
        equal(state.selectedTabID, a, "selection moves to the folded tab")
        state.toggleCollapsed(a)

        // Opening under a folded tab unfolds it.
        state.toggleCollapsed(a1)
        _ = state.openTab(url: "https://a.example/1/b", title: "A1b", parent: a1)
        check(state.tab(a1)?.isCollapsed == false, "opening a child unfolds its parent")
        equal(titles(state), "A A1 A1a A1b A2 B")

        // Closing a tab lifts its children up to where it was.
        var closing = state
        closing.selectedTabID = a1
        closing.closeTab(a1)
        equal(titles(closing), "A A1a A1b A2 B", "children move up")
        equal(closing.tab(a1a)?.parentID, a)
        equal(closing.selectedTabID, a1a, "the row below takes the selection")
        equal(closing.recentlyClosed.first?.title, "A1")
        equal(closing.reopenClosedTab().flatMap { closing.tab($0)?.title }, "A1", "reopen")
        equal(closing.tabs.last(where: { $0.title == "A1" })?.parentID, a, "a reopened tab goes back under its parent")

        // Closing a whole tree.
        var tree = state
        tree.closeTree(a)
        equal(titles(tree), "B")
        equal(tree.selectedTabID, b)
        tree.closeTab(b)
        equal(tree.tabs.count, 1, "closing the last tab leaves a fresh one")
        equal(tree.tabs[0].url, "")
        check(tree.selectedTabID == tree.tabs[0].id, "and selects it")

        // Indent and outdent.
        var moving = BrowserState()
        let one = moving.openTab(title: "1"), two = moving.openTab(title: "2"), three = moving.openTab(title: "3")
        moving.indentTab(two)
        moving.indentTab(three)
        equal(moving.tab(two)?.parentID, one)
        equal(moving.tab(three)?.parentID, one, "indent goes under the tab above at the same level")
        moving.indentTab(three)
        equal(moving.tab(three)?.parentID, two)
        moving.outdentTab(two)
        equal(moving.tabs.map(\.title).joined(), "123")
        check(moving.tab(two)?.parentID == nil && moving.tab(three)?.parentID == two, "outdent takes its children along")
        moving.togglePinned(three)
        equal(moving.tabs.first?.title, "3", "pinned tabs lead")
        check(moving.tab(three)?.parentID == nil, "a pinned tab is top-level")

        // Repair: a missing parent, and tabs that are each other's parent.
        var broken = BrowserState()
        var x = BrowserTab(url: "https://x.example/", title: "X"), y = BrowserTab(url: "https://y.example/", title: "Y")
        var z = BrowserTab(url: "https://z.example/", title: "Z")
        x.parentID = y.id
        y.parentID = x.id
        z.parentID = UUID()
        broken.tabs = [x, y, z]
        broken.normalizeTabs()
        equal(broken.tabs.count, 3, "no tab is lost in repair")
        check(broken.tabs.contains { $0.parentID == nil }, "a loop is broken")
        check(broken.tab(z.id)?.parentID == nil, "a tab whose parent is gone becomes top-level")
        check(broken.selectedTabID != nil, "something is selected")

        // State saved by an older build (fewer fields) still opens.
        let old = #"{"tabs":[{"url":"https://a.example/","title":"A"}],"settings":{"tabLayout":"tree","somethingNew":1}}"#
        let decoded = try? JSONDecoder().decode(BrowserState.self, from: Data(old.utf8))
        equal(decoded?.tabs.count, 1)
        equal(decoded?.settings.tabLayout, .tree)
        equal(decoded?.settings.searchEngine, .google, "Google is the default search")
        check(decoded?.selectedTabID != nil, "loading selects a tab")

        // Bookmarks, suggestions, highlights.
        var marks = BrowserState()
        marks.addBookmark(title: "Swift", url: "https://swift.org/", folder: ["Dev", "Languages"])
        marks.addBookmark(title: "Obsidian", url: "https://obsidian.md/")
        marks.addBookmark(title: "Duplicate", url: "https://obsidian.md/")
        equal(marks.allBookmarks().count, 2, "an address is bookmarked once")
        equal(marks.bookmarks.first?.children.first?.children.first?.title, "Swift", "nested folders are made")
        marks.removeBookmark(url: "https://swift.org/")
        equal(marks.bookmarks.map(\.title), ["Obsidian"], "emptied folders go")
        check(marks.removedBookmarks["https://swift.org/"] != nil, "a removal is remembered for sync")
        marks.recordVisit(url: "https://example.com/swift-guide", title: "Guide")
        equal(marks.suggestions(for: "obsid").first?.url, "https://obsidian.md/")
        equal(marks.suggestions(for: "GUIDE").first?.title, "Guide")
        marks.addHighlight("  a passage  ", to: "https://example.com/page#part")
        marks.addHighlight("a passage", to: "https://example.com/page")
        equal(marks.highlights(for: "https://example.com/page#other").map(\.text), ["a passage"], "highlights are per page, not per #fragment")
    }

    // MARK: - Address bar

    static func addressBar() {
        func go(_ typed: String, _ engine: SearchEngine = .google, custom: String = "") -> String {
            AddressResolver.resolve(typed, engine: engine, customTemplate: custom)?.absoluteString ?? "nil"
        }
        equal(go("example.com"), "https://example.com")
        equal(go("  sub.example.co.uk/path?q=1 "), "https://sub.example.co.uk/path?q=1")
        equal(go("https://example.com/a b"), "https://example.com/a%20b")
        equal(go("http://example.com"), "http://example.com")
        equal(go("localhost:3000/app"), "http://localhost:3000/app")
        equal(go("192.168.1.20:8765"), "http://192.168.1.20:8765")
        equal(go("nas.local"), "http://nas.local")
        equal(go("obsidian://open?vault=Notes"), "obsidian://open?vault=Notes")
        equal(go("about:blank"), "about:blank")
        equal(go("swift concurrency"), "https://www.google.com/search?q=swift%20concurrency")
        equal(go("what is 2+2 & why?"), "https://www.google.com/search?q=what%20is%202%2B2%20%26%20why%3F")
        equal(go("readme.md is a file"), "https://www.google.com/search?q=readme.md%20is%20a%20file")
        equal(go("hello"), "https://www.google.com/search?q=hello", "one word is a search")
        equal(go("e.g."), "https://www.google.com/search?q=e.g.", "not every dot makes a site")
        equal(go("note: remember this"), "https://www.google.com/search?q=note%3A%20remember%20this")
        equal(go("cats", .duckDuckGo), "https://duckduckgo.com/?q=cats")
        equal(go("cats", .custom, custom: "https://search.example/?s={query}"), "https://search.example/?s=cats")
        equal(go("cats", .custom, custom: "not a template"), "https://www.google.com/search?q=cats", "a broken custom engine falls back to Google")
        equal(go(""), "nil")
        equal(AddressResolver.displayText(for: "https://www.example.com/"), "example.com")
        equal(AddressResolver.displayText(for: "https://example.com/a/b"), "example.com/a/b")
        equal(AddressResolver.domain(of: "https://www.Example.com/x"), "example.com")
        check(AddressResolver.isExternalScheme(URL(string: "obsidian://new?file=x")!), "obsidian: links are handed to Obsidian")
        check(!AddressResolver.isExternalScheme(URL(string: "https://example.com")!), "web pages load in the pane")
    }

    // MARK: - Chrome's bookmark file

    static func chromeBookmarks() {
        let exported = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1700000000" LAST_MODIFIED="1700000500" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>
            <DL><p>
                <DT><A HREF="https://obsidian.md/" ADD_DATE="1700000001" ICON="data:image/png;base64,AAAA">Obsidian &amp; friends</A>
                <DT><H3 ADD_DATE="1700000002">Research &lt;2026&gt;</H3>
                <DL><p>
                    <DT><A HREF="https://example.com/a?x=1&amp;y=2" ADD_DATE="1700000003">Caf&#233; &#x2014; notes</A>
                    <DT><A HREF="javascript:alert(1)">A bookmarklet</A>
                    <DT><A HREF="chrome://settings/">Settings</A>
                </DL><p>
            </DL><p>
            <DT><A HREF="https://swift.org/" ADD_DATE="1700000004"></A>
        </DL><p>
        """
        let tree = ChromeBookmarks.parse(html: exported)
        equal(tree.map(\.title), ["Bookmarks bar", "swift.org"], "top level; an untitled bookmark is named by its address")
        equal(tree.first?.children.map(\.title), ["Obsidian & friends", "Research <2026>"])
        let research = tree.first?.children.last
        equal(research?.children.map(\.title), ["Café — notes"], "entities are decoded; bookmarklets and chrome:// pages are left out")
        equal(research?.children.first?.url, "https://example.com/a?x=1&y=2")
        equal(tree.first?.children.first?.added, Date(timeIntervalSince1970: 1_700_000_001))

        let again = ChromeBookmarks.parse(html: ChromeBookmarks.export(tree))
        func outline(_ nodes: [BrowserBookmark]) -> String {
            nodes.map { $0.isFolder ? "\($0.title)[\(outline($0.children))]" : "\($0.title)<\($0.url ?? "")>" }.joined(separator: ",")
        }
        equal(outline(again), outline(tree), "export then import gives the same tree")
        check(ChromeBookmarks.export(tree).hasPrefix("<!DOCTYPE NETSCAPE-Bookmark-file-1>"), "the export is a bookmark file Chrome accepts")

        var state = BrowserState()
        state.addBookmark(title: "Already here", url: "https://obsidian.md/")
        equal(ChromeBookmarks.merge(tree, into: &state), 2, "importing skips what is already bookmarked")
        equal(state.allBookmarks().count, 3)
        equal(ChromeBookmarks.merge(tree, into: &state), 0, "importing twice adds nothing")
        equal(ChromeBookmarks.parse(html: "<DL><p><DT><H3>Cut off</H3><DL><p><DT><A HREF=\"https://a.example/\">A</A>").first?.children.count, 1,
              "a file cut off before its closing tags keeps what was read")
    }

    // MARK: - Sync with other browsers

    static func browserSync() {
        // The shared cases, which the Chrome companion's sync-core.js must pass too.
        let casesURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("browser_sync_cases.json")
        let cases = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: casesURL))) as? [[String: Any]]) ?? []
        check(!cases.isEmpty, "Tools/browser_sync_cases.json is readable")
        for entry in cases {
            func document(_ key: String) -> BrowserSyncDocument {
                let data = (try? JSONSerialization.data(withJSONObject: entry[key] ?? [:])) ?? Data()
                return BrowserSyncDocument.decode(data) ?? BrowserSyncDocument()
            }
            let now = (entry["now"] as? NSNumber)?.doubleValue ?? 0
            func summary(_ merged: BrowserSyncDocument) -> [String] {
                merged.bookmarks.map { "\($0.url)|\($0.title)|\($0.folder.joined(separator: "/"))|\($0.deleted ? "removed" : "live")" }
                    + merged.devices.keys.sorted().map { "device:\($0)|\(merged.devices[$0]!.name)|\(merged.devices[$0]!.tabs.count)" }
            }
            let name = entry["name"] as? String ?? ""
            let expected = entry["expected"] as? [String] ?? []
            equal(summary(document("a").merged(with: document("b"), now: now)), expected, name)
            equal(summary(document("b").merged(with: document("a"), now: now)), expected, name + " (other way round)")
        }

        // The same bookmark, made at different times in two browsers, settles on the earlier date
        // whichever way round the files are merged.
        let early = BrowserSyncDocument.Entry(url: "https://a.example/", title: "A", folder: [], added: 100, modified: 500, deleted: false)
        var late = early
        late.added = 400
        equal(BrowserSyncDocument.newer(early, late).added, 100)
        equal(BrowserSyncDocument.newer(late, early).added, 100)

        // Two devices, end to end.
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var ipad = BrowserState()
        ipad.openTab(url: "https://ipad.example/", title: "On iPad")
        ipad.addBookmark(title: "Obsidian", url: "https://obsidian.md/", folder: ["Tools"], now: start)
        let first = BrowserSyncDocument.sync(state: &ipad, remote: nil, deviceID: "ipad", deviceName: "iPad", now: start)
        check(first != nil, "the first sync writes the file")
        equal(first.flatMap(BrowserSyncDocument.decode)?.devices["ipad"]?.tabs.map(\.url), ["https://ipad.example/"], "open tabs are shared")
        var privately = ipad
        privately.settings.shareOpenTabs = false
        equal(BrowserSyncDocument(state: privately, deviceID: "ipad", deviceName: "iPad", now: start).devices["ipad"]?.tabs.count, 0,
              "unless sharing tabs is turned off")

        // Chrome adds a bookmark, renames one and reports a tab.
        var remote = BrowserSyncDocument.decode(first ?? Data()) ?? BrowserSyncDocument()
        let later = start.timeIntervalSince1970 + 600
        remote.bookmarks.append(.init(url: "https://swift.org/", title: "Swift", folder: ["Bookmarks bar"], added: later, modified: later, deleted: false))
        if let index = remote.bookmarks.firstIndex(where: { $0.url == "https://obsidian.md/" }) {
            remote.bookmarks[index].title = "Obsidian (renamed in Chrome)"
            remote.bookmarks[index].modified = later
        }
        remote.devices["mac"] = .init(name: "Chrome on Mac", kind: "chrome", updated: later, tabs: [.init(url: "https://mac.example/", title: "On Mac")])

        let second = BrowserSyncDocument.sync(state: &ipad, remote: remote.encoded(), deviceID: "ipad", deviceName: "iPad",
                                              now: start.addingTimeInterval(700))
        equal(ipad.allBookmarks().map(\.title).sorted(), ["Obsidian (renamed in Chrome)", "Swift"], "Chrome's changes arrive")
        equal(ipad.bookmarks.first(where: { $0.title == "Bookmarks bar" })?.children.first?.url, "https://swift.org/", "in their folder")
        equal(ipad.remoteDevices.map(\.name), ["Chrome on Mac"], "Chrome's tabs are listed")
        equal(ipad.remoteDevices.first?.tabs.first?.url, "https://mac.example/")
        check(second == nil, "nothing to write back when only the other side changed")

        // Removing on the iPad reaches the file, and Chrome's copy of it loses.
        ipad.removeBookmark(url: "https://swift.org/", now: start.addingTimeInterval(800))
        let third = BrowserSyncDocument.sync(state: &ipad, remote: remote.encoded(), deviceID: "ipad", deviceName: "iPad",
                                             now: start.addingTimeInterval(900))
        let written = third.flatMap(BrowserSyncDocument.decode)
        check(written?.bookmarks.first(where: { $0.url == "https://swift.org/" })?.deleted == true, "the removal is written as a marker")
        check(!ipad.isBookmarked("https://swift.org/"), "and the bookmark stays removed")

        // A bookmark moved to another folder elsewhere follows.
        var moved = written ?? BrowserSyncDocument()
        if let index = moved.bookmarks.firstIndex(where: { $0.url == "https://obsidian.md/" }) {
            moved.bookmarks[index].folder = ["Bookmarks bar", "Notes"]
            moved.bookmarks[index].modified = later + 5000
        }
        _ = BrowserSyncDocument.sync(state: &ipad, remote: moved.encoded(), deviceID: "ipad", deviceName: "iPad", now: start.addingTimeInterval(6000))
        equal(ipad.bookmarks.map(\.title), ["Bookmarks bar"], "the old folder, now empty, is gone")
        equal(ipad.bookmarks.first?.children.first?.title, "Notes")
        equal(ipad.allBookmarks().count, 1)
        check(BrowserSyncDocument.decode(Data("not json".utf8)) == nil, "a damaged file is not taken for an empty one")
    }

    // MARK: - Clipping templates

    static func samplePage() -> ClippedPage {
        var page = ClippedPage()
        page.title = "How Tides Work: A [Short] Guide?"
        page.url = "https://www.example.co.uk/science/tides#:~:text=spring%20tide"
        page.author = "Jane Doe, Sam O'Neil"
        page.description = "Why the sea rises \"twice\" a day."
        page.published = "2024-12-01T09:30:00+00:00"
        page.site = "Example Science"
        page.image = "https://www.example.co.uk/tides.jpg"
        page.content = "The Moon pulls on the sea.\n\n## Spring tides\n\nThey are ==the highest==."
        page.words = 12
        page.meta = ["name:keywords": "tides, moon", "property:og:type": "article"]
        page.selectors = ["selector:h2": ["Spring tides", "Neap tides"], "selector:img.hero?src": ["https://www.example.co.uk/hero.png"],
                          "selectorHtml:.lede": ["<p class=\"lede\">Hi <b>there</b></p>"], "selector:.missing": []]
        page.markdown = ["<p class=\"lede\">Hi <b>there</b></p>": "Hi **there**"]
        page.schema = #"[{"@type":"Article","headline":"How Tides Work","author":[{"@type":"Person","name":"Jane Doe"},{"@type":"Person","name":"Sam O'Neil"}],"wordCount":1200,"keywords":["tides","moon"]},{"@type":["Recipe","Thing"],"name":"Cookie","recipeYield":"12"}]"#
        return page
    }

    static func clipTemplates() {
        let context = ClipContext(page: samplePage(), highlights: [], now: noon, notebookTitle: nil)

        // The default template gives the note Obsidian Web Clipper gives.
        let clip = WebClipTemplate.standard.render(context)
        equal(clip.noteName, "How Tides Work A Short Guide", "characters a note name can't hold are dropped")
        equal(clip.path, "Clippings")
        equal(clip.frontmatter, """
        ---
        title: "How Tides Work: A [Short] Guide?"
        source: "https://www.example.co.uk/science/tides"
        author:
          - "[[Jane Doe]]"
          - "[[Sam O'Neil]]"
        published: 2024-12-01
        created: 2026-11-28
        description: "Why the sea rises \\"twice\\" a day."
        tags:
          - "clippings"
        ---

        """, "frontmatter")
        equal(clip.content, samplePage().content)
        check(clip.fullContent.hasPrefix("---\ntitle:") && clip.fullContent.contains("---\nThe Moon"), "the body follows the frontmatter directly")

        // The hand-off link, as the extension builds it.
        let link = ObsidianURL.saving(clip, vault: "My Notes")?.absoluteString ?? ""
        check(link.hasPrefix("obsidian://new?file=Clippings%2FHow%20Tides%20Work%20A%20Short%20Guide&vault=My%20Notes&clipboard&content="), link)
        var appending = clip
        appending.behavior = WebClipTemplate.Behavior.appendSpecific
        check(ObsidianURL.saving(appending, vault: "")?.absoluteString.contains("&append=true&clipboard") == true, "append")
        var daily = clip
        daily.behavior = WebClipTemplate.Behavior.prependDaily
        check(ObsidianURL.saving(daily, vault: "V", silent: true)?.absoluteString.hasPrefix("obsidian://daily?&prepend=true&vault=V&silent=true&clipboard") == true, "daily note")
        var inline = clip
        inline.content = "a & b"
        inline.frontmatter = ""
        check(ObsidianURL.saving(inline, vault: "", inline: true)?.absoluteString.hasSuffix("&content=a%20%26%20b") == true, "legacy: the note in the link")
        equal(ObsidianURL.encode("a/b c?d=é'()*!~"), "a%2Fb%20c%3Fd%3D%C3%A9'()*!~", "the same escaping as encodeURIComponent")

        // Adding to a note that already exists.
        let existing = "---\ntitle: \"Reading list\"\n---\nFirst entry.\n\n"
        var adding = clip
        adding.content = "New entry."
        adding.behavior = WebClipTemplate.Behavior.appendSpecific
        equal(adding.combined(withExisting: existing), "---\ntitle: \"Reading list\"\n---\nFirst entry.\n\nNew entry.\n", "append")
        adding.behavior = WebClipTemplate.Behavior.prependSpecific
        equal(adding.combined(withExisting: existing), "---\ntitle: \"Reading list\"\n---\nNew entry.\n\nFirst entry.\n\n", "prepend goes below the frontmatter")
        equal(adding.combined(withExisting: "Plain note."), "New entry.\n\nPlain note.", "prepend, no frontmatter")
        adding.behavior = WebClipTemplate.Behavior.overwrite
        equal(adding.combined(withExisting: existing), adding.fullContent, "overwrite")

        // The quote card typed onto the notebook page.
        var quoted = samplePage()
        quoted.selection = "Spring tides are the highest.\n\nNeap tides are the lowest."
        equal(ClipCard.text(for: quoted, highlights: []), """
        > [!quote] How Tides Work: A [Short] Guide?
        > Spring tides are the highest.
        >
        > Neap tides are the lowest.
        >
        > Example Science · \(quoted.url)
        """, "quote card")
        check(ClipCard.text(for: samplePage(), highlights: [BrowserHighlight(text: "marked")]).contains("> marked\n"), "highlights when nothing is selected")
        check(ClipCard.text(for: samplePage(), highlights: []).contains("> Why the sea rises"), "else the page's description")

        // Linking a clipping back to the notebook that was open.
        var linked = context
        linked.notebookTitle = "Physics: Waves"
        check(WebClipTemplate.standard.render(linked).frontmatter.contains("notebook: \"[[Physics Waves|Physics: Waves]]\"\n"), "notebook link")

        // Variables.
        let engine = ClipEngine(context: context)
        equal(engine.render("{{domain}} · {{site}} · {{words}}"), "example.co.uk · Example Science · 12")
        equal(engine.render("{{date}}"), "2026-11-28T14:05:09-08:00", "the current time, with its offset")
        equal(engine.render("{{time|date:\"HH:mm\"}} on {{date|date:\"dddd, MMMM D, YYYY\"}}"), "14:05 on Saturday, November 28, 2026")
        equal(engine.render("{{published|date:\"DD/MM/YY [at] h:mm A\"}}"), "01/12/24 at 1:30 AM", "shown in the local zone")
        equal(engine.render("{{published|date}}"), "2024-12-01")
        equal(engine.render("{{noteName}}"), "How Tides Work A Short Guide")
        equal(engine.render("{{meta:name:keywords}} / {{meta:property:og:type}}"), "tides, moon / article")
        equal(engine.render("{{selector:h2|join:\" + \"}}"), "Spring tides + Neap tides")
        equal(engine.render("{{selector:img.hero?src}}"), "https://www.example.co.uk/hero.png")
        equal(engine.render("{{selectorHtml:.lede}}"), "<p class=\"lede\">Hi <b>there</b></p>")
        equal(engine.render("{{selectorHtml:.lede|markdown}}"), "Hi **there**", "HTML the page already turned into Markdown")
        equal(engine.render("{{title|markdown}}"), "How Tides Work: A [Short] Guide?", "text that isn't HTML from the page is left alone")
        equal(engine.render("[{{selector:.missing}}][{{selector:.never-asked-for}}]"), "[][]", "nothing matched")
        equal(engine.render("{{schema:@Article:headline}}"), "How Tides Work")
        equal(engine.render("{{schema:@Article:author[*].name|join:\" & \"}}"), "Jane Doe & Sam O'Neil")
        equal(engine.render("{{schema:@Article:author[1].name}} {{schema:@Article:wordCount}}"), "Sam O'Neil 1200")
        equal(engine.render("{{schema:@Recipe:name}}/{{schema:recipeYield}}"), "Cookie/12")
        equal(engine.render("{{nothing}}[{{\"summarise this page\"}}]"), "[]", "an unknown variable and an Interpreter prompt are empty")
        equal(engine.render("{{selection ?? \"nothing selected\"}}"), "nothing selected", "fallback")
        equal(engine.render("{{title ?? \"Untitled\"}}"), "How Tides Work: A [Short] Guide?")
        equal(engine.render("a{# a comment #}b"), "ab")
        equal(engine.render("{{model}}{{modelId|upper}}{{prompt:\"three tags\"|split:\",\"}}"), "", "the Interpreter's variables are empty too")
        equal(engine.render("{{\"a literal\" ?? title}} / {{nothing ?? \"a literal\"}}"), "a literal / a literal", "a quoted string that isn't a prompt is itself")
        let broken = engine.render(["{{title|upper", "{{title|upper}}", "{% if title %}open"])
        equal(broken.outputs, ["", "HOW TIDES WORK: A [SHORT] GUIDE?", ""], "a template with a mistake gives nothing; the others are unaffected")
        check(broken.problems.contains { $0.contains("Missing closing }}") } && broken.problems.contains { $0.contains("endif") }, "and the mistakes are named: \(broken.problems)")
        equal(engine.render("{{url}} {{schema:@Article:keywords|join:\"+\"}} {{schema:headline}}"), "https://www.example.co.uk/science/tides tides+moon How Tides Work")
        equal(engine.render("{ not a variable } and {{title|lower|truncate:9}}"), "{ not a variable } and how tide…")

        // A selection takes the place of the article.
        var selected = context
        selected.page.selection = "Only this."
        equal(ClipEngine(context: selected).render("{{content}}"), "Only this.")

        // Highlights are a list of {text, timestamp}.
        var marked = context
        marked.highlights = [BrowserHighlight(text: "the highest"), BrowserHighlight(text: "twice a day")]
        equal(ClipEngine(context: marked).render("{{highlights|map: item => item.text|join:\"\\n\"}}"), "the highest\ntwice a day")
        equal(engine.render("{{highlights}}"), "", "no highlights is empty, not []")

        // Logic.
        equal(engine.render("{% if author %}By {{author}}{% else %}Unknown{% endif %}"), "By Jane Doe, Sam O'Neil")
        equal(engine.render("{% if selection %}S{% elseif site == \"Example Science\" %}E{% else %}N{% endif %}"), "E")
        equal(engine.render("{% if not selection and words != \"0\" %}yes{% endif %}"), "yes")
        equal(engine.render("{% set who = author|split:\", \"|first %}{{who|upper}}"), "JANE DOE")
        equal(engine.render("{% for h in selector:h2 %}{{loop.index}}. {{h}}{% if not loop.last %}; {% endif %}{% endfor %}"), "1. Spring tides; \n2. Neap tides", "each turn of a loop is its own line")
        equal(engine.render("{% for a in schema:@Article:author %}{{a.name}} {% endfor %}"), "Jane Doe \nSam O'Neil")

        // Property types.
        var typed = WebClipTemplate(name: "Types")
        typed.properties = [
            .init(name: "words", value: "about {{words}} words", type: "number"),
            .init(name: "read", value: "true", type: "checkbox"),
            .init(name: "unread", value: "", type: "checkbox"),
            .init(name: "when", value: "{{published}}", type: "datetime"),
            .init(name: "kept", value: "{{published|date:\"YYYY\"}}", type: "date"),
            .init(name: "empty", value: "{{selection}}", type: "text"),
            .init(name: "no list", value: "", type: "multitext"),
            .init(name: "links", value: "[[A, B]], plain, [[C]]", type: "multitext"),
            .init(name: "json", value: "{{schema:@Article:keywords}}", type: "multitext"),
            .init(name: "2nd", value: "x", type: "text"),
        ]
        equal(typed.render(context).frontmatter, """
        ---
        words: 12
        read: true
        unread: false
        when: 2024-12-01T01:30:00-08:00
        kept: 2024
        empty:
        "no list":
        links:
          - "[[A, B]]"
          - "plain"
          - "[[C]]"
        json:
          - "tides"
          - "moon"
        "2nd": "x"
        ---

        """, "property types")
        equal(WebClipTemplate(name: "Bare").render(context).frontmatter, "", "no properties, no frontmatter")

        // Values made to fit their type, as the extension's formatPropertyValue and generateFrontmatter do it.
        func written(_ value: String, as type: String) -> String {
            let fitted = ClipFrontmatter.formatted(value, type: type, template: "{{x}}")
            return ClipFrontmatter.generate([.init(name: "p", value: fitted, type: type)])
                .replacingOccurrences(of: "---\n", with: "").replacingOccurrences(of: "\n", with: "⏎")
        }
        equal(written("$1,234.50", as: "number"), "p: 1234.5⏎")
        equal(written("1.2.3", as: "number"), "p: 1.2⏎", "as much as reads as a number")
        equal(written("-0042", as: "number"), "p: -42⏎")
        equal(written(".5", as: "number"), "p: 0.5⏎")
        equal(written("none", as: "number"), "p:⏎")
        equal(written("-", as: "number"), "p:⏎")
        equal(written("TRUE", as: "checkbox"), "p: true⏎")
        equal(written("1", as: "checkbox"), "p: true⏎")
        equal(written("yes", as: "checkbox"), "p: false⏎")
        equal(written("December 1, 2024", as: "date"), "p: 2024-12-01⏎")
        equal(written("2024-12-01 09:30", as: "datetime"), "p: 2024-12-01T09:30:00-08:00⏎", "a time with no zone is local")
        equal(written("some day", as: "date"), "p: some day⏎", "what isn't a date is left as it is")
        equal(written("", as: "datetime"), "p:⏎")
        equal(written("a,,b, ", as: "multitext"), "p:⏎  - \"a\"⏎  - \"b\"⏎")
        equal(written("a, b]] c, d", as: "multitext"), "p:⏎  - \"a, b]] c\"⏎  - \"d\"⏎")
        equal(written(" [\"x\",\"y, z\",\"q\\\"r\"] ", as: "multitext"), "p:⏎  - \"x\"⏎  - \"y, z\"⏎  - \"q\\\"r\"⏎", "a JSON list keeps its commas")
        equal(written("[\"broken, json\", oops\"]", as: "multitext"), "p:⏎  - \"[\\\"broken\"⏎  - \"json\\\"\"⏎  - \"oops\\\"]\"⏎", "damaged JSON is split at its commas")
        equal(ClipFrontmatter.generate([.init(name: "it's \"q\"", value: "x", type: "text"), .init(name: "yes", value: "x", type: "text")]),
              "---\n'it''s \"q\"': \"x\"\n\"yes\": \"x\"\n---\n", "names YAML would misread are quoted")
        equal(ClipText.domain(of: "http://192.168.1.20:8080/x"), "192.168.1.20")
        equal(ClipText.domain(of: "http://localhost:3000/"), "localhost")

        // Importing and exporting the extension's template files.
        let file = """
        {
        \t"schemaVersion": "0.1.0",
        \t"name": "Recipe \\"cards\\"",
        \t"behavior": "append-specific",
        \t"noteContentFormat": "{{content}}\\n\\n> {{description}}",
        \t"properties": [
        \t\t{
        \t\t\t"name": "said",
        \t\t\t"value": "{{title|replace:\\\\\\"a\\\\\\":\\\\\\"b\\\\\\"}}",
        \t\t\t"type": "text"
        \t\t},
        \t\t{
        \t\t\t"name": "odd",
        \t\t\t"value": "x",
        \t\t\t"type": "not a type"
        \t\t}
        \t],
        \t"triggers": [
        \t\t"https://www.example.co.uk/recipes",
        \t\t"schema:@Recipe"
        \t],
        \t"noteNameFormat": "{{title}}",
        \t"path": "Recipes"
        }
        """
        let imported = try? WebClipTemplate.importing(json: Data(file.utf8))
        equal(imported?.name, "Recipe \"cards\"")
        equal(imported?.behavior, .appendSpecific)
        equal(imported?.path, "Recipes")
        equal(imported?.properties.first?.value, "{{title|replace:\"a\":\"b\"}}", "stored escapes are undone")
        equal(imported?.properties.last?.type, "text", "an unknown type is text")
        equal(imported?.triggers.count, 2)
        if let imported {
            let exported = imported.exportedJSON()
            let round = try? WebClipTemplate.importing(json: Data(exported.utf8))
            equal(round?.properties.map(\.value), imported.properties.map(\.value), "export then import")
            equal(round?.noteContentFormat, imported.noteContentFormat)
            check(exported.contains("\t\"schemaVersion\": \"0.1.0\",\n\t\"name\""), "the extension's key order and tab indent")
            check((try? JSONSerialization.jsonObject(with: Data(exported.utf8))) != nil, "the export is valid JSON")
            equal(imported.exportFileName, "recipe-cards-clipper.json")
        }
        check((try? WebClipTemplate.importing(json: Data("{\"name\":\"x\"}".utf8))) == nil, "a file that isn't a template is refused")
        check((try? WebClipTemplate.importing(json: Data("[1,2]".utf8))) == nil, "so is JSON of the wrong shape")
        check((try? JSONSerialization.jsonObject(with: Data(WebClipTemplate.standard.exportedJSON().utf8))) != nil, "the default template exports as valid JSON")

        // Which template a page gets.
        var general = WebClipTemplate(name: "General")
        var site = WebClipTemplate(name: "Site"); site.triggers = ["https://www.example.co.uk/"]
        var section = WebClipTemplate(name: "Section"); section.triggers = ["https://www.example.co.uk/science"]
        var pattern = WebClipTemplate(name: "Pattern"); pattern.triggers = ["/example\\.[a-z.]+\\/news/"]
        var recipe = WebClipTemplate(name: "Recipe"); recipe.triggers = ["schema:@Recipe.name=Cookie"]
        var other = WebClipTemplate(name: "Other"); other.triggers = ["schema:@Movie"]
        general.triggers = []
        let all = [general, site, section, pattern, recipe, other]
        func pick(_ url: String, _ schema: String = "[]") -> String { WebClipTemplate.matching(url: url, schemaJSON: schema, in: all)?.name ?? "" }
        equal(pick("https://www.example.co.uk/science/tides"), "Section", "the longest matching address wins")
        equal(pick("https://www.example.co.uk/about"), "Site")
        equal(pick("https://m.example.org/news/today"), "Pattern")
        equal(pick("https://elsewhere.example/", samplePage().schema), "Recipe")
        equal(pick("https://elsewhere.example/"), "General", "no match: the first template")
        check(WebClipTemplate.triggered(url: "https://elsewhere.example/", schemaJSON: "[]", in: all) == nil, "and no trigger claims the page")
        equal(WebClipTemplate(name: "S").selectorRequests, [])
        var asking = WebClipTemplate(name: "Asks")
        asking.noteContentFormat = "{{selector:h2|join}} {{selectorHtml:.lede}} {{ selector:img.hero?src }} {{selector:h2}}"
        asking.properties = [.init(name: "tags", value: "{% for tag in selector:a[rel=\"tag\"] %}{{tag}},{% endfor %}", type: "multitext")]
        equal(asking.selectorRequests, ["selector:h2", "selectorHtml:.lede", "selector:img.hero?src", "selector:a[rel=\"tag\"]"],
              "what to ask the page for, wherever the template uses it")
    }

    // MARK: - Filters

    static func clipFilters() {
        var page = ClippedPage()
        page.title = "hello wORLD"
        let context = ClipContext(page: page, highlights: [], now: noon, notebookTitle: nil)
        let engine = ClipEngine(context: context)
        func f(_ filters: String, on value: String = "hello wORLD") -> String {
            var withValue = context
            withValue.page.title = value
            return ClipEngine(context: withValue).render("{{title|\(filters)}}")
        }
        equal(f("upper"), "HELLO WORLD")
        equal(f("capitalize"), "Hello world")
        equal(f("title"), "Hello World")
        equal(f("camel", on: "hello world"), "helloWorld")
        equal(f("camel", on: "my note-title"), "myNoteTitle")
        equal(f("pascal", on: "my note-title here"), "MyNoteTitleHere")
        equal(f("kebab", on: "My Note Title"), "my-note-title")
        equal(f("snake", on: "myNoteTitle"), "my_note_title")
        equal(f("uncamel", on: "myNoteTitle"), "my note title")
        equal(f("trim", on: "  x  "), "x")
        equal(f("replace:\"o\":\"0\""), "hell0 wORLD")
        equal(f("replace:(\"h\":\"J\",\"wORLD\":\"there\")"), "Jello there")
        equal(f("replace:\"/[aeiou]/g\":\"*\""), "h*ll* wORLD")
        equal(f("replace:\"/L/gi\":\"1\""), "he11o wOR1D")
        equal(f("replace:\"/o/\":\"0\""), "hell0 wORLD", "without g, only the first")
        equal(f("safe_name", on: "a/b: c? <d>. "), "ab c d")
        equal(f("safe_name:mac", on: "a/b: c?"), "ab c?")
        equal(f("truncate:(5,\"…\")"), "hell…", "the ending counts towards the length")
        equal(f("truncatewords:1"), "hello…")
        equal(f("wikilink"), "[[hello wORLD]]")
        equal(f("wikilink:\"alias\""), "[[hello wORLD|alias]]")
        equal(f("split:\" \"|wikilink|join"), "[[hello]],[[wORLD]]", "the default template's author value")
        equal(f("split:\" \"|join:\"\\n\""), "hello\nwORLD")
        equal(f("split:\", \"", on: "a, b,c"), "[\"a\",\"b,c\"]")
        equal(f("split:\"[,;] ?\"", on: "a, b;c"), "[\"a\",\"b\",\"c\"]", "a longer separator is a regular expression")
        equal(f("split|length", on: "abc"), "3")
        equal(f("split:\",\"|first", on: "a,b,c"), "a")
        equal(f("split:\",\"|last", on: "a,b,c"), "c")
        equal(f("split:\",\"|nth:2", on: "a,b,c"), "b")
        equal(f("split:\",\"|slice:1,3|join", on: "a,b,c,d"), "b,c")
        equal(f("split:\",\"|slice:-2|join", on: "a,b,c,d"), "c,d")
        equal(f("slice:0,5"), "hello")
        equal(f("split:\",\"|reverse|join", on: "a,b,c"), "c,b,a")
        equal(f("split:\",\"|unique|join", on: "a,b,a"), "a,b")
        equal(f("split:\",\"|compact|join", on: "a,,b"), "a,b")
        equal(f("split:\",\"|sort:\"desc\"|join", on: "b,a,c"), "c,b,a")
        equal(f("split:\",\"|merge:(\"z\")|join", on: "a,b"), "a,b,z")
        equal(f("split:\",\"|list", on: "a,b"), "- a\n- b")
        equal(f("split:\",\"|list:numbered-task", on: "a,b"), "1. [ ] a\n2. [ ] b")
        equal(f("split:\",\"|map:x => \"#${x}\"|join:\" \"", on: "a,b"), "#a #b")
        equal(f("link:\"here\"", on: "https://a.example/"), "[here](https://a.example/)")
        equal(f("image:\"alt\"", on: "https://a.example/i.png"), "![alt](https://a.example/i.png)")
        equal(f("blockquote", on: "one\n\ntwo"), "> one\n> \n> two")
        equal(f("callout:(\"quote\",\"From the page\",true)", on: "one\ntwo"), "> [!quote]- From the page\n> one\n> two")
        equal(f("callout", on: "x"), "> [!info]\n> x")
        equal(f("bold|italic"), "***hello wORLD***")
        equal(f("highlight"), "==hello wORLD==")
        equal(f("h2"), "## hello wORLD")
        equal(f("code_block:\"js\"", on: "x()"), "```js\nx()\n```")
        equal(f("strip_tags", on: "<p>a <b>b</b></p>"), "a b")
        equal(f("strip_md", on: "## A **bold** [link](https://x) and [[Note|alias]]"), "A bold link and alias")
        equal(f("encode_uri", on: "a b/c"), "a%20b%2Fc")
        equal(f("decode_uri", on: "a%20b"), "a b")
        equal(f("calc:\"+10\"", on: "5"), "15")
        equal(f("calc:\"**2\"", on: "3"), "9")
        equal(f("calc:\"/4\"", on: "10"), "2.5")
        equal(f("round:1", on: "3.14159"), "3.1")
        equal(f("round", on: "2.5"), "3")
        equal(f("number_format:2", on: "1234567.891"), "1,234,567.89")
        equal(f("number_format:(0,\",\",\".\")", on: "1234567"), "1.234.567")
        equal(f("split:\",\"|sum", on: "1,2,3.5"), "6.5")
        equal(f("date_modify:\"+1 year\"", on: "2024-02-29"), "2025-02-28")
        equal(f("date_modify:\"-3 days\"", on: "2024-03-01"), "2024-02-27")
        equal(f("date:\"YYYY\"", on: "not a date"), "not a date", "an unreadable date is left alone")
        equal(f("no_such_filter|upper"), "HELLO WORLD", "an unknown filter is skipped")
        equal(engine.render("{{title|replace:\"|\":\"/\"|upper}}"), "HELLO WORLD", "a | inside quotes is not a filter break")

        equal(ClipText.stamp(noon), "2026-11-28T14:05:09-08:00", "the moment of clipping, with its offset")
        equal(ClipText.domain(of: "https://news.bbc.co.uk/x"), "bbc.co.uk")
        equal(ClipText.domain(of: "https://blog.example.com/x"), "example.com")
        equal(ClipText.sanitizeFileName("..hidden #tag [x]|y^ "), "_.hidden tag xy")
        equal(ClipText.sanitizeFileName("???"), "Untitled")
        equal(ClippedPage.decode(json: #"{"title":"T","words":3,"selectors":{"h1":["a"]},"extra":true}"#)?.selectors["h1"], ["a"], "the page script's JSON is read")
    }

    // MARK: - The template engine, against Obsidian Web Clipper's own

    struct EngineCases: Decodable {
        struct Case: Decodable {
            var template: String
            var expected: String
        }
        var knap: String
        var variables: [String: String]
        var cases: [Case]
    }

    /// Tools/clip_engine_cases.json holds templates and what the extension's engine makes of
    /// them (Tools/ClipEngine/make_cases.mjs writes it). The bundle the app ships, run through
    /// the app's own bridge, must give the same text for every one.
    static func clipEngineCases() {
        guard let data = FileManager.default.contents(atPath: "Tools/clip_engine_cases.json"),
              let file = try? JSONDecoder().decode(EngineCases.self, from: data) else {
            check(false, "Tools/clip_engine_cases.json could not be read: run the tests from the repository's top folder")
            return
        }
        equal(file.knap, ClipEngineBundle.knapVersion, "the cases were made with the engine version the app ships")
        guard let engine = ClipScriptEngine.shared else {
            check(false, "the template engine did not start")
            return
        }
        let request = ClipEngine.RenderRequest(templates: file.cases.map(\.template), variables: file.variables,
                                               url: file.variables["url"] ?? "", selectors: [:], schema: "", markdown: [:])
        guard let answer = engine.ask("render", request, expecting: ClipEngine.RenderAnswer.self) else {
            check(false, "the template engine gave no answer")
            return
        }
        equal(answer.outputs.count, file.cases.count, "one result for each template")
        for (one, output) in zip(file.cases, answer.outputs) {
            equal(output, one.expected, one.template)
        }
    }
}
