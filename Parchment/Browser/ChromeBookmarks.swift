import Foundation

/// Reads and writes the bookmarks file Chrome exports (Bookmark Manager → ⋮ → Export bookmarks),
/// the "Netscape bookmark file" that every browser can import.
enum ChromeBookmarks {

    /// The bookmarks in an exported file, folders and all. Bookmarklets (`javascript:`) and
    /// Chrome's own pages (`chrome://`) are left out: neither works outside Chrome.
    static func parse(html: String) -> [BrowserBookmark] {
        let pattern = #"<H3([^>]*)>(.*?)</H3>|<A\s([^>]*)>(.*?)</A>|<DL\b[^>]*>|</DL>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let text = html as NSString
        // A stack of open folders. The bottom entry collects the top level.
        var stack: [BrowserBookmark] = [BrowserBookmark(title: "", url: nil)]
        // A folder title has been read and its <DL> list hasn't opened yet.
        var pendingFolder: BrowserBookmark?

        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : text.substring(with: range)
        }

        for match in regex.matches(in: html, range: NSRange(location: 0, length: text.length)) {
            let token = text.substring(with: match.range).uppercased()
            if let attributes = group(match, 1), let title = group(match, 2) {
                pendingFolder = BrowserBookmark(title: unescape(stripTags(title)), url: nil,
                                                added: date(attribute(attributes, "ADD_DATE")) ?? Date())
            } else if let attributes = group(match, 3), let title = group(match, 4) {
                guard let href = attribute(attributes, "HREF").map(unescape), isImportable(href) else { continue }
                let added = date(attribute(attributes, "ADD_DATE")) ?? Date()
                let name = unescape(stripTags(title))
                stack[stack.count - 1].children.append(
                    BrowserBookmark(title: name.isEmpty ? AddressResolver.displayText(for: href) : name, url: href, added: added))
            } else if token.hasPrefix("<DL") {
                // The list that follows a folder title holds that folder's contents. The very
                // first list in the file has no title before it: it is the top level.
                if let folder = pendingFolder {
                    stack.append(folder)
                    pendingFolder = nil
                }
            } else if token == "</DL>" {
                guard stack.count > 1 else { continue }
                let finished = stack.removeLast()
                stack[stack.count - 1].children.append(finished)
            }
        }
        // A file cut off before its closing tags still keeps what was read.
        while stack.count > 1 {
            let finished = stack.removeLast()
            stack[stack.count - 1].children.append(finished)
        }
        return stack[0].children
    }

    /// The same tree as a file Chrome (or Safari, Firefox, Edge) can import.
    static func export(_ bookmarks: [BrowserBookmark]) -> String {
        var out = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <!-- This is an automatically generated file.
             It will be read and overwritten.
             DO NOT EDIT! -->
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>

        """
        func write(_ nodes: [BrowserBookmark], indent: String) {
            for node in nodes {
                let stamp = Int(node.added.timeIntervalSince1970)
                if let url = node.url {
                    out += "\(indent)<DT><A HREF=\"\(escape(url))\" ADD_DATE=\"\(stamp)\">\(escape(node.title))</A>\n"
                } else {
                    out += "\(indent)<DT><H3 ADD_DATE=\"\(stamp)\">\(escape(node.title))</H3>\n"
                    out += "\(indent)<DL><p>\n"
                    write(node.children, indent: indent + "    ")
                    out += "\(indent)</DL><p>\n"
                }
            }
        }
        write(bookmarks, indent: "    ")
        out += "</DL><p>\n"
        return out
    }

    /// Adds imported bookmarks to a tree, skipping addresses that are already bookmarked.
    /// Returns how many were added.
    static func merge(_ imported: [BrowserBookmark], into state: inout BrowserState) -> Int {
        var added = 0
        func walk(_ nodes: [BrowserBookmark], folder: [String]) {
            for node in nodes {
                if let url = node.url {
                    guard !state.isBookmarked(url) else { continue }
                    BrowserState.insert(BrowserBookmark(title: node.title, url: url, added: node.added, modified: Date()),
                                        into: &state.bookmarks, folder: folder)
                    state.removedBookmarks[url] = nil
                    added += 1
                } else {
                    walk(node.children, folder: folder + [node.title])
                }
            }
        }
        walk(imported, folder: [])
        return added
    }

    // MARK: - Helpers

    private static func isImportable(_ href: String) -> Bool {
        let lower = href.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("file://") || lower.hasPrefix("ftp://")
    }

    private static func attribute(_ attributes: String, _ name: String) -> String? {
        let pattern = "(?i)(?:^|\\s)" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes)) else {
            return nil
        }
        for index in 1...3 {
            if let range = Range(match.range(at: index), in: attributes) { return String(attributes[range]) }
        }
        return nil
    }

    private static func date(_ seconds: String?) -> Date? {
        guard let seconds, let value = Double(seconds), value > 0 else { return nil }
        return Date(timeIntervalSince1970: value)
    }

    private static func stripTags(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func unescape(_ text: String) -> String {
        var result = text
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " ")] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        // Numeric entities: &#8212; and &#x2014;
        if let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") {
            let source = result as NSString
            for match in regex.matches(in: result, range: NSRange(location: 0, length: source.length)).reversed() {
                let code = source.substring(with: match.range(at: 1))
                let value = code.hasPrefix("x") || code.hasPrefix("X") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
                guard let value, let scalar = Unicode.Scalar(value), let range = Range(match.range, in: result) else { continue }
                result.replaceSubrange(range, with: String(Character(scalar)))
            }
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }
}
