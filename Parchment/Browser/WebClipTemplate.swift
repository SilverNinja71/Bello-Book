import Foundation

// BelloBook's clipper speaks Obsidian Web Clipper's language: the same template files, the same
// {{variables}} and |filters, the same frontmatter, and the same obsidian:// hand-off. A template
// exported from the Web Clipper extension can be imported here and gives the same note.
//
// Written against obsidianmd/obsidian-clipper 1.8.5 and its template engine (knap 0.6.0).
// What is covered: every preset variable, meta/selector/schema variables, the `??` fallback,
// {% if %}, {% for %} and {% set %}, and the filters in `ClipFilters`. Filters this file doesn't
// know are skipped, as the extension does. Interpreter prompts ({{"…"}}) render as nothing.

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

    /// The CSS selectors this template asks the page for ({{selector:…}} and {{selectorHtml:…}}),
    /// in the form the page script takes them.
    var selectorRequests: [String] {
        let sources = [noteNameFormat, path, noteContentFormat, context] + properties.map(\.value)
        var requests: [String] = []
        for source in sources {
            guard let regex = try? NSRegularExpression(pattern: #"\{\{\s*(selectorHtml|selector):(.+?)(\||\?\?|\}\})"#) else { continue }
            let text = source as NSString
            for match in regex.matches(in: source, range: NSRange(location: 0, length: text.length)) {
                let kind = text.substring(with: match.range(at: 1))
                let css = text.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                let request = kind == "selectorHtml" ? css + "?html" : css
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
    var now = Date()
    var timeZone = TimeZone.current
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
        let name = ClipText.sanitizeFileName(engine.render(noteNameFormat))
        var written = properties.map { property -> Property in
            var result = property
            let value = engine.render(property.value)
            result.value = ClipFrontmatter.formatted(value, type: property.type, template: property.value, timeZone: context.timeZone)
            return result
        }
        if let notebook = context.notebookTitle, !notebook.isEmpty, !written.contains(where: { $0.name == "notebook" }) {
            written.append(Property(name: "notebook", value: ClipText.wikilink(to: notebook), type: "text"))
        }
        return RenderedClip(noteName: name,
                            path: engine.render(path).trimmingCharacters(in: .whitespaces),
                            frontmatter: ClipFrontmatter.generate(written),
                            content: engine.render(noteContentFormat),
                            behavior: behavior,
                            vault: vault)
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
            link += "&clipboard&content=" + encode("Obsidian couldn't read the clipboard. In Settings → Apps → Obsidian, set Paste from Other Apps to Allow, then clip again.")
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
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'()")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

// MARK: - Frontmatter

enum ClipFrontmatter {

    /// A date or datetime property is put in Obsidian's own format unless the template already
    /// chose one with `|date:`.
    static func formatted(_ value: String, type: String, template: String, timeZone: TimeZone) -> String {
        guard type == "date" || type == "datetime", !template.contains("|date:"),
              let date = ClipDate.parse(value, timeZone: timeZone) else { return value }
        return ClipDate.format(date, pattern: type == "date" ? "YYYY-MM-DD" : "YYYY-MM-DDTHH:mm:ssZ", timeZone: timeZone)
    }

    /// The YAML block, written exactly the way the extension writes it: text in double quotes,
    /// lists one item per line, numbers, checkboxes and dates bare, empty values left blank.
    static func generate(_ properties: [WebClipTemplate.Property]) -> String {
        guard !properties.isEmpty else { return "" }
        var out = "---\n"
        for property in properties {
            out += key(property.name) + ":"
            switch property.type {
            case "multitext":
                let items = listItems(property.value)
                out += "\n"
                for item in items { out += "  - \"\(escapeQuotes(item))\"\n" }
            case "number":
                let digits = property.value.replacingOccurrences(of: "[^0-9.\\-]", with: "", options: .regularExpression)
                if let number = Double(digits) { out += " \(ClipText.number(number))\n" } else { out += "\n" }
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

    /// A list value: a JSON array, or text split at commas that aren't inside a [[wikilink]].
    private static func listItems(_ value: String) -> [String] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [String]
        if trimmed.hasPrefix("[\""), trimmed.hasSuffix("\"]"), let parsed = ClipText.array(trimmed) {
            items = parsed
        } else {
            items = []
            var current = ""
            var depth = 0
            let characters = Array(value)
            var index = 0
            while index < characters.count {
                let character = characters[index]
                if character == "[", index + 1 < characters.count, characters[index + 1] == "[" { depth += 1 }
                if character == "]", index + 1 < characters.count, characters[index + 1] == "]", depth > 0 { depth -= 1 }
                if character == ",", depth == 0 {
                    items.append(current)
                    current = ""
                } else {
                    current.append(character)
                }
                index += 1
            }
            items.append(current)
        }
        return items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func escapeQuotes(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "\\\"")
    }
}

// MARK: - Small text helpers shared by the engine and the filters

enum ClipText {

    /// The extension's rule for note names (its "other systems" branch, which is the strictest
    /// one that doesn't depend on being Windows): characters Obsidian or the file system can't
    /// take are dropped, not replaced.
    static func sanitizeFileName(_ name: String) -> String {
        var result = name.replacingOccurrences(of: #"[#|\^\[\]]"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"[<>:"/\\|?*\x00-\x1F]"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"^\.+"#, with: "", options: .regularExpression)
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
    /// example.co.uk.
    static func domain(of url: String) -> String {
        guard let host = URL(string: url)?.host?.lowercased() else { return "" }
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count > 2 else { return host }
        let lastTwo = parts.suffix(2).joined(separator: ".")
        let take = lastTwo.range(of: #"^(co|com|org|net|edu|gov|mil)\.[a-z]{2}$"#, options: .regularExpression) != nil ? 3 : 2
        return parts.suffix(take).joined(separator: ".")
    }

    /// A JSON array of strings, as filters pass lists to each other.
    static func array(_ json: String) -> [String]? {
        guard let data = json.data(using: .utf8),
              let values = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        return values.map(string)
    }

    static func json(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text.replacingOccurrences(of: "\\/", with: "/")
    }

    /// Any JSON value as the text a template would show for it.
    static func string(_ value: Any) -> String {
        switch value {
        case let text as String: return text
        case let number as NSNumber:
            // JSON's true and false arrive as numbers stored as a C char (or a C bool).
            let storage = String(cString: number.objCType)
            if storage == "c" || storage == "B" { return number.boolValue ? "true" : "false" }
            return ClipText.number(number.doubleValue)
        case is NSNull: return ""
        default: return json(value)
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
}

// MARK: - Dates (Day.js format tokens, as the extension uses)

enum ClipDate {

    private static let tokens = ["YYYY", "YY", "MMMM", "MMM", "MM", "M", "DD", "D", "dddd", "ddd", "HH", "H", "hh", "h",
                                 "mm", "m", "ss", "s", "SSS", "ZZ", "Z", "A", "a", "X", "x"]

    /// Formats a date with Day.js tokens: YYYY-MM-DD, HH:mm, MMMM D, [literal text]…
    static func format(_ date: Date, pattern: String, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond, .weekday], from: date)
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let year = parts.year ?? 0, month = parts.month ?? 1, day = parts.day ?? 1
        let hour = parts.hour ?? 0, minute = parts.minute ?? 0, second = parts.second ?? 0
        let offset = timeZone.secondsFromGMT(for: date)
        let offsetText = { (separator: String) -> String in
            let total = abs(offset) / 60
            return (offset < 0 ? "-" : "+") + String(format: "%02d", total / 60) + separator + String(format: "%02d", total % 60)
        }
        func two(_ value: Int) -> String { String(format: "%02d", value) }

        var out = ""
        let characters = Array(pattern)
        var index = 0
        while index < characters.count {
            if characters[index] == "[", let close = characters[index...].firstIndex(of: "]") {
                out += String(characters[(index + 1)..<close])
                index = close + 1
                continue
            }
            let rest = String(characters[index...])
            guard let token = tokens.first(where: { rest.hasPrefix($0) }) else {
                out.append(characters[index])
                index += 1
                continue
            }
            switch token {
            case "YYYY": out += String(format: "%04d", year)
            case "YY": out += two(year % 100)
            case "MMMM": out += months[month - 1]
            case "MMM": out += String(months[month - 1].prefix(3))
            case "MM": out += two(month)
            case "M": out += String(month)
            case "DD": out += two(day)
            case "D": out += String(day)
            case "dddd": out += days[(parts.weekday ?? 1) - 1]
            case "ddd": out += String(days[(parts.weekday ?? 1) - 1].prefix(3))
            case "HH": out += two(hour)
            case "H": out += String(hour)
            case "hh": out += two(hour % 12 == 0 ? 12 : hour % 12)
            case "h": out += String(hour % 12 == 0 ? 12 : hour % 12)
            case "mm": out += two(minute)
            case "m": out += String(minute)
            case "ss": out += two(second)
            case "s": out += String(second)
            case "SSS": out += String(format: "%03d", (parts.nanosecond ?? 0) / 1_000_000)
            case "ZZ": out += offsetText("")
            case "Z": out += offsetText(":")
            case "A": out += hour < 12 ? "AM" : "PM"
            case "a": out += hour < 12 ? "am" : "pm"
            case "X": out += String(Int(date.timeIntervalSince1970))
            case "x": out += String(Int(date.timeIntervalSince1970 * 1000))
            default: break
            }
            index += token.count
        }
        return out
    }

    /// Reads the kinds of dates pages give: ISO 8601 with or without a time or zone, and the
    /// common written forms. A date with no zone is taken as local time.
    static func parse(_ text: String, timeZone: TimeZone = .current) -> Date? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            iso.formatOptions = options
            if let date = iso.date(from: value) { return date }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        for pattern in ["yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm",
                        "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy/MM/dd", "yyyyMMdd",
                        "MMMM d, yyyy", "MMM d, yyyy", "d MMMM yyyy", "d MMM yyyy", "MM/dd/yyyy",
                        "EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz"] {
            formatter.dateFormat = pattern
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}

// MARK: - schema.org data

/// The page's JSON-LD, for {{schema:…}} variables and schema: triggers.
struct ClipSchema {
    let items: [[String: Any]]

    init(json: String) {
        let parsed = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] ?? []
        items = parsed.compactMap { $0 as? [String: Any] }
    }

    private func items(ofType type: String?) -> [[String: Any]] {
        guard let type else { return items }
        return items.filter { item in
            if let one = item["@type"] as? String { return one == type }
            return (item["@type"] as? [Any])?.contains { ($0 as? String) == type } ?? false
        }
    }

    /// "@Recipe:name", "@Article:author.name", "author[*].name", "image[0]".
    func value(_ spec: String) -> String {
        var type: String?
        var path = spec.trimmingCharacters(in: .whitespaces)
        if path.hasPrefix("@") {
            let pieces = path.dropFirst().split(separator: ":", maxSplits: 1).map(String.init)
            type = pieces.first
            path = pieces.count > 1 ? pieces[1] : ""
        }
        for item in items(ofType: type) {
            if let found = resolve(path, in: item) { return ClipText.string(found) }
        }
        return ""
    }

    private func resolve(_ path: String, in root: Any) -> Any? {
        guard !path.isEmpty else { return root }
        var current: Any = root
        // "author[*].name" → author, [*], name
        let steps = path.replacingOccurrences(of: "[", with: ".[").split(separator: ".").map(String.init)
        for (position, step) in steps.enumerated() {
            if step == "[*]" {
                guard let list = current as? [Any] else { return nil }
                let rest = steps[(position + 1)...].joined(separator: ".").replacingOccurrences(of: ".[", with: "[")
                return list.compactMap { resolve(rest, in: $0) }
            }
            if step.hasPrefix("["), step.hasSuffix("]"), let index = Int(step.dropFirst().dropLast()) {
                guard let list = current as? [Any], list.indices.contains(index) else { return nil }
                current = list[index]
            } else if let object = current as? [String: Any], let next = object[step] {
                current = next
            } else if let list = current as? [Any], let first = list.first as? [String: Any], let next = first[step] {
                current = next // "author.name" where author is a list: take the first
            } else {
                return nil
            }
        }
        return current
    }

    /// "schema:@Recipe", "schema:@Recipe.name", "schema:@Recipe.name=Cookie".
    func matches(trigger: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: #"schema:(@\w+)?(?:\.(.+?))?(?:=(.+))?$"#),
              let match = regex.firstMatch(in: trigger, range: NSRange(trigger.startIndex..., in: trigger)) else { return false }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: trigger).map { String(trigger[$0]) }
        }
        let type = group(1).map { String($0.dropFirst()) }
        let key = group(2)
        let expected = group(3)
        guard type != nil || key != nil else { return false }
        for item in items(ofType: type) {
            guard let key else { return true }
            guard let actual = resolve(key, in: item) else { continue }
            guard let expected else { return true }
            if let list = actual as? [Any] {
                if list.contains(where: { ClipText.string($0) == expected }) { return true }
            } else if ClipText.string(actual) == expected {
                return true
            }
        }
        return false
    }
}

// MARK: - The template engine

/// Renders one template string: {{variables|with|filters}}, `??` fallbacks, {# comments #},
/// and {% if %} / {% for %} / {% set %}.
struct ClipEngine {
    let context: ClipContext
    private let presets: [String: String]
    private let schema: ClipSchema

    init(context: ClipContext) {
        self.context = context
        schema = ClipSchema(json: context.page.schema)
        let page = context.page
        let stamp = ClipDate.format(context.now, pattern: "YYYY-MM-DDTHH:mm:ssZ", timeZone: context.timeZone)
        // The address without a "scroll to text" fragment, as the extension reports it.
        let url = page.url.replacingOccurrences(of: #"#:~:text=[^&]+(&|$)"#, with: "", options: .regularExpression)
        let iso = ISO8601DateFormatter()
        let highlights = context.highlights.map { ["text": $0.text, "timestamp": iso.string(from: $0.created)] }
        presets = [
            "title": page.title,
            "url": url,
            "content": page.selection.isEmpty ? page.content : page.selection,
            "contentHtml": page.selectionHtml.isEmpty ? page.contentHtml : page.selectionHtml,
            "fullHtml": page.contentHtml,
            "selection": page.selection,
            "selectionHtml": page.selectionHtml,
            "date": stamp,
            "time": stamp,
            "author": page.author,
            "description": page.description,
            "domain": ClipText.domain(of: url),
            "favicon": page.favicon,
            "image": page.image,
            "language": page.language,
            "published": page.published.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "",
            "site": page.site,
            "words": String(page.words),
            "noteName": ClipText.sanitizeFileName(page.title),
            "highlights": highlights.isEmpty ? "" : ClipText.json(highlights),
            // The Interpreter (AI) isn't part of BelloBook's clipper.
            "model": "", "modelId": "", "modelProvider": "",
        ]
    }

    func render(_ template: String) -> String {
        var scope: [String: String] = [:]
        return render(Self.parse(template), scope: &scope)
    }

    // MARK: Parsing

    private indirect enum Node {
        case text(String)
        case output(String)
        case set(name: String, expression: String)
        case branch([(condition: String?, body: [Node])])
        case loop(variable: String, expression: String, body: [Node])
    }

    private enum Token {
        case text(String)
        case output(String)
        case tag(String)
    }

    private static func tokenize(_ template: String) -> [Token] {
        var tokens: [Token] = []
        let characters = Array(template)
        var index = 0
        var text = ""
        func closing(_ end: [Character], from start: Int) -> Int? {
            var quote: Character?
            var position = start
            while position < characters.count - 1 {
                let character = characters[position]
                if let open = quote {
                    if character == "\\" { position += 1 } else if character == open { quote = nil }
                } else if character == "\"" || character == "'" {
                    quote = character
                } else if character == end[0], characters[position + 1] == end[1] {
                    return position
                }
                position += 1
            }
            return nil
        }
        while index < characters.count {
            if characters[index] == "{", index + 1 < characters.count {
                let next = characters[index + 1]
                let end: [Character]? = next == "{" ? ["}", "}"] : next == "%" ? ["%", "}"] : next == "#" ? ["#", "}"] : nil
                if let end, let close = closing(end, from: index + 2) {
                    if !text.isEmpty { tokens.append(.text(text)); text = "" }
                    let inner = String(characters[(index + 2)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if next == "{" { tokens.append(.output(inner)) } else if next == "%" { tokens.append(.tag(inner)) }
                    index = close + 2
                    continue
                }
            }
            text.append(characters[index])
            index += 1
        }
        if !text.isEmpty { tokens.append(.text(text)) }
        return tokens
    }

    private static func parse(_ template: String) -> [Node] {
        var tokens = tokenize(template)[...]
        return parseNodes(&tokens, until: [])
    }

    /// Reads nodes up to (not including) a tag whose first word is in `until`.
    private static func parseNodes(_ tokens: inout ArraySlice<Token>, until: Set<String>) -> [Node] {
        var nodes: [Node] = []
        while let token = tokens.first {
            switch token {
            case .text(let value):
                tokens.removeFirst()
                nodes.append(.text(value))
            case .output(let expression):
                tokens.removeFirst()
                nodes.append(.output(expression))
            case .tag(let tag):
                let word = tag.split(separator: " ").first.map(String.init) ?? ""
                if until.contains(word) { return nodes }
                tokens.removeFirst()
                let rest = String(tag.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
                switch word {
                case "set":
                    let pieces = rest.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    if pieces.count == 2 { nodes.append(.set(name: pieces[0], expression: pieces[1])) }
                case "if":
                    var branches: [(condition: String?, body: [Node])] = []
                    var condition: String? = rest
                    while true {
                        let body = parseNodes(&tokens, until: ["elseif", "elif", "else", "endif"])
                        branches.append((condition, body))
                        guard case .tag(let closing)? = tokens.first else { break }
                        tokens.removeFirst()
                        let closingWord = closing.split(separator: " ").first.map(String.init) ?? ""
                        if closingWord == "endif" { break }
                        condition = closingWord == "else" ? nil
                            : String(closing.dropFirst(closingWord.count)).trimmingCharacters(in: .whitespaces)
                    }
                    nodes.append(.branch(branches))
                case "for":
                    // for item in expression
                    let pieces = rest.components(separatedBy: " in ")
                    let body = parseNodes(&tokens, until: ["endfor"])
                    if case .tag? = tokens.first { tokens.removeFirst() }
                    if pieces.count >= 2 {
                        nodes.append(.loop(variable: pieces[0].trimmingCharacters(in: .whitespaces),
                                           expression: pieces[1...].joined(separator: " in ").trimmingCharacters(in: .whitespaces), body: body))
                    }
                default:
                    break // a tag this engine doesn't know: left out
                }
            }
        }
        return nodes
    }

    // MARK: Evaluating

    private func render(_ nodes: [Node], scope: inout [String: String]) -> String {
        var out = ""
        for node in nodes {
            switch node {
            case .text(let value):
                out += value
            case .output(let expression):
                out += evaluate(expression, scope: scope)
            case .set(let name, let expression):
                scope[name] = evaluate(expression, scope: scope)
            case .branch(let branches):
                for branch in branches {
                    if let condition = branch.condition, !isTrue(condition, scope: scope) { continue }
                    out += render(branch.body, scope: &scope)
                    break
                }
            case .loop(let variable, let expression, let body):
                let value = evaluate(expression, scope: scope)
                let items = ((try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [Any]) ?? (value.isEmpty ? [] : [value])
                for (position, item) in items.enumerated() {
                    var inner = scope
                    inner[variable] = ClipText.string(item)
                    inner["loop.index"] = String(position + 1)
                    inner["loop.index0"] = String(position)
                    inner["loop.first"] = position == 0 ? "true" : ""
                    inner["loop.last"] = position == items.count - 1 ? "true" : ""
                    inner["loop.length"] = String(items.count)
                    out += render(body, scope: &inner)
                }
            }
        }
        return out
    }

    /// `a == "b"`, `a != b`, `not a`, `a and b`, `a or b`, or just `a` (true when it isn't empty).
    private func isTrue(_ condition: String, scope: [String: String]) -> Bool {
        let text = condition.trimmingCharacters(in: .whitespaces)
        if let range = text.range(of: " or ") {
            return isTrue(String(text[..<range.lowerBound]), scope: scope) || isTrue(String(text[range.upperBound...]), scope: scope)
        }
        if let range = text.range(of: " and ") {
            return isTrue(String(text[..<range.lowerBound]), scope: scope) && isTrue(String(text[range.upperBound...]), scope: scope)
        }
        if text.hasPrefix("not ") { return !isTrue(String(text.dropFirst(4)), scope: scope) }
        for (symbol, wantsEqual) in [("!=", false), ("==", true)] {
            if let range = text.range(of: symbol) {
                let left = evaluate(String(text[..<range.lowerBound]), scope: scope, literals: true)
                let right = evaluate(String(text[range.upperBound...]), scope: scope, literals: true)
                return (left == right) == wantsEqual
            }
        }
        let value = evaluate(text, scope: scope)
        return !value.isEmpty && value != "false" && value != "0" && value != "[]" && value != "{}"
    }

    /// One {{…}}: alternatives separated by `??`, each a value followed by filters. The first
    /// alternative that isn't empty is the result.
    private func evaluate(_ expression: String, scope: [String: String], literals: Bool = false) -> String {
        let alternatives = ClipFilters.split(expression, at: "??")
        for (position, alternative) in alternatives.enumerated() {
            var parts = ClipFilters.split(alternative, at: "|")
            guard !parts.isEmpty else { continue }
            let primary = parts.removeFirst().trimmingCharacters(in: .whitespaces)
            // A quoted string is a literal as a fallback or in a comparison. On its own it is an
            // Interpreter prompt, which BelloBook has no model to answer.
            var value = lookup(primary, scope: scope, quotedIsLiteral: literals || position > 0)
            for filter in parts {
                value = ClipFilters.apply(filter.trimmingCharacters(in: .whitespaces), to: value, context: context)
            }
            if !value.isEmpty { return value }
        }
        return ""
    }

    private func lookup(_ name: String, scope: [String: String], quotedIsLiteral: Bool) -> String {
        if let quoted = ClipFilters.unquote(name) { return quotedIsLiteral ? quoted : "" }
        if quotedIsLiteral, Double(name) != nil { return name }
        if let value = scope[name] { return value }
        // item.property on a loop variable that holds an object
        if let dot = name.firstIndex(of: "."), let base = scope[String(name[..<dot])],
           let object = (try? JSONSerialization.jsonObject(with: Data(base.utf8))) as? [String: Any],
           let found = object[String(name[name.index(after: dot)...])] {
            return ClipText.string(found)
        }
        if let value = presets[name] { return value }
        if name.hasPrefix("meta:") {
            return context.page.meta[String(name.dropFirst(5))] ?? ""
        }
        if name.hasPrefix("selectorHtml:") {
            return joined(context.page.selectors[name.dropFirst("selectorHtml:".count).trimmingCharacters(in: .whitespaces) + "?html"])
        }
        if name.hasPrefix("selector:") {
            return joined(context.page.selectors[name.dropFirst("selector:".count).trimmingCharacters(in: .whitespaces)])
        }
        if name.hasPrefix("schema:") { return schema.value(String(name.dropFirst(7))) }
        return ""
    }

    /// One match is the text itself; several are a list.
    private func joined(_ matches: [String]?) -> String {
        guard let matches, !matches.isEmpty else { return "" }
        return matches.count == 1 ? matches[0] : ClipText.json(matches)
    }
}
