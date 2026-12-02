import Foundation

// Tests for Pwedo, BelloBook's vault: cutting Markdown into blocks, tables and their formulas,
// links and search, export, and the rules of sync. None of it needs UIKit:
//
//   swiftc -parse-as-library -o /tmp/vault_test Tools/test_vault.swift Parchment/Vault/VaultMarkdown.swift \
//     Parchment/Vault/VaultTable.swift Parchment/Vault/VaultModels.swift Parchment/Vault/VaultSyncPlan.swift \
//     Parchment/Vault/VaultExport.swift && /tmp/vault_test

var failures = 0
var checks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("✗ line \(line): \(message())")
    }
}

func equal<T: Equatable>(_ actual: T, _ expected: T, _ what: String = "", line: UInt = #line) {
    check(actual == expected, "\(what.isEmpty ? "" : what + ": ")expected \(expected), got \(actual)", line: line)
}

@main
struct VaultTests {
    static let note = """
    ---
    title: "Tides"
    tags:
      - science
      - sea
    ---
    # Tides

    The Moon **pulls** on the sea. See [[Moon]] and [[Notes/Sun|the Sun]].
    Second line of the paragraph. #ocean #science/physics

    ## Kinds
    - Spring tide
      - highest
    - [ ] Neap tide
    - [x] Done item

    1. first
    2. second

    > A plain quote
    > on two lines

    > [!tip]- Remember
    > Twice a day.

    ```swift
    let x = 1 // #notatag [[notalink]]
    ```

    | Item | Price | Qty | Total |
    | :--- | ----: | :-: | ----- |
    | Tea  | 2.50  | 4   | =B2*C2 |
    | Cake | 3     | 2   | =B3*C3 |
    | Sum  |       | =SUM(C2:C3) | =SUM(D2:D3) |

    ---
    The end.
    """

    static func main() {
        blocks()
        tables()
        index()
        export()
        syncPlan()
        print(failures == 0 ? "✓ Vault: all \(checks) checks pass." : "✗ Vault: \(failures) of \(checks) checks failed.")
        exit(failures == 0 ? 0 : 1)
    }

    static func blocks() {
        let all = MarkdownDocument.blocks(of: note)
        equal(MarkdownDocument.text(of: all), note, "a note comes back exactly as it was")
        let kinds = all.filter { $0.kind != .blank }.map(\.kind)
        equal(kinds, [.frontmatter, .heading(level: 1), .paragraph, .heading(level: 2), .list, .list, .quote,
                      .callout(kind: "tip", title: "Remember"), .code(language: "swift"), .table, .rule, .paragraph], "kinds of block")
        for text in ["", "\n", "one line", "a\n\n\n\nb\n", "---\nnot closed", "| a | b |\nno table", "```\nunclosed code", "#nospace\n####### seven",
                     "text\n- list right after\n> quote\n# heading\n| a |\n| - |\n| 1 |", "windows\r\nline\r\n\r\nends"] {
            equal(MarkdownDocument.text(of: MarkdownDocument.blocks(of: text)), text, "round trip of \(text.debugDescription)")
        }
        equal(MarkdownDocument.blocks(of: "#nospace").first?.kind, .paragraph, "a # needs a space to be a heading")
        equal(MarkdownDocument.blocks(of: "text\n- item").map(\.kind), [.paragraph, .list], "a list ends a paragraph")
        equal(MarkdownDocument.blocks(of: "***\n___\n- - -").map(\.kind), [.rule, .rule, .rule])
        equal(MarkdownDocument.blocks(of: "---\na: 1\n---\nbody").map(\.kind), [.frontmatter, .paragraph])
        equal(MarkdownDocument.blocks(of: "text\n---\nmore").map(\.kind), [.paragraph, .rule, .paragraph], "--- lower down is a rule")

        let frontmatter = all.first { $0.kind == .frontmatter }!
        let properties = MarkdownDocument.properties(frontmatter.raw)
        equal(properties.map(\.name), ["title", "tags"])
        equal(properties.map(\.value), ["Tides", "science, sea"])

        let list = all.first { $0.kind == .list }!
        let items = MarkdownDocument.listItems(list.raw)
        equal(items.map(\.text), ["Spring tide", "highest", "Neap tide", "Done item"])
        equal(items.map(\.depth), [0, 1, 0, 0])
        equal(items.map(\.marker), [.bullet, .bullet, .task(done: false), .task(done: true)])
        let ticked = MarkdownDocument.togglingTask(onLine: 2, in: list.raw)
        check(ticked.contains("- [x] Neap tide"), "ticking a task")
        check(MarkdownDocument.togglingTask(onLine: 3, in: list.raw).contains("- [ ] Done item"), "unticking a task")
        equal(MarkdownDocument.listItems("1. a\n2) b\n10. c").map(\.marker), [.number("1."), .number("2)"), .number("10.")])

        let quote = all.first { $0.kind == .quote }!
        equal(MarkdownDocument.quoteBody(quote.raw, isCallout: false), "A plain quote\non two lines")
        let callout = all.first { if case .callout = $0.kind { return true } else { return false } }!
        equal(MarkdownDocument.quoteBody(callout.raw, isCallout: true), "Twice a day.")
        let code = all.first { if case .code = $0.kind { return true } else { return false } }!
        equal(MarkdownDocument.codeBody(code.raw), "let x = 1 // #notatag [[notalink]]")
        equal(MarkdownDocument.headingText("## Kinds ##"), "Kinds")

        equal(MarkdownDocument.wikiLinks(in: "[[A]] [[B|b]] [[C#part]] [[A]] [[ ]] [[open"), ["A", "B", "C"])
        equal(MarkdownDocument.tags(in: note), ["ocean", "science/physics"], "tags, but not headings or code")
        equal(MarkdownDocument.tags(in: "a#b #1 # x #ok-1_2"), ["ok-1_2"])
        equal(MarkdownDocument.outline(of: note).map(\.title), ["Tides", "Kinds"])
        equal(MarkdownDocument.outline(of: note).map(\.level), [1, 2])

        // Editing one block leaves the rest as it was.
        let paragraph = all.first { $0.kind == .paragraph }!
        let edited = MarkdownDocument.replacing(block: paragraph.id, with: "New words.", in: note)
        check(edited.contains("# Tides\n\nNew words.\n\n## Kinds"), "one block replaced")
        equal(edited.components(separatedBy: "\n").count, note.components(separatedBy: "\n").count - 1)
        let removed = MarkdownDocument.replacing(block: paragraph.id, with: "  ", in: note)
        check(removed.contains("# Tides\n\n## Kinds"), "an emptied block goes, with its spare empty line: \(removed.prefix(90).debugDescription)")
        let inserted = MarkdownDocument.inserting("Added.", after: paragraph.id, in: note)
        check(inserted.contains("#science/physics\n\nAdded.\n\n## Kinds"), "a block added after another")
        equal(MarkdownDocument.inserting("First.", after: nil, in: ""), "First.\n")
        equal(MarkdownDocument.inserting("More.", after: nil, in: "One."), "One.\n\nMore.\n")
    }

    static func tables() {
        let raw = MarkdownDocument.blocks(of: note).first { $0.kind == .table }!.raw
        guard var table = MarkdownTable(markdown: raw) else { check(false, "the table should be read"); return }
        equal(table.header, ["Item", "Price", "Qty", "Total"])
        equal(table.alignments, [.left, .right, .center, .none])
        equal(table.rows.count, 3)
        equal(table.display(row: 0, column: 3), "10", "2.50 × 4")
        equal(table.display(row: 1, column: 3), "6")
        equal(table.display(row: 2, column: 2), "6", "SUM of a column")
        equal(table.display(row: 2, column: 3), "16", "a formula over formulas")
        equal(table.display(row: 0, column: 0), "Tea")
        equal(MarkdownTable(markdown: table.markdown), table, "writing a table and reading it back")
        check(table.markdown.hasPrefix("| Item | Price | Qty         | Total       |\n| :--- | ----: | :---------: | ----------- |\n| Tea  | 2.50  | 4 "),
              "columns lined up, alignment kept: \(table.markdown)")

        table.rows[0][3] = "=AVERAGE(B2:B3)"
        equal(table.display(row: 0, column: 3), "2.75")
        table.rows[0][3] = "=MAX(B2:B3)-MIN(B2,B3)+COUNT(B2:C3)"
        equal(table.display(row: 0, column: 3), "4.5")
        table.rows[0][3] = "=(B2+1)*-2"
        equal(table.display(row: 0, column: 3), "-7")
        table.rows[0][3] = "=D2"
        equal(table.display(row: 0, column: 3), "#ERR", "a formula that points at itself")
        table.rows[0][3] = "=D3"; table.rows[1][3] = "=D2"
        equal(table.display(row: 0, column: 3), "#ERR", "two formulas that point at each other")
        table.rows[0][3] = "=B2/0"
        equal(table.display(row: 0, column: 3), "#ERR")
        table.rows[0][3] = "=NOPE(1)"
        equal(table.display(row: 0, column: 3), "#ERR")
        table.rows[0][3] = "= sum( b2 : b3 ) "
        equal(table.display(row: 0, column: 3), "5.5", "spaces and lower case")
        equal(MarkdownTable.number("$1,234.50"), 1234.5)
        equal(MarkdownTable.number("12%"), 0.12)
        check(MarkdownTable.number("Tea") == nil, "words are not numbers")
        equal(MarkdownTable.columnName(0), "A"); equal(MarkdownTable.columnName(25), "Z"); equal(MarkdownTable.columnName(26), "AA")

        var shape = MarkdownTable(columns: 2, rows: 1)
        shape.addColumn(); shape.addRow(); shape.rows[0] = ["b", "2", ""]; shape.rows[1] = ["a", "10", ""]
        equal(shape.columnCount, 3)
        shape.sort(byColumn: 0, ascending: true)
        equal(shape.rows.map { $0[0] }, ["a", "b"])
        shape.sort(byColumn: 1, ascending: true)
        equal(shape.rows.map { $0[1] }, ["2", "10"], "numbers sort as numbers")
        shape.sort(byColumn: 1, ascending: false)
        equal(shape.rows.map { $0[1] }, ["10", "2"])
        shape.removeColumn(2); shape.removeRow(0)
        equal(shape.columnCount, 2); equal(shape.rows.count, 1)
        shape.removeColumn(0); shape.removeColumn(0)
        equal(shape.columnCount, 1, "the last column stays")

        // Bars inside cells.
        let barred = MarkdownTable(markdown: "| a | b |\n|---|---|\n| x \\| y | [[Note|shown]] |")
        equal(barred?.rows.first, ["x | y", "[[Note|shown]]"])
        check(barred?.markdown.contains("x \\| y") == true && barred?.markdown.contains("[[Note\\|shown]]") == true, "bars are escaped when written")
        equal(MarkdownTable(markdown: "a | b\n--|--\n1 | 2")?.rows, [["1", "2"]], "no outer bars")
        equal(MarkdownTable(markdown: "| a | b |\n|---|---|\n| 1 |")?.rows, [["1", ""]], "a short row is filled out")
        check(MarkdownTable(markdown: "| a |\n| b |") == nil, "no rule line, no table")
        check(!MarkdownTable.isDelimiterRow("| a | b |") && MarkdownTable.isDelimiterRow("|:--|--:|") && !MarkdownTable.isDelimiterRow("||"), "telling a rule line from a row")

        let csv = MarkdownTable(markdown: "| Name | Note |\n|---|---|\n| Ada | said \"hi\", left |\n| Sum | =1+2 |")!.csv
        equal(csv, "Name,Note\nAda,\"said \"\"hi\"\", left\"\nSum,3\n")
        let back = MarkdownTable(csv: csv)
        equal(back?.rows, [["Ada", "said \"hi\", left"], ["Sum", "3"]])
        equal(MarkdownTable(csv: "a,b\n1\n")?.rows, [["1", ""]])
        check(MarkdownTable(csv: "") == nil, "an empty file is no table")
    }

    static func index() {
        var index = VaultIndex()
        let now = Date()
        index.update(path: "Tides.md", text: note, modified: now)
        index.update(path: "Moon.md", text: "The Moon. Back to [[Tides]]. #space", modified: now)
        index.update(path: "Notes/Sun.md", text: "A star. [[tides]] and [[Moon|our moon]] #space #science", modified: now)
        index.update(path: "Notes/Moon.md", text: "Another moon note, links to [[Sun]].", modified: now)
        index.update(path: "Archive/Sun.md", text: "Old.", modified: now)

        equal(index.resolve("Moon"), "Moon.md")
        equal(index.resolve("moon", from: "Notes/Sun.md"), "Notes/Moon.md", "a note in the same folder is preferred")
        equal(index.resolve("Notes/Sun"), "Notes/Sun.md")
        equal(index.resolve("Sun", from: "Notes/Moon.md"), "Notes/Sun.md")
        equal(index.resolve("Sun.md", from: "Tides.md"), "Archive/Sun.md", "otherwise the first by name")
        check(index.resolve("Nowhere") == nil && index.resolve("") == nil, "a link to nothing")
        equal(index.backlinks(to: "Tides.md"), ["Moon.md", "Notes/Sun.md"])
        equal(index.backlinks(to: "Notes/Moon.md"), ["Notes/Sun.md"], "the link from Notes/Sun means the Moon beside it")
        equal(index.backlinks(to: "Moon.md"), ["Tides.md"])
        equal(index.tagCounts.map(\.tag), ["space", "ocean", "science", "science/physics"])
        equal(index.tagCounts.first?.count, 2)

        equal(index.search("moon").map(\.path), ["Moon.md", "Notes/Moon.md", "Notes/Sun.md", "Tides.md"], "names first, then text")
        equal(index.search("moon star").map(\.path), ["Notes/Sun.md"])
        equal(index.search("#science").map(\.path), ["Notes/Sun.md", "Tides.md"], "a tag, with its sub-tags")
        equal(index.search("pulls").first?.line, "the moon **pulls** on the sea. see [[moon]] and [[notes/sun|the sun]].")
        check(index.search("  ").isEmpty && index.search("zebra").isEmpty, "nothing to find")
        index.remove("Moon.md")
        equal(index.resolve("Moon"), "Notes/Moon.md")

        equal(Vault.safeName("  What? A/B: \"plan\" [v2] #1.  "), "What A B plan v2 1")
        equal(Vault.safeName("///"), "Untitled")
        equal(Vault.freeName("Note", extension: "md") { ["Note.md", "Note 2.md"].contains($0) }, "Note 3.md")
        equal(Vault.title(of: "A/B/My note.md"), "My note"); equal(Vault.folder(of: "A/B/n.md"), "A/B"); equal(Vault.folder(of: "n.md"), "")
        check(Vault.isNote("a.MD") && Vault.isNote("t.csv") && !Vault.isNote("p.png") && !Vault.isNote("none"), "which files are notes")

        let tree = VaultTreeNode.tree(notes: ["b.md", "Zed/a.md", "Zed/Deep/x.md", "a10.md", "a2.md"], folders: ["Empty"])
        equal(tree.map(\.name), ["Empty", "Zed", "a2", "a10", "b"], "folders first, numbers in order")
        equal(tree[1].children?.map(\.name), ["Deep", "a"])
        equal(tree[1].children?.first?.children?.map(\.path), ["Zed/Deep/x.md"])
    }

    static func export() {
        equal(VaultExport.inlineHTML("a **b** *c* _d_ ~~e~~ ==f== `g<*>` [h](https://x.y) [[I]] [[J|k]] snake_case_name <tag> & \"q\""),
              "a <strong>b</strong> <em>c</em> <em>d</em> <del>e</del> <mark>f</mark> <code>g&lt;*&gt;</code> <a href=\"https://x.y\">h</a> "
              + "<a class=\"wikilink\">I</a> <a class=\"wikilink\">k</a> snake_case_name &lt;tag&gt; &amp; &quot;q&quot;")
        let html = VaultExport.html(title: "Tides & more", markdown: note)
        for piece in ["<title>Tides &amp; more</title>", "<h1>Tides</h1>", "<h2>Kinds</h2>", "<strong>pulls</strong>",
                      "<ul>\n<li>Spring tide</li>\n<ul>\n<li>highest</li>\n</ul>\n<li><input type=\"checkbox\" disabled> Neap tide</li>",
                      "<li><input type=\"checkbox\" disabled checked> Done item</li>", "<ol>\n<li>first</li>", "<blockquote>A plain quote<br>\non two lines</blockquote>",
                      "callout-tip\"><strong>Remember</strong>", "<pre><code>let x = 1 // #notatag [[notalink]]</code></pre>",
                      "<th style=\"text-align:right\">Price</th>", "<td>16</td>", "<hr>", "<tr><th>tags</th><td>science, sea</td></tr>"] {
            check(html.contains(piece), "the page should have \(piece)")
        }
        let plain = VaultExport.plainText(note)
        for piece in ["TIDES\n\nThe Moon pulls on the sea. See Moon and the Sun.", "• Spring tide\n  • highest\n[ ] Neap tide\n[x] Done item",
                      "1. first\n2. second", "Remember\nTwice a day.", "Tea\t2.50\t4\t10", "Sum\t\t6\t16"] {
            check(plain.contains(piece), "the text should have \(piece.debugDescription): \(plain)")
        }
        check(!plain.contains("title:"), "properties are left out of plain text")
        equal(VaultExport.csv(note), "Item,Price,Qty,Total\nTea,2.50,4,10\nCake,3,2,6\nSum,,6,16\n")
        check(VaultExport.csv("no tables here") == nil, "a note with no table has no CSV")
    }

    static func syncPlan() {
        typealias Plan = VaultSyncPlan
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func at(_ seconds: Double) -> Plan.FileState { Plan.FileState(modified: t0.addingTimeInterval(seconds)) }
        let record = Plan.Record(localModified: t0, remoteModified: t0)

        func plan(_ local: Plan.FileState?, _ remote: Plan.FileState?, _ hasRecord: Bool) -> [Plan.Action] {
            Plan.actions(local: local.map { ["n.md": $0] } ?? [:], remote: remote.map { ["n.md": $0] } ?? [:], records: hasRecord ? ["n.md": record] : [:])
        }
        equal(plan(at(0), at(0), true), [], "in step")
        equal(plan(at(60), at(0), true), [.upload("n.md")])
        equal(plan(at(0), at(60), true), [.download("n.md")])
        equal(plan(at(60), at(90), true), [.keepBoth("n.md")])
        equal(plan(at(0.3), at(0.9), true), [], "a file system's rounding is not a change")
        equal(plan(at(0), at(0), false), [.compare("n.md")], "on both sides, never synced")
        equal(plan(at(0), nil, true), [.removeLocal("n.md")], "deleted there")
        equal(plan(at(60), nil, true), [.upload("n.md")], "deleted there, but changed here since")
        equal(plan(at(0), nil, false), [.upload("n.md")], "new here")
        equal(plan(nil, at(0), true), [.removeRemote("n.md")], "deleted here")
        equal(plan(nil, at(60), true), [.download("n.md")], "deleted here, but changed there since")
        equal(plan(nil, at(0), false), [.download("n.md")], "new there")
        equal(plan(nil, nil, true), [.forget("n.md")])

        // A rename here is a deletion and a new file.
        equal(Plan.actions(local: ["New.md": at(5)], remote: ["Old.md": at(0)], records: ["Old.md": record]), [.upload("New.md"), .removeRemote("Old.md")])
        equal(Plan.conflictName(for: "A/Plan.md") { _ in false }, "A/Plan (conflict).md")
        equal(Plan.conflictName(for: "Plan.md") { $0 == "Plan (conflict).md" }, "Plan (conflict 2).md")
    }
}
