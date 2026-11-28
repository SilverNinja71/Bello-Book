import Foundation

/// The filters a clipping template can apply to a value: `{{title|lower|replace:" ":"-"}}`.
///
/// These follow Obsidian Web Clipper's filters (knap 0.6.0). Lists travel between filters as
/// JSON text, as they do there: `split` makes one, `join` reads one. A filter this file doesn't
/// know leaves the value as it is, which is what the extension does too.
enum ClipFilters {

    // MARK: - Reading filter expressions

    /// Splits at a separator that is outside quotes, brackets and braces.
    static func split(_ text: String, at separator: String) -> [String] {
        let characters = Array(text)
        let mark = Array(separator)
        var parts: [String] = []
        var current = ""
        var quote: Character?
        var depth = 0
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if let open = quote {
                current.append(character)
                if character == "\\", index + 1 < characters.count {
                    current.append(characters[index + 1])
                    index += 1
                } else if character == open {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
                current.append(character)
            } else if "([{".contains(character) {
                depth += 1
                current.append(character)
            } else if ")]}".contains(character) {
                depth = max(0, depth - 1)
                current.append(character)
            } else if depth == 0, index + mark.count <= characters.count, Array(characters[index..<(index + mark.count)]) == mark {
                parts.append(current)
                current = ""
                index += mark.count
                continue
            } else {
                current.append(character)
            }
            index += 1
        }
        parts.append(current)
        return parts
    }

    /// The text inside a quoted string, or nil if it isn't one.
    static func unquote(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, let first = trimmed.first, first == "\"" || first == "'", trimmed.last == first else { return nil }
        return String(trimmed.dropFirst().dropLast())
            .replacingOccurrences(of: "\\\(first)", with: String(first))
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\t", with: "\t")
    }

    /// A filter's arguments: `"a"`, `("a", "b")`, `1,4`, `numbered`. Pairs (`"old":"new"`) come
    /// back as two-element entries.
    private static func arguments(_ raw: String) -> [[String]] {
        var text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        if text.hasPrefix("("), text.hasSuffix(")") { text = String(text.dropFirst().dropLast()) }
        return split(text, at: ",").map { piece in
            split(piece, at: ":").map { unquote($0) ?? $0.trimmingCharacters(in: .whitespaces) }
        }
    }

    private static func list(_ value: String) -> [Any]? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("[") else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [Any]
    }

    /// Applies a formatting filter to a string, or to every item of a list.
    private static func each(_ value: String, _ transform: (String) -> String) -> String {
        guard let items = list(value) else { return transform(value) }
        return ClipText.json(items.map { transform(ClipText.string($0)) })
    }

    private static func words(_ text: String) -> [String] {
        text.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func capitalized(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst().lowercased()
    }

    // MARK: - Applying one filter

    static func apply(_ filter: String, to value: String, context: ClipContext) -> String {
        let pieces = filter.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let name = pieces[0].trimmingCharacters(in: .whitespaces)
        let args = arguments(pieces.count > 1 ? pieces[1] : "")
        let first = args.first?.first

        switch name {

        // Dates
        case "date":
            guard let date = ClipDate.parse(value, timeZone: context.timeZone) else { return value }
            return ClipDate.format(date, pattern: first ?? "YYYY-MM-DD", timeZone: context.timeZone)
        case "date_modify":
            guard let date = ClipDate.parse(value, timeZone: context.timeZone), let change = first,
                  let match = change.range(of: #"^\s*([+-])\s*(\d+)\s*(year|month|week|day|hour|minute|second)s?\s*$"#, options: .regularExpression)
            else { return value }
            let text = String(change[match]).trimmingCharacters(in: .whitespaces)
            let amount = (Int(text.filter(\.isNumber)) ?? 0) * (text.hasPrefix("-") ? -1 : 1)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = context.timeZone
            let units: [(String, Calendar.Component, Int)] = [("year", .year, 1), ("month", .month, 1), ("week", .day, 7), ("day", .day, 1),
                                                              ("hour", .hour, 1), ("minute", .minute, 1), ("second", .second, 1)]
            guard let unit = units.first(where: { text.contains($0.0) }),
                  let moved = calendar.date(byAdding: unit.1, value: amount * unit.2, to: date) else { return value }
            return ClipDate.format(moved, pattern: "YYYY-MM-DD", timeZone: context.timeZone)

        // Text
        case "lower": return each(value) { $0.lowercased() }
        case "upper": return each(value) { $0.uppercased() }
        case "trim": return each(value) { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "capitalize": return each(value, capitalized)
        case "title":
            return each(value) { $0.split(separator: " ", omittingEmptySubsequences: false).map { capitalized(String($0)) }.joined(separator: " ") }
        case "camel":
            return each(value) { text in
                let parts = words(text)
                return (parts.first?.lowercased() ?? "") + parts.dropFirst().map(capitalized).joined()
            }
        case "pascal": return each(value) { words($0).map(capitalized).joined() }
        case "kebab": return each(value) { words($0).map { $0.lowercased() }.joined(separator: "-") }
        case "snake": return each(value) { words($0).map { $0.lowercased() }.joined(separator: "_") }
        case "uncamel":
            return each(value) { $0.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression).lowercased() }
        case "replace":
            return each(value) { text in
                var result = text
                for pair in args where pair.count >= 2 {
                    let search = pair[0], replacement = pair[1]
                    if search.hasPrefix("/"), let end = search.lastIndex(of: "/"), end != search.startIndex {
                        let pattern = String(search[search.index(after: search.startIndex)..<end])
                        let flags = search[search.index(after: end)...]
                        var options: NSRegularExpression.Options = []
                        if flags.contains("i") { options.insert(.caseInsensitive) }
                        if flags.contains("m") { options.insert(.anchorsMatchLines) }
                        if flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
                        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { continue }
                        let range = NSRange(result.startIndex..., in: result)
                        let template = NSRegularExpression.escapedTemplate(for: replacement)
                        if flags.contains("g") {
                            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
                        } else if let match = regex.firstMatch(in: result, range: range) {
                            result = regex.stringByReplacingMatches(in: result, range: match.range, withTemplate: template)
                        }
                    } else {
                        result = result.replacingOccurrences(of: search, with: replacement)
                    }
                }
                return result
            }
        case "safe_name":
            return each(value) { text in
                switch first ?? "" {
                case "linux": return text.replacingOccurrences(of: #"[/\x00-\x1F]"#, with: "", options: .regularExpression)
                case "mac": return text.replacingOccurrences(of: #"[/:\x00-\x1F]"#, with: "", options: .regularExpression)
                default:
                    return text.replacingOccurrences(of: #"[<>:"/\\|?*\x00-\x1F]"#, with: "", options: .regularExpression)
                        .replacingOccurrences(of: #"[\s.]+$"#, with: "", options: .regularExpression)
                }
            }
        case "truncate":
            let limit = Int(first ?? "") ?? 100
            let ending = args.count > 1 ? (args[1].first ?? "...") : "..."
            return each(value) { $0.count > limit ? String($0.prefix(limit)) + ending : $0 }
        case "truncatewords":
            let limit = Int(first ?? "") ?? 15
            return each(value) { text in
                let all = text.split(separator: " ")
                return all.count > limit ? all.prefix(limit).joined(separator: " ") + "..." : text
            }
        case "encode_uri": return each(value, ObsidianURL.encode)
        case "decode_uri": return each(value) { $0.removingPercentEncoding ?? $0 }
        case "unescape":
            return each(value) { $0.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n") }
        case "strip_tags":
            return each(value) { $0.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression) }
        case "strip_md", "stripmd":
            return each(value) { text in
                var result = text
                for (pattern, template) in [(#"!\[([^\]]*)\]\([^)]*\)"#, "$1"), (#"\[([^\]]*)\]\([^)]*\)"#, "$1"), (#"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]"#, "$1"),
                                            (#"(?m)^\s{0,3}(#{1,6}|>|[-*+]|\d+\.)\s+"#, ""), (#"(\*\*|__|~~|==|`)"#, ""), (#"(?<!\w)[*_](?=\S)|(?<=\S)[*_](?!\w)"#, "")] {
                    result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
                }
                return result
            }
        case "escape_md":
            return each(value) { $0.replacingOccurrences(of: #"([\\`*_\[\]#>|~=])"#, with: "\\\\$1", options: .regularExpression) }

        // Markdown formatting
        case "wikilink":
            return each(value) { text in
                guard !text.isEmpty else { return "" }
                if let alias = first, !alias.isEmpty { return "[[\(text)|\(alias)]]" }
                return "[[\(text)]]"
            }
        case "link": return each(value) { $0.isEmpty ? "" : "[\(first ?? "link")](\($0))" }
        case "image": return each(value) { $0.isEmpty ? "" : "![\(first ?? "")](\($0))" }
        case "embed": return each(value) { $0.isEmpty ? "" : "![[\($0)]]" }
        case "bold": return each(value) { $0.isEmpty ? "" : "**\($0)**" }
        case "italic": return each(value) { $0.isEmpty ? "" : "*\($0)*" }
        case "strike": return each(value) { $0.isEmpty ? "" : "~~\($0)~~" }
        case "highlight": return each(value) { $0.isEmpty ? "" : "==\($0)==" }
        case "code": return each(value) { $0.isEmpty ? "" : "`\($0)`" }
        case "code_block": return value.isEmpty ? "" : "```\(first ?? "")\n\(value)\n```"
        case "comment": return value.isEmpty ? "" : "%%\(value)%%"
        case "math": return value.isEmpty ? "" : "$\(value)$"
        case "math_block": return value.isEmpty ? "" : "$$\n\(value)\n$$"
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let marks = String(repeating: "#", count: Int(name.dropFirst()) ?? 1)
            return each(value) { $0.isEmpty ? "" : "\(marks) \($0)" }
        case "hr":
            switch first ?? "" {
            case "before": return "---\n\n" + value
            case "both": return "---\n\n" + value + "\n\n---"
            default: return value + "\n\n---"
            }
        case "hard_break": return value.replacingOccurrences(of: "\n", with: "  \n")
        case "blockquote":
            guard !value.isEmpty else { return "" }
            return value.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")
        case "callout":
            guard !value.isEmpty else { return "" }
            let kind = first ?? "info"
            let title = args.count > 1 ? (args[1].first ?? "") : ""
            let foldArgument = args.count > 2 ? (args[2].first ?? "") : ""
            let fold = foldArgument == "true" ? "-" : foldArgument == "false" ? "+" : ""
            let head = "> [!\(kind)]\(fold)" + (title.isEmpty ? "" : " " + title)
            return head + "\n" + value.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")
        case "list":
            let items = list(value)?.map { ClipText.string($0) } ?? value.components(separatedBy: "\n").filter { !$0.isEmpty }
            let style = first ?? ""
            return items.enumerated().map { position, item in
                switch style {
                case "task": return "- [ ] \(item)"
                case "numbered": return "\(position + 1). \(item)"
                case "numbered-task": return "\(position + 1). [ ] \(item)"
                default: return "- \(item)"
                }
            }.joined(separator: "\n")

        // Lists
        case "split":
            let separator = first ?? ""
            let parts: [String]
            if separator.isEmpty {
                parts = value.map(String.init)
            } else if separator.count > 1, let regex = try? NSRegularExpression(pattern: separator) {
                // A separator of more than one character is a regular expression.
                let source = value as NSString
                var pieces: [String] = []
                var start = 0
                for match in regex.matches(in: value, range: NSRange(location: 0, length: source.length)) where match.range.length > 0 {
                    pieces.append(source.substring(with: NSRange(location: start, length: match.range.location - start)))
                    start = match.range.location + match.range.length
                }
                pieces.append(source.substring(from: start))
                parts = pieces
            } else {
                parts = value.components(separatedBy: separator)
            }
            return ClipText.json(parts)
        case "join":
            guard let items = list(value) else { return value }
            return items.map { ClipText.string($0) }.joined(separator: first ?? ",")
        case "first": return list(value).map { $0.first.map { ClipText.string($0) } ?? "" } ?? value
        case "last": return list(value).map { $0.last.map { ClipText.string($0) } ?? "" } ?? value
        case "nth":
            guard let items = list(value), let position = Int(first ?? ""), items.indices.contains(position - 1) else { return list(value) == nil ? value : "" }
            return ClipText.string(items[position - 1])
        case "reverse": return list(value).map { ClipText.json(Array($0.reversed())) } ?? String(value.reversed())
        case "compact": return list(value).map { ClipText.json($0.filter { !ClipText.string($0).isEmpty }) } ?? value
        case "unique":
            guard let items = list(value) else { return value }
            var seen: Set<String> = []
            return ClipText.json(items.filter { seen.insert(ClipText.string($0)).inserted })
        case "sort":
            guard let items = list(value) else { return value }
            let sorted = items.map { ClipText.string($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return ClipText.json(first == "desc" ? sorted.reversed() : sorted)
        case "length": return String(list(value)?.count ?? value.count)
        case "slice":
            let numbers = args.compactMap { Int($0.first ?? "") }
            func bounds(_ count: Int) -> Range<Int> {
                func at(_ position: Int) -> Int { min(count, max(0, position < 0 ? count + position : position)) }
                let start = at(numbers.first ?? 0)
                let end = numbers.count > 1 ? at(numbers[1]) : count
                return start..<max(start, end)
            }
            if let items = list(value) { return ClipText.json(Array(items[bounds(items.count)])) }
            let characters = Array(value)
            return String(characters[bounds(characters.count)])
        case "merge":
            guard var items = list(value) else { return value }
            items.append(contentsOf: args.compactMap { $0.first })
            return ClipText.json(items)
        case "map":
            // map:item => item.property   and   map:item => "prefix/${item}"
            guard let items = list(value), pieces.count > 1, let arrow = pieces[1].range(of: "=>") else { return value }
            let parameter = pieces[1][..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
            let body = pieces[1][arrow.upperBound...].trimmingCharacters(in: .whitespaces)
            return ClipText.json(items.map { item -> Any in
                if let text = unquote(body) ?? (body.hasPrefix("`") && body.hasSuffix("`") ? String(body.dropFirst().dropLast()) : nil) {
                    return fill(text, parameter: parameter, item: item)
                }
                if body == parameter { return item }
                if body.hasPrefix(parameter + "."), let object = item as? [String: Any] {
                    return object[String(body.dropFirst(parameter.count + 1))] ?? ""
                }
                return item
            })
        case "template":
            guard let items = list(value), let text = first else { return value }
            return ClipText.json(items.map { fill(text, parameter: "str", item: $0) })
        case "parse_json": return value

        // Numbers
        case "calc":
            guard let number = Double(value.trimmingCharacters(in: .whitespaces)), let operation = first?.trimmingCharacters(in: .whitespaces),
                  let symbol = ["**", "+", "-", "*", "/", "^"].first(where: { operation.hasPrefix($0) }),
                  let operand = Double(operation.dropFirst(symbol.count).trimmingCharacters(in: .whitespaces)) else { return value }
            switch symbol {
            case "+": return ClipText.number(number + operand)
            case "-": return ClipText.number(number - operand)
            case "*": return ClipText.number(number * operand)
            case "/": return operand == 0 ? value : ClipText.number(number / operand)
            default: return ClipText.number(pow(number, operand))
            }
        case "round":
            guard let number = Double(value.trimmingCharacters(in: .whitespaces)) else { return value }
            let scale = pow(10, Double(Int(first ?? "") ?? 0))
            return ClipText.number((number * scale).rounded() / scale)
        case "number_format":
            guard let number = Double(value.trimmingCharacters(in: .whitespaces)) else { return value }
            let decimals = Int(first ?? "") ?? 0
            let point = args.count > 1 ? (args[1].first ?? ".") : "."
            let thousands = args.count > 2 ? (args[2].first ?? ",") : ","
            let fixed = String(format: "%.\(max(0, decimals))f", abs(number)).split(separator: ".").map(String.init)
            var whole = ""
            for (position, digit) in fixed[0].reversed().enumerated() {
                if position > 0, position % 3 == 0 { whole = thousands + whole }
                whole = String(digit) + whole
            }
            return (number < 0 ? "-" : "") + whole + (fixed.count > 1 ? point + fixed[1] : "")
        case "sum":
            guard let items = list(value) else { return value }
            return ClipText.number(items.reduce(0) { total, item in
                if let key = first, let object = item as? [String: Any] { return total + (Double(ClipText.string(object[key] ?? 0)) ?? 0) }
                return total + (Double(ClipText.string(item)) ?? 0)
            })

        default:
            return value // a filter this clipper doesn't have: the value passes through
        }
    }

    /// Fills `${item}` / `${item.property}` (or `${str}`, `${property}`) in a template string.
    private static func fill(_ text: String, parameter: String, item: Any) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\$\{([^}]+)\}"#) else { return text }
        var result = text
        let source = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
            let key = source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            var replacement = ""
            if key == parameter || key == "str" {
                replacement = ClipText.string(item)
            } else if let object = item as? [String: Any] {
                let property = key.hasPrefix(parameter + ".") ? String(key.dropFirst(parameter.count + 1)) : key
                replacement = object[property].map { ClipText.string($0) } ?? ""
            }
            if let range = Range(match.range, in: result) { result.replaceSubrange(range, with: replacement) }
        }
        return result
    }
}
