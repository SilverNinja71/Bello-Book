// Tests the rules the Chrome companion syncs by (Tools/ChromeCompanion/sync-core.js), including
// the cases it shares with BelloBook's own implementation (Tools/browser_sync_cases.json).
//
//   node Tools/test_chrome_companion.js
const assert = require("assert");
const path = require("path");
const Sync = require(path.join(__dirname, "ChromeCompanion", "sync-core.js"));
const cases = require(path.join(__dirname, "browser_sync_cases.json"));

const summary = (doc) => [
  ...doc.bookmarks.map((e) => `${e.url}|${e.title}|${e.folder.join("/")}|${e.deleted ? "removed" : "live"}`),
  ...Object.keys(doc.devices).sort().map((id) => `device:${id}|${doc.devices[id].name}|${doc.devices[id].tabs.length}`)
];

// The same cases Tools/test_browser.swift runs: both sides must reach the same answer,
// whichever way round the two files are merged.
for (const entry of cases) {
  assert.deepStrictEqual(summary(Sync.merge(entry.a, entry.b, entry.now)), entry.expected, entry.name);
  assert.deepStrictEqual(summary(Sync.merge(entry.b, entry.a, entry.now)), entry.expected, entry.name + " (other way round)");
}

// Chrome's bookmark tree, as chrome.bookmarks.getTree() gives it.
const tree = [{ id: "0", title: "", children: [
  { id: "1", title: "Bookmarks bar", children: [
    { id: "10", title: "Obsidian", url: "https://obsidian.md/", dateAdded: 1700000001000 },
    { id: "11", title: "Research", children: [
      { id: "12", title: "Tides", url: "https://example.com/tides", dateAdded: 1700000002000 },
      { id: "13", title: "A bookmarklet", url: "javascript:alert(1)" },
      { id: "14", title: "Settings", url: "chrome://settings/" }
    ] }
  ] },
  { id: "2", title: "Other bookmarks", children: [
    { id: "20", title: "Swift", url: "https://swift.org/", dateAdded: 1700000003000 },
    { id: "21", title: "Swift again", url: "https://swift.org/", dateAdded: 1700000004000 }
  ] },
  { id: "3", title: "Mobile bookmarks", children: [] }
] }];
const current = Sync.flatten(tree);
assert.deepStrictEqual(current.map((e) => `${e.url}@${e.folder.join("/")}`), [
  "https://obsidian.md/@Bookmarks bar",
  "https://example.com/tides@Bookmarks bar/Research",
  "https://swift.org/@", // "Other bookmarks" is the top level, as in Chrome's exported file
  "https://swift.org/@"
], "bookmarklets and chrome:// pages are left out");
assert.deepStrictEqual(Sync.placement(["Bookmarks bar", "Research"]), { root: "1", names: ["Research"] });
assert.deepStrictEqual(Sync.placement(["Reading"]), { root: "2", names: ["Reading"] });
assert.deepStrictEqual(Sync.placement([]), { root: "2", names: [] });
assert.deepStrictEqual(Sync.placement(["Mobile bookmarks"]), { root: "3", names: [] });

// First sync: everything Chrome has goes into the file, dated when it was bookmarked.
const device = { id: "chrome-1", name: "Chrome on Mac", tabs: [{ url: "https://mac.example/", title: "On Mac" }] };
const first = Sync.localDocument(current, {}, device, 1800000000);
assert.strictEqual(first.bookmarks.length, 3, "the same address bookmarked twice counts once");
assert.ok(first.bookmarks.every((e) => !e.deleted && e.modified === e.added && e.modified < 1800000000));
assert.strictEqual(first.devices["chrome-1"].kind, "chrome");

// BelloBook's side of the file: one new bookmark, one removal made after Chrome's copy, one rename.
// (All within the last few weeks: removal markers are only kept for 90 days.)
const remote = { bookmarks: [
  { url: "https://bellobook.example/", title: "From the iPad", folder: ["Reading"], added: 1799000000, modified: 1799000000, deleted: false },
  { url: "https://swift.org/", title: "", folder: [], added: 1799000100, modified: 1799000100, deleted: true },
  { url: "https://obsidian.md/", title: "Obsidian (renamed on iPad)", folder: ["Bookmarks bar", "Tools"], added: 1700000001, modified: 1799000200, deleted: false }
], devices: { ipad: { name: "BelloBook on iPad", kind: "bellobook", updated: 1799999000, tabs: [{ url: "https://ipad.example/", title: "On iPad" }] } } };

const merged = Sync.merge(first, remote, 1800000000);
const steps = Sync.plan(merged, current);
assert.deepStrictEqual(steps.create.map((e) => e.url), ["https://bellobook.example/"], "the iPad's bookmark is made in Chrome");
assert.deepStrictEqual(steps.remove.map((s) => s.id), ["20", "21"], "every copy of a removed address goes");
assert.deepStrictEqual(steps.rename, [{ id: "10", title: "Obsidian (renamed on iPad)" }]);
assert.deepStrictEqual(steps.move, [{ id: "10", folder: ["Bookmarks bar", "Tools"] }]);
assert.deepStrictEqual(Object.keys(merged.devices).sort(), ["chrome-1", "ipad"]);
assert.strictEqual(Sync.sameAsRemote(remote, merged, "chrome-1"), false, "Chrome's bookmarks and tabs are new to the file");

// Second sync, after Chrome was brought into line: nothing to do and nothing to upload.
const known = Sync.remember(merged);
const after = [
  { id: "10", url: "https://obsidian.md/", title: "Obsidian (renamed on iPad)", folder: ["Bookmarks bar", "Tools"], added: 1700000001 },
  { id: "12", url: "https://example.com/tides", title: "Tides", folder: ["Bookmarks bar", "Research"], added: 1700000002 },
  { id: "30", url: "https://bellobook.example/", title: "From the iPad", folder: ["Reading"], added: 1800000000 }
];
const second = Sync.localDocument(after, known, device, 1800000600);
const again = Sync.merge(second, merged, 1800000600);
const idle = Sync.plan(again, after);
assert.deepStrictEqual([idle.create, idle.remove, idle.rename, idle.move].map((list) => list.length), [0, 0, 0, 0], "a settled sync changes nothing");
assert.strictEqual(Sync.sameAsRemote(merged, again, "chrome-1"), true, "and uploads nothing");
assert.ok(again.bookmarks.find((e) => e.url === "https://swift.org/").deleted, "the removal marker is kept");

// A bookmark removed in Chrome becomes a marker; one renamed in Chrome is stamped now.
const third = Sync.localDocument(after.slice(1).map((e) => (e.id === "12" ? { ...e, title: "Tides, revised" } : e)), known, device, 1800001000);
const gone = third.bookmarks.find((e) => e.url === "https://obsidian.md/");
assert.ok(gone.deleted && gone.modified === 1800001000, "removed in Chrome");
assert.strictEqual(third.bookmarks.find((e) => e.url === "https://example.com/tides").modified, 1800001000, "renamed in Chrome");
assert.strictEqual(Sync.merge(third, again, 1800001000).bookmarks.find((e) => e.url === "https://obsidian.md/").deleted, true, "the newer removal wins");

assert.strictEqual(Sync.fileUrl("https://cloud.example.com/dav/BelloBook/"), "https://cloud.example.com/dav/BelloBook/BelloBook%20Browser.json");
assert.strictEqual(Sync.FILE_NAME, "BelloBook Browser.json");

console.log(`✓ Chrome companion: ${cases.length} shared merge cases, plus tree reading, planning and settling, all pass.`);
