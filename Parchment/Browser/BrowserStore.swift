import SwiftUI
import UIKit

/// Keeps the browser's tabs, bookmarks, highlights, templates and settings, and saves them to
/// one file. All the rules live in `BrowserState`; this only holds it, publishes changes and
/// writes it to disk.
@MainActor
final class BrowserStore: ObservableObject {
    static let shared = BrowserStore()

    @Published var state: BrowserState {
        didSet { scheduleSave() }
    }

    /// What went wrong the last time bookmarks and tabs were synced, if anything.
    @Published var syncProblem: String?

    private let fileURL: URL
    private var saveTask: Task<Void, Never>?

    private init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Browser", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("browser.json")

        var loaded = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(BrowserState.self, from: $0) } ?? BrowserState()
        if loaded.tabs.isEmpty { loaded.openTab() }
        if loaded.templates.isEmpty { loaded.templates = [.standard] }
        state = loaded
    }

    // MARK: - Saving

    /// Tabs change title and address many times while a page loads, so writes are gathered up.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Sync with other browsers

    /// This iPad's name in the shared file, so its tabs can be told apart from Chrome's.
    var deviceName: String { Platform.isMac ? "BelloBook on Mac" : "BelloBook on \(UIDevice.current.name)" }

    var deviceID: String {
        let key = "browser.deviceID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let made = UUID().uuidString
        UserDefaults.standard.set(made, forKey: key)
        return made
    }

    /// False until the browser has been used: there is no point putting an empty file in
    /// everyone's sync folder.
    var hasSomethingToSync: Bool {
        !state.bookmarks.isEmpty || !state.removedBookmarks.isEmpty || state.tabs.contains { !$0.url.isEmpty }
    }

    /// Combines this browser's bookmarks and tabs with the shared file's. Returns the file to
    /// write back, or nil when it is already up to date.
    func sync(remote: Data?) -> Data? {
        var updated = state
        let upload = BrowserSyncDocument.sync(state: &updated, remote: remote, deviceID: deviceID, deviceName: deviceName)
        if updated != state { state = updated }
        return upload
    }

    // MARK: - Templates

    /// The template a page starts with: the one its triggers pick, or else the one used last.
    func template(for page: ClippedPage) -> WebClipTemplate {
        let templates = state.templates.isEmpty ? [WebClipTemplate.standard] : state.templates
        if let triggered = WebClipTemplate.triggered(url: page.url, schemaJSON: page.schema, in: templates) { return triggered }
        return templates.first { $0.name == state.lastTemplateName } ?? templates[0]
    }

    /// Adds a template read from a Web Clipper file, replacing one with the same name.
    func add(_ template: WebClipTemplate) {
        if let index = state.templates.firstIndex(where: { $0.name == template.name }) {
            var replacement = template
            replacement.id = state.templates[index].id
            state.templates[index] = replacement
        } else {
            state.templates.append(template)
        }
    }
}
