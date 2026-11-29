import SwiftUI
import UIKit

/// Review a clipped page and send it on: to Obsidian, into the vault folder, onto the notebook
/// page, or out through the share sheet.
///
/// The note is built by a clipping template, the same kind Obsidian Web Clipper uses, so a
/// template exported from the extension gives the same note here.
struct ClipSheet: View {
    @State var page: ClippedPage
    let notebookID: UUID
    let pageID: UUID?
    /// Types text onto the notebook page beside the browser. Returns false if it couldn't.
    var addToPage: ((String) -> Bool)?

    @ObservedObject private var controller = BrowserController.shared
    @ObservedObject private var store = BrowserStore.shared
    @ObservedObject private var sync = SyncEngine.shared
    @Environment(\.dismiss) private var dismiss

    @State private var templateID: UUID?
    @State private var destination = ClipDestination.obsidianApp
    @State private var noteName = ""
    @State private var folder = ""
    @State private var frontmatter = ""
    @State private var content = ""
    @State private var card = ""
    /// What the template engine had to say about the chosen template, if anything.
    @State private var templateProblems: [String] = []
    @State private var prepared = false
    @State private var working = false
    @State private var problem: String?
    @State private var shareItem: ShareItem?

    private var templates: [WebClipTemplate] {
        store.state.templates.isEmpty ? [WebClipTemplate.standard] : store.state.templates
    }

    private var template: WebClipTemplate {
        templates.first { $0.id == templateID } ?? store.template(for: page)
    }

    private var hasVault: Bool {
        sync.connections.contains { $0.service == .obsidianVault }
    }

    private var highlights: [BrowserHighlight] {
        store.state.highlights(for: page.url)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Send To", selection: $destination) {
                        ForEach(ClipDestination.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(destinationNote)
                }

                if destination == .notebookPage {
                    Section("On the Page") {
                        TextEditor(text: $card)
                            .font(.system(.callout, design: .monospaced))
                            .frame(minHeight: 200)
                    }
                } else {
                    Section("Note") {
                        Picker("Template", selection: Binding(get: { template.id }, set: { templateID = $0 })) {
                            ForEach(templates) { Text($0.name).tag($0.id) }
                        }
                        if !template.behavior.isDaily {
                            LabeledContent("Name") {
                                TextField("Note name", text: $noteName).multilineTextAlignment(.trailing)
                            }
                            LabeledContent("Folder") {
                                TextField("Vault's top level", text: $folder)
                                    .multilineTextAlignment(.trailing)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                        }
                        LabeledContent("When Saved", value: template.behavior.title)
                    }

                    if !frontmatter.isEmpty {
                        Section("Properties") {
                            Text(frontmatter.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }

                    Section {
                        TextEditor(text: $content)
                            .font(.system(.callout, design: .monospaced))
                            .frame(minHeight: 240)
                    } header: {
                        Text("Content")
                    } footer: {
                        Text(contentNote)
                    }

                    if !templateProblems.isEmpty {
                        Section {
                            ForEach(templateProblems, id: \.self) { Text($0).font(.footnote) }
                        } header: {
                            Text("Template")
                        } footer: {
                            Text("The template “\(template.name)” has a mistake, so part of the note may be missing. You can fix it in Browser Settings → Clipping Templates, or edit the note above.")
                        }
                    }
                }

                if let problem {
                    Section { Text(problem).foregroundStyle(.red) }
                }
            }
            .navigationTitle(page.title.isEmpty ? "Clip Page" : page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button(saveTitle) { save() }
                            .bold()
                            .disabled(!canSave)
                    }
                }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                destination = store.state.settings.clipDestination
                if destination == .vaultFolder, !hasVault { destination = .obsidianApp }
                if destination == .notebookPage, addToPage == nil { destination = .obsidianApp }
                card = ClipCard.text(for: page, highlights: highlights)
                render()
            }
            .onChange(of: templateID) { _, _ in templateChanged() }
            .sheet(item: $shareItem) { item in ActivityView(items: [item.url]) }
        }
        .wideSheet()
    }

    // MARK: - What the sheet says

    private var saveTitle: String {
        switch destination {
        case .obsidianApp: return "Add to Obsidian"
        case .vaultFolder: return "Save to Vault"
        case .notebookPage: return "Add to Page"
        case .share: return "Share"
        }
    }

    private var canSave: Bool {
        switch destination {
        case .obsidianApp, .share: return true
        case .vaultFolder: return hasVault && !template.behavior.isDaily
        case .notebookPage: return addToPage != nil && !card.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var destinationNote: String {
        switch destination {
        case .obsidianApp:
            return store.state.settings.obsidianUsesClipboard
                ? "Opens Obsidian and hands it the note on the clipboard, the way Obsidian Web Clipper does. The first time, Obsidian asks for permission to paste."
                : "Opens Obsidian with the note inside the link. Long pages may be cut short; turn on the clipboard in Browser Settings for those."
        case .vaultFolder:
            if !hasVault { return "Connect an Obsidian Vault in Settings → Account & Backup to save straight into its folder." }
            if template.behavior.isDaily { return "Daily notes need the Obsidian app, which knows where they live. Choose Obsidian App for this template." }
            return "Writes the note straight into the vault folder BelloBook syncs with. Obsidian doesn't need to be open."
        case .notebookPage:
            return addToPage == nil ? "Open a notebook page beside the browser to add clips to it."
                : "Types this quote onto the notebook page beside the browser, below what is already there."
        case .share:
            return "Hands the note to the share sheet as a Markdown file: save it to Files, AirDrop it, or open it in another app."
        }
    }

    private var contentNote: String {
        var parts = ["\(page.words) words from \(page.site.isEmpty ? page.domain : page.site)."]
        if !page.selection.isEmpty { parts.append("Only your selection is included.") }
        if !highlights.isEmpty { parts.append("\(highlights.count) highlighted \(highlights.count == 1 ? "passage is" : "passages are") marked ==like this==.") }
        parts.append("Pictures stay on the web and are linked, not copied.")
        return parts.joined(separator: " ")
    }

    // MARK: - Building the note

    private var context: ClipContext {
        let notebook = store.state.settings.linkClippingsToNotebook ? NotebookStore.shared.notebook(notebookID)?.title : nil
        return ClipContext(page: page, highlights: highlights, notebookTitle: notebook)
    }

    private func render() {
        let clip = template.render(context)
        noteName = clip.noteName
        folder = clip.path
        frontmatter = clip.frontmatter
        content = clip.content
        templateProblems = clip.problems
    }

    /// A different template may ask the page for different elements, so read those first.
    private func templateChanged() {
        let requests = template.selectorRequests
        guard !requests.isEmpty else {
            render()
            return
        }
        Task {
            if let again = await controller.extractPage(selectors: requests) { page = again }
            render()
        }
    }

    /// The note as it stands in the sheet, edits included.
    private var finished: RenderedClip {
        RenderedClip(noteName: ClipText.sanitizeFileName(noteName),
                     path: folder.trimmingCharacters(in: .whitespaces),
                     frontmatter: frontmatter,
                     content: content,
                     behavior: template.behavior,
                     vault: template.vault)
    }

    // MARK: - Sending it

    private func save() {
        problem = nil
        store.state.lastTemplateName = template.name
        store.state.settings.clipDestination = destination
        let clip = finished

        switch destination {
        case .notebookPage:
            if addToPage?(card) == true {
                Style.tap()
                dismiss()
            } else {
                problem = "The quote couldn't be added to this page."
            }
        case .share:
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(clip.noteName + ".md")
            do {
                try clip.fullContent.write(to: file, atomically: true, encoding: .utf8)
                shareItem = ShareItem(url: file)
            } catch {
                problem = error.localizedDescription
            }
        case .obsidianApp:
            working = true
            Task {
                defer { working = false }
                let settings = store.state.settings
                guard let link = ObsidianURL.saving(clip, vault: settings.obsidianVault, silent: settings.obsidianSavesSilently,
                                                    inline: !settings.obsidianUsesClipboard) else {
                    problem = "The link to Obsidian couldn't be made for this note name."
                    return
                }
                if settings.obsidianUsesClipboard { UIPasteboard.general.string = clip.fullContent }
                if await UIApplication.shared.open(link) {
                    dismiss()
                } else {
                    problem = "Obsidian isn't installed on this \(Platform.device). Choose Vault Folder or Share instead."
                }
            }
        case .vaultFolder:
            working = true
            Task {
                defer { working = false }
                do {
                    try await sync.saveClipping(clip)
                    Style.tap()
                    dismiss()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }
}
