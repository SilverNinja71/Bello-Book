import SwiftUI
import WebKit

/// A question a web page is asking (JavaScript's alert and confirm).
final class BrowserDialog: Identifiable {
    let id = UUID()
    let message: String
    let isConfirm: Bool
    private var answer: ((Bool) -> Void)?

    init(message: String, isConfirm: Bool, answer: @escaping (Bool) -> Void) {
        self.message = message
        self.isConfirm = isConfirm
        self.answer = answer
    }

    /// Answers the page. Only the first answer counts, and the page always gets one, even if
    /// the dialog goes away without a button being tapped.
    func resolve(_ accepted: Bool) {
        answer?(accepted)
        answer = nil
    }

    deinit {
        answer?(false)
    }
}

/// Runs the web views behind the browser pane.
///
/// Each tab gets its own web view the first time it is shown, and keeps it, so going back to a
/// tab finds the page where it was left. Only so many are kept alive at once; the ones used
/// longest ago are let go and load again when they are next shown.
///
/// This is BelloBook's own browser. It uses the web engine iPadOS provides to every app
/// (WebKit), the same one all iPad browsers are built on; it is not Chrome.
@MainActor
final class BrowserController: NSObject, ObservableObject {
    static let shared = BrowserController()

    let store = BrowserStore.shared

    /// How far along the selected tab's page is, 0…1.
    @Published private(set) var progress: Double = 1
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published var dialog: BrowserDialog?
    /// A short message for the pane to show, such as why a page didn't load.
    @Published var notice: String?

    private var webViews: [UUID: WKWebView] = [:]
    private var observations: [UUID: [NSKeyValueObservation]] = [:]
    private var lastShown: [UUID: Date] = [:]
    /// Whether the live web views were made asking for desktop pages.
    private var madeForDesktop = false

    private static let liveLimit = 8

    // MARK: - Web views

    /// The web view for a tab, made (and its page loaded) the first time it is asked for.
    func webView(for tabID: UUID) -> WKWebView {
        lastShown[tabID] = Date()
        if let existing = webViews[tabID] { return existing }

        let view = makeWebView()
        webViews[tabID] = view
        observe(view, tabID: tabID)
        if let address = store.state.tab(tabID)?.url, !address.isEmpty, let url = URL(string: address) {
            view.load(URLRequest(url: url))
        }
        letGoOfIdleViews(keeping: tabID)
        return view
    }

    /// Whether pages are asked for in their desktop layout: always on a Mac, and on iPad when
    /// the setting says so.
    private var wantsDesktopPages: Bool { Platform.isMac || store.state.settings.requestDesktopSites }

    private func makeWebView() -> WKWebView {
        let desktop = wantsDesktopPages
        madeForDesktop = desktop

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        // The pane is narrow, so pages are asked for their phone layout unless told otherwise.
        configuration.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        // Sites decide what to send by this name; without a Safari-like one, many send a
        // cut-down page or refuse sign-in.
        configuration.applicationNameForUserAgent = desktop ? "Version/17.4 Safari/605.1.15" : "Version/17.4 Mobile/15E148 Safari/604.1"

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = true
        return view
    }

    private func observe(_ view: WKWebView, tabID: UUID) {
        // Web views report changes through key-value observing; hop back to the main actor to
        // read them.
        let changed: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.pageChanged(tabID) }
        }
        observations[tabID] = [
            view.observe(\.title) { _, _ in changed() },
            view.observe(\.url) { _, _ in changed() },
            view.observe(\.estimatedProgress) { _, _ in changed() },
            view.observe(\.isLoading) { _, _ in changed() },
            view.observe(\.canGoBack) { _, _ in changed() },
            view.observe(\.canGoForward) { _, _ in changed() },
        ]
    }

    private func pageChanged(_ tabID: UUID) {
        guard let view = webViews[tabID], let tab = store.state.tab(tabID) else { return }
        let address = view.url?.absoluteString ?? ""
        let title = view.title ?? ""
        let addressChanged = !address.isEmpty && address != "about:blank" && address != tab.url
        let titleChanged = !title.isEmpty && title != tab.title
        if addressChanged || titleChanged {
            store.state.updateTab(tabID, url: addressChanged ? address : nil, title: titleChanged ? title : nil)
        }
        if tabID == store.state.selectedTabID { refreshSelected() }
    }

    /// Brings the toolbar's state (progress, back, forward) in line with the selected tab.
    func refreshSelected() {
        let view = store.state.selectedTabID.flatMap { webViews[$0] }
        let loading = view?.isLoading ?? false
        let fraction = loading ? (view?.estimatedProgress ?? 0) : 1
        let back = view?.canGoBack ?? false
        let forward = view?.canGoForward ?? false
        // Assign only what changed: every assignment redraws the pane.
        if isLoading != loading { isLoading = loading }
        if abs(progress - fraction) > 0.005 { progress = fraction }
        if canGoBack != back { canGoBack = back }
        if canGoForward != forward { canGoForward = forward }
    }

    private func tabID(of webView: WKWebView) -> UUID? {
        webViews.first { $0.value === webView }?.key
    }

    private func letGo(_ tabID: UUID) {
        observations[tabID]?.forEach { $0.invalidate() }
        observations[tabID] = nil
        if let view = webViews.removeValue(forKey: tabID) {
            view.stopLoading()
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.removeFromSuperview()
        }
        lastShown[tabID] = nil
    }

    private func letGoOfIdleViews(keeping kept: UUID) {
        while webViews.count > Self.liveLimit {
            let idle = webViews.keys
                .filter { $0 != kept && $0 != store.state.selectedTabID }
                .min { (lastShown[$0] ?? .distantPast) < (lastShown[$1] ?? .distantPast) }
            guard let idle else { return }
            letGo(idle)
        }
    }

    /// Lets go of the web views of tabs that have been closed.
    private func letGoOfClosedTabs() {
        let open = Set(store.state.tabs.map(\.id))
        for tabID in webViews.keys where !open.contains(tabID) { letGo(tabID) }
        refreshSelected()
    }

    /// Call after the "desktop sites" setting changes: pages are asked for again in the new layout.
    func settingsChanged() {
        guard madeForDesktop != wantsDesktopPages, !webViews.isEmpty else { return }
        for tabID in Array(webViews.keys) { letGo(tabID) }
        refreshSelected()
        objectWillChange.send()
    }

    /// Pauses (or lets carry on) sound and video in every page. The pane does this as it closes
    /// and opens, so a page left playing doesn't go on playing where it can't be seen.
    func setMediaSuspended(_ suspended: Bool) {
        for view in webViews.values { view.setAllMediaPlaybackSuspended(suspended, completionHandler: nil) }
    }

    // MARK: - Tabs

    @discardableResult
    func openTab(_ address: String = "", parent: UUID? = nil, select: Bool = true) -> UUID {
        let home = store.state.settings.homePage.trimmingCharacters(in: .whitespaces)
        let start = address.isEmpty ? (AddressResolver.resolve(home)?.absoluteString ?? "") : address
        let tabID = store.state.openTab(url: start, parent: parent, select: select)
        refreshSelected()
        return tabID
    }

    func select(_ tabID: UUID) {
        guard store.state.selectedTabID != tabID else { return }
        store.state.selectedTabID = tabID
        refreshSelected()
    }

    func closeTab(_ tabID: UUID) {
        store.state.closeTab(tabID)
        letGoOfClosedTabs()
    }

    func closeTree(_ tabID: UUID) {
        store.state.closeTree(tabID)
        letGoOfClosedTabs()
    }

    func closeOtherTabs(keeping tabID: UUID) {
        store.state.closeOtherTabs(keeping: tabID)
        letGoOfClosedTabs()
    }

    func reopenClosedTab() {
        store.state.reopenClosedTab()
        refreshSelected()
    }

    // MARK: - Navigation

    /// Loads what was typed into the address bar: an address, or a search.
    func load(_ typed: String, in tab: UUID? = nil) {
        let settings = store.state.settings
        guard let tabID = tab ?? store.state.selectedTabID,
              let url = AddressResolver.resolve(typed, engine: settings.searchEngine, customTemplate: settings.customSearchTemplate)
        else { return }
        if AddressResolver.isExternalScheme(url) {
            // obsidian://, mailto: and the like belong to another app.
            UIApplication.shared.open(url)
            return
        }
        notice = nil
        store.state.updateTab(tabID, url: url.absoluteString, title: "")
        if let existing = webViews[tabID] {
            existing.load(URLRequest(url: url))
        } else {
            _ = webView(for: tabID) // a new web view loads its tab's address as it is made
        }
        refreshSelected()
    }

    private var selectedView: WKWebView? {
        store.state.selectedTabID.flatMap { webViews[$0] }
    }

    func goBack() { selectedView?.goBack() }
    func goForward() { selectedView?.goForward() }
    func reload() {
        notice = nil
        guard let view = selectedView else { return }
        // A page that never arrived (no connection, a mistyped address) leaves nothing to
        // reload, so ask for the tab's address again.
        if view.url == nil, let address = store.state.selectedTab?.url, let url = URL(string: address) {
            view.load(URLRequest(url: url))
        } else {
            view.reload()
        }
    }
    func stop() { selectedView?.stopLoading() }

    // MARK: - Clipping and highlights

    /// Runs one of the page script's calls in the selected tab and gives back its result, which
    /// is always text.
    private func run(_ script: String) async -> String? {
        guard let view = selectedView else { return nil }
        return await withCheckedContinuation { continuation in
            view.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
    }

    /// Reads the selected tab's page for clipping. `selectors` are the CSS selectors the chosen
    /// template asks for.
    func extractPage(selectors: [String] = []) async -> ClippedPage? {
        guard let json = await run(PageExtractorScript.extractCall(selectors: selectors)) else { return nil }
        return ClippedPage.decode(json: json)
    }

    /// Marks the selected text on the page and remembers it. Returns false if nothing was selected.
    @discardableResult
    func highlightSelection() async -> Bool {
        guard let tab = store.state.selectedTab,
              let passage = await run(PageExtractorScript.highlightSelectionCall),
              !passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        store.state.addHighlight(passage, to: tab.url)
        return true
    }

    /// Forgets a highlight and redraws the page's remaining ones.
    func removeHighlight(_ highlight: BrowserHighlight, from address: String) {
        store.state.removeHighlight(highlight.id, from: address)
        guard store.state.selectedTab?.url == address else { return }
        let rest = store.state.highlights(for: address).map(\.text)
        Task { _ = await run(PageExtractorScript.resetHighlightsCall(rest)) }
    }

    // MARK: - Privacy

    /// Forgets cookies, cached pages, history and closed tabs. Bookmarks and highlights stay.
    func clearBrowsingData() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        store.state.history = []
        store.state.recentlyClosed = []
    }
}

// MARK: - Page loads

extension BrowserController: WKNavigationDelegate {

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, AddressResolver.isExternalScheme(url) else { return .allow }
        // A link to another app (obsidian://open?…, mailto:, tel:): hand it over.
        let opened = await UIApplication.shared.open(url)
        if !opened { notice = "No app on this \(Platform.device) opens \(url.scheme ?? "that kind of") links." }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let tabID = tabID(of: webView) else { return }
        let address = webView.url?.absoluteString ?? ""
        store.state.recordVisit(url: address, title: webView.title ?? "")
        let passages = store.state.highlights(for: address).map(\.text)
        if !passages.isEmpty {
            webView.evaluateJavaScript(PageExtractorScript.applyHighlightsCall(passages), completionHandler: nil)
        }
        pageChanged(tabID)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error, from: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error, from: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The system reclaimed the page's memory. The page on screen is loaded again; one in the
        // background waits until its tab is shown, so memory that is short isn't spent at once.
        guard let tabID = tabID(of: webView) else { return }
        if tabID == store.state.selectedTabID {
            webView.reload()
        } else {
            letGo(tabID)
        }
    }

    private func report(_ error: Error, from webView: WKWebView) {
        let failure = error as NSError
        // Stopping a load, or handing a link to another app, are not failures.
        if failure.domain == NSURLErrorDomain, failure.code == NSURLErrorCancelled { return }
        if failure.domain == "WebKitErrorDomain", failure.code == 102 { return }
        guard let tabID = tabID(of: webView) else { return }
        if tabID == store.state.selectedTabID { notice = "This page didn't load: \(failure.localizedDescription)" }
        pageChanged(tabID)
    }
}

// MARK: - What pages ask the browser for

extension BrowserController: WKUIDelegate {

    /// A link that asks for a new window opens as a tab under the tab it came from, which is
    /// what builds the tree in the Tree layout.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if AddressResolver.isExternalScheme(url) {
                UIApplication.shared.open(url)
            } else {
                openTab(url.absoluteString, parent: tabID(of: webView))
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            ask(BrowserDialog(message: message, isConfirm: false) { _ in continuation.resume() })
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await withCheckedContinuation { continuation in
            ask(BrowserDialog(message: message, isConfirm: true) { continuation.resume(returning: $0) })
        }
    }

    private func ask(_ question: BrowserDialog) {
        dialog?.resolve(false) // a page can only have one question open
        dialog = question
    }
}
