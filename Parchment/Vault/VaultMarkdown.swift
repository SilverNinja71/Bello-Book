import Foundation

// Pwedo, BelloBook's vault: a folder of plain Markdown files, the same files Obsidian and other
// Markdown apps read. Everything in this file works on text alone, so it is tested from the
// command line (Tools/test_vault.swift).

/// One piece of a Markdown note: a heading, a paragraph, a list, a table…
///
/// A note is cut into blocks so each can be shown formatted and edited on its own. A block
/// keeps its lines exactly as written, so putting the blocks back together gives the file
/// back unchanged, character for character, apart from the block that was edited.
struct MarkdownBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        /// The properties between `---` lines at the top of a note.
        case frontmatter
        case heading(level: Int)
        case paragraph
        case list
        case quote
        /// An Obsidian callout: `> [!note] Title`.
        case callout(kind: String, title: String)
        case code(language: String)
        case table
        case rule
        /// Empty lines between blocks. Kept so the file comes back as it was; not shown.
        case blank
    }

    /// Its place in the note.
    var id: Int
    var kind: Kind
    /// The block's lines, joined by newlines.
    var raw: String
}

/// One line of a list block.
struct MarkdownListItem: Equatable {
    enum Marker: Equatable {
        case bullet
        case number(String)
        case task(done: Bool)
    }
    /// Which of the block's lines this is.
    var line: Int
    /// How far in it sits (0 for the outer list).
    var depth: Int
    var marker: Marker
    var text: String
}

enum MarkdownDocument {

    // MARK: - Cutting a note into blocks, and putting it back

    static func blocks(of text: String) -> [MarkdownBlock] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var index = 0

        func add(_ kind: MarkdownBlock.Kind, upTo end: Int) {
            blocks.append(MarkdownBlock(id: blocks.count, kind: kind, raw: lines[index..<end].joined(separator: "\n")))
            index = end
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if index == 0, trimmed == "---",
               let close = lines[1...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
                add(.frontmatter, upTo: close + 1)
            } else if trimmed.isEmpty {
                var end = index
                while end < lines.count, lines[end].trimmingCharacters(in: .whitespaces).isEmpty { end += 1 }
                add(.blank, upTo: end)
            } else if let fence = fence(trimmed) {
                var end = index + 1
                while end < lines.count, !lines[end].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { end += 1 }
                let language = String(trimmed.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                add(.code(language: language), upTo: min(end + 1, lines.count))
            } else if let level = headingLevel(line) {
                add(.heading(level: level), upTo: index + 1)
            } else if isRule(trimmed) {
                add(.rule, upTo: index + 1)
            } else if line.contains("|"), index + 1 < lines.count, MarkdownTable.isDelimiterRow(lines[index + 1]) {
                var end = index + 2
                while end < lines.count, lines[end].contains("|"), !lines[end].trimmingCharacters(in: .whitespaces).isEmpty { end += 1 }
                add(.table, upTo: end)
            } else if trimmed.hasPrefix(">") {
                var end = index + 1
                while end < lines.count, lines[end].trimmingCharacters(in: .whitespaces).hasPrefix(">") { end += 1 }
                if let callout = calloutHeader(trimmed) {
                    add(.callout(kind: callout.kind, title: callout.title), upTo: end)
                } else {
                    add(.quote, upTo: end)
                }
            } else if isListLine(line) {
                var end = index + 1
                while end < lines.count {
                    let next = lines[end]
                    let continues = isListLine(next) || (next.first?.isWhitespace == true && !next.trimmingCharacters(in: .whitespaces).isEmpty)
                    if !continues { break }
                    end += 1
                }
                add(.list, upTo: end)
            } else {
                var end = index + 1
                while end < lines.count {
                    let next = lines[end]
                    let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                    if nextTrimmed.isEmpty || fence(nextTrimmed) != nil || headingLevel(next) != nil || isRule(nextTrimmed)
                        || nextTrimmed.hasPrefix(">") || isListLine(next) { break }
                    if next.contains("|"), end + 1 < lines.count, MarkdownTable.isDelimiterRow(lines[end + 1]) { break }
                    end += 1
                }
                add(.paragraph, upTo: end)
            }
        }
        return blocks
    }

    /// The note's text, from its blocks.
    static func text(of blocks: [MarkdownBlock]) -> String {
        blocks.map(\.raw).joined(separator: "\n")
    }

    /// The note with one block's text replaced. An emptied block is taken out, together with
    /// the empty lines that only separated it from the next.
    static func replacing(block id: Int, with raw: String, in text: String) -> String {
        var all = blocks(of: text)
        guard all.indices.contains(id) else { return text }
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            all.remove(at: id)
            if all.indices.contains(id), all[id].kind == .blank, id == 0 || all[id - 1].kind == .blank { all.remove(at: id) }
        } else {
            all[id].raw = raw
        }
        return self.text(of: all)
    }

    /// The note with a new block after the given one (or at the end).
    static func inserting(_ raw: String, after id: Int?, in text: String) -> String {
        let all = blocks(of: text)
        guard let id, all.indices.contains(id) else {
            let base = text.hasSuffix("\n") || text.isEmpty ? text : text + "\n"
            return base + (text.isEmpty ? "" : "\n") + raw + "\n"
        }
        var pieces = all.map(\.raw)
        pieces.insert(contentsOf: ["", raw, ""], at: id + 1)
        // Don't pile up empty lines where there already were some.
        if id + 4 < pieces.count, all[id + 1].kind == .blank { pieces.remove(at: id + 3) }
        return pieces.joined(separator: "\n")
    }

    // MARK: - Telling lines apart

    private static func fence(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        return rest.isEmpty || rest.first == " " ? hashes : nil
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let marks = trimmed.filter { !$0.isWhitespace }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    static func isListLine(_ line: String) -> Bool {
        listMarker(line) != nil
    }

    /// The marker a list line starts with ("-", "3.") and where its text begins.
    private static func listMarker(_ line: String) -> (indent: Int, marker: String, text: Substring)? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }
        let rest = line.dropFirst(indent.count)
        let width = indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            return (width, String(first), rest.dropFirst(2))
        }
        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 9 {
            let after = rest.dropFirst(digits.count)
            if let mark = after.first, ".)".contains(mark), after.dropFirst().first == " " {
                return (width, String(digits) + String(mark), after.dropFirst(2))
            }
        }
        return nil
    }

    private static func calloutHeader(_ trimmed: String) -> (kind: String, title: String)? {
        let body = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
        guard body.hasPrefix("[!"), let close = body.firstIndex(of: "]") else { return nil }
        let kind = String(body[body.index(body.startIndex, offsetBy: 2)..<close]).lowercased()
        guard !kind.isEmpty, kind.allSatisfy({ $0.isLetter || $0 == "-" }) else { return nil }
        var title = String(body[body.index(after: close)...])
        if let fold = title.first, "+-".contains(fold) { title.removeFirst() }
        return (kind, title.trimmingCharacters(in: .whitespaces))
    }

    // MARK: - Reading blocks

    /// A heading's words, without its `#` marks.
    static func headingText(_ raw: String) -> String {
        var text = raw.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// A quote's or callout's lines without their `>` (and, for a callout, without its first line).
    static func quoteBody(_ raw: String, isCallout: Bool) -> String {
        var lines = raw.components(separatedBy: "\n").map { line -> String in
            var text = Substring(line.trimmingCharacters(in: .whitespaces))
            if text.hasPrefix(">") { text = text.dropFirst() }
            if text.hasPrefix(" ") { text = text.dropFirst() }
            return String(text)
        }
        if isCallout, !lines.isEmpty { lines.removeFirst() }
        return lines.joined(separator: "\n")
    }

    /// A code block's lines without its fences.
    static func codeBody(_ raw: String) -> String {
        var lines = raw.components(separatedBy: "\n")
        if !lines.isEmpty { lines.removeFirst() }
        if let last = lines.last?.trimmingCharacters(in: .whitespaces), last.hasPrefix("```") || last.hasPrefix("~~~") { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    static func listItems(_ raw: String) -> [MarkdownListItem] {
        var items: [MarkdownListItem] = []
        for (number, line) in raw.components(separatedBy: "\n").enumerated() {
            guard let found = listMarker(line) else {
                // A continuation line belongs to the item above.
                if !items.isEmpty { items[items.count - 1].text += " " + line.trimmingCharacters(in: .whitespaces) }
                continue
            }
            var text = String(found.text)
            var marker: MarkdownListItem.Marker = found.marker.first?.isNumber == true ? .number(found.marker) : .bullet
            if marker == .bullet, text.count >= 3, text.hasPrefix("["), text.dropFirst(2).hasPrefix("]") {
                let mark = text[text.index(after: text.startIndex)]
                marker = .task(done: mark != " ")
                text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            }
            items.append(MarkdownListItem(line: number, depth: found.indent / 2, marker: marker, text: text))
        }
        return items
    }

    /// A list block with one of its tasks ticked or unticked.
    static func togglingTask(onLine line: Int, in raw: String) -> String {
        var lines = raw.components(separatedBy: "\n")
        guard lines.indices.contains(line) else { return raw }
        if let range = lines[line].range(of: "[ ]") {
            lines[line].replaceSubrange(range, with: "[x]")
        } else if let range = lines[line].range(of: "[x]", options: .caseInsensitive) {
            lines[line].replaceSubrange(range, with: "[ ]")
        }
        return lines.joined(separator: "\n")
    }

    /// The properties at the top of a note, as "name: value" pairs in the order written.
    static func properties(_ raw: String) -> [(name: String, value: String)] {
        var result: [(name: String, value: String)] = []
        for line in raw.components(separatedBy: "\n").dropFirst().dropLast() {
            if line.hasPrefix(" ") || line.hasPrefix("\t") || line.hasPrefix("-") {
                // A list item under the property above.
                let item = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t-\"'"))
                if !result.isEmpty, !item.isEmpty {
                    result[result.count - 1].value += (result[result.count - 1].value.isEmpty ? "" : ", ") + item
                }
            } else if let colon = line.firstIndex(of: ":") {
                let name = String(line[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !name.isEmpty { result.append((name, value)) }
            }
        }
        return result
    }

    // MARK: - Links, tags and headings

    /// The notes a text links to with `[[Note]]`, `[[Note|shown as]]` or `[[Note#Heading]]`.
    static func wikiLinks(in text: String) -> [String] {
        var links: [String] = []
        var rest = Substring(text)
        while let open = rest.range(of: "[[") {
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "]]") else { break }
            let inside = after[..<close.lowerBound]
            rest = after[close.upperBound...]
            guard !inside.contains("\n") else { continue }
            let target = inside.prefix { $0 != "|" && $0 != "#" }.trimmingCharacters(in: .whitespaces)
            // ![[photo.png]] shows a picture; it isn't a link to a note.
            if !target.isEmpty, !Vault.isImage(target), !links.contains(target) { links.append(target) }
        }
        return links
    }

    /// The `#tags` in a text (not the `#` of a heading, and not inside code).
    static func tags(in text: String) -> [String] {
        var tags: [String] = []
        var inCode = false
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle(); continue }
            if inCode { continue }
            let characters = Array(line)
            var index = 0
            while index < characters.count {
                if characters[index] == "#", index == 0 || characters[index - 1].isWhitespace,
                   index + 1 < characters.count, characters[index + 1].isLetter {
                    var end = index + 1
                    while end < characters.count, characters[end].isLetter || characters[end].isNumber || "_-/".contains(characters[end]) { end += 1 }
                    let tag = String(characters[(index + 1)..<end])
                    if !tags.contains(tag) { tags.append(tag) }
                    index = end
                } else {
                    index += 1
                }
            }
        }
        return tags
    }

    /// The note's headings, in order, with the block each one is.
    static func outline(of text: String) -> [(block: Int, level: Int, title: String)] {
        blocks(of: text).compactMap { block in
            if case .heading(let level) = block.kind { return (block.id, level, headingText(block.raw)) }
            return nil
        }
    }
}
