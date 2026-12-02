import Foundation

/// A Markdown table, as a grid you can work on like a small spreadsheet.
///
/// In the file it stays an ordinary Markdown table, so Obsidian and every other Markdown app
/// shows it as one. A cell that starts with `=` is a formula (`=SUM(B2:B5)`, `=B2*C2`): Pwedo
/// shows its answer, and other apps show the formula as written.
///
/// Cells are named as in a spreadsheet: columns A, B, C…, and rows from 1, where row 1 is the
/// header row.
struct MarkdownTable: Equatable {
    enum Alignment: Equatable { case none, left, center, right }

    var header: [String]
    var alignments: [Alignment]
    var rows: [[String]]

    var columnCount: Int { header.count }

    init(columns: Int = 3, rows: Int = 2) {
        header = (0..<max(columns, 1)).map { "Column \($0 + 1)" }
        alignments = Array(repeating: .none, count: header.count)
        self.rows = Array(repeating: Array(repeating: "", count: header.count), count: max(rows, 0))
    }

    // MARK: - Markdown

    static func isDelimiterRow(_ line: String) -> Bool {
        let cells = split(line)
        guard !cells.isEmpty, line.contains("-") else { return false }
        return cells.allSatisfy { cell in
            var body = Substring(cell)
            if body.hasPrefix(":") { body = body.dropFirst() }
            if body.hasSuffix(":") { body = body.dropLast() }
            return !body.isEmpty && body.allSatisfy { $0 == "-" }
        }
    }

    /// A row's cells. `\|` is a bar inside a cell, and so is the bar of a `[[link|name]]`.
    static func split(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var inLink = 0
        let characters = Array(line.trimmingCharacters(in: .whitespaces))
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "\\", index + 1 < characters.count, characters[index + 1] == "|" {
                current += "|"
                index += 2
                continue
            }
            if character == "[", index + 1 < characters.count, characters[index + 1] == "[" { inLink += 1 }
            if character == "]", index + 1 < characters.count, characters[index + 1] == "]", inLink > 0 { inLink -= 1 }
            if character == "|", inLink == 0 {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
            index += 1
        }
        cells.append(current)
        if characters.first == "|" { cells.removeFirst() }
        if characters.last == "|", !cells.isEmpty { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    init?(markdown: String) {
        let lines = markdown.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2, Self.isDelimiterRow(lines[1]) else { return nil }
        header = Self.split(lines[0])
        guard !header.isEmpty else { return nil }
        let marks = Self.split(lines[1])
        alignments = header.indices.map { column in
            guard column < marks.count else { return .none }
            switch (marks[column].hasPrefix(":"), marks[column].hasSuffix(":")) {
            case (true, true): return .center
            case (true, false): return .left
            case (false, true): return .right
            case (false, false): return .none
            }
        }
        let width = header.count
        rows = lines.dropFirst(2).map { line in
            let cells = Self.split(line)
            return (0..<width).map { $0 < cells.count ? cells[$0] : "" }
        }
    }

    /// The table as Markdown, its columns lined up so it also reads well as plain text.
    var markdown: String {
        func escaped(_ cell: String) -> String {
            // A bar inside a [[link|name]] must be written \| in a table, as Obsidian wants it.
            cell.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "|", with: "\\|")
        }
        let head = header.map(escaped)
        let body = rows.map { $0.map(escaped) }
        let widths = head.indices.map { column in
            max(3, head[column].count, body.map { column < $0.count ? $0[column].count : 0 }.max() ?? 0)
        }
        func line(_ cells: [String]) -> String {
            "| " + cells.indices.map { column in
                cells[column] + String(repeating: " ", count: max(0, widths[column] - cells[column].count))
            }.joined(separator: " | ") + " |"
        }
        let rule = "| " + widths.indices.map { column -> String in
            let dashes = String(repeating: "-", count: max(1, widths[column] - 2))
            switch alignments[column] {
            case .none: return dashes + "--"
            case .left: return ":" + dashes + "-"
            case .center: return ":" + dashes + ":"
            case .right: return "-" + dashes + ":"
            }
        }.joined(separator: " | ") + " |"
        return ([line(head), rule] + body.map(line)).joined(separator: "\n")
    }

    // MARK: - Changing its shape

    mutating func addRow(at index: Int? = nil) {
        rows.insert(Array(repeating: "", count: columnCount), at: min(index ?? rows.count, rows.count))
    }

    mutating func removeRow(_ index: Int) {
        if rows.indices.contains(index) { rows.remove(at: index) }
    }

    mutating func addColumn(at index: Int? = nil) {
        let place = min(index ?? columnCount, columnCount)
        header.insert("Column \(columnCount + 1)", at: place)
        alignments.insert(.none, at: place)
        for row in rows.indices { rows[row].insert("", at: place) }
    }

    mutating func removeColumn(_ index: Int) {
        guard columnCount > 1, header.indices.contains(index) else { return }
        header.remove(at: index)
        alignments.remove(at: index)
        for row in rows.indices { rows[row].remove(at: index) }
    }

    /// Sorts the rows by one column: numbers as numbers, everything else as words.
    mutating func sort(byColumn column: Int, ascending: Bool) {
        guard header.indices.contains(column) else { return }
        let keyed = rows.indices.map { (row: rows[$0], text: display(row: $0, column: column)) }
        rows = keyed.sorted { first, second in
            let ordered: Bool
            if let a = Self.number(first.text), let b = Self.number(second.text) {
                ordered = a < b
            } else {
                ordered = first.text.localizedCaseInsensitiveCompare(second.text) == .orderedAscending
            }
            return ascending ? ordered : !ordered && first.text != second.text
        }.map(\.row)
    }

    // MARK: - Spreadsheet names

    /// "A", "B", … "Z", "AA".
    static func columnName(_ index: Int) -> String {
        var name = ""
        var number = index
        repeat {
            name = String(UnicodeScalar(UInt8(65 + number % 26))) + name
            number = number / 26 - 1
        } while number >= 0
        return name
    }

    /// What a cell holds, by its spreadsheet row (1 is the header).
    private func cell(sheetRow: Int, column: Int) -> String? {
        guard header.indices.contains(column) else { return nil }
        if sheetRow == 1 { return header[column] }
        let row = sheetRow - 2
        return rows.indices.contains(row) ? rows[row][column] : nil
    }

    // MARK: - Formulas

    /// What a body cell shows: its text, or its formula's answer.
    func display(row: Int, column: Int) -> String {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return "" }
        let text = rows[row][column]
        guard text.hasPrefix("=") else { return text }
        var visiting: Set<String> = ["\(row + 2):\(column)"]
        guard let value = evaluate(String(text.dropFirst()), visiting: &visiting) else { return "#ERR" }
        return Self.format(value)
    }

    static func number(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        var scale = 1.0
        if cleaned.hasSuffix("%") { cleaned.removeLast(); scale = 0.01 }
        for symbol in ["$", "€", "£", "¥"] where cleaned.hasPrefix(symbol) { cleaned.removeFirst() }
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isNumber || ".-+eE".contains($0) }) else { return nil }
        return Double(cleaned).map { $0 * scale }
    }

    static func format(_ value: Double) -> String {
        guard value.isFinite else { return "#ERR" }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }

    /// The number a cell stands for: a formula's answer, a number, or nothing.
    private func value(sheetRow: Int, column: Int, visiting: inout Set<String>) -> Double? {
        guard let text = cell(sheetRow: sheetRow, column: column) else { return nil }
        guard text.hasPrefix("=") else { return Self.number(text) }
        let key = "\(sheetRow):\(column)"
        guard visiting.insert(key).inserted else { return nil } // a formula that leads back to itself
        defer { visiting.remove(key) }
        return evaluate(String(text.dropFirst()), visiting: &visiting)
    }

    private func evaluate(_ formula: String, visiting: inout Set<String>) -> Double? {
        var parser = FormulaParser(text: Array(formula.uppercased().filter { !$0.isWhitespace }))
        guard let value = parser.expression(in: self, visiting: &visiting), parser.atEnd else { return nil }
        return value
    }

    /// Reads `B2*(C2+1)`, `SUM(B2:B9)`, `AVERAGE(A2,A4)`…
    private struct FormulaParser {
        let text: [Character]
        var position = 0

        var atEnd: Bool { position == text.count }
        private var next: Character? { position < text.count ? text[position] : nil }

        mutating func expression(in table: MarkdownTable, visiting: inout Set<String>) -> Double? {
            guard var value = term(in: table, visiting: &visiting) else { return nil }
            while let sign = next, sign == "+" || sign == "-" {
                position += 1
                guard let other = term(in: table, visiting: &visiting) else { return nil }
                value = sign == "+" ? value + other : value - other
            }
            return value
        }

        private mutating func term(in table: MarkdownTable, visiting: inout Set<String>) -> Double? {
            guard var value = factor(in: table, visiting: &visiting) else { return nil }
            while let sign = next, sign == "*" || sign == "/" {
                position += 1
                guard let other = factor(in: table, visiting: &visiting) else { return nil }
                if sign == "/" && other == 0 { return nil }
                value = sign == "*" ? value * other : value / other
            }
            return value
        }

        private mutating func factor(in table: MarkdownTable, visiting: inout Set<String>) -> Double? {
            guard let character = next else { return nil }
            if character == "-" {
                position += 1
                return factor(in: table, visiting: &visiting).map { -$0 }
            }
            if character == "(" {
                position += 1
                guard let value = expression(in: table, visiting: &visiting), next == ")" else { return nil }
                position += 1
                return value
            }
            if character.isNumber || character == "." {
                let start = position
                while let digit = next, digit.isNumber || digit == "." { position += 1; _ = digit }
                return Double(String(text[start..<position]))
            }
            guard character.isLetter else { return nil }
            let start = position
            while let letter = next, letter.isLetter { position += 1; _ = letter }
            let word = String(text[start..<position])
            if next == "(" {
                position += 1
                var values: [Double] = []
                while true {
                    guard let found = argument(in: table, visiting: &visiting) else { return nil }
                    values += found
                    if next == "," { position += 1; continue }
                    break
                }
                guard next == ")" else { return nil }
                position += 1
                switch word {
                case "SUM": return values.reduce(0, +)
                case "AVERAGE", "AVG": return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
                case "MIN": return values.min()
                case "MAX": return values.max()
                case "COUNT": return Double(values.count)
                default: return nil
                }
            }
            // A cell: letters, then its row.
            guard let cell = reference(column: word) else { return nil }
            return table.value(sheetRow: cell.row, column: cell.column, visiting: &visiting)
        }

        /// One thing inside a function's brackets: a range (every number in it) or a value.
        private mutating func argument(in table: MarkdownTable, visiting: inout Set<String>) -> [Double]? {
            let start = position
            if let first = bareReference(), next == ":" {
                position += 1
                guard let last = bareReference() else { return nil }
                var values: [Double] = []
                for row in min(first.row, last.row)...max(first.row, last.row) {
                    for column in min(first.column, last.column)...max(first.column, last.column) {
                        if let value = table.value(sheetRow: row, column: column, visiting: &visiting) { values.append(value) }
                    }
                }
                return values
            }
            position = start
            return expression(in: table, visiting: &visiting).map { [$0] }
        }

        private mutating func bareReference() -> (row: Int, column: Int)? {
            let start = position
            while let letter = next, letter.isLetter { position += 1; _ = letter }
            let word = String(text[start..<position])
            guard !word.isEmpty, let cell = reference(column: word) else {
                position = start
                return nil
            }
            return cell
        }

        /// Reads the row number that follows a column's letters.
        private mutating func reference(column letters: String) -> (row: Int, column: Int)? {
            let start = position
            while let digit = next, digit.isNumber { position += 1; _ = digit }
            guard position > start, let row = Int(String(text[start..<position])), row >= 1, letters.count <= 2 else { return nil }
            var column = 0
            for letter in letters.unicodeScalars { column = column * 26 + Int(letter.value) - 64 }
            return (row, column - 1)
        }
    }

    // MARK: - CSV

    /// The table for a spreadsheet app. Formulas are sent as their answers.
    var csv: String {
        func quoted(_ cell: String) -> String {
            cell.contains(where: { ",\"\n".contains($0) }) ? "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : cell
        }
        let body = rows.indices.map { row in header.indices.map { quoted(display(row: row, column: $0)) }.joined(separator: ",") }
        return ([header.map(quoted).joined(separator: ",")] + body).joined(separator: "\n") + "\n"
    }

    init?(csv: String) {
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var quoted = false
        let characters = Array(csv.replacingOccurrences(of: "\r\n", with: "\n"))
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if quoted {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" { field.append("\""); index += 1 } else { quoted = false }
                } else {
                    field.append(character)
                }
            } else if character == "\"" {
                quoted = true
            } else if character == "," {
                record.append(field)
                field = ""
            } else if character == "\n" {
                record.append(field)
                records.append(record)
                record = []
                field = ""
            } else {
                field.append(character)
            }
            index += 1
        }
        if !field.isEmpty || !record.isEmpty {
            record.append(field)
            records.append(record)
        }
        guard let first = records.first, !first.isEmpty else { return nil }
        let width = records.map(\.count).max() ?? first.count
        func padded(_ cells: [String]) -> [String] { cells + Array(repeating: "", count: width - cells.count) }
        header = padded(first).enumerated().map { $1.isEmpty ? "Column \($0 + 1)" : $1 }
        alignments = Array(repeating: .none, count: width)
        rows = records.dropFirst().map(padded)
    }
}
