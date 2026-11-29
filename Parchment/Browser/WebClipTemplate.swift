import Foundation

// BelloBook's clipper speaks Obsidian Web Clipper's language: the same template files, the same
// {{variables}} and |filters, the same frontmatter, and the same obsidian:// hand-off. A template
// exported from the Web Clipper extension can be imported here and gives the same note.
//
// Written against obsidianmd/obsidian-clipper 1.8.5. The templates themselves are rendered by
// that extension's own template engine, knap, which the app carries with it (see
// `ClipScriptEngine`). This file is everything around the engine: the template files, the
// page's variables, the note's properties and name, triggers, and the link that hands a note
// to Obsidian. Interpreter prompts ({{"…"}}) render as nothing: there is no AI model here.

// MARK: - Template

struct WebClipTemplate: Codable, Identifiable, Equatable {

    enum Behavior: String, Codable, CaseIterable, Identifiable {
        case create
        case appendSpecific = "append-specific"
        case prependSpecific = "prepend-specific"
        case appendDaily = "append-daily"
        case prependDaily = "prepend-daily"
        case overwrite

        var id: String { rawValue }

        var title: String {
            switch self {
            case .create: return "Create new note"
            case .appendSpecific: return "Add to an existing note, at the bottom"
            case .prependSpecific: return "Add to an existing note, at the top"
            case .appendDaily: return "Add to daily note, at the bottom"
            case .prependDaily: return "Add to daily note, at the top"
            case .overwrite: return "Overwrite note"
            }
        }

        var isDaily: Bool { self == .appendDaily || self == .prependDaily }
    }

    struct Property: Codable, Identifiable, Equatable {
        var id = UUID()
        var name: String
        var value: String
        /// text, multitext, number, checkbox, date or datetime.
        var type = "text"

        static let types = ["text", "multitext", "number", "checkbox", "date", "datetime"]

        init(name: String, value: String, type: String = "text") {
            self.name = name
            self.value = value
            self.type = type
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            value = (try? c.decodeIfPresent(String.self, forKey: .value)) ?? ""
            type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? "text"
        }
    }

    var id = UUID()
    var name: String
    var behavior: Behavior = .create
    var noteNameFormat = "{{title}}"
    var path = "Clippings"
    var noteContentFormat = "{{content}}"
    var properties: [Property] = []
    /// URL prefixes, /regular expressions/ or schema:@Type rules that pick this template for a page.
    var triggers: [String] = []
    var context = ""
    /// The vault this template saves to. Empty uses the browser's setting.
    var vault = ""

    init(name: String) {
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Untitled"
        behavior = (try? c.decodeIfPresent(Behavior.self, forKey: .behavior)) ?? .create
        noteNameFormat = (try? c.decodeIfPresent(String.self, forKey: .noteNameFormat)) ?? "{{title}}"
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? ""
        noteContentFormat = (try? c.decodeIfPresent(String.self, forKey: .noteContentFormat)) ?? "{{content}}"
        properties = (try? c.decodeIfPresent([Property].self, forKey: .properties)) ?? []
        triggers = (try? c.decodeIfPresent([String].self, forKey: .triggers)) ?? []
        context = (try? c.decodeIfPresent(String.self, forKey: .context)) ?? ""
        vault = (try? c.decodeIfPresent(String.self, forKey: .vault)) ?? ""
    }

    /// Obsidian Web Clipper's own default template, so a first clip looks the same as one made
    /// with the extension.
    static var standard: WebClipTemplate {
        var template = WebClipTemplate(name: "Default")
        template.properties = [
            Property(name: "title", value: "{{title}}", type: "text"),
            Property(name: "source", value: "{{url}}", type: "text"),
            Property(name: "author", value: "{{author|split:\", \"|wikilink|join}}", type: "multitext"),
            Property(name: "published", value: "{{published}}", type: "date"),
            Property(name: "created", value: "{{date}}", type: "date"),
            Property(name: "description", value: "{{description}}", type: "text"),
            Property(name: "tags", value: "clippings", type: "multitext"),
        ]
        return template
    }

    // MARK: Import and export (the extension's "-clipper.json" files)

    enum ImportError: LocalizedError {
        case notJSON
        case missing(String)

        var errorDescription: String? {
            switch self {
            case .notJSON: return "This isn't a Web Clipper template file."
            case .missing(let field): return "This template file has no \"\(field)\"."
            }
        }
    }

    /// Reads a template exported from Obsidian Web Clipper (Settings → Templates → Export).
    static func importing(json data: Data) throws -> WebClipTemplate {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw ImportError.notJSON }
        for field in ["name", "behavior", "properties", "noteContentFormat"] where object[field] == nil {
            throw ImportError.missing(field)
        }
        var template = WebClipTemplate(name: (object["name"] as? String) ?? "Imported")
        template.behavior = Behavior(rawValue: (object["behavior"] as? String) ?? "") ?? .create
        template.noteContentFormat = (object["noteContentFormat"] as? String) ?? "{{content}}"
        if !template.behavior.isDaily {
            guard let nameFormat = object["noteNameFormat"] as? String else { throw ImportError.missing("noteNameFormat") }
            guard let path = object["path"] as? String else { throw ImportError.missing("path") }
            template.noteNameFormat = nameFormat
            template.path = path
        }
        template.triggers = (object["triggers"] as? [String]) ?? []
        template.context = (object["context"] as? String) ?? ""
        template.vault = (object["vault"] as? String) ?? ""
        template.properties = ((object["properties"] as? [[String: Any]]) ?? []).compactMap { entry in
            guard let name = entry["name"] as? String, let value = entry["value"] as? String else { return nil }
            let type = (entry["type"] as? String).flatMap { Property.types.contains($0) ? $0 : nil } ?? "text"
            // The extension stores values with quotes and line breaks escaped.
            let unescaped = value.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n")
            return Property(name: name, value: unescaped, type: type)
        }
        return template
    }

    /// The same file the extension would export: same keys, same order, tab-indented.
    func exportedJSON() -> String {
        func quoted(_ text: String) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: [text]),
                  let array = String(data: data, encoding: .utf8) else { return "\"\"" }
            return String(array.dropFirst().dropLast()).replacingOccurrences(of: "\\/", with: "/")
        }
        var lines = ["{", "\t\"schemaVersion\": \"0.1.0\",", "\t\"name\": \(quoted(name)),", "\t\"behavior\": \(quoted(behavior.rawValue)),",
                     "\t\"noteContentFormat\": \(quoted(noteContentFormat)),"]
        if properties.isEmpty {
            lines.append("\t\"properties\": [],")
        } else {
            lines.append("\t\"properties\": [")
            for (index, property) in properties.enumerated() {
                let escaped = property.value.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
                lines += ["\t\t{", "\t\t\t\"name\": \(quoted(property.name)),", "\t\t\t\"value\": \(quoted(escaped)),",
                          "\t\t\t\"type\": \(quoted(property.type))", index == properties.count - 1 ? "\t\t}" : "\t\t},"]
            }
            lines.append("\t],")
        }
        var tail: [String] = []
        if !behavior.isDaily {
            tail.append("\t\"noteNameFormat\": \(quoted(noteNameFormat))")
            tail.append("\t\"path\": \(quoted(path))")
        }
        if !context.isEmpty { tail.append("\t\"context\": \(quoted(context))") }
        let triggerList = triggers.isEmpty ? "[]" : "[\n" + triggers.map { "\t\t" + quoted($0) }.joined(separator: ",\n") + "\n\t]"
        lines.append("\t\"triggers\": \(triggerList)" + (tail.isEmpty ? "" : ","))
        lines.append(tail.joined(separator: ",\n"))
        lines.append("}")
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The file name the extension gives an exported template.
    var exportFileName: String {
        ClipText.sanitizeFileName(name).replacingOccurrences(of: "\\s+", with: "-", options: .regularExpression).lowercased() + "-clipper.json"
    }

    // MARK: Choosing a template for a page

    /// The template for a page: the one its triggers pick, or else the first in the list.
    static func matching(url: String, schemaJSON: String, in templates: [WebClipTemplate]) -> WebClipTemplate? {
        triggered(url: url, schemaJSON: schemaJSON, in: templates) ?? templates.first
    }

    /// The template whose triggers match the page, if any does: the longest matching address
    /// prefix first, then regular expressions, then schema rules.
    static func triggered(url: String, schemaJSON: String, in templates: [WebClipTemplate]) -> WebClipTemplate? {
        var bestPrefix: (template: WebClipTemplate, length: Int)?
        for template in templates {
            for trigger in template.triggers.map({ $0.trimmingCharacters(in: .whitespaces) }) where !trigger.isEmpty {
                let isRegex = trigger.hasPrefix("/") && trigger.hasSuffix("/") && trigger.count > 2
                if !trigger.hasPrefix("schema:"), !isRegex, url.hasPrefix(trigger), trigger.count > (bestPrefix?.length ?? 0) {
                    bestPrefix = (template, trigger.count)
                }
            }
        }
        if let bestPrefix { return bestPrefix.template }

        for template in templates {
            for trigger in template.triggers where trigger.hasPrefix("/") && trigger.hasSuffix("/") && trigger.count > 2 {
                let pattern = String(trigger.dropFirst().dropLast())
                if url.range(of: pattern, options: .regularExpression) != nil { return template }
            }
        }
        let schema = ClipSchema(json: schemaJSON)
        for template in templates {
            for trigger in template.triggers where trigger.hasPrefix("schema:") {
                if schema.matches(trigger: trigger) { return template }
            }
        }
        return nil
    }

    /// The page elements this template asks for, as the template names them: "selector:h1",
    /// "selectorHtml:article", "selector:a.more?href". The page script reads them the same way
    /// the extension does.
    var selectorRequests: [String] {
        let sources = [noteNameFormat, path, noteContentFormat, context] + properties.map(\.value)
        if let names = ClipScriptEngine.shared?.ask("selectors", ClipEngine.SelectorsRequest(templates: sources), expecting: [String].self) {
            return names
        }
        // Without the engine: the ones written plainly as {{selector:…}}.
        var requests: [String] = []
        guard let regex = try? NSRegularExpression(pattern: #"\{\{\s*((?:selectorHtml|selector):.+?)\s*(?:\||\?\?|\}\})"#) else { return [] }
        for source in sources {
            let text = source as NSString
            for match in regex.matches(in: source, range: NSRange(location: 0, length: text.length)) {
                let request = text.substring(with: match.range(at: 1))
                if !requests.contains(request) { requests.append(request) }
            }
        }
        return requests
    }
}

// MARK: - Rendering a clip

/// Everything a template can draw on for one clip.
struct ClipContext {
    var page: ClippedPage
    var highlights: [BrowserHighlight] = []
    /// When the page was clipped. Times are written in the iPad's own time zone.
    var now = Date()
    /// The notebook open beside the browser, linked from the note when that setting is on.
    var notebookTitle: String?
}

/// A finished note, ready to be sent somewhere.
struct RenderedClip: Equatable {
    var noteName: String
    var path: String
    var frontmatter: String
    var content: String
    var behavior: WebClipTemplate.Behavior
    var vault: String
    /// What the template engine had to say about the template: a missing `}}`, a filter given
    /// something it can't use. The note is still made from whatever could be worked out.
    var problems: [String] = []

    /// The file's text: frontmatter straight followed by the body, as the extension writes it.
    var fullContent: String { frontmatter + content }

    /// "Clippings/Note name" (no extension), the form Obsidian's `file` parameter takes.
    var vaultPath: String {
        let folder = path.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return folder.isEmpty ? noteName : folder + "/" + noteName
    }
}

extension WebClipTemplate {

    func render(_ context: ClipContext) -> RenderedClip {
        let engine = ClipEngine(context: context)
        let rendered = engine.render([noteNameFormat, path, noteContentFormat] + properties.map(\.value))
        var written = zip(properties, rendered.outputs.dropFirst(3)).map { property, value -> Property in
            var result = property
            result.value = ClipFrontmatter.formatted(value, type: property.type, template: property.value)
            return result
        }
        if let notebook = context.notebookTitle, !notebook.isEmpty, !written.contains(where: { $0.name == "notebook" }) {
            written.append(Property(name: "notebook", value: ClipText.wikilink(to: notebook), type: "text"))
        }
        return RenderedClip(noteName: ClipText.sanitizeFileName(rendered.outputs[0]),
                            path: rendered.outputs[1].trimmingCharacters(in: .whitespaces),
                            frontmatter: ClipFrontmatter.generate(written),
                            content: rendered.outputs[2],
                            behavior: behavior,
                            vault: vault,
                            problems: rendered.problems)
    }
}

extension RenderedClip {

    /// The note's text once this clip has been added to a note that already exists: at the
    /// bottom, at the top (below the note's own frontmatter), or in its place.
    func combined(withExisting existing: String) -> String {
        switch behavior {
        case .create, .overwrite:
            return fullContent
        case .appendSpecific, .appendDaily:
            let kept = existing.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            return kept.isEmpty ? content + "\n" : kept + "\n\n" + content + "\n"
        case .prependSpecific, .prependDaily:
            // The existing note keeps its frontmatter where it is; the clip goes right below it.
            if existing.hasPrefix("---\n"),
               let close = existing.range(of: "\n---\n", range: existing.index(existing.startIndex, offsetBy: 3)..<existing.endIndex) {
                let rest = existing[close.upperBound...].replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression)
                return String(existing[..<close.upperBound]) + content + "\n\n" + rest
            }
            return content + "\n\n" + existing
        }
    }
}

/// What a clip looks like when it is typed onto the notebook page beside the browser: a quote
/// with its source, short enough to sit among handwritten notes.
enum ClipCard {
    static let longestQuote = 1200

    static func text(for page: ClippedPage, highlights: [BrowserHighlight]) -> String {
        var quote = page.selection.trimmingCharacters(in: .whitespacesAndNewlines)
        if quote.isEmpty { quote = highlights.map(\.text).joined(separator: "\n\n") }
        if quote.isEmpty { quote = page.description.trimmingCharacters(in: .whitespacesAndNewlines) }
        if quote.count > longestQuote { quote = String(quote.prefix(longestQuote)).trimmingCharacters(in: .whitespaces) + "…" }

        let title = page.title.isEmpty ? AddressResolver.displayText(for: page.url) : page.title
        var lines = ["> [!quote] " + title.replacingOccurrences(of: "\n", with: " ")]
        if !quote.isEmpty {
            lines += quote.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }
            lines.append(">")
        }
        let source = [page.site, page.url].filter { !$0.isEmpty }.joined(separator: " · ")
        lines.append("> " + source)
        return lines.joined(separator: "\n")
    }
}

// MARK: - Sending to Obsidian

enum ObsidianURL {

    /// The link Obsidian Web Clipper opens to hand a note to Obsidian. By default the note is on
    /// the clipboard and the link only says so (`&clipboard`); with `inline` the note travels in
    /// the link itself, which works without clipboard access but only for short notes.
    static func saving(_ clip: RenderedClip, vault: String, silent: Bool = false, inline: Bool = false) -> URL? {
        var link: String
        if clip.behavior.isDaily {
            link = "obsidian://daily?"
        } else {
            link = "obsidian://new?file=" + encode(clip.vaultPath)
        }
        switch clip.behavior {
        case .appendSpecific, .appendDaily: link += "&append=true"
        case .prependSpecific, .prependDaily: link += "&prepend=true"
        case .overwrite: link += "&overwrite=true"
        case .create: break
        }
        let target = clip.vault.isEmpty ? vault : clip.vault
        if !target.isEmpty { link += "&vault=" + encode(target) }
        if silent { link += "&silent=true" }
        if inline {
            link += "&content=" + encode(clip.fullContent)
        } else {
            // Shown in the note if Obsidian is kept from reading the clipboard.
            #if targetEnvironment(macCatalyst)
            let help = "Obsidian couldn't read the clipboard. Allow it to paste when macOS asks, then clip again."
            #else
            let help = "Obsidian couldn't read the clipboard. In Settings → Apps → Obsidian, set Paste from Other Apps to Allow, then clip again."
            #endif
            link += "&clipboard&content=" + encode(help)
        }
        return URL(string: link)
    }

    /// Opens a note that is already in the vault.
    static func opening(file: String, vault: String) -> URL? {
        var link = "obsidian://open?file=" + encode(file)
        if !vault.isEmpty { link += "&vault=" + encode(vault) }
        return URL(string: link)
    }

    /// JavaScript's `encodeURIComponent`: everything is escaped except letters, digits and -_.!~*'().
    static func encode(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

// MARK: - Frontmatter

/// The note's properties, written the way the extension writes them (its `formatPropertyValue`
/// and `generateFrontmatter`).
enum ClipFrontmatter {

    /// A rendered value made to fit its property's type: a number is reduced to its digits, a
    /// checkbox to true or false, and a date is put in Obsidian's own format unless the
    /// template already chose one with `|date:`.
    static func formatted(_ value: String, type: String, template: String) -> String {
        switch type {
        case "number":
            let digits = value.replacingOccurrences(of: "[^0-9.\\-]", with: "", options: .regularExpression)
            guard !digits.isEmpty else { return value }
            return ClipText.leadingNumber(digits).map(ClipText.number) ?? ""
        case "checkbox":
            return value.lowercased() == "true" || value == "1" ? "true" : "false"
        case "date", "datetime":
            guard !template.contains("|date:"),
                  let answer = ClipScriptEngine.shared?.ask("formatDate", ClipEngine.DateRequest(value: value, type: type), expecting: ClipEngine.DateAnswer.self)
            else { return value }
            return answer.value
        default:
            return value
        }
    }

    /// The YAML block: text in double quotes, lists one item per line, numbers, checkboxes and
    /// dates bare, empty values left blank.
    static func generate(_ properties: [WebClipTemplate.Property]) -> String {
        guard !properties.isEmpty else { return "" }
        var out = "---\n"
        for property in properties {
            out += key(property.name) + ":"
            switch property.type {
            case "multitext":
                out += "\n"
                for item in listItems(property.value) { out += "  - \"\(escapeQuotes(item))\"\n" }
            case "number":
                let digits = property.value.replacingOccurrences(of: "[^0-9.\\-]", with: "", options: .regularExpression)
                if let number = ClipText.leadingNumber(digits) { out += " \(ClipText.number(number))\n" } else { out += "\n" }
            case "checkbox":
                out += " \(property.value == "true")\n"
            case "date", "datetime":
                out += property.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\n" : " \(property.value)\n"
            default:
                out += property.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\n" : " \"\(escapeQuotes(property.value))\"\n"
            }
        }
        return out + "---\n"
    }

    private static func key(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let needsQuotes = trimmed.range(of: #"[:\s\{\}\[\],&*#?|<>=!%@\\\-]"#, options: .regularExpression) != nil
            || trimmed.range(of: #"^\d"#, options: .regularExpression) != nil
            || trimmed.range(of: #"^(true|false|null|yes|no|on|off)$"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard needsQuotes else { return name }
        return name.contains("\"") ? "'" + name.replacingOccurrences(of: "'", with: "''") + "'" : "\"" + name + "\""
    }

    /// A list value: a JSON array of strings, or text split at commas that aren't inside a [[wikilink]].
    private static func listItems(_ value: String) -> [String] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [String]
        if trimmed.hasPrefix("[\""), trimmed.hasSuffix("\"]") {
            if let parsed = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [Any] {
                items = parsed.map(ClipText.string)
            } else {
                items = value.components(separatedBy: ",")
            }
        } else if let comma = try? NSRegularExpression(pattern: #",(?![^\[]*\]\])"#) {
            let text = value as NSString
            items = []
            var from = 0
            for match in comma.matches(in: value, range: NSRange(location: 0, length: text.length)) {
                items.append(text.substring(with: NSRange(location: from, length: match.range.location - from)))
                from = match.range.location + match.range.length
            }
            items.append(text.substring(from: from))
        } else {
            items = [value]
        }
        return items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func escapeQuotes(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "\\\"")
    }
}

// MARK: - Small text helpers

enum ClipText {

    /// The extension's rule for note names. It has one rule per kind of computer; this is the
    /// strictest one, so a note made on the iPad can be opened wherever the vault syncs to:
    /// characters Obsidian or a file system can't take are dropped, not replaced.
    static func sanitizeFileName(_ name: String) -> String {
        var result = name.replacingOccurrences(of: #"[#|\^\[\]]"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"[<>:"/\\|?*\x00-\x1F]"#, with: "", options: .regularExpression)
        if result.hasPrefix(".") { result = "_" + result.dropFirst() }
        result = String(result.trimmingCharacters(in: .whitespacesAndNewlines).prefix(245))
        return result.isEmpty ? "Untitled" : result
    }

    /// A link to a note by its title. Characters a note name can't hold are dropped from the
    /// target, and the original title is kept as the link's text when that changes it.
    static func wikilink(to title: String) -> String {
        let target = sanitizeFileName(title)
        return target == title ? "[[\(title)]]" : "[[\(target)|\(title.replacingOccurrences(of: "|", with: "-"))]]"
    }

    /// The site's registrable name: the last two parts of the host, or three for hosts such as
    /// example.co.uk. A numeric address or "localhost" is given whole.
    static func domain(of url: String) -> String {
        guard let host = URL(string: url)?.host?.lowercased() else { return "" }
        if host == "localhost" || host.range(of: #"^(\d{1,3}\.){3}\d{1,3}$"#, options: .regularExpression) != nil { return host }
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count > 2 else { return host }
        let lastTwo = parts.suffix(2).joined(separator: ".")
        let take = lastTwo.range(of: #"^(co|com|org|net|edu|gov|mil)\.[a-z]{2}$"#, options: .regularExpression) != nil ? 3 : 2
        return parts.suffix(take).joined(separator: ".")
    }

    /// Any JSON value as text.
    static func string(_ value: Any) -> String {
        switch value {
        case let text as String: return text
        case let number as NSNumber:
            // JSON's true and false arrive as numbers stored as a C char (or a C bool).
            let storage = String(cString: number.objCType)
            if storage == "c" || storage == "B" { return number.boolValue ? "true" : "false" }
            return ClipText.number(number.doubleValue)
        case is NSNull: return ""
        default:
            guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// 3 for 3.0, 2.5 for 2.5.
    static func number(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        var text = String(format: "%.10f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// The number text starts with, read the way JavaScript's `parseFloat` reads it: "12.50" is
    /// 12.5, "3.4.5" is 3.4, and "-" or "." is no number at all.
    static func leadingNumber(_ text: String) -> Double? {
        guard let range = text.range(of: #"^-?(\d+\.?\d*|\.\d+)"#, options: .regularExpression) else { return nil }
        return Double(text[range].hasSuffix(".") ? String(text[range].dropLast()) : String(text[range]))
    }

    /// "2026-11-28T14:05:09-08:00": the moment a page was clipped, as {{date}} and {{time}} give it.
    static func stamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return formatter.string(from: date)
    }
}

// MARK: - schema.org data

/// The page's JSON-LD, for `schema:` triggers. ({{schema:…}} variables are worked out by the
/// template engine.)
struct ClipSchema {
    let items: [[String: Any]]

    init(json: String) {
        let parsed = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] ?? []
        items = parsed.flatMap { ($0 as? [Any]) ?? [$0] }.compactMap { $0 as? [String: Any] }
    }

    /// "schema:@Recipe", "schema:@Recipe.name", "schema:@Recipe.name=Cookie", as the extension
    /// reads them: the type must be one of the item's types, and a value must match exactly.
    func matches(trigger: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: #"^schema:(@\w+)?(?:\.(.+?))?(?:=(.+))?$"#),
              let match = regex.firstMatch(in: trigger, range: NSRange(trigger.startIndex..., in: trigger)) else { return false }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: trigger).map { String(trigger[$0]) }
        }
        let type = group(1).map { String($0.dropFirst()) }
        let key = group(2)
        let expected = group(3)
        guard type != nil || key != nil else { return false }

        for item in items {
            if let type {
                let types = (item["@type"] as? [Any]) ?? [item["@type"] as Any]
                guard types.contains(where: { ($0 as? String) == type }) else { continue }
            }
            guard let key else { return true }
            var value: Any? = item
            for step in key.components(separatedBy: ".") {
                value = (value as? [String: Any])?[step]
            }
            if let expected {
                if let list = value as? [Any] {
                    if list.contains(where: { ($0 as? String) == expected }) { return true }
                } else if (value as? String) == expected {
                    return true
                }
            } else if value != nil {
                return true
            }
        }
        return false
    }
}

// MARK: - The template engine

/// Renders a template's texts for one page: {{variables|with|filters}}, `??` fallbacks,
/// {# comments #} and {% if %} / {% for %} / {% set %}.
///
/// The rendering itself is done by Obsidian Web Clipper's own template engine (see
/// `ClipScriptEngine`), so a template behaves here as it does in the extension. This type's
/// part is to say what the page's variables are.
struct ClipEngine {
    let context: ClipContext
    /// The variables a template can name, as the extension defines them.
    let variables: [String: String]

    struct RenderRequest: Encodable {
        var templates: [String]
        var variables: [String: String]
        var url: String
        /// What each {{selector:…}} the template uses matched in the page.
        var selectors: [String: [String]]
        /// The page's schema.org data, as JSON text.
        var schema: String
        /// HTML the page has already turned into Markdown, for the `markdown` filter.
        var markdown: [String: String]
    }

    struct RenderAnswer: Decodable {
        var outputs: [String]
        var problems: [[String]]
    }

    struct SelectorsRequest: Encodable {
        var templates: [String]
    }

    struct DateRequest: Encodable {
        var value: String
        var type: String
    }

    struct DateAnswer: Decodable {
        var value: String
    }

    init(context: ClipContext) {
        self.context = context
        let page = context.page
        let stamp = ClipText.stamp(context.now)
        // The address without a "scroll to text" fragment, as the extension reports it.
        let url = page.url.replacingOccurrences(of: #"#:~:text=[^&]+(&|$)"#, with: "", options: .regularExpression)
        let iso = ISO8601DateFormatter()
        struct Highlight: Encodable {
            var text: String
            var timestamp: String
        }
        let highlights = context.highlights.map { Highlight(text: $0.text, timestamp: iso.string(from: $0.created)) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var variables = [
            "title": trimmed(page.title),
            "url": trimmed(url),
            "content": trimmed(page.selection.isEmpty ? page.content : page.selection),
            "contentHtml": trimmed(page.selectionHtml.isEmpty ? page.contentHtml : page.selectionHtml),
            "fullHtml": trimmed(page.contentHtml),
            "selection": trimmed(page.selection),
            "selectionHtml": trimmed(page.selectionHtml),
            "date": stamp,
            "time": stamp,
            "author": trimmed(page.author),
            "description": trimmed(page.description),
            "domain": ClipText.domain(of: url),
            "favicon": page.favicon,
            "image": page.image,
            "language": trimmed(page.language),
            "published": page.published.split(separator: ",").first.map { trimmed(String($0)) } ?? "",
            "site": trimmed(page.site),
            "words": String(page.words),
            "noteName": trimmed(ClipText.sanitizeFileName(page.title)),
            "highlights": highlights.isEmpty ? "" : ((try? encoder.encode(highlights)).map { String(decoding: $0, as: UTF8.self) } ?? ""),
        ]
        // <meta name="description"> is {{meta:name:description}}.
        for (key, value) in page.meta { variables["meta:" + key] = value }
        self.variables = variables
    }

    /// Several templates rendered for the same page: a note's name, folder, body and properties.
    func render(_ templates: [String]) -> (outputs: [String], problems: [String]) {
        let page = context.page
        var markdown = page.markdown
        for (html, text) in [(page.contentHtml, page.content), (page.selectionHtml, page.selection)] where !html.isEmpty {
            markdown[html.trimmingCharacters(in: .whitespacesAndNewlines)] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let request = RenderRequest(templates: templates, variables: variables, url: variables["url"] ?? "",
                                    selectors: page.selectors, schema: page.schema, markdown: markdown)
        if let answer = ClipScriptEngine.shared?.ask("render", request, expecting: RenderAnswer.self), answer.outputs.count == templates.count {
            var problems: [String] = []
            for problem in answer.problems.joined() where !problems.contains(problem) { problems.append(problem) }
            return (answer.outputs, problems)
        }
        return (templates.map(plain), ["The template engine couldn't be started, so filters and {% … %} logic were left out."])
    }

    func render(_ template: String) -> String {
        render([template]).outputs[0]
    }

    /// The fallback when the engine can't run: each {{variable}} is filled in as it is, and
    /// anything more than that is left out.
    private func plain(_ template: String) -> String {
        let stripped = template.replacingOccurrences(of: #"\{#[\s\S]*?#\}|\{%[\s\S]*?%\}"#, with: "", options: .regularExpression)
        guard let regex = try? NSRegularExpression(pattern: #"\{\{\s*([^|}\s]+)[^}]*\}\}"#) else { return stripped }
        let text = stripped as NSString
        var out = ""
        var from = 0
        for match in regex.matches(in: stripped, range: NSRange(location: 0, length: text.length)) {
            out += text.substring(with: NSRange(location: from, length: match.range.location - from))
            out += variables[text.substring(with: match.range(at: 1))] ?? ""
            from = match.range.location + match.range.length
        }
        return out + text.substring(from: from)
    }
}
