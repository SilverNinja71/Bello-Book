import SwiftUI
import WebKit

/// Shows the selected tab's web view. The web views themselves belong to `BrowserController`,
/// so a tab keeps its page while another is on screen.
private struct BrowserWebContent: UIViewRepresentable {
    let tabID: UUID
    /// Observed, so the container is given a new web view whenever the controller lets one go
    /// (a change to "desktop sites" does that to every tab at once).
    @ObservedObject var controller: BrowserController

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .systemBackground
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        let webView = controller.webView(for: tabID)
        guard webView.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}

/// The bar you drag to make the browser pane wider or narrower.
struct BrowserPaneDivider: View {
    let totalWidth: CGFloat
    /// The pane is on the right of the page, so dragging left makes it wider.
    let paneIsTrailing: Bool
    @Binding var fraction: Double
    @State private var fractionAtStart: Double?

    var body: some View {
        Color.hairline
            .frame(width: 1)
            .overlay {
                Capsule()
                    .fill(Color.secondary.opacity(fractionAtStart == nil ? 0.45 : 0.9))
                    .frame(width: 5, height: 44)
            }
            .frame(width: 14)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        let start = fractionAtStart ?? fraction
                        fractionAtStart = start
                        let change = Double(value.translation.width / max(totalWidth, 1))
                        fraction = min(0.7, max(0.25, start + (paneIsTrailing ? -change : change)))
                    }
                    .onEnded { _ in fractionAtStart = nil }
            )
            .accessibilityLabel("Resize browser")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.05 : -0.05
                fraction = min(0.7, max(0.25, fraction + step))
            }
    }
}

/// A clip that has been read from the page and is waiting to be reviewed.
struct ClipDraft: Identifiable {
    let id = UUID()
    var page: ClippedPage
}

/// BelloBook's browser, shown beside the notebook page.
struct BrowserPane: View {
    let notebookID: UUID
    let pageID: UUID?
    /// Types a clipped quote onto the notebook page beside the browser.
    var addToPage: ((String) -> Bool)?
    var onClose: () -> Void

    @ObservedObject private var controller = BrowserController.shared
    @ObservedObject private var store = BrowserStore.shared
    @ObservedObject private var theme = BrowserThemeStore.shared
    @EnvironmentObject private var notebooks: NotebookStore

    @State private var address = ""
    @FocusState private var addressFocused: Bool
    @State private var clip: ClipDraft?
    @State private var showSettings = false
    @State private var showBookmarks = false
    @State private var showHighlights = false
    @State private var reading = false

    private var palette: BrowserPalette { BrowserPalette(store.state.settings) }
    private var selectedTab: BrowserTab? { store.state.selectedTab }

    var body: some View {
        let settings = store.state.settings
        VStack(spacing: 0) {
            if !settings.toolbarAtBottom {
                toolbar
                loadingBar
            }
            if settings.tabLayout == .top {
                BrowserTabStrip(controller: controller, store: store, palette: palette)
                Divider()
            }
            HStack(spacing: 0) {
                if settings.tabLayout.isVertical, settings.tabListSide == .leading {
                    BrowserTabList(controller: controller, store: store, palette: palette)
                    Divider()
                }
                content
                if settings.tabLayout.isVertical, settings.tabListSide == .trailing {
                    Divider()
                    BrowserTabList(controller: controller, store: store, palette: palette)
                }
            }
            if settings.toolbarAtBottom {
                loadingBar
                toolbar
            }
        }
        .background(Color(uiColor: .systemBackground))
        .tint(palette.accent)
        .background {
            // For a hardware keyboard.
            Group {
                Button("New Tab") { controller.openTab() }.keyboardShortcut("t", modifiers: .command)
                Button("Go to Address Bar") { addressFocused = true }.keyboardShortcut("l", modifiers: .command)
                Button("Reload Page") { controller.reload() }.keyboardShortcut("r", modifiers: .command)
            }
            .hidden()
        }
        .onAppear {
            // The setting may have been changed in the app's Settings while the pane was closed.
            controller.settingsChanged()
            controller.setMediaSuspended(false)
            syncAddress()
            controller.refreshSelected()
        }
        // Closing the pane keeps its pages, but nothing should keep playing out of sight.
        .onDisappear { controller.setMediaSuspended(true) }
        .onChange(of: selectedTab?.id) { _, _ in
            addressFocused = false
            syncAddress()
            controller.refreshSelected()
        }
        .onChange(of: selectedTab?.url) { _, _ in syncAddress() }
        .onChange(of: settings.requestDesktopSites) { _, _ in controller.settingsChanged() }
        .sheet(item: $clip) { draft in
            ClipSheet(page: draft.page, notebookID: notebookID, pageID: pageID, addToPage: addToPage)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { BrowserSettingsView(showsDone: true) }.wideSheet()
        }
        .sheet(isPresented: $showBookmarks) { BrowserBookmarksSheet() }
        .sheet(isPresented: $showHighlights) {
            if let tab = selectedTab { BrowserHighlightsSheet(address: tab.url, title: tab.displayTitle) }
        }
        .alert("This page says", isPresented: Binding(get: { controller.dialog != nil }, set: { showing in
            guard !showing, let closing = controller.dialog else { return }
            controller.dialog = nil
            // A button answers the page itself. This is for an alert that went away without one,
            // and it waits a moment so that it can't get in ahead of the button. Only the first
            // answer counts.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { closing.resolve(false) }
        }), presenting: controller.dialog) { dialog in
            if dialog.isConfirm {
                Button("Cancel", role: .cancel) { dialog.resolve(false) }
            }
            Button("OK") { dialog.resolve(true) }
        } message: { dialog in
            Text(dialog.message)
        }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 2) {
            toolButton(.back, "Back", enabled: controller.canGoBack) { controller.goBack() }
            toolButton(.forward, "Forward", enabled: controller.canGoForward) { controller.goForward() }

            addressField

            toolButton(.clip, "Clip to Obsidian", enabled: selectedTab?.url.isEmpty == false && !reading) { startClip() }
            toolButton(isBookmarked ? .bookmarked : .bookmark, isBookmarked ? "Remove Bookmark" : "Bookmark",
                       enabled: selectedTab?.url.isEmpty == false) {
                guard let tab = selectedTab else { return }
                store.state.toggleBookmark(title: tab.displayTitle, url: tab.url)
                Style.tap()
            }
            menu
        }
        .padding(.horizontal, 6)
        .frame(height: store.state.settings.density == .compact ? 42 : 50)
        .foregroundStyle(palette.onToolbar)
        .background {
            ZStack {
                palette.toolbar
                // Your own drawing across the toolbar, if you made one.
                if store.state.settings.useDrawnIcons, let backdrop = theme.image(.toolbarBackdrop) {
                    Image(uiImage: backdrop)
                        .resizable()
                        .scaledToFill()
                        .opacity(0.55)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
        }
    }

    private var isBookmarked: Bool {
        store.state.isBookmarked(selectedTab?.url ?? "")
    }

    private func toolButton(_ art: BrowserArt, _ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            BrowserIcon(art, size: 19).frame(width: 36, height: 38)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private var addressField: some View {
        HStack(spacing: 6) {
            if controller.isLoading {
                Button { controller.stop() } label: { BrowserIcon(.stop, size: 13).frame(width: 22, height: 30) }
                    .accessibilityLabel("Stop")
            } else {
                Button { controller.reload() } label: { BrowserIcon(.reload, size: 13).frame(width: 22, height: 30) }
                    .disabled(selectedTab?.url.isEmpty != false)
                    .accessibilityLabel("Reload")
            }
            TextField(searchPrompt, text: $address)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit { go(address) }
                .onChange(of: addressFocused) { _, focused in
                    // Show the whole address to edit; show the short form when done.
                    if focused { address = selectedTab?.url ?? "" } else { syncAddress() }
                }
            if addressFocused, !address.isEmpty {
                Button { address = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(Color(uiColor: .systemBackground).opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(addressFocused ? palette.accent.opacity(0.7) : Color.hairline, lineWidth: addressFocused ? 1.5 : 1))
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 4)
    }

    private var searchPrompt: String {
        let engine = store.state.settings.searchEngine
        return engine == .custom ? "Search or enter an address" : "Search \(engine.title) or enter an address"
    }

    private var menu: some View {
        Menu {
            Button { controller.openTab() } label: { Label("New Tab", systemImage: "plus") }
            Button { controller.reopenClosedTab() } label: { Label("Reopen Closed Tab", systemImage: "arrow.uturn.backward") }
                .disabled(store.state.recentlyClosed.isEmpty)
            Divider()
            Button { highlight() } label: { Label("Highlight Selection", systemImage: "highlighter") }
                .disabled(selectedTab?.url.isEmpty != false)
            Button { showHighlights = true } label: {
                Label("Highlights on This Page (\(store.state.highlights(for: selectedTab?.url ?? "").count))", systemImage: "list.bullet.rectangle")
            }
            .disabled(store.state.highlights(for: selectedTab?.url ?? "").isEmpty)
            Button { showBookmarks = true } label: { Label("Bookmarks", systemImage: "book") }

            if !store.state.remoteDevices.isEmpty {
                Divider()
                ForEach(store.state.remoteDevices) { device in
                    Menu {
                        ForEach(Array(device.tabs.prefix(20).enumerated()), id: \.offset) { _, tab in
                            Button(tab.title.isEmpty ? AddressResolver.displayText(for: tab.url) : tab.title) {
                                controller.openTab(tab.url)
                            }
                        }
                    } label: {
                        Label("Tabs on \(device.name)", systemImage: device.name.lowercased().contains("chrome") || device.name.hasSuffix(" Mac") ? "desktopcomputer" : "ipad")
                    }
                    .disabled(device.tabs.isEmpty)
                }
            }

            Divider()
            Picker("Tabs", selection: $store.state.settings.tabLayout) {
                ForEach(BrowserTabLayout.allCases) { layout in Text("\(layout.title) Tabs").tag(layout) }
            }
            .pickerStyle(.menu)
            Button { showSettings = true } label: { Label("Browser Settings…", systemImage: "slider.horizontal.3") }
            Divider()
            Button(action: onClose) { Label("Close Browser", systemImage: "rectangle.righthalf.inset.filled.arrow.right") }
        } label: {
            BrowserIcon(.menu, size: 19).frame(width: 36, height: 38)
        }
        .accessibilityLabel("Browser menu")
    }

    /// A thin line that fills as the page loads.
    private var loadingBar: some View {
        GeometryReader { proxy in
            palette.accent
                .frame(width: proxy.size.width * controller.progress)
                .opacity(controller.isLoading ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: controller.progress)
        }
        .frame(height: 2)
        .background(palette.toolbar)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        ZStack(alignment: .top) {
            if let tab = selectedTab, !tab.url.isEmpty {
                BrowserWebContent(tabID: tab.id, controller: controller)
            } else {
                BrowserStartPage(palette: palette) { go($0) }
            }

            VStack(spacing: 8) {
                if addressFocused { suggestions }
                if let notice = controller.notice {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                        Text(notice).font(.footnote).lineLimit(3)
                        Spacer(minLength: 0)
                        Button { controller.notice = nil } label: { Image(systemName: "xmark").font(.caption.bold()) }
                            .accessibilityLabel("Dismiss")
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Style.controlRadius))
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                }
                if reading {
                    ProgressView("Reading the page…")
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Style.cardRadius))
                        .padding(.top, 20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Bookmarks, open tabs and visited pages that match what is being typed.
    @ViewBuilder
    private var suggestions: some View {
        let matches = store.state.suggestions(for: address)
        if !matches.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(matches.enumerated()), id: \.offset) { _, match in
                    Button { go(match.url) } label: {
                        HStack(spacing: 10) {
                            FaviconView(address: match.url, size: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(match.title.isEmpty ? AddressResolver.displayText(for: match.url) : match.title)
                                    .font(.subheadline).lineLimit(1)
                                Text(AddressResolver.displayText(for: match.url))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 38)
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Style.cardRadius))
            .ambientShadow()
            .padding(.horizontal, 10)
            .padding(.top, 6)
        }
    }

    // MARK: - Actions

    private func syncAddress() {
        guard !addressFocused else { return }
        address = AddressResolver.displayText(for: selectedTab?.url ?? "")
    }

    private func go(_ typed: String) {
        addressFocused = false
        controller.load(typed)
    }

    private func highlight() {
        Task {
            let marked = await controller.highlightSelection()
            if marked { Style.tap() } else { controller.notice = "Select some text on the page first, then choose Highlight Selection." }
        }
    }

    /// Reads the page, picks the template its triggers ask for, and opens the clip sheet.
    private func startClip() {
        reading = true
        Task {
            defer { reading = false }
            guard var page = await controller.extractPage() else {
                controller.notice = "This page couldn't be read for clipping. Wait for it to finish loading and try again."
                return
            }
            // A template may ask the page for particular elements: read those too.
            let requests = store.template(for: page).selectorRequests
            if !requests.isEmpty, let again = await controller.extractPage(selectors: requests) { page = again }
            clip = ClipDraft(page: page)
        }
    }
}

// MARK: - Start page

/// What a new tab shows: your bookmarks, tabs open elsewhere, and pages you visited lately.
private struct BrowserStartPage: View {
    let palette: BrowserPalette
    var open: (String) -> Void

    @ObservedObject private var store = BrowserStore.shared
    @ObservedObject private var theme = BrowserThemeStore.shared

    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Group {
                    if store.state.settings.useDrawnIcons, let art = theme.image(.startPage) {
                        Image(uiImage: art).resizable().scaledToFit().frame(maxHeight: 180)
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "globe.europe.africa")
                                .font(.system(size: 40, weight: .light))
                                .foregroundStyle(palette.accent)
                            Text("Search or enter an address above")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 18)
                    }
                }
                .frame(maxWidth: .infinity)

                let bookmarks = store.state.allBookmarks()
                if !bookmarks.isEmpty {
                    section("Bookmarks") {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                            ForEach(bookmarks.prefix(24)) { bookmark in
                                Button { open(bookmark.url ?? "") } label: {
                                    VStack(spacing: 6) {
                                        FaviconView(address: bookmark.url ?? "", size: 30)
                                        Text(bookmark.title).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 74)
                                    .padding(6)
                                    .background(Color.chrome, in: RoundedRectangle(cornerRadius: Style.controlRadius))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                ForEach(store.state.remoteDevices.filter { !$0.tabs.isEmpty }) { device in
                    section("Open on \(device.name)") {
                        VStack(spacing: 0) {
                            ForEach(Array(device.tabs.prefix(8).enumerated()), id: \.offset) { _, tab in
                                row(title: tab.title, address: tab.url)
                            }
                        }
                    }
                }

                if !store.state.history.isEmpty {
                    section("Recently Visited") {
                        VStack(spacing: 0) {
                            ForEach(Array(store.state.history.prefix(8).enumerated()), id: \.offset) { _, visit in
                                row(title: visit.title, address: visit.url)
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .background(Color.paper)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func row(title: String, address: String) -> some View {
        Button { open(address) } label: {
            HStack(spacing: 10) {
                FaviconView(address: address, size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.isEmpty ? AddressResolver.displayText(for: address) : title).font(.subheadline).lineLimit(1)
                    Text(AddressResolver.displayText(for: address)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bookmarks and highlights

/// The bookmark list, folders and all.
struct BrowserBookmarksSheet: View {
    @ObservedObject private var controller = BrowserController.shared
    @ObservedObject private var store = BrowserStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if store.state.bookmarks.isEmpty {
                    ContentUnavailableView("No Bookmarks Yet", systemImage: "bookmark",
                                           description: Text("Tap the bookmark button on a page, or bring your Chrome bookmarks in from Browser Settings."))
                } else {
                    List {
                        OutlineGroup(store.state.bookmarks, children: \.folderChildren) { node in
                            if let address = node.url {
                                Button {
                                    controller.load(address)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        FaviconView(address: address, size: 18)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(node.title).foregroundStyle(.primary).lineLimit(1)
                                            Text(AddressResolver.displayText(for: address)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                }
                                .swipeActions {
                                    Button("Remove", role: .destructive) { store.state.removeBookmark(url: address) }
                                }
                                .contextMenu {
                                    Button("Remove Bookmark", role: .destructive) { store.state.removeBookmark(url: address) }
                                }
                            } else {
                                Label(node.title, systemImage: "folder")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

extension BrowserBookmark {
    /// A folder's contents, for an outline: nil for a bookmark, so it gets no disclosure arrow.
    var folderChildren: [BrowserBookmark]? { isFolder ? children : nil }
}

/// The passages marked on the page that is open.
struct BrowserHighlightsSheet: View {
    let address: String
    let title: String
    @ObservedObject private var controller = BrowserController.shared
    @ObservedObject private var store = BrowserStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.state.highlights(for: address)) { highlight in
                    Text(highlight.text)
                        .font(.callout)
                        .padding(.vertical, 2)
                        .swipeActions {
                            Button("Remove", role: .destructive) { controller.removeHighlight(highlight, from: address) }
                        }
                        .contextMenu {
                            Button("Remove Highlight", role: .destructive) { controller.removeHighlight(highlight, from: address) }
                        }
                }
            }
            .overlay {
                if store.state.highlights(for: address).isEmpty {
                    ContentUnavailableView("No Highlights", systemImage: "highlighter",
                                           description: Text("Select text on the page, then choose Highlight Selection from the browser menu."))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
