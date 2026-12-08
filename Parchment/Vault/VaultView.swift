import SwiftUI
import UniformTypeIdentifiers

/// Pwedo's mark: a yellow tile with a folded corner and a P.
struct PwedoLogo: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "FFD84A"), Color(hex: "E9A400")], startPoint: .topLeading, endPoint: .bottomTrailing))
            // The folded corner of a page.
            Path { path in
                path.move(to: CGPoint(x: size * 0.66, y: 0))
                path.addLine(to: CGPoint(x: size, y: size * 0.34))
                path.addLine(to: CGPoint(x: size * 0.66, y: size * 0.34))
                path.closeSubpath()
            }
            .fill(Color.white.opacity(0.55))
            Text("P")
                .font(.system(size: size * 0.62, weight: .black, design: .rounded))
                .foregroundStyle(Color(hex: "3A2A00"))
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .accessibilityLabel(Vault.name)
    }
}

/// The vault: files on the left, the note you are in (with others open as tabs) in the middle,
/// and what connects to it on the right.
struct VaultView: View {
    /// Brings BelloBook's own sidebar (notebooks, subjects, study) back into view.
    var onShowLibrary: () -> Void = {}

    @ObservedObject private var store = VaultStore.shared
    @ObservedObject private var sync = SyncEngine.shared

    @AppStorage("vault.mode") private var modeName = VaultEditorMode.rich.rawValue
    @AppStorage("vault.showFiles") private var showFiles = true
    @AppStorage("vault.showPanel") private var showPanel = true
    @AppStorage("vault.openTabs") private var savedTabs = ""
    @AppStorage("vault.selected") private var savedSelection = ""

    @State private var tabs: [String] = []
    @State private var selected: String?
    @State private var query = ""
    @State private var scrollTarget: Int?
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: String?
    @State private var shareItem: ShareItem?
    @State private var importing = false
    @State private var problem: String?
    @State private var restored = false
    @State private var showGraph = false

    /// What the name box is being asked for.
    private enum Naming: Identifiable {
        case note(folder: String), folder(parent: String), rename(path: String)
        var id: String {
            switch self {
            case .note(let folder): return "note:" + folder
            case .folder(let parent): return "folder:" + parent
            case .rename(let path): return "rename:" + path
            }
        }
        var title: String {
            switch self {
            case .note: return "New Note"
            case .folder: return "New Folder"
            case .rename: return "Rename"
            }
        }
    }

    private var mode: Binding<VaultEditorMode> {
        Binding(get: { VaultEditorMode(rawValue: modeName) ?? .rich }, set: { modeName = $0.rawValue })
    }

    // The screen is built in three steps (layout, then what keeps it up to date, then its
    // dialogs) so that no one expression grows too long for the compiler.
    var body: some View {
        withDialogs
    }

    private var layout: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                if showFiles {
                    fileList.frame(width: 250)
                    Divider()
                }
                VStack(spacing: 0) {
                    if !tabs.isEmpty, !showGraph { tabBar }
                    if showGraph {
                        VaultGraphView(current: selected.flatMap { store.notes.contains($0) ? $0 : nil }) { node in
                            showGraph = false
                            if node.exists { open(node.id) } else { follow(node.title, from: selected ?? "") }
                        }
                    } else if let selected, Vault.isImage(selected), store.exists(selected) {
                        ScrollView {
                            VaultPictureView(target: "/" + selected, widest: 1400)
                                .padding(24)
                                .frame(maxWidth: .infinity)
                        }
                    } else if let selected, store.exists(selected) {
                        VaultNoteEditor(path: selected, mode: mode, scrollTarget: $scrollTarget, onOpenLink: { follow($0, from: selected) })
                            .id(selected)
                    } else {
                        emptyState
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showPanel, !showGraph, let selected, store.notes.contains(selected) {
                    Divider()
                    sidePanel(for: selected).frame(width: 250)
                }
            }
        }
        .tint(Vault.accent)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var withUpkeep: some View {
        layout
        .onAppear {
            guard !restored else { return }
            restored = true
            tabs = savedTabs.split(separator: "\n").map(String.init).filter { store.exists($0) }
            selected = tabs.contains(savedSelection) ? savedSelection : tabs.first
            if tabs.isEmpty, let first = store.notes.first { open(first) }
            Task { await store.syncNow() }
        }
        .onChange(of: tabs) { _, tabs in savedTabs = tabs.joined(separator: "\n") }
        .onChange(of: selected) { _, selected in savedSelection = selected ?? "" }
        .onChange(of: store.notes) { _, notes in
            // Notes that a sync or a deletion took away close their tabs.
            let gone = tabs.filter { !notes.contains($0) && !store.attachments.contains($0) }
            if !gone.isEmpty {
                tabs.removeAll { gone.contains($0) }
                if let selected, gone.contains(selected) { self.selected = tabs.last }
            }
        }
        // While the vault is on screen, look for changes from elsewhere every couple of minutes.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 120_000_000_000)
                if sync.autoSync { await store.syncNow() }
            }
        }
    }

    private var withDialogs: some View {
        withUpkeep
        .alert(naming?.title ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { asked in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("OK") { finishNaming(asked) }
        }
        .confirmationDialog("Delete \"\(deleting.map { ($0 as NSString).lastPathComponent } ?? "")\"?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let path = deleting { store.delete(path) } }
        } message: {
            Text("It goes to the vault's hidden .trash folder on this \(Platform.device), and is removed from your sync places where they allow it.")
        }
        .alert("Couldn't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
        .sheet(item: $shareItem) { item in ActivityView(items: [item.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .commaSeparatedText, .text, .image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, let first = store.importFiles(urls, into: currentFolder).first { open(first) }
        }
    }

    // MARK: - Opening notes

    private var currentFolder: String { selected.map(Vault.folder(of:)) ?? "" }

    private func open(_ path: String) {
        showGraph = false
        if !tabs.contains(path) { tabs.append(path) }
        selected = path
    }

    private func close(_ path: String) {
        guard let index = tabs.firstIndex(of: path) else { return }
        tabs.remove(at: index)
        if selected == path { selected = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)] }
    }

    /// Follows a `[[link]]`. A link to a note that isn't there yet makes it, as a note should
    /// be one tap away from the thought of it.
    private func follow(_ link: String, from source: String) {
        if let found = store.index.resolve(link, from: source) {
            open(found)
        } else {
            let folder = link.contains("/") ? Vault.folder(of: link) : Vault.folder(of: source)
            open(store.createNote(named: (link as NSString).lastPathComponent, in: folder))
        }
    }

    private func finishNaming(_ asked: Naming) {
        let wanted = name.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return }
        switch asked {
        case .note(let folder):
            open(store.createNote(named: wanted, in: folder, text: "# \(wanted)\n\n"))
        case .folder(let parent):
            store.createFolder(named: wanted, in: parent)
        case .rename(let path):
            guard let moved = store.rename(path, to: wanted) else {
                problem = "There is already something called \"\(wanted)\" there."
                return
            }
            // Open tabs follow the note (or every note in the folder) to its new name.
            func renamed(_ old: String) -> String {
                if old == path { return moved }
                return old.hasPrefix(path + "/") ? moved + String(old.dropFirst(path.count)) : old
            }
            tabs = tabs.map(renamed)
            selected = selected.map(renamed)
        }
    }

    private func ask(_ asked: Naming, suggesting suggestion: String = "") {
        name = suggestion
        naming = asked
    }

    private func export(_ kind: VaultStore.ExportKind) {
        guard let selected else { return }
        // A picture is shared as the file it is.
        if Vault.isImage(selected) {
            shareItem = ShareItem(url: store.root.appendingPathComponent(selected))
            return
        }
        do {
            shareItem = ShareItem(url: try store.export(selected, as: kind))
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onShowLibrary) { Image(systemName: "chevron.left") }
                .accessibilityLabel("Back to BelloBook")
            Button { withAnimation(.snappy) { showFiles.toggle() } } label: { Image(systemName: "sidebar.left") }
                .accessibilityLabel("Files")
            PwedoLogo(size: 26)
            Text(Vault.name).font(.headline)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search notes, or #tag", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: 360)

            Spacer(minLength: 0)

            Picker("View", selection: mode) {
                ForEach(VaultEditorMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 170)
            .disabled(showGraph)

            Button { withAnimation(.snappy) { showGraph.toggle() } } label: {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .padding(5)
                    .background(showGraph ? Vault.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            }
            .accessibilityLabel(showGraph ? "Close the graph" : "Graph")
            .help("Graph")

            Menu {
                Section("Save a Copy As") {
                    ForEach(VaultStore.ExportKind.allCases) { kind in
                        Button(kind.title) { export(kind) }
                    }
                }
                Button { importing = true } label: { Label("Import Files…", systemImage: "square.and.arrow.down") }
            } label: { Image(systemName: "square.and.arrow.up") }
                .disabled(selected == nil)
                .accessibilityLabel("Save a copy or import")

            syncButton
            Button { withAnimation(.snappy) { showPanel.toggle() } } label: { Image(systemName: "sidebar.right") }
                .accessibilityLabel("Links and outline")
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(.bar)
    }

    private var syncButton: some View {
        Button { Task { await store.syncNow() } } label: {
            switch store.syncState {
            case .syncing: ProgressView().controlSize(.small)
            case .failed: Image(systemName: "exclamationmark.icloud").foregroundStyle(.red)
            case .synced: Image(systemName: "checkmark.icloud")
            case .idle: Image(systemName: sync.connections.isEmpty ? "icloud.slash" : "arrow.triangle.2.circlepath")
            }
        }
        .help(syncHelp)
        .accessibilityLabel("Sync the vault")
    }

    private var syncHelp: String {
        switch store.syncState {
        case .syncing(let what): return what
        case .failed(let why): return why
        case .synced(let date): return "Synced \(date.formatted(date: .omitted, time: .shortened))"
        case .idle: return sync.connections.isEmpty ? "Connect a place under Settings → Sync to sync this vault" : "Sync now"
        }
    }

    // MARK: - Files

    private var fileList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { ask(.note(folder: currentFolder)) } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("New note")
                Button { ask(.folder(parent: currentFolder)) } label: { Image(systemName: "folder.badge.plus") }
                    .accessibilityLabel("New folder")
                Spacer()
                Text("\(store.notes.count) notes").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)

            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                List {
                    OutlineGroup(VaultTreeNode.tree(notes: store.notes + store.attachments, folders: store.folders), children: \.children) { node in
                        fileRow(node)
                    }
                }
                .listStyle(.sidebar)
            } else {
                let hits = store.index.search(query)
                List(hits) { hit in
                    Button { open(hit.path) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Vault.title(of: hit.path)).foregroundStyle(.primary)
                            if !hit.line.isEmpty { Text(hit.line).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                    }
                }
                .listStyle(.plain)
                .overlay { if hits.isEmpty { Text("Nothing found").foregroundStyle(.secondary) } }
            }
        }
        .background(Color.primary.opacity(0.03))
    }

    @ViewBuilder
    private func fileRow(_ node: VaultTreeNode) -> some View {
        if node.isFolder {
            Label(node.name, systemImage: "folder")
                .contextMenu {
                    Button("New Note Here") { ask(.note(folder: node.path)) }
                    Button("New Folder Here") { ask(.folder(parent: node.path)) }
                    Button("Rename…") { ask(.rename(path: node.path), suggesting: node.name) }
                    Button("Delete", role: .destructive) { deleting = node.path }
                }
        } else {
            Button { open(node.path) } label: {
                Label(node.name, systemImage: Vault.isImage(node.path) ? "photo" : node.path.lowercased().hasSuffix(".csv") ? "tablecells" : "doc.text")
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .listRowBackground(selected == node.path ? Vault.accentSoft : Color.clear)
            .contextMenu {
                Button("Rename…") { ask(.rename(path: node.path), suggesting: node.name) }
                Button("Delete", role: .destructive) { deleting = node.path }
            }
        }
    }

    // MARK: - Tabs

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { path in
                    HStack(spacing: 6) {
                        Text(Vault.title(of: path)).lineLimit(1).font(.subheadline)
                        Button { close(path) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Close \(Vault.title(of: path))")
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(selected == path ? Color(uiColor: .systemBackground) : Color.clear)
                    .overlay(alignment: .top) { if selected == path { Rectangle().fill(Vault.accent).frame(height: 2) } }
                    .contentShape(Rectangle())
                    .onTapGesture { selected = path }
                    Divider().frame(height: 18)
                }
            }
        }
        .frame(height: 34)
        .background(Color.primary.opacity(0.05))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            PwedoLogo(size: 64)
            Text("No note open").font(.title3.bold())
            Text("Pick a note on the left, or start a new one.").foregroundStyle(.secondary)
            Button("New Note") { ask(.note(folder: "")) }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - What connects to this note

    private func sidePanel(for path: String) -> some View {
        let text = store.text(of: path)
        let outline = MarkdownDocument.outline(of: text)
        let backlinks = store.index.backlinks(to: path)
        let links = store.index.entries[path]?.links ?? []
        return List {
            Section("Outline") {
                if outline.isEmpty { Text("No headings").foregroundStyle(.secondary) }
                ForEach(outline, id: \.block) { heading in
                    Button { scrollTarget = heading.block } label: {
                        Text(heading.title)
                            .foregroundStyle(.primary)
                            .padding(.leading, CGFloat(heading.level - 1) * 10)
                    }
                }
            }
            Section("Linked from (\(backlinks.count))") {
                if backlinks.isEmpty { Text("No notes link here yet").foregroundStyle(.secondary) }
                ForEach(backlinks, id: \.self) { other in
                    Button { open(other) } label: { Label(Vault.title(of: other), systemImage: "arrow.turn.down.right").foregroundStyle(.primary) }
                }
            }
            if !links.isEmpty {
                Section("Links to") {
                    ForEach(links, id: \.self) { link in
                        Button { follow(link, from: path) } label: {
                            Label(link, systemImage: store.index.resolve(link, from: path) == nil ? "plus.circle" : "arrow.up.right")
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
            Section("Tags in the Vault") {
                if store.index.tagCounts.isEmpty { Text("No tags yet").foregroundStyle(.secondary) }
                ForEach(store.index.tagCounts, id: \.tag) { entry in
                    Button { query = "#" + entry.tag; showFiles = true } label: {
                        HStack {
                            Text("#" + entry.tag).foregroundStyle(.primary)
                            Spacer()
                            Text("\(entry.count)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .font(.callout)
    }
}
