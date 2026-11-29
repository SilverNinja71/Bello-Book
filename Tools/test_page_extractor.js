// Tests the script BelloBook's browser adds to pages (Parchment/Browser/PageExtractorScript.swift):
// finding the article, turning it into Markdown, reading the page's details, and highlights.
// It runs the script in a real browser, so it needs Playwright:
//
//   npm install playwright && npx playwright install chromium   (once)
//   node Tools/test_page_extractor.js
const assert = require("assert");
const fs = require("fs");
const path = require("path");

let chromium;
try {
  ({ chromium } = require("playwright"));
} catch (_) {
  console.error("This test needs Playwright: npm install playwright && npx playwright install chromium");
  process.exit(2);
}

// The script lives inside a Swift string, between two marker comments.
const swift = fs.readFileSync(path.join(__dirname, "..", "Parchment", "Browser", "PageExtractorScript.swift"), "utf8");
const script = swift.slice(swift.indexOf("// <page-extractor>"), swift.indexOf("// </page-extractor>"));
assert.ok(script.length > 1000, "the page script was found in the Swift file");

const article = `<!doctype html>
<html lang="en-GB">
<head>
  <title>How Tides Work | Example Science</title>
  <meta name="description" content="Why the sea rises twice a day.">
  <meta name="author" content="Jane Doe">
  <meta property="og:site_name" content="Example Science">
  <meta property="og:image" content="/img/tides.jpg">
  <meta property="article:published_time" content="2024-12-01T09:30:00+00:00">
  <link rel="icon" href="/favicon.png">
  <script type="application/ld+json">{"@context":"https://schema.org","@type":"Article","headline":"How Tides Work","wordCount":1200,"author":{"@type":"Person","name":"Jane Doe"}}</script>
  <style>.hidden { display: none }</style>
</head>
<body>
  <nav><a href="/">Home</a> <a href="/science">Science</a> <a href="/about">About</a></nav>
  <header><div class="site-menu"><a href="/login">Log in</a></div></header>
  <article>
    <h1>How Tides Work</h1>
    <p class="byline">By Jane Doe</p>
    <p>The <strong>Moon</strong> pulls on the sea, and the sea <em>follows</em>. Read <a href="/science/moon">more about the Moon</a>,
       or see the file <code>tide_table.csv</code> and snake_case_names. Stars *are* far [away] &lt;really&gt;.</p>
    <div class="ad-banner"><p>Buy our excellent tide clocks today, the very best tide clocks money can buy anywhere.</p></div>
    <p class="hidden">You should never see this hidden paragraph in a note, it is not shown on the page.</p>
    <h2>Two kinds of tide</h2>
    <ul>
      <li>Spring tides
        <ul><li>highest highs</li><li>lowest lows</li></ul>
      </li>
      <li>Neap tides</li>
    </ul>
    <ol start="3"><li>Third</li><li>Fourth</li></ol>
    <blockquote><p>Time and tide wait for no one.</p><p>— proverb</p></blockquote>
    <pre><code class="language-python">def height(t):
    return 2 * t  # metres
</code></pre>
    <table>
      <thead><tr><th>Phase</th><th>Tide</th></tr></thead>
      <tbody><tr><td>New moon</td><td>Spring | high</td></tr><tr><td>Quarter</td><td>Neap</td></tr></tbody>
    </table>
    <figure><img src="img/diagram (1).png" alt="A diagram of the Moon and Earth"><figcaption>The pull of the Moon.</figcaption></figure>
    <p>1. This sentence starts like a list item but is prose.</p>
    <p>Water has <mark>a great deal of inertia</mark>, H<sub>2</sub>O in bulk.</p>
    <img src="pixel.gif" width="1" height="1" alt="">
  </article>
  <aside class="sidebar"><h3>Related</h3><ul><li><a href="/a">One more story about something else entirely</a></li></ul></aside>
  <footer><p>Copyright Example Science. All rights reserved, with a fairly long footer sentence here.</p></footer>
  <script>window.tracked = true;</script>
</body>
</html>`;

const plain = `<!doctype html><html><head><title>Notes on Rivers</title></head><body>
  <div id="wrap">
    <div class="menu"><a href="/1">One</a><a href="/2">Two</a><a href="/3">Three</a><a href="/4">Four</a><a href="/5">Five</a></div>
    <div class="post">
      <p>Rivers carry water from high ground to the sea, and on the way they move a remarkable amount of rock, sand, and silt.</p>
      <p>A river in flood can shift boulders; the same river in summer, when it is low, barely moves the fine mud on its bed.</p>
      <p>Where the slope eases the water slows, drops what it carries, and builds the flat land that farms and cities stand on.</p>
    </div>
    <div class="links"><p><a href="/x">Read this other long article about lakes and how lakes are formed over time</a></p></div>
  </div></body></html>`;

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  await page.route("https://www.example.co.uk/**", (route) => {
    const url = route.request().url();
    const body = url.includes("/rivers") ? plain : article;
    route.fulfill({ contentType: "text/html; charset=utf-8", body });
  });
  // The script is an expression whose value is the object holding its functions. BelloBook runs
  // it afresh for every call; here it is run once per page and kept, to call its parts directly.
  const open = async (address) => {
    await page.goto(address);
    await page.evaluate("window.__bellobook = (\n" + script + "\n)");
  };
  const extract = (options) => page.evaluate((o) => JSON.parse(JSON.stringify(window.__bellobook.extract(o))), options || {});

  // ---- An article -------------------------------------------------------------------------
  await open("https://www.example.co.uk/science/tides?ref=home");
  // Selector variables arrive as the template names them, and are read the way the extension reads them.
  let clip = await extract({
    selectors: ["selector:h2", "selector:img?src", "selectorHtml:blockquote p", "selector:p:(bad selector", "selector:.no-such-thing",
      "selectorHtml:h2", "selector:article   >\th2", "not a selector"],
  });

  assert.strictEqual(clip.title, "How Tides Work", "the site name is taken off the title");
  assert.strictEqual(clip.url, "https://www.example.co.uk/science/tides?ref=home");
  assert.strictEqual(clip.domain, "example.co.uk");
  assert.strictEqual(clip.site, "Example Science");
  assert.strictEqual(clip.author, "Jane Doe");
  assert.strictEqual(clip.description, "Why the sea rises twice a day.");
  assert.strictEqual(clip.published, "2024-12-01T09:30:00+00:00");
  assert.strictEqual(clip.image, "https://www.example.co.uk/img/tides.jpg");
  assert.strictEqual(clip.favicon, "https://www.example.co.uk/favicon.png");
  assert.strictEqual(clip.language, "en-GB");
  assert.strictEqual(clip.meta["name:author"], "Jane Doe");
  assert.strictEqual(clip.meta["property:og:site_name"], "Example Science");
  assert.strictEqual(JSON.parse(clip.schema)[0].author.name, "Jane Doe");
  assert.deepStrictEqual(clip.selectors["selector:h2"], ["Two kinds of tide"]);
  assert.deepStrictEqual(clip.selectors["selector:img?src"], ["img/diagram (1).png", "pixel.gif"]);
  assert.deepStrictEqual(clip.selectors["selectorHtml:blockquote p"], ["<p>Time and tide wait for no one.</p>", "<p>— proverb</p>"]);
  assert.deepStrictEqual(clip.selectors["selector:p:(bad selector"], [], "a selector that isn't valid CSS matches nothing");
  assert.deepStrictEqual(clip.selectors["selector:.no-such-thing"], []);
  assert.deepStrictEqual(clip.selectors["selector:article   >\th2"], clip.selectors["selector:h2"], "runs of white space in a selector count as one space");
  assert.ok(!("not a selector" in clip.selectors));
  // HTML matches come with their Markdown, for the template's `markdown` filter.
  assert.deepStrictEqual(clip.markdown["<p>Time and tide wait for no one.</p>"], "Time and tide wait for no one.");
  assert.deepStrictEqual(clip.markdown[clip.selectors["selectorHtml:h2"][0]], "## Two kinds of tide", "the matched element itself is converted, not only what is inside it");
  assert.deepStrictEqual(Object.keys(clip.markdown).length, 3);

  const expected = [
    "By Jane Doe",
    "",
    "The **Moon** pulls on the sea, and the sea *follows*. Read [more about the Moon](https://www.example.co.uk/science/moon), or see the file `tide_table.csv` and snake_case_names. Stars \\*are\\* far \\[away\\] \\<really>.",
    "",
    "## Two kinds of tide",
    "",
    "- Spring tides",
    "  - highest highs",
    "  - lowest lows",
    "- Neap tides",
    "",
    "3. Third",
    "4. Fourth",
    "",
    "> Time and tide wait for no one.",
    ">",
    "> — proverb",
    "",
    "```python",
    "def height(t):",
    "    return 2 * t  # metres",
    "```",
    "",
    "| Phase | Tide |",
    "| --- | --- |",
    "| New moon | Spring \\| high |",
    "| Quarter | Neap |",
    "",
    "![A diagram of the Moon and Earth](https://www.example.co.uk/science/img/diagram%20%281%29.png)",
    "",
    "The pull of the Moon.",
    "",
    "\\1. This sentence starts like a list item but is prose.",
    "",
    "Water has ==a great deal of inertia==, H<sub>2</sub>O in bulk."
  ].join("\n");
  assert.strictEqual(clip.content, expected, "the article as Markdown");
  assert.ok(!/Home|Log in|tide clocks|never see this|Related|Copyright|tracked/.test(clip.content), "menus, ads, hidden text, sidebars and footers are left out");
  assert.strictEqual(clip.words, expected.match(/\S+/g).length);
  assert.strictEqual(clip.selection, "", "nothing selected");

  // ---- A selection --------------------------------------------------------------------------
  await page.evaluate(() => {
    const range = document.createRange();
    range.setStart(document.querySelector("article p:nth-of-type(2) strong").firstChild, 0);
    range.setEnd(document.querySelector("article p:nth-of-type(2) em").firstChild, 7);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  });
  clip = await extract();
  assert.strictEqual(clip.selection, "**Moon** pulls on the sea, and the sea *follows*");

  // ---- Highlights ---------------------------------------------------------------------------
  const passage = await page.evaluate(() => window.__bellobook.highlightSelection());
  assert.strictEqual(passage, "Moon pulls on the sea, and the sea follows");
  assert.strictEqual(await page.locator("mark.bellobook-highlight").count(), 3, "one mark per stretch of text, so the page's structure is untouched");
  assert.strictEqual(await page.evaluate(() => window.getSelection().isCollapsed), true, "the selection is cleared");
  clip = await extract();
  assert.ok(clip.content.includes("The **==Moon==** ==pulls on the sea, and the sea== *==follows==*."), clip.content.split("\n")[2]);

  await page.evaluate(() => window.__bellobook.clearHighlights());
  assert.strictEqual(await page.locator("mark.bellobook-highlight").count(), 0);
  assert.strictEqual((await extract()).content, expected, "clearing highlights puts the page back as it was");

  // A fresh visit: the stored passages are found again, across elements and line breaks.
  await open("https://www.example.co.uk/science/tides");
  const found = await page.evaluate((list) => window.__bellobook.applyHighlights(list),
    [passage, "Read more about the Moon, or see", "this passage is not on the page"]);
  assert.strictEqual(found, 2);
  const marked = await page.locator("mark.bellobook-highlight").allTextContents();
  assert.strictEqual(marked.join("").replace(/\s+/g, " "), "Moon pulls on the sea, and the sea followsRead more about the Moon, or see");
  assert.strictEqual(await page.evaluate((list) => window.__bellobook.applyHighlights(list), [passage]), 0, "a passage already marked is not marked twice");

  // ---- A page with no <article> ----------------------------------------------------------------
  await open("https://www.example.co.uk/rivers");
  clip = await extract();
  assert.strictEqual(clip.title, "Notes on Rivers");
  assert.ok(clip.content.startsWith("Rivers carry water"), clip.content.slice(0, 60));
  assert.ok(clip.content.endsWith("farms and cities stand on."), clip.content.slice(-60));
  assert.ok(!/One|lakes/.test(clip.content), "link lists around the text are left out");
  assert.strictEqual(clip.favicon, "https://www.example.co.uk/favicon.ico", "no icon named: the site's default");
  assert.strictEqual(clip.author, "");

  await browser.close();
  console.log("✓ Page script: article extraction, Markdown, page details, selection and highlights all pass.");
})().catch((error) => {
  console.error(error.message || error);
  process.exit(1);
});
