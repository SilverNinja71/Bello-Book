import Foundation

/// Turns a note into other kinds of file: a web page, plain text, a spreadsheet's CSV.
/// (A PDF is made from the web page, by `VaultStore`, since that needs the screen's tools.)
enum VaultExport {

    // MARK: - HTML

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    /// One line of Markdown as HTML: bold, italic, code, links, `[[links]]`, ==highlights==.
    static func inlineHTML(_ markdown: String) -> String {
        // Code is set aside first, so the marks inside it are left alone.
        var codes: [String] = []
        var text = ""
        var rest = Substring(markdown)
        while let open = rest.firstIndex(of: "`"), let close = rest[rest.index(after: open)...].firstIndex(of: "`") {
            text += rest[..<open] + "\u{1}\(codes.count)\u{2}"
            codes.append(String(rest[rest.index(after: open)..<close]))
            rest = rest[rest.index(after: close)...]
        }
        text += rest
        text = escape(text)
        text = replacing(#"(?i)!\[\[([^\]|]+\.(?:png|jpe?g|gif|heic|webp|bmp|tiff?))(?:\|[^\]]*)?\]\]"#, in: text, with: "<img alt=\"$1\" src=\"$1\">")
        text = replacing(#"!\[\[([^\]|]+)(?:\|[^\]]*)?\]\]"#, in: text, with: "<em>$1</em>")
        text = replacing(#"!\[([^\]]*)\]\(([^)\s]+)\)"#, in: text, with: "<img alt=\"$1\" src=\"$2\">")
        text = replacing(#"\[\[([^\]|]+)\|([^\]]+)\]\]"#, in: text, with: "<a class=\"wikilink\">$2</a>")
        text = replacing(#"\[\[([^\]]+)\]\]"#, in: text, with: "<a class=\"wikilink\">$1</a>")
        text = replacing(#"\[([^\]]+)\]\(([^)\s]+)\)"#, in: text, with: "<a href=\"$2\">$1</a>")
        text = replacing(#"\*\*([^*]+)\*\*"#, in: text, with: "<strong>$1</strong>")
        text = replacing(#"__([^_]+)__"#, in: text, with: "<strong>$1</strong>")
        text = replacing(#"\*([^*\s][^*]*)\*"#, in: text, with: "<em>$1</em>")
        text = replacing(#"(?<![A-Za-z0-9])_([^_\s][^_]*)_(?![A-Za-z0-9])"#, in: text, with: "<em>$1</em>")
        text = replacing(#"~~([^~]+)~~"#, in: text, with: "<del>$1</del>")
        text = replacing(#"==([^=]+)=="#, in: text, with: "<mark>$1</mark>")
        for (number, code) in codes.enumerated() {
            text = text.replacingOccurrences(of: "\u{1}\(number)\u{2}", with: "<code>" + escape(code) + "</code>")
        }
        return text
    }

    private static func paragraphs(_ text: String) -> String {
        text.components(separatedBy: "\n").map(inlineHTML).joined(separator: "<br>\n")
    }

    private static func listHTML(_ raw: String) -> String {
        let items = MarkdownDocument.listItems(raw)
        var html = ""
        var open: [String] = []
        for item in items {
            let tag: String
            if case .number = item.marker { tag = "ol" } else { tag = "ul" }
            while open.count > item.depth + 1 { html += "</\(open.removeLast())>\n" }
            while open.count < item.depth + 1 { html += "<\(tag)>\n"; open.append(tag) }
            var box = ""
            if case .task(let done) = item.marker { box = "<input type=\"checkbox\" disabled\(done ? " checked" : "")> " }
            html += "<li>\(box)\(inlineHTML(item.text))</li>\n"
        }
        while !open.isEmpty { html += "</\(open.removeLast())>\n" }
        return html
    }

    private static func tableHTML(_ raw: String) -> String {
        guard let table = MarkdownTable(markdown: raw) else { return "<pre>\(escape(raw))</pre>\n" }
        func style(_ column: Int) -> String {
            switch table.alignments[column] {
            case .none: return ""
            case .left: return " style=\"text-align:left\""
            case .center: return " style=\"text-align:center\""
            case .right: return " style=\"text-align:right\""
            }
        }
        var html = "<table>\n<thead><tr>"
        for column in table.header.indices { html += "<th\(style(column))>\(inlineHTML(table.header[column]))</th>" }
        html += "</tr></thead>\n<tbody>\n"
        for row in table.rows.indices {
            html += "<tr>"
            for column in table.header.indices { html += "<td\(style(column))>\(inlineHTML(table.display(row: row, column: column)))</td>" }
            html += "</tr>\n"
        }
        return html + "</tbody>\n</table>\n"
    }

    /// The note's body as HTML, block by block.
    static func bodyHTML(_ markdown: String) -> String {
        var html = ""
        for block in MarkdownDocument.blocks(of: markdown) {
            switch block.kind {
            case .blank:
                break
            case .frontmatter:
                let rows = MarkdownDocument.properties(block.raw)
                    .map { "<tr><th>\(escape($0.name))</th><td>\(escape($0.value))</td></tr>" }.joined(separator: "\n")
                if !rows.isEmpty { html += "<table class=\"properties\">\n\(rows)\n</table>\n" }
            case .heading(let level):
                html += "<h\(level)>\(inlineHTML(MarkdownDocument.headingText(block.raw)))</h\(level)>\n"
            case .paragraph:
                html += "<p>\(paragraphs(block.raw))</p>\n"
            case .list:
                html += listHTML(block.raw)
            case .quote:
                html += "<blockquote>\(paragraphs(MarkdownDocument.quoteBody(block.raw, isCallout: false)))</blockquote>\n"
            case .callout(let kind, let title):
                let heading = title.isEmpty ? kind.capitalized : title
                html += "<blockquote class=\"callout callout-\(escape(kind))\"><strong>\(inlineHTML(heading))</strong><br>\n"
                html += "\(paragraphs(MarkdownDocument.quoteBody(block.raw, isCallout: true)))</blockquote>\n"
            case .code:
                html += "<pre><code>\(escape(MarkdownDocument.codeBody(block.raw)))</code></pre>\n"
            case .table:
                html += tableHTML(block.raw)
            case .rule:
                html += "<hr>\n"
            }
        }
        return html
    }

    /// A whole web page that stands on its own, styled to print well.
    static func html(title: String, markdown: String) -> String {
        """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title>
        <style>
        body { font: 16px/1.6 -apple-system, "Helvetica Neue", Arial, sans-serif; color: #1f2430; max-width: 46em; margin: 2em auto; padding: 0 1.2em; }
        h1, h2, h3 { line-height: 1.25; }
        code, pre { font-family: ui-monospace, Menlo, monospace; font-size: 0.92em; background: #f6f2e4; border-radius: 4px; }
        code { padding: 0.1em 0.3em; }
        pre { padding: 0.8em 1em; overflow-x: auto; }
        pre code { padding: 0; background: none; }
        blockquote { margin: 1em 0; padding: 0.4em 1em; border-left: 4px solid #e9b200; background: #fdf8e3; }
        table { border-collapse: collapse; margin: 1em 0; }
        th, td { border: 1px solid #d9d4c2; padding: 0.35em 0.7em; text-align: left; }
        th { background: #f8f0cf; }
        table.properties th { font-weight: 600; }
        mark { background: #ffe066; }
        a { color: #8a6500; }
        img { max-width: 100%; }
        hr { border: none; border-top: 1px solid #d9d4c2; margin: 2em 0; }
        </style>
        </head>
        <body>
        <h1>\(escape(title))</h1>
        \(bodyHTML(markdown))</body>
        </html>

        """
    }

    /// Puts the vault's own pictures into the page itself, so the page still shows them once
    /// it has left the vault. `source` gives a picture's `src` (a "data:" address) from the
    /// name the note used, or nil to leave it as it is.
    static func embeddingImages(in html: String, source: (String) -> String?) -> String {
        let pattern = try! NSRegularExpression(pattern: #"(<img alt="[^"]*" src=")([^"]+)(">)"#)
        let whole = html as NSString
        var result = ""
        var position = 0
        for match in pattern.matches(in: html, range: NSRange(location: 0, length: whole.length)) {
            let range = match.range(at: 2)
            let target = whole.substring(with: range).replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
            guard !VaultEmbed.isWebAddress(target), !target.lowercased().hasPrefix("data:"), let replacement = source(target) else { continue }
            result += whole.substring(with: NSRange(location: position, length: range.location - position)) + escape(replacement)
            position = range.location + range.length
        }
        return result + whole.substring(from: position)
    }

    // MARK: - Plain text

    /// One line with its Markdown marks taken off.
    static func plain(_ markdown: String) -> String {
        var text = markdown
        text = replacing(#"!\[\[([^\]|]+)(?:\|[^\]]*)?\]\]"#, in: text, with: "$1")
        text = replacing(#"!\[([^\]]*)\]\([^)]*\)"#, in: text, with: "$1")
        text = replacing(#"\[\[([^\]|]+)\|([^\]]+)\]\]"#, in: text, with: "$2")
        text = replacing(#"\[\[([^\]]+)\]\]"#, in: text, with: "$1")
        text = replacing(#"\[([^\]]+)\]\(([^)\s]+)\)"#, in: text, with: "$1 ($2)")
        text = replacing(#"\*\*([^*]+)\*\*"#, in: text, with: "$1")
        text = replacing(#"__([^_]+)__"#, in: text, with: "$1")
        text = replacing(#"\*([^*\s][^*]*)\*"#, in: text, with: "$1")
        text = replacing(#"~~([^~]+)~~"#, in: text, with: "$1")
        text = replacing(#"==([^=]+)=="#, in: text, with: "$1")
        text = replacing(#"`([^`]+)`"#, in: text, with: "$1")
        return text
    }

    /// The note as plain text: no marks, lists with bullets, tables in columns.
    static func plainText(_ markdown: String) -> String {
        var pieces: [String] = []
        for block in MarkdownDocument.blocks(of: markdown) {
            switch block.kind {
            case .blank, .frontmatter:
                break
            case .heading:
                pieces.append(plain(MarkdownDocument.headingText(block.raw)).uppercased())
            case .paragraph:
                pieces.append(plain(block.raw))
            case .list:
                pieces.append(MarkdownDocument.listItems(block.raw).map { item in
                    let mark: String
                    switch item.marker {
                    case .bullet: mark = "•"
                    case .number(let number): mark = number
                    case .task(let done): mark = done ? "[x]" : "[ ]"
                    }
                    return String(repeating: "  ", count: item.depth) + mark + " " + plain(item.text)
                }.joined(separator: "\n"))
            case .quote:
                pieces.append(plain(MarkdownDocument.quoteBody(block.raw, isCallout: false)))
            case .callout(let kind, let title):
                pieces.append((title.isEmpty ? kind.capitalized : plain(title)) + "\n" + plain(MarkdownDocument.quoteBody(block.raw, isCallout: true)))
            case .code:
                pieces.append(MarkdownDocument.codeBody(block.raw))
            case .table:
                if let table = MarkdownTable(markdown: block.raw) {
                    let rows = [table.header] + table.rows.indices.map { row in table.header.indices.map { table.display(row: row, column: $0) } }
                    pieces.append(rows.map { $0.map(plain).joined(separator: "\t") }.joined(separator: "\n"))
                } else {
                    pieces.append(block.raw)
                }
            case .rule:
                pieces.append("————")
            }
        }
        return pieces.joined(separator: "\n\n") + "\n"
    }

    /// Every table in the note as CSV, one after another with an empty line between.
    static func csv(_ markdown: String) -> String? {
        let tables = MarkdownDocument.blocks(of: markdown).compactMap { $0.kind == .table ? MarkdownTable(markdown: $0.raw)?.csv : nil }
        return tables.isEmpty ? nil : tables.joined(separator: "\n")
    }
}
