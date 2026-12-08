import Foundation

// MARK: - Pictures

extension Vault {
    /// The kinds of picture a note can show. They sync with the notes.
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "bmp", "tiff", "tif"]
    /// Where pictures added in Pwedo are kept.
    static let attachmentsFolder = "Attachments"

    static func isImage(_ path: String) -> Bool {
        imageExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// Whether a file belongs to the vault at all: a note, or a picture a note can show.
    static func isVaultFile(_ path: String) -> Bool {
        isNote(path) || isImage(path)
    }

    /// The picture file a note means by `![[name.png]]` or `![](folder/name.png)`. Like a link
    /// to a note, it may give a folder or just a name; a file beside the note is preferred.
    static func resolveAttachment(_ target: String, from source: String, in files: [String]) -> String? {
        var wanted = (target.removingPercentEncoding ?? target).trimmingCharacters(in: .whitespaces)
        while wanted.hasPrefix("./") { wanted.removeFirst(2) }
        if wanted.hasPrefix("/") { wanted.removeFirst() }
        guard !wanted.isEmpty, !wanted.contains("..") else { return nil }
        let lower = wanted.lowercased()
        let beside = join(folder(of: source), wanted).lowercased()
        if let found = files.first(where: { $0.lowercased() == beside }) { return found }
        if let found = files.first(where: { $0.lowercased() == lower }) { return found }
        let matches = files.filter { path in
            let candidate = path.lowercased()
            return lower.contains("/") ? candidate.hasSuffix("/" + lower) : (candidate as NSString).lastPathComponent == lower
        }.sorted()
        return matches.first
    }
}

/// A paragraph cut into the text and the pictures in it, in order.
enum VaultEmbed {
    enum Piece: Equatable {
        case text(String)
        /// `target` is a file in the vault or a web address. `width` is Obsidian's `|300`.
        case image(target: String, alt: String, width: Int?)
    }

    private static let pattern = try! NSRegularExpression(
        pattern: #"!\[\[([^\]|\n]+?)(?:\|([^\]\n]*))?\]\]|!\[([^\]\n]*)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)"#)

    static func isWebAddress(_ target: String) -> Bool {
        let lower = target.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    static func pieces(of markdown: String) -> [Piece] {
        let whole = markdown as NSString
        var pieces: [Piece] = []
        var position = 0
        func addText(upTo end: Int) {
            let text = whole.substring(with: NSRange(location: position, length: end - position)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { pieces.append(.text(text)) }
        }
        for match in pattern.matches(in: markdown, range: NSRange(location: 0, length: whole.length)) {
            func group(_ number: Int) -> String? {
                let range = match.range(at: number)
                return range.location == NSNotFound ? nil : whole.substring(with: range)
            }
            let piece: Piece
            if let name = group(1) {
                // ![[Another note]] embeds a note, which stays as text. Only pictures are shown.
                let target = name.trimmingCharacters(in: .whitespaces)
                guard Vault.isImage(target) else { continue }
                let size = group(2)?.trimmingCharacters(in: .whitespaces) ?? ""
                let width = Int(size.prefix { $0.isNumber })
                piece = .image(target: target, alt: width == nil ? size : "", width: width)
            } else if let target = group(4) {
                guard isWebAddress(target) || Vault.isImage(target) else { continue }
                // "alt|300" is how Obsidian sizes a picture written the standard way.
                let alt = group(3) ?? ""
                let parts = alt.components(separatedBy: "|")
                let width = parts.count > 1 ? Int(parts[parts.count - 1].trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) : nil
                piece = .image(target: target, alt: width == nil ? alt : parts.dropLast().joined(separator: "|"), width: width)
            } else {
                continue
            }
            addText(upTo: match.range.location)
            pieces.append(piece)
            position = match.range.location + match.range.length
        }
        addText(upTo: whole.length)
        return pieces
    }

    static func hasImage(_ markdown: String) -> Bool {
        pieces(of: markdown).contains { if case .image = $0 { return true } else { return false } }
    }
}

// MARK: - The graph

/// The vault as a graph: every note a dot, every `[[link]]` a line.
struct VaultGraph: Equatable, Sendable {
    struct Node: Equatable, Identifiable, Sendable {
        /// The note's path, or "?name" for a note that is linked to but not written yet.
        var id: String
        var title: String
        var exists: Bool
        /// How many lines meet at this dot.
        var links = 0
    }

    struct Edge: Hashable, Sendable {
        var a: String
        var b: String
        init(_ first: String, _ second: String) {
            a = min(first, second)
            b = max(first, second)
        }
    }

    struct Point: Equatable, Sendable {
        var x: Double
        var y: Double
    }

    private(set) var nodes: [Node] = []
    private(set) var edges: [Edge] = []

    init() {}

    /// - Parameter includeUnwritten: also show notes that are linked to but don't exist yet.
    init(index: VaultIndex, includeUnwritten: Bool = true) {
        var found: [String: Node] = [:]
        var lines = Set<Edge>()
        for path in index.paths {
            found[path] = Node(id: path, title: Vault.title(of: path), exists: true)
        }
        for path in index.paths {
            for link in index.entries[path]?.links ?? [] {
                if let target = index.resolve(link, from: path) {
                    if target != path { lines.insert(Edge(path, target)) }
                } else if includeUnwritten {
                    let name = (link as NSString).lastPathComponent
                    let id = "?" + name.lowercased()
                    if found[id] == nil { found[id] = Node(id: id, title: name, exists: false) }
                    lines.insert(Edge(path, id))
                }
            }
        }
        for line in lines {
            found[line.a]?.links += 1
            found[line.b]?.links += 1
        }
        nodes = found.values.sorted { $0.id < $1.id }
        edges = lines.sorted { ($0.a, $0.b) < ($1.a, $1.b) }
    }

    func neighbors(of id: String) -> Set<String> {
        var result = Set<String>()
        for edge in edges {
            if edge.a == id { result.insert(edge.b) }
            if edge.b == id { result.insert(edge.a) }
        }
        return result
    }

    /// Only the notes within a few links of one note.
    func around(_ id: String, depth: Int = 1) -> VaultGraph {
        var kept: Set<String> = [id]
        var edgeOfReach: Set<String> = [id]
        for _ in 0..<max(depth, 0) {
            var next = Set<String>()
            for node in edgeOfReach { next.formUnion(neighbors(of: node)) }
            edgeOfReach = next.subtracting(kept)
            kept.formUnion(next)
        }
        var graph = VaultGraph()
        graph.nodes = nodes.filter { kept.contains($0.id) }
        graph.edges = edges.filter { kept.contains($0.a) && kept.contains($0.b) }
        return graph
    }

    /// Where each dot goes. Dots push each other apart, lines pull their two ends together,
    /// and everything leans gently toward the middle (0, 0). The same graph always gets the
    /// same picture.
    func layout(iterations: Int? = nil) -> [String: Point] {
        let count = nodes.count
        guard count > 0 else { return [:] }
        guard count > 1 else { return [nodes[0].id: Point(x: 0, y: 0)] }

        // A sunflower's spiral to begin with: spread out, and no two dots in one place.
        var xs = [Double](repeating: 0, count: count)
        var ys = [Double](repeating: 0, count: count)
        let spacing = 90.0
        for number in 0..<count {
            let radius = spacing * (Double(number) + 0.5).squareRoot()
            let angle = Double(number) * 2.399963229728653
            xs[number] = radius * cos(angle)
            ys[number] = radius * sin(angle)
        }
        let place = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1.id, $0) })
        let pairs = edges.compactMap { edge in place[edge.a].flatMap { a in place[edge.b].map { (a, $0) } } }

        // Big vaults get fewer rounds, so the work stays about the same.
        let rounds = iterations ?? max(40, min(300, 120_000 / (count * count / 50 + 1)))
        var heat = spacing * 1.5
        let cooling = pow(0.02, 1 / Double(rounds))
        for _ in 0..<rounds {
            var dx = [Double](repeating: 0, count: count)
            var dy = [Double](repeating: 0, count: count)
            for first in 0..<count {
                for second in (first + 1)..<count {
                    let x = xs[first] - xs[second], y = ys[first] - ys[second]
                    let distance = max((x * x + y * y).squareRoot(), 0.01)
                    let push = spacing * spacing / distance
                    dx[first] += x / distance * push
                    dy[first] += y / distance * push
                    dx[second] -= x / distance * push
                    dy[second] -= y / distance * push
                }
            }
            for (first, second) in pairs {
                let x = xs[first] - xs[second], y = ys[first] - ys[second]
                let distance = max((x * x + y * y).squareRoot(), 0.01)
                let pull = distance * distance / spacing
                dx[first] -= x / distance * pull
                dy[first] -= y / distance * pull
                dx[second] += x / distance * pull
                dy[second] += y / distance * pull
            }
            for number in 0..<count {
                dx[number] -= xs[number] * 0.06
                dy[number] -= ys[number] * 0.06
                let length = max((dx[number] * dx[number] + dy[number] * dy[number]).squareRoot(), 0.01)
                let step = min(length, heat)
                xs[number] += dx[number] / length * step
                ys[number] += dy[number] / length * step
            }
            heat *= cooling
        }
        return Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1.id, Point(x: xs[$0], y: ys[$0])) })
    }
}
