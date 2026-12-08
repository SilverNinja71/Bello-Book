import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

// The note editor of Pwedo, BelloBook's vault. A note is shown two ways:
//
//   Rich      the note laid out as it reads: headings, lists with boxes to tick, callouts, and
//             tables as small spreadsheets. Tap a piece to edit it.
//   Markdown  the file exactly as it is written, in one plain text box.
//
// Both edit the same Markdown text; nothing else is stored.

extension Vault {
    /// Pwedo's yellow.
    static let accent = Color(hex: "E9B200")
    static let accentSoft = Color(hex: "E9B200").opacity(0.16)
}

enum VaultEditorMode: String, CaseIterable, Identifiable {
    case rich, markdown
    var id: String { rawValue }
    var title: String { self == .rich ? "Rich" : "Markdown" }
}

// MARK: - A text box the formatting bar can reach into

/// Lets the formatting bar act on whichever text box is being typed in.
@MainActor
final class MarkdownEditingController: ObservableObject {
    fileprivate weak var textView: UITextView?

    var isActive: Bool { textView != nil }

    /// Puts marks around the selected words (`**bold**`), or an empty pair to type into.
    func wrap(_ open: String, _ close: String? = nil) {
        guard let view = textView else { return }
        let close = close ?? open
        let range = view.selectedRange
        let text = view.text as NSString
        let selected = text.substring(with: range)
        view.textStorage.replaceCharacters(in: range, with: open + selected + close)
        view.selectedRange = NSRange(location: range.location + (open as NSString).length, length: (selected as NSString).length)
        view.delegate?.textViewDidChange?(view)
    }

    /// Starts every selected line with a mark (`- `, `> `, `## `), or takes it off if it is there.
    func prefixLines(_ prefix: String) {
        guard let view = textView else { return }
        let text = view.text as NSString
        let lines = text.lineRange(for: view.selectedRange)
        let changed = text.substring(with: lines).components(separatedBy: "\n").map { line -> String in
            if line.isEmpty { return line }
            if line.hasPrefix(prefix) { return String(line.dropFirst(prefix.count)) }
            // One heading mark replaces another.
            let bare = prefix.hasPrefix("#") ? String(line.drop { $0 == "#" }.drop { $0 == " " }) : line
            return prefix + bare
        }.joined(separator: "\n")
        view.textStorage.replaceCharacters(in: lines, with: changed)
        view.selectedRange = NSRange(location: lines.location + (changed as NSString).length, length: 0)
        view.delegate?.textViewDidChange?(view)
    }

    func insert(_ text: String) {
        guard let view = textView else { return }
        view.insertText(text)
    }
}

/// A plain text box for Markdown. As a block's editor it grows with its text; as the whole
/// note's editor it scrolls.
struct MarkdownTextView: UIViewRepresentable {
    @Binding var text: String
    let controller: MarkdownEditingController
    var scrolls = false
    var focusOnAppear = false

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = UIFont.monospacedSystemFont(ofSize: 15, weight: .regular)
        view.backgroundColor = .clear
        view.isScrollEnabled = scrolls
        view.autocapitalizationType = .sentences
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.textContainerInset = UIEdgeInsets(top: 8, left: scrolls ? 12 : 4, bottom: 8, right: scrolls ? 12 : 4)
        view.text = text
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controller.textView = view
        if focusOnAppear {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        if view.text != text { view.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard !scrolls, let width = proposal.width, width > 0, width.isFinite else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(fitted.height, 40))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
        }
    }
}

// MARK: - Showing Markdown

enum VaultInline {
    /// One run of Markdown as styled text: bold, italic, code, links, `[[links]]`, ==highlights==.
    static func styled(_ markdown: String) -> AttributedString {
        var source = markdown
        // [[Note|shown]] and ==marked== become links the styled text can carry, then are restyled.
        source = source.replacingOccurrences(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, with: "[$2](pwedo-note:$1)", options: .regularExpression)
        source = source.replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "[$1](pwedo-note:$1)", options: .regularExpression)
        source = source.replacingOccurrences(of: #"==([^=]+)=="#, with: "[$1](pwedo-mark:x)", options: .regularExpression)
        source = escapingLinkTargets(in: source)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var styled = try? AttributedString(markdown: source, options: options) else { return AttributedString(markdown) }
        let links = styled.runs.compactMap { run in run.link.map { (range: run.range, link: $0) } }
        for found in links {
            if found.link.scheme == "pwedo-mark" {
                styled[found.range].link = nil
                styled[found.range].backgroundColor = Vault.accent.opacity(0.45)
            } else {
                styled[found.range].foregroundColor = Color(hex: "9A7400")
            }
        }
        return styled
    }

    /// Note names have spaces, which a link's address can't: they are percent-encoded.
    private static func escapingLinkTargets(in text: String) -> String {
        var result = ""
        var rest = Substring(text)
        while let start = rest.range(of: "](pwedo-note:") {
            result += rest[..<start.upperBound]
            let after = rest[start.upperBound...]
            guard let end = after.firstIndex(of: ")") else { rest = after; break }
            let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
            result += String(after[..<end]).addingPercentEncoding(withAllowedCharacters: plain) ?? ""
            rest = after[end...]
        }
        return result + rest
    }

    /// The note a tapped link names, if it is a link to a note.
    static func noteName(from url: URL) -> String? {
        guard url.scheme == "pwedo-note" else { return nil }
        let encoded = String(url.absoluteString.dropFirst("pwedo-note:".count))
        return encoded.removingPercentEncoding
    }
}

// MARK: - The editor

struct VaultNoteEditor: View {
    let path: String
    @Binding var mode: VaultEditorMode
    /// A heading to bring into view (set by the outline).
    @Binding var scrollTarget: Int?
    var onOpenLink: (String) -> Void

    @ObservedObject private var store = VaultStore.shared
    @StateObject private var controller = MarkdownEditingController()
    @State private var text = ""
    @State private var loaded = false
    @State private var editingBlock: Int?
    @State private var draft = ""
    @State private var pickingPhoto = false
    @State private var pickingFile = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var pictureProblem = false

    private var blocks: [MarkdownBlock] { MarkdownDocument.blocks(of: text) }
    private var isCSV: Bool { (path as NSString).pathExtension.lowercased() == "csv" }
    /// Notes BelloBook writes into an Obsidian vault from a notebook are rewritten from there.
    private var comesFromNotebook: Bool { text.hasPrefix("---") && text.prefix(600).contains("bellobook_id:") }

    var body: some View {
        VStack(spacing: 0) {
            if !isCSV { formatBar }
            if comesFromNotebook {
                Text("This note is written from a BelloBook notebook. Changes made here are replaced the next time that notebook syncs.")
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Vault.accentSoft)
            }
            if isCSV {
                csvEditor
            } else if mode == .markdown {
                MarkdownTextView(text: $text, controller: controller, scrolls: true)
            } else {
                richEditor
            }
        }
        .onAppear(perform: load)
        .onChange(of: store.revision) { _, _ in
            // A sync brought in another version. Take it, unless something here is mid-edit.
            if editingBlock == nil { text = store.text(of: path) }
        }
        .onChange(of: mode) { _, _ in commit() }
        .onDisappear {
            commit()
            store.save(cleaned, to: path)
        }
        // Saved a moment after the last change, so typing isn't a write per letter.
        .task(id: text) {
            guard loaded else { return }
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { store.save(cleaned, to: path) }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let name = VaultInline.noteName(from: url) else { return .systemAction }
            commit()
            onOpenLink(name)
            return .handled
        })
        .photosPicker(isPresented: $pickingPhoto, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task { @MainActor in
                let data = try? await item.loadTransferable(type: Data.self)
                addPicture(data)
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.image]) { result in
            guard case .success(let file) = result else { return }
            let accessing = file.startAccessingSecurityScopedResource()
            defer { if accessing { file.stopAccessingSecurityScopedResource() } }
            addPicture(try? Data(contentsOf: file), named: file.deletingPathExtension().lastPathComponent)
        }
        .alert("That picture couldn't be added", isPresented: $pictureProblem) {
            Button("OK", role: .cancel) {}
        }
    }

    /// Keeps a picture in the vault and puts it into the note, as Obsidian writes it.
    private func addPicture(_ data: Data?, named name: String? = nil) {
        guard let data, let path = store.addPicture(data, named: name) else {
            pictureProblem = true
            return
        }
        add("![[\((path as NSString).lastPathComponent)]]", thenEdit: false)
    }

    /// The note as it is saved: without the invisible mark that holds an empty new paragraph open.
    private var cleaned: String { text.replacingOccurrences(of: "\u{200B}", with: "") }

    private func load() {
        guard !loaded else { return }
        text = store.text(of: path)
        loaded = true
    }

    /// Puts the block being edited back into the note.
    private func commit() {
        guard let id = editingBlock else { return }
        text = MarkdownDocument.replacing(block: id, with: draft, in: text)
        editingBlock = nil
        controller.textView = nil
    }

    private func edit(_ block: MarkdownBlock) {
        commit()
        // Committing may have renumbered the blocks: find this one again by its text.
        let current = blocks.first { $0.raw == block.raw && $0.kind == block.kind } ?? block
        draft = current.raw
        editingBlock = current.id
    }

    private func replace(_ block: MarkdownBlock, with raw: String) {
        text = MarkdownDocument.replacing(block: block.id, with: raw, in: text)
    }

    /// Adds a new piece at the end of the note (or into the box being typed in).
    private func add(_ raw: String, thenEdit: Bool = true) {
        if controller.isActive {
            controller.insert((mode == .markdown ? "\n\n" : "\n") + raw)
            return
        }
        text = MarkdownDocument.inserting(raw, after: nil, in: text)
        if thenEdit, mode == .rich, let last = blocks.last(where: { $0.kind != .blank }), last.kind != .table {
            draft = last.raw
            editingBlock = last.id
        }
    }

    // MARK: Formatting bar

    private var formatBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                Menu {
                    Button("Heading 1") { heading("# ") }
                    Button("Heading 2") { heading("## ") }
                    Button("Heading 3") { heading("### ") }
                } label: { barLabel("textformat.size", "Heading") }
                barButton("bold", "Bold") { inline("**") }
                barButton("italic", "Italic") { inline("*") }
                barButton("strikethrough", "Strikethrough") { inline("~~") }
                barButton("highlighter", "Highlight") { inline("==") }
                barButton("chevron.left.forwardslash.chevron.right", "Code") { inline("`") }
                Divider().frame(height: 20).padding(.horizontal, 4)
                barButton("list.bullet", "Bulleted List") { lines("- ", sample: "- ") }
                barButton("list.number", "Numbered List") { lines("1. ", sample: "1. ") }
                barButton("checklist", "Checklist") { lines("- [ ] ", sample: "- [ ] ") }
                barButton("text.quote", "Quote") { lines("> ", sample: "> ") }
                Divider().frame(height: 20).padding(.horizontal, 4)
                barButton("link", "Link") { controller.isActive ? controller.wrap("[", "](https://)") : add("[text](https://)") }
                barButton("link.badge.plus", "Link to a Note") { controller.isActive ? controller.wrap("[[", "]]") : add("[[Note name]]") }
                Menu {
                    Button { pickingPhoto = true } label: { Label("Photo Library", systemImage: "photo.on.rectangle") }
                    Button { pickingFile = true } label: { Label("Choose a File…", systemImage: "folder") }
                } label: { barLabel("photo", "Picture") }
                barButton("tablecells", "Table") { add(MarkdownTable(columns: 3, rows: 2).markdown, thenEdit: false) }
                Menu {
                    ForEach(["note", "tip", "info", "warning", "question", "quote"], id: \.self) { kind in
                        Button(kind.capitalized) { add("> [!\(kind)] \(kind.capitalized)\n> ") }
                    }
                } label: { barLabel("exclamationmark.bubble", "Callout") }
                barButton("minus", "Divider") { add("---", thenEdit: false) }
                barButton("curlybraces", "Code Block") { add("```\n\n```") }
                if editingBlock != nil {
                    Divider().frame(height: 20).padding(.horizontal, 4)
                    Button("Done") { commit() }
                        .font(.subheadline.bold())
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Vault.accent, in: Capsule())
                        .foregroundStyle(.black)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 40)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func barLabel(_ symbol: String, _ name: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15))
            .frame(width: 32, height: 30)
            .contentShape(Rectangle())
            .accessibilityLabel(name)
    }

    private func barButton(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { barLabel(symbol, name) }
            .buttonStyle(.plain)
            .help(name)
    }

    private func inline(_ mark: String) {
        if controller.isActive { controller.wrap(mark) } else { add(mark + "text" + mark) }
    }

    private func lines(_ prefix: String, sample: String) {
        if controller.isActive { controller.prefixLines(prefix) } else { add(sample) }
    }

    private func heading(_ prefix: String) {
        if controller.isActive { controller.prefixLines(prefix) } else { add(prefix + "Heading") }
    }

    // MARK: Rich view

    private var richEditor: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(blocks.filter { $0.kind != .blank }) { block in
                        Group {
                            if editingBlock == block.id {
                                MarkdownTextView(text: $draft, controller: controller, focusOnAppear: true)
                                    .background(Vault.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Vault.accent, lineWidth: 1.5))
                            } else {
                                VaultBlockView(block: block, notePath: path, onEdit: { edit(block) }, onReplace: { replace(block, with: $0) })
                            }
                        }
                        .id(block.id)
                    }
                    Button { startEmptyBlock() } label: {
                        Label("Tap to write", systemImage: "plus")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation { proxy.scrollTo(target, anchor: .top) }
                scrollTarget = nil
            }
        }
    }

    /// Opens an empty box at the end of the note to type a new paragraph into.
    private func startEmptyBlock() {
        commit()
        if !text.isEmpty, !text.hasSuffix("\n\n") { text += text.hasSuffix("\n") ? "\n" : "\n\n" }
        text += "\u{200B}"
        guard let last = blocks.last else { return }
        draft = ""
        editingBlock = last.id
    }

    // MARK: A .csv file is one big table

    private var csvEditor: some View {
        ScrollView {
            if let table = MarkdownTable(csv: text) {
                VaultTableGrid(table: table) { text = $0.csv }
                    .padding(20)
            } else {
                Button("Start a Table") { text = MarkdownTable(columns: 3, rows: 3).csv }
                    .padding(40)
            }
        }
    }
}

// MARK: - One block, shown

struct VaultBlockView: View {
    let block: MarkdownBlock
    /// The note the block is in, which is where its pictures are looked for from.
    var notePath = ""
    var onEdit: () -> Void
    var onReplace: (String) -> Void

    var body: some View {
        switch block.kind {
        case .table:
            if let table = MarkdownTable(markdown: block.raw) {
                VStack(alignment: .leading, spacing: 4) {
                    VaultTableGrid(table: table) { onReplace($0.markdown) }
                    Button("Edit as Markdown", action: onEdit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                }
            } else {
                tappable { Text(block.raw).font(.system(.callout, design: .monospaced)) }
            }
        case .list:
            VStack(alignment: .leading, spacing: 5) {
                ForEach(MarkdownDocument.listItems(block.raw), id: \.line) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marker(for: item)
                        Text(VaultInline.styled(item.text))
                            .strikethrough(item.marker == .task(done: true), color: .secondary)
                            .foregroundStyle(item.marker == .task(done: true) ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: onEdit)
                    }
                    .padding(.leading, CGFloat(item.depth) * 22)
                }
            }
        case .blank:
            EmptyView()
        default:
            tappable { content }
        }
    }

    private func tappable<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onEdit)
    }

    @ViewBuilder
    private func marker(for item: MarkdownListItem) -> some View {
        switch item.marker {
        case .bullet:
            Text("•").foregroundStyle(Vault.accent).font(.body.bold())
        case .number(let number):
            Text(number).foregroundStyle(.secondary).monospacedDigit()
        case .task(let done):
            Button { onReplace(MarkdownDocument.togglingTask(onLine: item.line, in: block.raw)) } label: {
                Image(systemName: done ? "checkmark.square.fill" : "square")
                    .foregroundStyle(done ? Vault.accent : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(done ? "Done" : "Not done")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch block.kind {
        case .heading(let level):
            Text(VaultInline.styled(MarkdownDocument.headingText(block.raw)))
                .font(.system(size: [30, 25, 21, 18, 16, 15][min(level, 6) - 1], weight: .bold))
                .padding(.top, level <= 2 ? 8 : 2)
        case .paragraph:
            let raw = block.raw.replacingOccurrences(of: "\u{200B}", with: "")
            if VaultEmbed.hasImage(raw) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(VaultEmbed.pieces(of: raw).enumerated()), id: \.offset) { _, piece in
                        switch piece {
                        case .text(let text):
                            Text(VaultInline.styled(text)).lineSpacing(3)
                        case .image(let target, let alt, let width):
                            VaultPictureView(target: target, alt: alt, width: width, notePath: notePath)
                        }
                    }
                }
            } else {
                Text(VaultInline.styled(raw)).lineSpacing(3)
            }
        case .quote:
            Text(VaultInline.styled(MarkdownDocument.quoteBody(block.raw, isCallout: false)))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(Vault.accent).frame(width: 3) }
        case .callout(let kind, let title):
            VStack(alignment: .leading, spacing: 4) {
                Label(title.isEmpty ? kind.capitalized : title, systemImage: Self.calloutSymbol(kind)).font(.headline)
                let body = MarkdownDocument.quoteBody(block.raw, isCallout: true)
                if !body.isEmpty { Text(VaultInline.styled(body)) }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Vault.accentSoft, in: RoundedRectangle(cornerRadius: 8))
        case .code:
            Text(MarkdownDocument.codeBody(block.raw))
                .font(.system(.callout, design: .monospaced))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        case .frontmatter:
            VStack(alignment: .leading, spacing: 4) {
                Text("PROPERTIES").font(.caption2.bold()).foregroundStyle(.secondary)
                ForEach(Array(MarkdownDocument.properties(block.raw).enumerated()), id: \.offset) { _, property in
                    HStack(alignment: .firstTextBaseline) {
                        Text(property.name).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
                        Text(property.value)
                    }
                    .font(.callout)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        case .rule:
            Divider().padding(.vertical, 8)
        default:
            EmptyView()
        }
    }

    private static func calloutSymbol(_ kind: String) -> String {
        switch kind {
        case "tip", "hint", "important": return "lightbulb"
        case "warning", "caution", "attention", "danger", "error", "bug", "failure": return "exclamationmark.triangle"
        case "question", "help", "faq": return "questionmark.circle"
        case "quote", "cite": return "quote.opening"
        case "success", "check", "done": return "checkmark.circle"
        case "todo": return "checklist"
        case "example": return "list.bullet.rectangle"
        default: return "pencil.circle"
        }
    }
}

// MARK: - A picture in a note

struct VaultPictureView: View {
    /// A file in the vault ("cat.png", "Attachments/cat.png") or a web address.
    let target: String
    var alt = ""
    /// The width the note asks for, as in `![[cat.png|300]]`.
    var width: Int?
    var notePath = ""
    /// How wide a picture may be when the note doesn't say.
    var widest: CGFloat = 640

    @ObservedObject private var store = VaultStore.shared

    var body: some View {
        if VaultEmbed.isWebAddress(target), let address = URL(string: target) {
            AsyncImage(url: address) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else if phase.error != nil {
                    missing("This picture couldn't be loaded")
                } else {
                    ProgressView().frame(width: 120, height: 80)
                }
            }
            .frame(maxWidth: width.map { CGFloat($0) } ?? widest, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel(alt.isEmpty ? "Picture" : alt)
        } else if let path = store.attachment(target, from: notePath), let image = store.picture(at: path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                // A small picture stays its own size instead of being blown up.
                .frame(maxWidth: width.map { CGFloat($0) } ?? min(image.size.width, widest), alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel(alt.isEmpty ? Vault.title(of: path) : alt)
        } else {
            missing("\(target) isn't in the vault")
        }
    }

    private func missing(_ why: String) -> some View {
        Label(why, systemImage: "photo")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - A table as a small spreadsheet

struct VaultTableGrid: View {
    let table: MarkdownTable
    var onChange: (MarkdownTable) -> Void

    private let cellWidth: CGFloat = 132
    private let gutter: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    // Column letters, each with its menu.
                    HStack(spacing: 0) {
                        Color.clear.frame(width: gutter, height: 24)
                        ForEach(table.header.indices, id: \.self) { column in
                            Menu {
                                Button("Sort A to Z") { change { $0.sort(byColumn: column, ascending: true) } }
                                Button("Sort Z to A") { change { $0.sort(byColumn: column, ascending: false) } }
                                Divider()
                                Button("Align Left") { change { $0.alignments[column] = .left } }
                                Button("Align Center") { change { $0.alignments[column] = .center } }
                                Button("Align Right") { change { $0.alignments[column] = .right } }
                                Divider()
                                Button("Add Column After") { change { $0.addColumn(at: column + 1) } }
                                Button("Delete Column", role: .destructive) { change { $0.removeColumn(column) } }
                                    .disabled(table.columnCount <= 1)
                            } label: {
                                Text(MarkdownTable.columnName(column))
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                    .frame(width: cellWidth, height: 24)
                                    .background(Color.primary.opacity(0.05))
                                    .border(Color.hairline, width: 0.5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    row(number: 1, cells: table.header, isHeader: true, menu: nil)
                    ForEach(table.rows.indices, id: \.self) { index in
                        row(number: index + 2, cells: table.rows[index], isHeader: false, menu: index)
                    }
                }
            }
            HStack(spacing: 14) {
                Button { change { $0.addRow() } } label: { Label("Row", systemImage: "plus") }
                Button { change { $0.addColumn() } } label: { Label("Column", systemImage: "plus") }
                Text("Start a cell with = for a formula, like =SUM(B2:B5)").foregroundStyle(.tertiary)
            }
            .font(.caption)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    private func change(_ edit: (inout MarkdownTable) -> Void) {
        var copy = table
        edit(&copy)
        onChange(copy)
    }

    private func row(number: Int, cells: [String], isHeader: Bool, menu: Int?) -> some View {
        HStack(spacing: 0) {
            Menu {
                if let index = menu {
                    Button("Add Row Above") { change { $0.addRow(at: index) } }
                    Button("Add Row Below") { change { $0.addRow(at: index + 1) } }
                    Button("Delete Row", role: .destructive) { change { $0.removeRow(index) } }
                } else {
                    Button("Add Row Below") { change { $0.addRow(at: 0) } }
                }
            } label: {
                Text("\(number)")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .frame(width: gutter, height: 34)
                    .background(Color.primary.opacity(0.05))
                    .border(Color.hairline, width: 0.5)
            }
            .buttonStyle(.plain)
            ForEach(cells.indices, id: \.self) { column in
                VaultTableCell(
                    raw: cells[column],
                    shown: isHeader ? cells[column] : table.display(row: number - 2, column: column),
                    isHeader: isHeader,
                    alignment: table.alignments[column]
                ) { newValue in
                    change { edited in
                        if isHeader { edited.header[column] = newValue } else { edited.rows[number - 2][column] = newValue }
                    }
                }
                .frame(width: cellWidth, height: 34)
            }
        }
    }
}

/// One cell: its answer when you aren't in it, what is really written (a formula, say) when you are.
private struct VaultTableCell: View {
    let raw: String
    let shown: String
    let isHeader: Bool
    let alignment: MarkdownTable.Alignment
    var onCommit: (String) -> Void

    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var textAlignment: TextAlignment {
        switch alignment {
        case .center: return .center
        case .right: return .trailing
        case .none, .left: return .leading
        }
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .center: return .center
        case .right: return .trailing
        case .none, .left: return .leading
        }
    }

    var body: some View {
        Group {
            if editing {
                TextField("", text: $draft)
                    .multilineTextAlignment(textAlignment)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .onAppear { focused = true }
                    .onSubmit { focused = false }
                    .onChange(of: focused) { _, isFocused in
                        guard !isFocused else { return }
                        editing = false
                        if draft != raw { onCommit(draft) }
                    }
            } else {
                Text(VaultInline.styled(shown))
                    .lineLimit(1)
                    .foregroundStyle(shown == "#ERR" ? Color.red : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: frameAlignment)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        draft = raw
                        editing = true
                    }
            }
        }
        .font(isHeader ? .callout.bold() : .callout)
        .padding(.horizontal, 8)
        .background(editing ? Vault.accentSoft : isHeader ? Vault.accent.opacity(0.12) : Color.clear)
        .border(editing ? Vault.accent : Color.hairline, width: editing ? 1.5 : 0.5)
    }
}
