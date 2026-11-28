import Foundation

/// What the browser reads out of a web page when you clip it: its details, and its main text
/// as Markdown.
struct ClippedPage: Codable, Equatable {
    var title = ""
    var url = ""
    var domain = ""
    var site = ""
    var author = ""
    var description = ""
    /// As the page gives it, usually an ISO 8601 date.
    var published = ""
    var image = ""
    var favicon = ""
    var language = ""
    /// The article as Markdown.
    var content = ""
    var contentHtml = ""
    /// The selected text as Markdown (empty when nothing is selected).
    var selection = ""
    var selectionHtml = ""
    var words = 0
    /// Every <meta> tag: "name:description" or "property:og:title" → its content.
    var meta: [String: String] = [:]
    /// What the template's `{{selector:…}}` variables matched, by the variable's name
    /// ("selector:h1", "selectorHtml:article", "selector:a.more?href").
    var selectors: [String: [String]] = [:]
    /// The Markdown for each piece of HTML a `{{selectorHtml:…}}` variable matched, so the
    /// template's `markdown` filter has it to hand.
    var markdown: [String: String] = [:]
    /// The page's schema.org data (JSON-LD), as JSON text.
    var schema = "[]"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
        title = text(.title)
        url = text(.url)
        domain = text(.domain)
        site = text(.site)
        author = text(.author)
        description = text(.description)
        published = text(.published)
        image = text(.image)
        favicon = text(.favicon)
        language = text(.language)
        content = text(.content)
        contentHtml = text(.contentHtml)
        selection = text(.selection)
        selectionHtml = text(.selectionHtml)
        words = (try? c.decodeIfPresent(Int.self, forKey: .words)) ?? 0
        meta = (try? c.decodeIfPresent([String: String].self, forKey: .meta)) ?? [:]
        selectors = (try? c.decodeIfPresent([String: [String]].self, forKey: .selectors)) ?? [:]
        markdown = (try? c.decodeIfPresent([String: String].self, forKey: .markdown)) ?? [:]
        schema = (try? c.decodeIfPresent(String.self, forKey: .schema)) ?? "[]"
    }

    /// Reads the JSON the page script hands back.
    static func decode(json: String) -> ClippedPage? {
        try? JSONDecoder().decode(ClippedPage.self, from: Data(json.utf8))
    }
}

/// The script BelloBook's browser runs in a page when you clip or highlight: `extract` reads the
/// page, and the highlight functions mark passages.
///
/// Nothing is left behind in the page between calls. Each call runs the whole script afresh and
/// uses what it returns, so a page can't swap in functions of its own for BelloBook to call.
///
/// It is kept as text inside this Swift file, not as a separate .js resource, because the
/// Swift Playgrounds build only carries Swift files. Tools/test_page_extractor.js lifts it out
/// from between the two marker comments and runs it against sample pages in a real browser.
enum PageExtractorScript {

    private static func json(_ strings: [String]) -> String {
        (try? JSONSerialization.data(withJSONObject: strings)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// The script as a JavaScript expression whose value is the object holding its functions.
    private static var page: String { "(\n" + source + "\n)" }

    /// JavaScript that reads the page and gives its details as JSON text. `selectors` are the
    /// `{{selector:…}}` variables the chosen template uses (`WebClipTemplate.selectorRequests`).
    static func extractCall(selectors: [String] = []) -> String {
        "JSON.stringify(\(page).extract({ selectors: \(json(selectors)) }))"
    }

    /// JavaScript that marks the selected text and gives it back.
    static var highlightSelectionCall: String { "String(\(page).highlightSelection())" }

    /// JavaScript that marks these passages again on a page that was highlighted before, and
    /// gives back how many it found.
    static func applyHighlightsCall(_ texts: [String]) -> String {
        "String(\(page).applyHighlights(\(json(texts))))"
    }

    /// JavaScript that takes every mark off the page and puts these back.
    static func resetHighlightsCall(_ texts: [String]) -> String {
        "(function (page) { page.clearHighlights(); return String(page.applyHighlights(\(json(texts)))); })(\(page))"
    }

    static let source = #"""
    // <page-extractor>
    (function () {
      const SKIP = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "SVG", "CANVAS", "IFRAME", "OBJECT", "EMBED",
        "FORM", "BUTTON", "INPUT", "SELECT", "TEXTAREA", "NAV", "ASIDE", "DIALOG", "MENU", "HEAD", "LINK", "META"]);
      const BLOCKS = new Set(["DIV", "SECTION", "ARTICLE", "MAIN", "HEADER", "FOOTER", "DETAILS", "SUMMARY", "DL", "DT", "DD",
        "ADDRESS", "CENTER", "FIGURE", "FIGCAPTION", "LI", "TBODY", "THEAD", "TR", "TD", "TH", "HGROUP"]);
      const JUNK = /(^|[\s_-])(ads?|advert\w*|promo\w*|sponsor\w*|shar(e|ing)\w*|social\w*|related|recommend\w*|newsletter\w*|subscri\w+|cookie\w*|consent|popup|modal|comments?|sidebar|breadcrumbs?|pagination|pager|footer|nav\w*|menu|toolbar|widget|outbrain|taboola)([\s_-]|$)/i;

      const text = (el) => (el && el.textContent ? el.textContent : "").replace(/\s+/g, " ").trim();
      const absolute = (href) => { try { return new URL(href, document.baseURI).href; } catch (_) { return ""; } };

      function isHidden(el) {
        if (!el.isConnected) return false;
        if (el.hidden || el.getAttribute("aria-hidden") === "true") return true;
        const style = getComputedStyle(el);
        return style.display === "none" || style.visibility === "hidden";
      }

      // ---- Markdown ---------------------------------------------------------------------

      // Characters that would start formatting are escaped; underscores inside a word are not
      // formatting in Markdown, so addresses and snake_case stay as they are.
      function escapeText(value) {
        return value
          .replace(/\\/g, "\\\\")
          .replace(/([*`\[\]])/g, "\\$1")
          .replace(/(^|[\s(])_|_(?=[\s).,;:!?]|$)/g, (m) => m.replace("_", "\\_"))
          .replace(/<(?=[a-zA-Z\/!])/g, "\\<");
      }

      // A line of text that would read as a heading, quote or list item gets its first mark escaped.
      function escapeLineStart(line) {
        return line.replace(/^(\s*)(#{1,6}\s|>|[-+]\s|\d+[.)]\s)/, (_, space, mark) => space + "\\" + mark);
      }

      function wrap(marker, inner) {
        const m = inner.match(/^(\s*)([\s\S]*?)(\s*)$/);
        return m[2] ? m[1] + marker + m[2] + marker + m[3] : inner;
      }

      const block = (value) => (value.trim() ? "\n\n" + value.trim() + "\n\n" : "");

      function children(node, ctx) {
        let out = "";
        for (const child of node.childNodes) out += convert(child, ctx);
        return out;
      }

      function list(node, ctx) {
        const ordered = node.tagName === "OL";
        let number = parseInt(node.getAttribute("start"), 10) || 1;
        const items = [];
        for (const item of node.children) {
          if (item.tagName !== "LI") continue;
          let marker = ordered ? number++ + ". " : "- ";
          const box = item.querySelector(":scope > input[type=checkbox], :scope > label > input[type=checkbox]");
          if (box) marker += box.checked ? "[x] " : "[ ] ";
          // A list item with only text and nested lists is written tight, without blank lines.
          const loose = Array.from(item.children).some((c) => c.tagName === "P" || c.tagName === "PRE" || c.tagName === "BLOCKQUOTE");
          let body = children(item, ctx).trim().replace(/\n{3,}/g, "\n\n");
          if (!loose) body = body.replace(/\n{2,}/g, "\n");
          const indent = " ".repeat(ordered ? marker.length : 2);
          items.push(body.split("\n").map((line, i) => (i === 0 ? marker + line : line ? indent + line : "")).join("\n"));
        }
        return block(items.join("\n"));
      }

      function table(node, ctx) {
        const rows = Array.from(node.querySelectorAll("tr")).filter((row) => row.closest("table") === node);
        const cells = rows
          .map((row) => Array.from(row.children).filter((c) => c.tagName === "TD" || c.tagName === "TH"))
          .filter((row) => row.length > 0);
        const width = Math.max(0, ...cells.map((row) => row.length));
        // One column is a layout box, not a table: write it as ordinary text.
        if (width < 2) return block(children(node, ctx));
        const line = (row) => {
          const values = row.map((cell) => children(cell, ctx).replace(/\s*\n+\s*/g, " ").replace(/\|/g, "\\|").trim());
          while (values.length < width) values.push("");
          return "| " + values.join(" | ") + " |";
        };
        const hasHeader = cells[0].some((cell) => cell.tagName === "TH") || Boolean(node.querySelector("thead"));
        const header = hasHeader ? line(cells[0]) : "| " + Array(width).fill(" ").join(" | ") + " |";
        const divider = "| " + Array(width).fill("---").join(" | ") + " |";
        const body = (hasHeader ? cells.slice(1) : cells).map(line);
        return block([header, divider, ...body].join("\n"));
      }

      function convert(node, ctx) {
        if (node.nodeType === Node.TEXT_NODE) {
          if (ctx.pre) return node.nodeValue;
          return escapeText(node.nodeValue.replace(/\s+/g, " "));
        }
        if (node.nodeType !== Node.ELEMENT_NODE) return "";
        const tag = node.tagName.toUpperCase();
        if (SKIP.has(tag) || isHidden(node)) return "";
        if (ctx.dropJunk && node !== ctx.root && isJunk(node, ctx)) return "";

        switch (tag) {
          case "H1": case "H2": case "H3": case "H4": case "H5": case "H6": {
            const title = children(node, ctx).replace(/\s*\n+\s*/g, " ").trim();
            return title ? block("#".repeat(Number(tag[1])) + " " + title) : "";
          }
          case "P":
            return block(children(node, ctx).split("\n").map(escapeLineStart).join("\n"));
          case "BR":
            return "\n";
          case "HR":
            return block("---");
          case "STRONG": case "B":
            return wrap("**", children(node, ctx));
          case "EM": case "I": case "CITE":
            return wrap("*", children(node, ctx));
          case "DEL": case "S": case "STRIKE":
            return wrap("~~", children(node, ctx));
          case "MARK":
            return wrap("==", children(node, ctx));
          case "SUP": case "SUB": {
            const inner = children(node, ctx).trim();
            return inner ? "<" + tag.toLowerCase() + ">" + inner + "</" + tag.toLowerCase() + ">" : "";
          }
          case "CODE": case "KBD": case "SAMP": case "TT": {
            if (ctx.pre) return node.textContent;
            const code = node.textContent.replace(/\s*\n\s*/g, " ");
            if (!code.trim()) return "";
            const fence = code.includes("`") ? "``" : "`";
            return fence + (code.startsWith("`") ? " " : "") + code + (code.endsWith("`") ? " " : "") + fence;
          }
          case "PRE": {
            const inner = node.querySelector("code") || node;
            const named = ((inner.className || "") + " " + (node.className || "")).match(/(?:language|lang)-([\w+#-]+)/);
            const body = inner.textContent.replace(/\n+$/, "");
            const fence = body.includes("```") ? "````" : "```";
            return body.trim() ? "\n\n" + fence + (named ? named[1] : "") + "\n" + body + "\n" + fence + "\n\n" : "";
          }
          case "BLOCKQUOTE": {
            const inner = children(node, ctx).trim().replace(/\n{3,}/g, "\n\n");
            return inner ? block(inner.split("\n").map((line) => (line ? "> " + line : ">")).join("\n")) : "";
          }
          case "UL": case "OL":
            return list(node, ctx);
          case "TABLE":
            return table(node, ctx);
          case "A": {
            const label = children(node, ctx);
            const href = node.getAttribute("href") || "";
            if (!label.trim()) return "";
            if (!href || /^(javascript|data|vbscript):/i.test(href.trim()) || href.startsWith("#")) return label;
            const target = absolute(href).replace(/\(/g, "%28").replace(/\)/g, "%29");
            return target ? wrap("", "[" + label.trim().replace(/\s*\n+\s*/g, " ") + "](" + target + ")") : label;
          }
          case "IMG": {
            const lazy = node.getAttribute("data-src") || node.getAttribute("data-lazy-src") || "";
            const raw = node.currentSrc || node.getAttribute("src") || lazy;
            const source = raw && raw.startsWith("data:") && lazy ? lazy : raw;
            // Tracking pixels and inline data images aren't worth keeping in a note.
            if (!source || source.startsWith("data:")) return "";
            if ((node.getAttribute("width") === "1" || node.getAttribute("height") === "1")) return "";
            const alt = (node.getAttribute("alt") || "").replace(/[\[\]\n]/g, " ").trim();
            return "![" + alt + "](" + absolute(source).replace(/\(/g, "%28").replace(/\)/g, "%29") + ")";
          }
          case "PICTURE": {
            const image = node.querySelector("img");
            return image ? convert(image, ctx) : "";
          }
          case "FIGCAPTION":
            return block(children(node, ctx));
          default:
            return BLOCKS.has(tag) ? block(children(node, ctx)) : children(node, ctx);
        }
      }

      function isJunk(el, ctx) {
        const label = ((typeof el.className === "string" ? el.className : "") + " " + (el.id || "")).trim();
        if (!label || !JUNK.test(label)) return false;
        // Never throw away a block that holds most of the article, whatever it is called.
        return text(el).length < ctx.rootLength * 0.5;
      }

      function toMarkdown(root, options) {
        const ctx = { pre: false, root, dropJunk: Boolean(options && options.dropJunk), rootLength: text(root).length };
        return children(root, ctx)
          .replace(/[ \t]+\n/g, "\n")
          .replace(/\n[ \t]+(?=\n)/g, "\n")
          .replace(/\n{3,}/g, "\n\n")
          .trim();
      }

      // ---- Finding the article ----------------------------------------------------------

      function linkDensity(el) {
        const total = text(el).length || 1;
        let linked = 0;
        el.querySelectorAll("a").forEach((a) => { linked += text(a).length; });
        return linked / total;
      }

      function findMain() {
        const substantial = (el) => el && !isHidden(el) && text(el).length >= 400;
        const articles = Array.from(document.querySelectorAll("article")).filter(substantial);
        if (articles.length === 1) return articles[0];
        const body = document.querySelector("[itemprop=articleBody]");
        if (substantial(body)) return body;

        // Otherwise score containers by the paragraphs they hold: a paragraph counts for its
        // parent in full and for its grandparent by half, and link-heavy blocks are marked down.
        const scores = new Map();
        const add = (el, points) => { if (el && el !== document.documentElement) scores.set(el, (scores.get(el) || 0) + points); };
        document.querySelectorAll("p, pre, blockquote, li").forEach((p) => {
          const length = text(p).length;
          if (length < 25 || isHidden(p)) return;
          const points = 1 + (p.textContent.match(/[,;，、]/g) || []).length + Math.min(3, Math.floor(length / 100));
          const parent = p.tagName === "LI" ? p.parentElement && p.parentElement.parentElement : p.parentElement;
          add(parent, points);
          add(parent && parent.parentElement, points / 2);
        });
        let best = null;
        let bestScore = 0;
        scores.forEach((score, el) => {
          if (SKIP.has(el.tagName.toUpperCase())) return;
          const adjusted = score * (1 - linkDensity(el));
          if (adjusted > bestScore) { best = el; bestScore = adjusted; }
        });
        const main = document.querySelector("main, [role=main]");
        if (best && bestScore >= 8) return main && main.contains(best) && linkDensity(main) < 0.4 && articles.length < 2 ? main : best;
        return substantial(main) ? main : document.body;
      }

      // ---- Page details -----------------------------------------------------------------

      function metaContent(...keys) {
        for (const key of keys) {
          const el = document.querySelector(`meta[name="${key}"], meta[property="${key}"], meta[itemprop="${key}"]`);
          const value = el && (el.getAttribute("content") || "").trim();
          if (value) return value;
        }
        return "";
      }

      function schemaItems() {
        const items = [];
        const take = (value) => {
          if (Array.isArray(value)) value.forEach(take);
          else if (value && typeof value === "object") {
            items.push(value);
            if (Array.isArray(value["@graph"])) value["@graph"].forEach(take);
          }
        };
        document.querySelectorAll('script[type="application/ld+json"]').forEach((script) => {
          try { take(JSON.parse(script.textContent)); } catch (_) { /* not valid JSON: skip it */ }
        });
        return items;
      }

      function nameOf(value) {
        if (!value) return "";
        if (typeof value === "string") return value.trim();
        if (Array.isArray(value)) return value.map(nameOf).filter(Boolean).join(", ");
        return typeof value.name === "string" ? value.name.trim() : "";
      }

      function extract(options) {
        const schema = schemaItems();
        const isType = (item, pattern) => [].concat(item["@type"] || []).some((t) => pattern.test(String(t)));
        const article = schema.find((item) => isType(item, /Article|BlogPosting|NewsArticle|Report|Recipe|Review|WebPage|Product|Book/)) || {};

        const domain = location.hostname.replace(/^www\./, "");
        const site = metaContent("og:site_name", "application-name") || nameOf(article.publisher) || domain;
        let title = metaContent("og:title", "twitter:title") || nameOf(article.headline) || document.title || text(document.querySelector("h1"));
        // "Headline | Site name" → "Headline"
        for (const divider of [" | ", " - ", " – ", " — ", " · ", " :: "]) {
          if (title.endsWith(divider + site)) title = title.slice(0, -(divider + site).length);
        }
        const byline = document.querySelector('[rel="author"], [itemprop="author"], .byline, .author, .post-author');
        const author = metaContent("author", "article:author", "parsely-author", "sailthru.author", "citation_author") ||
          nameOf(article.author) || text(byline).replace(/^by\s+/i, "");
        const time = document.querySelector("time[datetime]");
        const published = metaContent("article:published_time", "date", "datePublished", "publish-date", "citation_publication_date") ||
          (typeof article.datePublished === "string" ? article.datePublished : "") || (time ? time.getAttribute("datetime") : "");
        const icon = document.querySelector('link[rel~="icon"], link[rel="shortcut icon"], link[rel="apple-touch-icon"]');

        const meta = {};
        document.querySelectorAll("meta[content]").forEach((el) => {
          for (const kind of ["name", "property", "itemprop"]) {
            const key = el.getAttribute(kind);
            if (key && !(kind + ":" + key in meta)) meta[kind + ":" + key] = el.getAttribute("content");
          }
        });

        const main = findMain();
        let content = toMarkdown(main, { dropJunk: true });
        // The article's own headline would repeat the note's title.
        const firstLine = content.split("\n")[0];
        if (/^#\s/.test(firstLine) && firstLine.slice(2).replace(/\\/g, "").trim().toLowerCase() === title.trim().toLowerCase()) {
          content = content.slice(firstLine.length).trim();
        }

        let selection = "";
        let selectionHtml = "";
        const picked = window.getSelection();
        if (picked && picked.rangeCount > 0 && !picked.isCollapsed) {
          const holder = document.createElement("div");
          for (let i = 0; i < picked.rangeCount; i++) holder.appendChild(picked.getRangeAt(i).cloneContents());
          selection = toMarkdown(holder, { dropJunk: false });
          selectionHtml = holder.innerHTML;
        }

        const limit = 400000;

        // {{selector:css}} gives each match's text, {{selector:css?attribute}} an attribute, and
        // {{selectorHtml:css}} its HTML: read the way Obsidian Web Clipper reads them. HTML
        // matches are also turned into Markdown here, where there is a document to do it
        // with, for the template's `markdown` filter.
        const selectors = {};
        const markdown = {};
        for (const name of (options && options.selectors) || []) {
          const parts = /^(selector|selectorHtml):(.*?)(?:\?(.*))?$/.exec(name);
          if (!parts) continue;
          const css = parts[2].replace(/\\"/g, '"').replace(/\s+/g, " ").trim();
          const attribute = parts[3];
          try {
            selectors[name] = Array.from(document.querySelectorAll(css)).map((el) => {
              if (attribute) return el.getAttribute(attribute) || "";
              if (parts[1] !== "selectorHtml") return (el.textContent || "").trim();
              const html = el.outerHTML.slice(0, limit);
              if (!(html in markdown) && html.length < limit) {
                const holder = document.createElement("div");
                holder.appendChild(el.cloneNode(true));
                markdown[html] = toMarkdown(holder, { dropJunk: false });
              }
              return html;
            });
          } catch (_) {
            selectors[name] = [];
          }
        }

        return {
          title: title.trim(),
          url: location.href,
          domain,
          site,
          author,
          description: metaContent("description", "og:description", "twitter:description") || (typeof article.description === "string" ? article.description : ""),
          published,
          image: absolute(metaContent("og:image", "twitter:image") || ""),
          favicon: icon ? absolute(icon.getAttribute("href")) : absolute("/favicon.ico"),
          language: document.documentElement.lang || "",
          content: content.slice(0, limit),
          contentHtml: main.innerHTML.slice(0, limit),
          selection: selection.slice(0, limit),
          selectionHtml: selectionHtml.slice(0, limit),
          words: (content.match(/\S+/g) || []).length,
          meta,
          selectors,
          markdown,
          schema: JSON.stringify(schema).slice(0, limit)
        };
      }

      // ---- Highlights -------------------------------------------------------------------

      function ensureStyle() {
        if (document.getElementById("bellobook-highlight-style")) return;
        const style = document.createElement("style");
        style.id = "bellobook-highlight-style";
        style.textContent = "mark.bellobook-highlight{background:rgba(255,214,10,.55);color:inherit;border-radius:2px;padding:0 1px}";
        (document.head || document.documentElement).appendChild(style);
      }

      // Wraps the part of each text node that lies inside the range. Going node by node keeps
      // the page's structure intact however many elements the selection crosses.
      function markRange(range) {
        ensureStyle();
        const walker = document.createTreeWalker(range.commonAncestorContainer.nodeType === Node.TEXT_NODE
          ? range.commonAncestorContainer.parentNode : range.commonAncestorContainer, NodeFilter.SHOW_TEXT);
        const nodes = [];
        while (walker.nextNode()) {
          const node = walker.currentNode;
          if (range.intersectsNode(node) && node.nodeValue.trim() && !node.parentElement.closest("mark.bellobook-highlight, script, style")) {
            nodes.push(node);
          }
        }
        for (const node of nodes) {
          const start = node === range.startContainer ? range.startOffset : 0;
          const end = node === range.endContainer ? range.endOffset : node.nodeValue.length;
          if (end <= start) continue;
          const piece = node.splitText(start);
          piece.splitText(end - start);
          const mark = document.createElement("mark");
          mark.className = "bellobook-highlight";
          piece.parentNode.insertBefore(mark, piece);
          mark.appendChild(piece);
        }
      }

      function highlightSelection() {
        const picked = window.getSelection();
        if (!picked || picked.rangeCount === 0 || picked.isCollapsed) return "";
        const passage = picked.toString().replace(/\s+/g, " ").trim();
        if (!passage) return "";
        for (let i = 0; i < picked.rangeCount; i++) markRange(picked.getRangeAt(i));
        picked.removeAllRanges();
        return passage;
      }

      // Finds each passage in the page's text again and marks it. Returns how many were found.
      function applyHighlights(passages) {
        let found = 0;
        for (const passage of passages || []) {
          const wanted = String(passage).replace(/\s+/g, " ").trim();
          if (!wanted) continue;
          // The page's text as one string, remembering which text node each character came from.
          const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          let joined = "";
          const map = [];
          let lastWasSpace = true;
          while (walker.nextNode()) {
            const node = walker.currentNode;
            if (!node.parentElement || node.parentElement.closest("script, style, noscript, mark.bellobook-highlight")) continue;
            for (let i = 0; i < node.nodeValue.length; i++) {
              const isSpace = /\s/.test(node.nodeValue[i]);
              if (isSpace && lastWasSpace) continue;
              joined += isSpace ? " " : node.nodeValue[i];
              map.push([node, i]);
              lastWasSpace = isSpace;
            }
          }
          const at = joined.indexOf(wanted);
          if (at < 0) continue;
          const range = document.createRange();
          const first = map[at];
          const last = map[at + wanted.length - 1];
          range.setStart(first[0], first[1]);
          range.setEnd(last[0], last[1] + 1);
          markRange(range);
          found++;
        }
        return found;
      }

      function clearHighlights() {
        document.querySelectorAll("mark.bellobook-highlight").forEach((mark) => {
          const parent = mark.parentNode;
          while (mark.firstChild) parent.insertBefore(mark.firstChild, mark);
          parent.removeChild(mark);
          parent.normalize();
        });
      }

      return { extract, toMarkdown, highlightSelection, applyHighlights, clearHighlights };
    })()
    // </page-extractor>
    """#
}
