// The rules for sharing bookmarks and tabs between Chrome and BelloBook, with no Chrome APIs in
// them, so they can be tested with Node (Tools/test_chrome_companion.js).
//
// Both browsers read and write one file, "BelloBook Browser.json". Every bookmark in it carries
// the time it last changed, and a removed bookmark stays as a marker. Merging keeps, for each
// address, whichever side changed it last. BelloBook implements the same rules in
// Parchment/Browser/BrowserSyncDocument.swift; Tools/browser_sync_cases.json holds cases both
// must pass.
(function (root) {
  "use strict";

  const FILE_NAME = "BelloBook Browser.json";
  const KEEP_REMOVED_FOR = 90 * 86400;
  const KEEP_DEVICES_FOR = 30 * 86400;

  // Chrome's three built-in folders. "Other bookmarks" is the top level in BelloBook, which is
  // also how Chrome lays out the bookmarks file it exports.
  const BAR = "Bookmarks bar";
  const MOBILE = "Mobile bookmarks";
  const ROOTS = { bar: "1", other: "2", mobile: "3" };

  const path = (entry) => (entry.folder || []).join("/");

  // The entry that changed last. A tie goes to the one that still exists, then to the earlier
  // title, so both sides of a sync always pick the same one.
  function newer(a, b) {
    if (a.modified !== b.modified) return a.modified > b.modified ? a : b;
    if (a.deleted !== b.deleted) return a.deleted ? b : a;
    if (a.title !== b.title) return a.title < b.title ? a : b;
    if (path(a) !== path(b)) return path(a) < path(b) ? a : b;
    // Each browser dates a bookmark from when it made its own copy: keep the earliest.
    return a.added <= b.added ? a : b;
  }

  // A fixed order for the file: by folder, then by when the bookmark was added, then by address.
  function inOrder(a, b) {
    if (path(a) !== path(b)) return path(a) < path(b) ? -1 : 1;
    if (a.added !== b.added) return a.added - b.added;
    return a.url < b.url ? -1 : a.url > b.url ? 1 : 0;
  }

  function clean(entry) {
    return {
      url: String(entry.url || ""),
      title: String(entry.title || ""),
      folder: Array.isArray(entry.folder) ? entry.folder.map(String) : [],
      added: Number(entry.added) || 0,
      modified: Number(entry.modified) || 0,
      deleted: entry.deleted === true
    };
  }

  // Both documents combined. With `now` (Unix seconds), old removal markers and idle devices go.
  function merge(a, b, now) {
    const byUrl = new Map();
    for (const raw of [...((a && a.bookmarks) || []), ...((b && b.bookmarks) || [])]) {
      const entry = clean(raw);
      if (!entry.url) continue;
      byUrl.set(entry.url, byUrl.has(entry.url) ? newer(byUrl.get(entry.url), entry) : entry);
    }
    const bookmarks = [...byUrl.values()]
      .filter((entry) => !(now && entry.deleted && now - entry.modified >= KEEP_REMOVED_FOR))
      .sort(inOrder);

    const devices = {};
    for (const source of [(a && a.devices) || {}, (b && b.devices) || {}]) {
      for (const [id, device] of Object.entries(source)) {
        if (!devices[id] || (Number(device.updated) || 0) > (Number(devices[id].updated) || 0)) devices[id] = device;
      }
    }
    for (const [id, device] of Object.entries(devices)) {
      if (now && now - (Number(device.updated) || 0) >= KEEP_DEVICES_FOR) delete devices[id];
    }
    return { app: "BelloBook", version: 1, bookmarks, devices };
  }

  // Chrome's bookmark tree (chrome.bookmarks.getTree) as a flat list with folder paths.
  function flatten(tree) {
    const entries = [];
    const walk = (node, folder) => {
      for (const child of node.children || []) {
        if (child.url) {
          // Bookmarklets and Chrome's own pages mean nothing outside Chrome.
          if (!/^(https?|ftp|file):/i.test(child.url)) continue;
          entries.push({ id: child.id, url: child.url, title: child.title || "", folder, added: Math.round((child.dateAdded || 0) / 1000) });
        } else {
          walk(child, [...folder, child.title || "Folder"]);
        }
      }
    };
    for (const top of (tree[0] && tree[0].children) || []) {
      if (top.id === ROOTS.bar) walk(top, [BAR]);
      else if (top.id === ROOTS.mobile) walk(top, [MOBILE]);
      else walk(top, []); // "Other bookmarks" is the top level
    }
    return entries;
  }

  // Where a folder path lives in Chrome: which built-in folder, and the folders below it.
  function placement(folder) {
    const names = folder || [];
    if (names[0] === BAR) return { root: ROOTS.bar, names: names.slice(1) };
    if (names[0] === MOBILE) return { root: ROOTS.mobile, names: names.slice(1) };
    return { root: ROOTS.other, names };
  }

  // This browser's side of the file: what is bookmarked now, compared with what was there at
  // the last sync (`known`: address -> {title, folder, modified, deleted}). Anything new or
  // changed is stamped `now`; anything that has gone becomes a removal marker.
  function localDocument(current, known, device, now) {
    const bookmarks = [];
    const seen = new Set();
    for (const entry of current) {
      if (seen.has(entry.url)) continue; // the same address bookmarked twice counts once
      seen.add(entry.url);
      const before = known[entry.url];
      const unchanged = before && !before.deleted && before.title === entry.title && path(before) === path(entry);
      // A bookmark seen for the first time keeps the date it was made, so something removed
      // elsewhere since then stays removed.
      const modified = unchanged ? before.modified : before ? now : entry.added || now;
      bookmarks.push({ url: entry.url, title: entry.title, folder: entry.folder, added: entry.added || now, modified, deleted: false });
    }
    for (const [url, before] of Object.entries(known)) {
      if (seen.has(url)) continue;
      const modified = before.deleted ? before.modified : now;
      bookmarks.push({ url, title: "", folder: [], added: modified, modified, deleted: true });
    }
    const devices = {};
    devices[device.id] = { name: device.name, kind: "chrome", updated: now, tabs: device.tabs || [] };
    return { app: "BelloBook", version: 1, bookmarks: bookmarks.sort(inOrder), devices };
  }

  // What to do to Chrome's bookmarks so they match the merged file.
  function plan(merged, current) {
    const here = new Map();
    for (const entry of current) {
      if (!here.has(entry.url)) here.set(entry.url, []);
      here.get(entry.url).push(entry);
    }
    const steps = { create: [], remove: [], rename: [], move: [] };
    for (const entry of merged.bookmarks) {
      const nodes = here.get(entry.url) || [];
      if (entry.deleted) {
        for (const node of nodes) steps.remove.push({ id: node.id, url: entry.url });
      } else if (nodes.length === 0) {
        steps.create.push(entry);
      } else {
        const node = nodes[0];
        if (node.title !== entry.title) steps.rename.push({ id: node.id, title: entry.title });
        if (path(node) !== path(entry)) steps.move.push({ id: node.id, folder: entry.folder });
      }
    }
    return steps;
  }

  // What to remember until the next sync.
  function remember(merged) {
    const known = {};
    for (const entry of merged.bookmarks) {
      known[entry.url] = { title: entry.title, folder: entry.folder, modified: entry.modified, deleted: entry.deleted };
    }
    return known;
  }

  // True when writing `merged` back would change nothing that matters: the bookmarks are the
  // same and this device's tabs are the same. (A device's "last seen" time alone isn't worth
  // an upload.)
  function sameAsRemote(remote, merged, deviceId) {
    if (!remote) return false;
    const list = (doc) => JSON.stringify((doc.bookmarks || []).map(clean).sort(inOrder));
    const tabs = (doc) => JSON.stringify(((doc.devices || {})[deviceId] || {}).tabs || null);
    const ids = (doc) => JSON.stringify(Object.keys(doc.devices || {}).sort());
    return list(remote) === list(merged) && tabs(remote) === tabs(merged) && ids(remote) === ids(merged);
  }

  // The address of the shared file inside a folder address.
  function fileUrl(folderUrl) {
    return folderUrl.replace(/\/+$/, "") + "/" + encodeURIComponent(FILE_NAME);
  }

  const api = { FILE_NAME, BAR, MOBILE, ROOTS, newer, inOrder, merge, flatten, placement, localDocument, plan, remember, sameAsRemote, fileUrl };
  root.BelloBookSync = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
