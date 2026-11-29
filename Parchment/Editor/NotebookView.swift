import SwiftUI
import PencilKit

/// The two things that sit side by side in the editor. Which comes first is a setting.
private enum EditorSlot: Identifiable {
    case page, browser

    var id: Self { self }
}

/// The notebook editor: top bar, tool palette, page list and the writing canvas.
struct NotebookView: View {
    let notebookID: UUID

    @EnvironmentObject private var store: NotebookStore
    @ObservedObject private var settings = AppSettings.shared
    @StateObject private var editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var currentPageID: UUID?
    @State private var showPages = true
    @State private var editingBlock: TextBlock?
    @State private var shareItem: ShareItem?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var message: String?
    @State private var practicing = false
    @State private var customizingCover = false
    @State private var choosingPaper = false
    @State private var showMediaVault = false
    @State private var showTextbookPreview = false
    /// Another device has saved a newer copy of this notebook while it has been open here.
    @State private var changedElsewhere = false
    /// Names this editor to the sync engine, which never replaces a notebook an editor is showing.
    @State private var editorID = UUID()
    @AppStorage("hasCompletedTutorial") private var tutorialDone = false
    /// The browser pane beside the page stays open (or closed) from one notebook to the next.
    @AppStorage("browser.paneOpen") private var browserOpen = false
    @ObservedObject private var browser = BrowserStore.shared

    /// A page to open to (set by search before navigating here).
    static var pendingPages: [UUID: UUID] = [:]

    /// Opens another notebook (a [[wiki-link]] or backlink in the Textbook view).
    private let onOpenNotebook: (UUID) -> Void

    init(notebookID: UUID, onOpenNotebook: @escaping (UUID) -> Void = { _ in }) {
        self.notebookID = notebookID
        self.onOpenNotebook = onOpenNotebook
        // Open the PDF up front so the first page and thumbnails render with it.
        _editor = StateObject(wrappedValue: EditorModel(pdfDocument: NotebookStore.shared.pdfDocument(for: notebookID)))
    }

    private var notebook: Notebook? { store.notebook(notebookID) }

    private var currentPage: Page? {
        guard let notebook else { return nil }
        return notebook.pages.first { $0.id == currentPageID } ?? notebook.pages.first
    }

    var body: some View {
        Group {
            if let notebook, let page = currentPage {
                VStack(spacing: 0) {
                    topBar(notebook)
                    if notebook.isPersonalizationKit { kitBanner(notebook) }
                    if changedElsewhere { changedElsewhereBanner }
                    Divider()
                    GeometryReader { proxy in
                        HStack(spacing: 0) {
                            if showPages {
                                PagesSidebar(notebook: notebook, selection: $currentPageID, editor: editor) { kind in
                                    addPage(kind, to: notebook)
                                }
                                .frame(width: 160)
                                Divider()
                            }
                            // The page and the browser keep who they are when the browser changes
                            // sides, so moving it doesn't shut the settings sheet it was moved from.
                            ForEach(browser.state.settings.paneSide == .leading ? [EditorSlot.browser, .page] : [.page, .browser]) { slot in
                                switch slot {
                                case .page:
                                    PageCanvas(notebookID: notebook.id, page: page, editor: editor, settings: settings) { block in
                                        editingBlock = block
                                    }
                                    .ignoresSafeArea(.container, edges: .bottom)
                                    // Notability-style floating tool palette.
                                    .overlay(alignment: .top) {
                                        EditorToolbar(editor: editor).padding(.top, 12)
                                    }
                                case .browser:
                                    if browserOpen { browserPane(beside: page, totalWidth: proxy.size.width) }
                                }
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Notebook not found", systemImage: "book.closed")
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            SyncEngine.shared.beginUsing(notebookID, editor: editorID)
            if let page = Self.pendingPages.removeValue(forKey: notebookID) { currentPageID = page }
            if currentPageID == nil { currentPageID = notebook?.pages.first?.id }
        }
        .onDisappear {
            editor.canvas?.saveNow()
            let loadNewer = changedElsewhere
            SyncEngine.shared.endUsing(editor: editorID)
            if loadNewer {
                // The banner promised the newer version on closing, automatic sync or not.
                Task { await SyncEngine.shared.syncNow() }
            } else {
                SyncEngine.shared.syncIfAutomatic()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Never lose the last strokes if the iPad sleeps or the app is closed.
            if phase != .active { editor.canvas?.saveNow() }
        }
        .onReceive(SyncEngine.shared.$notebooksChangedElsewhere) { changed in
            let mine = changed.contains(notebookID)
            if changedElsewhere != mine { withAnimation { changedElsewhere = mine } }
        }
        .sheet(item: $editor.conversion) { request in
            ConvertSheet(request: request, onConvert: { editor.applyConversion($0) },
                         onAddAnswer: { editor.addMathAnswer($0) })
        }
        .sheet(item: $editingBlock) { block in
            TextBlockEditor(block: block) { updated in
                guard let page = currentPage else { return }
                let empty = updated.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                store.updatePage(page.id, in: notebookID) { page in
                    if let index = page.textBlocks.firstIndex(where: { $0.id == updated.id }) {
                        if empty { page.textBlocks.remove(at: index) } else { page.textBlocks[index] = updated }
                    } else if !empty {
                        page.textBlocks.append(updated) // a new text box from the Type tool
                    }
                }
            } onDelete: {
                guard let page = currentPage else { return }
                store.updatePage(page.id, in: notebookID) { $0.textBlocks.removeAll { $0.id == block.id } }
            }
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
        .sheet(isPresented: $customizingCover) {
            CoverStudioSheet(notebookID: notebookID)
        }
        .sheet(isPresented: $showMediaVault) {
            if let page = currentPage {
                MediaVaultSheet(notebookID: notebookID, pageID: page.id)
            }
        }
        .sheet(isPresented: $showTextbookPreview) {
            if let notebook {
                TextbookPreviewSheet(notebook: notebook) { linkedTitle in
                    if let target = store.notebooks.first(where: { $0.title.caseInsensitiveCompare(linkedTitle) == .orderedSame }),
                       target.id != notebookID {
                        editor.canvas?.saveNow()
                        onOpenNotebook(target.id)
                    }
                }
            }
        }
        .sheet(isPresented: $choosingPaper) {
            if let page = currentPage {
                NavigationStack {
                    PaperStylePicker(selection: Binding(
                        get: { page.paper },
                        set: { paper in store.updatePage(page.id, in: notebookID) { $0.paper = paper } }), columns: 5)
                        .padding(24)
                        .navigationTitle("Paper Style")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { choosingPaper = false }.bold() } }
                }
                .presentationDetents([.height(320)])
                .presentationCornerRadius(Style.sheetRadius)
            }
        }
        .overlayPreferenceValue(TutorialAnchorKey.self) { anchors in
            if let notebook, notebook.isTutorial == true, !tutorialDone, let page = currentPage,
               let index = notebook.pages.firstIndex(of: page) {
                let step = TutorialStep.all[min(index, TutorialStep.all.count - 1)]
                TutorialOverlay(anchors: anchors, step: step, isLast: index >= notebook.pages.count - 1) {
                    withAnimation(Style.spring) { currentPageID = notebook.pages[min(index + 1, notebook.pages.count - 1)].id }
                } onFinish: {
                    withAnimation { tutorialDone = true }
                }
                .id(index)
            }
        }
        .sheet(isPresented: $practicing) {
            NavigationStack {
                RecallSetupView(title: notebook?.title ?? "Notebook", notebookIDs: [notebookID], startPageID: currentPage?.id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { practicing = false } }
                    }
            }
        }
        .alert("Rename Notebook", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { store.update(notebookID) { $0.title = title } }
            }
        }
        .overlay {
            if editor.isRecognizing {
                ProgressView("Reading your handwriting…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                AudioDeckMiniBar()

                if settings.liveWorkChecker {
                    WorkFollowerView(editor: editor) { result, correction in
                        editor.applyWorkCheckCorrection(result, correction: correction)
                    }
                }

                if let preview = editor.livePreview, editor.tool == .pen {
                    // Live Text: what BelloBook read from the line you're writing.
                    HStack(spacing: 12) {
                        Image(systemName: "text.viewfinder").foregroundStyle(Style.selection)
                        Text(preview.text).lineLimit(1).font(.body)
                        Button("Convert") { editor.convertLivePreview() }
                            .buttonStyle(.borderedProminent)
                            .font(.subheadline.bold())
                        Button { editor.livePreview = nil } label: { Image(systemName: "xmark").font(.caption.bold()) }
                            .accessibilityLabel("Dismiss")
                    }
                    .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 8)
                    .frame(maxWidth: 560)
                    .background(.regularMaterial, in: Capsule())
                    .ambientShadow()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, message == nil ? 30 : 90)
        }
        .animation(Style.spring, value: editor.livePreview)
        .animation(Style.spring, value: editor.workCheckResult)
        .onChange(of: settings.liveWorkChecker) { _, _ in
            editor.canvas?.scheduleWorkCheck()
        }
        .onChange(of: editor.notice) { _, notice in
            if let notice {
                show(notice)
                editor.notice = nil
            }
        }
        .overlay(alignment: .bottom) {
            if let message {
                Text(message)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 30)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - Browser pane

    /// The browser beside the page, with the bar that resizes it on the side facing the page.
    @ViewBuilder
    private func browserPane(beside page: Page, totalWidth: CGFloat) -> some View {
        let settings = browser.state.settings
        let isTrailing = settings.paneSide == .trailing
        if isTrailing {
            BrowserPaneDivider(totalWidth: totalWidth, paneIsTrailing: true, fraction: $browser.state.settings.paneFraction)
        }
        BrowserPane(notebookID: notebookID, pageID: page.id, addToPage: { addClip($0, to: page) }, onClose: {
            withAnimation(.snappy) { browserOpen = false }
        })
        .frame(width: max(280, totalWidth * settings.clampedPaneFraction))
        if !isTrailing {
            BrowserPaneDivider(totalWidth: totalWidth, paneIsTrailing: false, fraction: $browser.state.settings.paneFraction)
        }
    }

    /// Types a quote clipped from the web onto the page, below everything already on it.
    private func addClip(_ text: String, to page: Page) -> Bool {
        editor.canvas?.saveNow() // so the newest strokes count when looking for the bottom of the page
        guard let current = store.notebook(notebookID)?.pages.first(where: { $0.id == page.id }) else { return false }

        let margin = 60.0
        let isDocument = current.kind == .document
        let width = isDocument ? current.width - margin * 2 : 560.0
        let textBottom = current.textBlocks.map { $0.y + $0.height }.max() ?? 0
        let inkBottom = store.loadDrawing(notebook: notebookID, page: current.id)
            .flatMap { try? PKDrawing(data: $0) }
            .map { $0.bounds.isNull || $0.bounds.isEmpty ? 0 : Double($0.bounds.maxY) } ?? 0
        let fontSize = 18.0
        let height = Double(ceil((text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: UIFont.systemFont(ofSize: fontSize)], context: nil).height)) + 6
        let block = TextBlock(text: text, x: margin, y: max(textBottom, inkBottom, 40) + 28, width: width, height: height,
                              fontSize: fontSize, flows: isDocument ? true : nil)

        store.updatePage(current.id, in: notebookID) { page in
            page.textBlocks.append(block)
            // Document pages grow downward; make room for the quote and a little more.
            if isDocument { page.height = max(page.height, block.y + block.height + 300) }
        }
        return true
    }

    // MARK: - Top bar

    private func topBar(_ notebook: Notebook) -> some View {
        HStack(spacing: 4) {
            Button {
                editor.canvas?.saveNow()
                dismiss()
            } label: {
                ThemedIcon(.library).frame(width: 44, height: 40)
            }
            .accessibilityLabel("Library")

            Button {
                withAnimation(.snappy) { showPages.toggle() }
            } label: {
                ThemedIcon(.pages).frame(width: 44, height: 40)
            }
            .accessibilityLabel("Pages")

            // Title takes the space between the buttons, so it can't run into them on a narrow screen.
            Button {
                newTitle = notebook.title
                renaming = true
            } label: {
                HandwrittenText(notebook.title, size: 20)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .clipped()
            }
            .accessibilityHint("Rename notebook")

            Button {
                editor.canvas?.saveNow()
                practicing = true
            } label: {
                Label { Text("Practice") } icon: { ThemedIcon(.recall, size: 20) }
                    .font(.subheadline.bold())
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Study this notebook with active recall")

            Button {
                withAnimation(.snappy) { browserOpen.toggle() }
            } label: {
                Image(systemName: "globe")
                    .font(.system(size: 18))
                    .frame(width: 44, height: 40)
                    .background(browserOpen ? Style.selection.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityLabel(browserOpen ? "Close Browser" : "Open Browser")

            Button { showTextbookPreview = true } label: {
                Image(systemName: "book.pages").font(.system(size: 18)).frame(width: 44, height: 40)
            }
            .accessibilityLabel("Textbook & LaTeX View")

            Button { showMediaVault = true } label: {
                Image(systemName: "tray.full").font(.system(size: 18)).frame(width: 44, height: 40)
            }
            .accessibilityLabel("Media & File Vault")

            Button { customizingCover = true } label: {
                Image(systemName: "paintpalette").font(.system(size: 19)).frame(width: 44, height: 40)
            }
            .accessibilityLabel("Customize cover")
            .tutorialAnchor(.cover)

            Button(action: editor.undo) { ThemedIcon(.undo).frame(width: 44, height: 40) }
                .disabled(!editor.canUndo)
                .accessibilityLabel("Undo")
            Button(action: editor.redo) { ThemedIcon(.redo).frame(width: 44, height: 40) }
                .disabled(!editor.canRedo)
                .accessibilityLabel("Redo")

            Menu {
                Button("Document Page") { addPage(.document, to: notebook) }
                Button("Freeform Page") { addPage(.freeform, to: notebook) }
            } label: {
                ThemedIcon(.addPage).frame(width: 44, height: 40)
            }
            .accessibilityLabel("Add page")

            Menu {
                Button { share(notebook, asPDF: false) } label: { ThemedLabel("Share Notebook", icon: .share) }
                Button { share(notebook, asPDF: true) } label: { Label("Export as PDF", systemImage: "doc.richtext") }
                Button { shareMarkdown(notebook) } label: { Label("Export as Markdown (.md)", systemImage: "doc.plaintext") }
                Button { showTextbookPreview = true } label: { Label("Textbook & LaTeX Preview…", systemImage: "book.pages") }
                Button { showMediaVault = true } label: { Label("Media, Audio & Files…", systemImage: "tray.full") }
                if let page = currentPage, page.kind != .pdf {
                    Button { choosingPaper = true } label: { Label("Paper Style…", systemImage: "square.grid.3x3") }
                }

            Button { customizingCover = true } label: { Label("Customize Cover…", systemImage: "paintpalette") }
                if !Platform.isMac { Toggle("Draw with Finger", isOn: $settings.fingerDraws) }
                Divider()
                Button {
                    newTitle = notebook.title
                    renaming = true
                } label: { Label("Rename", systemImage: "pencil") }
                if notebook.pages.count > 1, let page = currentPage {
                    Button(role: .destructive) {
                        let index = notebook.pages.firstIndex(of: page) ?? 0
                        currentPageID = notebook.pages[index == 0 ? 1 : index - 1].id
                        store.deletePage(page.id, from: notebookID)
                    } label: { ThemedLabel("Delete Page", icon: .trash) }
                }
            } label: {
                ThemedIcon(.more).frame(width: 44, height: 40)
            }
            .tutorialAnchor(.more)
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.bar)
    }

    private func kitBanner(_ notebook: Notebook) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "paintbrush.pointed")
            Text("Draw in each box\(Platform.isMac ? "" : " with your Apple Pencil"), then apply. You can come back and change it any time.")
                .font(.subheadline)
            Spacer()
            Button("Apply to BelloBook") { applyKit(notebook) }
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.12))
    }

    /// Shown when this notebook was changed on another device while it was open here.
    private var changedElsewhereBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
            Text("This notebook was changed on another device. Close it to load the newer version. If you write here first, both versions are kept.")
                .font(.subheadline)
            Spacer()
            Button("Close Notebook") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.14))
    }

    // MARK: - Actions

    private func addPage(_ kind: PageKind, to notebook: Notebook) {
        let page = kind == .freeform ? Page.newFreeform() : Page.newDocument(paper: settings.defaultPaper)
        store.update(notebook.id) { notebook in
            let index = notebook.pages.firstIndex { $0.id == currentPage?.id } ?? notebook.pages.count - 1
            notebook.pages.insert(page, at: index + 1)
        }
        currentPageID = page.id
    }

    private func share(_ notebook: Notebook, asPDF: Bool) {
        editor.canvas?.saveNow()
        do {
            if asPDF {
                shareItem = ShareItem(url: try store.exportPDF(notebook.id))
            } else {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(store.archiveFileName(for: notebook))
                try store.archive(notebook.id).write(to: url, options: .atomic)
                shareItem = ShareItem(url: url)
            }
        } catch {
            show(error.localizedDescription)
        }
    }

    private func shareMarkdown(_ notebook: Notebook) {
        editor.canvas?.saveNow()
        do {
            shareItem = ShareItem(url: try MediaVault.shared.exportMarkdown(notebook: notebook))
        } catch {
            show(error.localizedDescription)
        }
    }

    private func applyKit(_ notebook: Notebook) {
        editor.canvas?.saveNow()
        let extracted = KitExtractor.extract(from: notebook, store: store)
        ThemeStore.shared.apply(extracted)
        show(extracted.isEmpty
             ? "Nothing drawn yet — draw inside the boxes first."
             : "Applied \(extracted.count) drawings. BelloBook is now yours ✨")
    }

    private func show(_ text: String) {
        withAnimation { message = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            withAnimation { if message == text { message = nil } }
        }
    }
}
