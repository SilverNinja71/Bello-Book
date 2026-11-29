import SwiftUI
import UniformTypeIdentifiers

/// Everything about the browser pane you can change: where the tabs go, how it looks, what it
/// searches with, how it clips to Obsidian, and how it shares bookmarks with Chrome.
struct BrowserSettingsView: View {
    /// Shown as a sheet of its own (from the pane's menu), so it needs a Done button.
    var showsDone = false

    @ObservedObject private var controller = BrowserController.shared
    @ObservedObject private var store = BrowserStore.shared
    @ObservedObject private var theme = BrowserThemeStore.shared
    @ObservedObject private var sync = SyncEngine.shared
    @Environment(\.dismiss) private var dismiss

    private enum Importing { case bookmarks, template }

    // Which kind of file the picker is open for. Kept apart from "is it open" so the answer is
    // still there when the picker reports back after closing.
    @State private var importing = Importing.bookmarks
    @State private var showImporter = false
    @State private var shareItem: ShareItem?
    @State private var message: String?
    @State private var confirmingClear = false

    var body: some View {
        Form {
            layoutSection
            lookSection
            searchSection
            obsidianSection
            templatesSection
            chromeSection
            privacySection
        }
        .navigationTitle("Browser")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importing == .template ? [.json] : [.html]) { result in
            guard case .success(let url) = result else { return }
            read(url, as: importing)
        }
        .sheet(item: $shareItem) { item in ActivityView(items: [item.url]) }
        .alert("Browser", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .confirmationDialog("Clear cookies, cached pages, history and closed tabs?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear Browsing Data", role: .destructive) {
                Task {
                    await controller.clearBrowsingData()
                    message = "Browsing data cleared. Bookmarks and highlights were kept."
                }
            }
        } message: {
            Text("You'll be signed out of websites. Bookmarks and highlights stay.")
        }
    }

    // MARK: - Layout

    private var layoutSection: some View {
        Section {
            Picker("Tabs", selection: $store.state.settings.tabLayout) {
                ForEach(BrowserTabLayout.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            if store.state.settings.tabLayout.isVertical {
                Picker("Tab List On", selection: $store.state.settings.tabListSide) {
                    ForEach(BrowserSide.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Tab List Width") {
                    Slider(value: $store.state.settings.tabListWidth, in: 120...320, step: 10).frame(maxWidth: 220)
                }
            }
            if store.state.settings.tabLayout == .tree {
                Picker("Tree Guides", selection: $store.state.settings.treeGuide) {
                    ForEach(BrowserTreeGuide.allCases) { Text($0.title).tag($0) }
                }
            }
            Picker("Tab Shape", selection: $store.state.settings.tabShape) {
                ForEach(BrowserTabShape.allCases) { Text($0.title).tag($0) }
            }
            Picker("Spacing", selection: $store.state.settings.density) {
                ForEach(BrowserDensity.allCases) { Text($0.title).tag($0) }
            }
            Picker("Browser On", selection: $store.state.settings.paneSide) {
                ForEach(BrowserSide.allCases) { Text("\($0.title) of the Page").tag($0) }
            }
            Toggle("Toolbar at the Bottom", isOn: $store.state.settings.toolbarAtBottom)
            Toggle("Show Site Icons", isOn: $store.state.settings.showFavicons)
            // A Mac is a desktop: pages are always asked for as Safari on a Mac would ask.
            if !Platform.isMac { Toggle("Ask for Desktop Sites", isOn: $store.state.settings.requestDesktopSites) }
        } header: {
            Text("Layout")
        } footer: {
            Text("In Tree, a tab opened from a link sits under the tab it came from. Fold a tab to tuck away everything under it, and long-press a tab to move it in or out a level. Drag the bar between the page and the browser to resize it.")
        }
    }

    // MARK: - Look

    private var lookSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(BrowserColorPreset.all) { preset in
                        Button { apply(preset) } label: { presetSwatch(preset) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            ColorPicker("Accent", selection: color(\.accentHex, fallback: Style.accent), supportsOpacity: false)
            ColorPicker("Toolbar", selection: color(\.toolbarHex, fallback: .chrome), supportsOpacity: false)
            ColorPicker("Selected Tab", selection: color(\.activeTabHex, fallback: Color(uiColor: .systemBackground)), supportsOpacity: false)
            NavigationLink {
                BrowserThemeStudio()
            } label: {
                HStack {
                    Label("Draw Your Own Theme", systemImage: "pencil.and.outline")
                    Spacer()
                    Text(theme.hasDrawings ? "\(theme.images.count) drawn" : "Icons, toolbar, start page").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Look")
        } footer: {
            Text("Pick a set of colors or mix your own, then draw the browser's icons, toolbar backdrop and start page yourself\(Platform.isMac ? "" : " with Apple Pencil").")
        }
    }

    private func presetSwatch(_ preset: BrowserColorPreset) -> some View {
        let settings = store.state.settings
        let chosen = settings.accentHex == preset.accentHex && settings.toolbarHex == preset.toolbarHex && settings.activeTabHex == preset.activeTabHex
        var sample = BrowserSettings()
        sample.accentHex = preset.accentHex
        sample.toolbarHex = preset.toolbarHex
        sample.activeTabHex = preset.activeTabHex
        let palette = BrowserPalette(sample)
        return VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(palette.toolbar)
                RoundedRectangle(cornerRadius: 5).fill(palette.activeTab).frame(width: 34, height: 16).offset(x: -8, y: 8)
                Circle().fill(palette.accent).frame(width: 12, height: 12).offset(x: 20, y: -10)
            }
            .frame(width: 72, height: 46)
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(chosen ? Style.selection : Color.hairline, lineWidth: chosen ? 2.5 : 1))
            Text(preset.name).font(.caption2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }

    private func apply(_ preset: BrowserColorPreset) {
        store.state.settings.accentHex = preset.accentHex
        store.state.settings.toolbarHex = preset.toolbarHex
        store.state.settings.activeTabHex = preset.activeTabHex
        Style.tap()
    }

    /// A color picker's view of one of the saved "RRGGBB" colors.
    private func color(_ key: WritableKeyPath<BrowserSettings, String>, fallback: Color) -> Binding<Color> {
        Binding(
            get: {
                let hex = store.state.settings[keyPath: key]
                return hex.isEmpty ? fallback : Color(hex: hex)
            },
            set: { store.state.settings[keyPath: key] = $0.hexString }
        )
    }

    // MARK: - Search

    private var searchSection: some View {
        Section {
            Picker("Search With", selection: $store.state.settings.searchEngine) {
                ForEach(SearchEngine.allCases) { Text($0.title).tag($0) }
            }
            if store.state.settings.searchEngine == .custom {
                TextField("https://example.com/search?q={query}", text: $store.state.settings.customSearchTemplate)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            LabeledContent("New Tabs Open") {
                TextField("BelloBook's start page", text: $store.state.settings.homePage)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        } header: {
            Text("Search")
        } footer: {
            Text(store.state.settings.searchEngine == .custom
                 ? "Write the search address with {query} where the words go."
                 : "Words typed into the address bar are searched with \(store.state.settings.searchEngine.title). Anything that looks like an address opens directly.")
        }
    }

    // MARK: - Obsidian

    private var obsidianSection: some View {
        Section {
            LabeledContent("Vault") {
                TextField("Obsidian's open vault", text: $store.state.settings.obsidianVault)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
            }
            Picker("Send Clips To", selection: $store.state.settings.clipDestination) {
                ForEach(ClipDestination.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Hand Over on the Clipboard", isOn: $store.state.settings.obsidianUsesClipboard)
            Toggle("Save Without Opening the Note", isOn: $store.state.settings.obsidianSavesSilently)
            Toggle("Link Clips to the Open Notebook", isOn: $store.state.settings.linkClippingsToNotebook)
        } header: {
            Text("Obsidian")
        } footer: {
            Text(Platform.isMac
                 ? "Clips are handed to the Obsidian app the way Obsidian Web Clipper hands them over. If Obsidian can't read the clipboard, allow it to paste when macOS asks, or turn the clipboard off here for short notes. Link Clips adds a notebook property pointing at the notebook's own note in your vault."
                 : "Clips are handed to the Obsidian app the way Obsidian Web Clipper hands them over. If Obsidian says it can't read the clipboard, open iPad Settings → Apps → Obsidian and set Paste from Other Apps to Allow, or turn the clipboard off here for short notes. Link Clips adds a notebook property pointing at the notebook's own note in your vault.")
        }
    }

    private var templatesSection: some View {
        Section {
            ForEach($store.state.templates) { $template in
                NavigationLink {
                    ClipTemplateEditor(template: $template)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.name)
                        Text(templateSummary(template)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { store.state.templates.removeAll { $0.id == template.id } }
                    Button("Export") { export(template) }
                }
                .contextMenu {
                    Button("Export") { export(template) }
                    Button("Delete", role: .destructive) { store.state.templates.removeAll { $0.id == template.id } }
                }
            }
            Button {
                importing = .template
                showImporter = true
            } label: { Label("Import a Web Clipper Template…", systemImage: "square.and.arrow.down") }
            Button {
                var fresh = WebClipTemplate(name: "New Template")
                fresh.properties = WebClipTemplate.standard.properties
                store.state.templates.append(fresh)
            } label: { Label("New Template", systemImage: "plus") }
            if !store.state.templates.contains(where: { $0.name == WebClipTemplate.standard.name }) {
                Button { store.state.templates.insert(.standard, at: 0) } label: {
                    Label("Add Web Clipper's Default Template", systemImage: "arrow.counterclockwise")
                }
            }
            NavigationLink {
                ScrollView {
                    Text(ClipEngineBundle.notices)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .textSelection(.enabled)
                }
                .navigationTitle("Acknowledgements")
                .navigationBarTitleDisplayMode(.inline)
            } label: { Label("Acknowledgements", systemImage: "doc.text") }
        } header: {
            Text("Clipping Templates")
        } footer: {
            Text("These are Obsidian Web Clipper templates, read by the extension's own template engine, so the same {{variables}}, |filters and {% logic %} give the same notes. Export one from the extension (Settings → Templates → ⋯ → Export) and import it here. A template with triggers is picked automatically for matching pages. AI Interpreter prompts are left blank.")
        }
    }

    private func templateSummary(_ template: WebClipTemplate) -> String {
        var parts = [template.behavior.isDaily ? "Daily note" : (template.path.isEmpty ? "Vault's top level" : template.path)]
        parts.append("\(template.properties.count) \(template.properties.count == 1 ? "property" : "properties")")
        if !template.triggers.isEmpty { parts.append("\(template.triggers.count) \(template.triggers.count == 1 ? "trigger" : "triggers")") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Chrome

    private var chromeSection: some View {
        Section {
            Button {
                importing = .bookmarks
                showImporter = true
            } label: { Label("Import Bookmarks from Chrome…", systemImage: "square.and.arrow.down") }
            Button { exportBookmarks() } label: { Label("Export Bookmarks for Chrome", systemImage: "square.and.arrow.up") }
                .disabled(store.state.bookmarks.isEmpty)
            Toggle("Share My Open Tabs", isOn: $store.state.settings.shareOpenTabs)
            LabeledContent("Bookmarks", value: "\(store.state.allBookmarks().count)")
            if store.state.remoteDevices.isEmpty {
                LabeledContent("Other Browsers", value: "None yet")
            } else {
                ForEach(store.state.remoteDevices) { device in
                    LabeledContent(device.name, value: "\(device.tabs.count) tabs · \(device.updated.formatted(.relative(presentation: .named)))")
                }
            }
            if let problem = store.syncProblem {
                Text(problem).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Google Chrome")
        } footer: {
            Text(chromeNote)
        }
    }

    private var chromeNote: String {
        let base = "Google keeps Chrome's own sync closed to other browsers, so BelloBook shares bookmarks and open tabs with Chrome through a file instead. "
        let once = "One time: in Chrome open Bookmark Manager → ⋮ → Export bookmarks, and import that file here. "
        if sync.connections.isEmpty {
            return base + once + "To keep the two in step, turn on sync in Settings → Account & Backup and install the BelloBook companion extension in Chrome (Tools/ChromeCompanion)."
        }
        return base + once + "Kept in step: BelloBook writes \"\(BrowserSyncDocument.fileName)\" into your sync folder each time it syncs. Install the companion extension in Chrome (Tools/ChromeCompanion) and point it at that folder on a WebDAV or self-hosted server."
    }

    private var privacySection: some View {
        Section {
            Button("Clear Browsing Data…", role: .destructive) { confirmingClear = true }
        } header: {
            Text("Privacy")
        } footer: {
            Text("Pages load straight from their sites. BelloBook sends your browsing nowhere else: what you type in the address bar goes only to the search engine you chose, and site icons are asked of the site itself.")
        }
    }

    // MARK: - Files

    private func read(_ url: URL, as kind: Importing) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            message = "That file couldn't be read."
            return
        }
        switch kind {
        case .bookmarks:
            let imported = ChromeBookmarks.parse(html: String(decoding: data, as: UTF8.self))
            guard !imported.isEmpty else {
                message = "No bookmarks were found. In Chrome, use Bookmark Manager → ⋮ → Export bookmarks to make the file."
                return
            }
            var state = store.state
            let added = ChromeBookmarks.merge(imported, into: &state)
            store.state = state
            message = added == 0 ? "Every bookmark in that file is already here." : "Added \(added) \(added == 1 ? "bookmark" : "bookmarks")."
        case .template:
            do {
                let template = try WebClipTemplate.importing(json: data)
                store.add(template)
                message = "Added the template \"\(template.name)\"."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func exportBookmarks() {
        share(ChromeBookmarks.export(store.state.bookmarks), named: "BelloBook Bookmarks.html")
    }

    private func export(_ template: WebClipTemplate) {
        share(template.exportedJSON(), named: template.exportFileName)
    }

    private func share(_ text: String, named name: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
            shareItem = ShareItem(url: file)
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Editing a template

/// Edit one clipping template: where the note goes, what it is called, its properties and body.
struct ClipTemplateEditor: View {
    @Binding var template: WebClipTemplate
    /// The triggers as typed, one per line. Kept as text while editing so that a new, still
    /// empty line isn't tidied away the moment Return is pressed.
    @State private var triggerText = ""

    var body: some View {
        Form {
            Section("Template") {
                TextField("Name", text: $template.name)
                Picker("When Saved", selection: $template.behavior) {
                    ForEach(WebClipTemplate.Behavior.allCases) { Text($0.title).tag($0) }
                }
                if !template.behavior.isDaily {
                    LabeledContent("Note Name") { field("{{title}}", $template.noteNameFormat) }
                    LabeledContent("Folder") { field("Clippings", $template.path) }
                }
                LabeledContent("Vault") { field("Use the browser's setting", $template.vault) }
            }

            Section {
                ForEach($template.properties) { $property in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField("name", text: $property.name)
                                .font(.body.weight(.semibold))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Picker("Type", selection: $property.type) {
                                ForEach(WebClipTemplate.Property.types, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                        }
                        field("{{value}}", $property.value, alignment: .leading)
                    }
                }
                .onDelete { template.properties.remove(atOffsets: $0) }
                .onMove { template.properties.move(fromOffsets: $0, toOffset: $1) }
                Button { template.properties.append(.init(name: "", value: "")) } label: { Label("Add Property", systemImage: "plus") }
            } header: {
                Text("Properties")
            } footer: {
                Text("Each property becomes a line of the note's frontmatter. Lists (multitext) are split at commas.")
            }

            Section {
                TextEditor(text: $template.noteContentFormat)
                    .font(.system(.callout, design: .monospaced))
                    .frame(minHeight: 160)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Note Content")
            } footer: {
                Text("{{content}} is the article (or your selection) as Markdown. Others: {{title}} {{url}} {{author}} {{published}} {{date}} {{description}} {{site}} {{domain}} {{image}} {{highlights}} {{selection}} {{words}}, plus {{meta:name:…}}, {{selector:…}} and {{schema:…}}. Filters follow a bar: {{title|lower}}, {{date|date:\"YYYY-MM-DD\"}}.")
            }

            Section {
                TextEditor(text: $triggerText)
                    .font(.system(.callout, design: .monospaced))
                    .frame(minHeight: 70)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onAppear { triggerText = template.triggers.joined(separator: "\n") }
                    .onChange(of: triggerText) { _, text in
                        template.triggers = text.components(separatedBy: "\n")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                    }
            } header: {
                Text("Triggers")
            } footer: {
                Text("One per line. A page whose address starts with a line uses this template. /…/ is a regular expression, and schema:@Recipe matches pages that describe themselves that way.")
            }
        }
        .navigationTitle(template.name.isEmpty ? "Template" : template.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }

    private func field(_ prompt: String, _ text: Binding<String>, alignment: TextAlignment = .trailing) -> some View {
        TextField(prompt, text: text)
            .multilineTextAlignment(alignment)
            .font(.system(.callout, design: .monospaced))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}
