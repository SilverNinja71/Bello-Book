import Foundation

/// The vault's name and its file rules.
enum Vault {
    /// What BelloBook's vault is called.
    static let name = "Pwedo"
    /// The folder inside a cloud place where the vault's notes are kept (an Obsidian vault is
    /// used as it is, so that Obsidian and Pwedo open the very same files).
    static let remoteFolderName = "BelloBook Vault"
    /// The kinds of file the vault shows and syncs.
    static let extensions: Set<String> = ["md", "markdown", "txt", "csv"]

    static func isNote(_ path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// A name that every system the vault may sync to can hold.
    static func safeName(_ name: String) -> String {
        var result = name.components(separatedBy: CharacterSet(charactersIn: "\\/:*?\"<>|#^[]")).joined(separator: " ")
        result = result.components(separatedBy: .newlines).joined(separator: " ")
        while result.contains("  ") { result = result.replacingOccurrences(of: "  ", with: " ") }
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return result.isEmpty ? "Untitled" : String(result.prefix(120))
    }

    /// "Note", or "Note 2" if that is taken, and so on.
    static func freeName(_ wanted: String, extension ext: String, taken: (String) -> Bool) -> String {
        var name = "\(wanted).\(ext)"
        var counter = 2
        while taken(name) {
            name = "\(wanted) \(counter).\(ext)"
            counter += 1
        }
        return name
    }

    static func title(of path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    static func folder(of path: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        return folder == "." ? "" : folder
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }
}

/// What the vault knows about each note without opening it again: where it links, its tags,
/// its words. Backlinks, the tag list, search and link completion all read from here.
struct VaultIndex {
    struct Entry: Equatable {
        var path: String
        var links: [String]
        var tags: [String]
        var modified: Date
        /// The note in lower case, for search.
        var words: String
    }

    struct SearchHit: Equatable, Identifiable {
        var path: String
        /// The line the words were found on (empty when only the name matched).
        var line: String
        var id: String { path + "\n" + line }
    }

    private(set) var entries: [String: Entry] = [:]

    var paths: [String] { entries.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    mutating func update(path: String, text: String, modified: Date) {
        entries[path] = Entry(path: path, links: MarkdownDocument.wikiLinks(in: text), tags: MarkdownDocument.tags(in: text),
                              modified: modified, words: text.lowercased())
    }

    mutating func remove(_ path: String) {
        entries[path] = nil
    }

    mutating func removeAll() {
        entries = [:]
    }

    /// The note a `[[link]]` means. A link may give a folder ("Projects/Plan") or just a name
    /// ("Plan"); with just a name, a note beside the one linking from is preferred.
    func resolve(_ link: String, from source: String? = nil) -> String? {
        var wanted = link.trimmingCharacters(in: .whitespaces).lowercased()
        if wanted.hasPrefix("/") { wanted.removeFirst() }
        guard !wanted.isEmpty else { return nil }
        let withExtension = Vault.isNote(wanted) ? wanted : wanted + ".md"
        let exact = entries.keys.first { $0.lowercased() == withExtension }
        if wanted.contains("/"), let exact { return exact }

        let name = (withExtension as NSString).lastPathComponent
        let matches = entries.keys.filter { path in
            let lower = path.lowercased()
            return wanted.contains("/") ? lower.hasSuffix("/" + withExtension) : (lower as NSString).lastPathComponent == name
        }.sorted()
        if let source, let beside = matches.first(where: { Vault.folder(of: $0) == Vault.folder(of: source) }) { return beside }
        return exact ?? matches.first
    }

    /// The notes that link to this one.
    func backlinks(to path: String) -> [String] {
        entries.values
            .filter { entry in entry.path != path && entry.links.contains { resolve($0, from: entry.path) == path } }
            .map(\.path)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Every tag in the vault with how many notes carry it, most used first.
    var tagCounts: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for entry in entries.values { for tag in Set(entry.tags) { counts[tag, default: 0] += 1 } }
        return counts.map { ($0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
    }

    /// Notes whose name or text has every word asked for. `#tag` asks for a tag. Names that
    /// match come first.
    func search(_ query: String, limit: Int = 60) -> [SearchHit] {
        let terms = query.lowercased().split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return [] }
        var named: [SearchHit] = []
        var others: [SearchHit] = []
        for path in paths {
            guard let entry = entries[path] else { continue }
            let title = Vault.title(of: path).lowercased()
            let matchesAll = terms.allSatisfy { term in
                if term.hasPrefix("#"), term.count > 1 {
                    let tag = String(term.dropFirst())
                    return entry.tags.contains { $0.lowercased() == tag || $0.lowercased().hasPrefix(tag + "/") }
                }
                return title.contains(term) || entry.words.contains(term)
            }
            guard matchesAll else { continue }
            let plain = terms.first { !$0.hasPrefix("#") }
            let line = plain.flatMap { term in
                entry.words.components(separatedBy: "\n").first { $0.contains(term) }
            }?.trimmingCharacters(in: .whitespaces) ?? ""
            if let plain, title.contains(plain) {
                named.append(SearchHit(path: path, line: line))
            } else {
                others.append(SearchHit(path: path, line: line))
            }
            if named.count + others.count >= limit { break }
        }
        return named + others
    }
}

/// The vault's files as a tree, for the file list.
struct VaultTreeNode: Identifiable, Equatable {
    var path: String
    var isFolder: Bool
    var children: [VaultTreeNode]?
    var id: String { (isFolder ? "folder:" : "note:") + path }
    var name: String { isFolder ? (path as NSString).lastPathComponent : Vault.title(of: path) }

    /// Folders first, each level in name order.
    static func tree(notes: [String], folders: [String]) -> [VaultTreeNode] {
        var allFolders = Set(folders)
        for note in notes {
            var folder = Vault.folder(of: note)
            while !folder.isEmpty {
                allFolders.insert(folder)
                folder = Vault.folder(of: folder)
            }
        }
        func level(_ parent: String) -> [VaultTreeNode] {
            let inside = allFolders.filter { Vault.folder(of: $0) == parent }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { VaultTreeNode(path: $0, isFolder: true, children: level($0)) }
            let files = notes.filter { Vault.folder(of: $0) == parent }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { VaultTreeNode(path: $0, isFolder: false, children: nil) }
            return inside + files
        }
        return level("")
    }
}
