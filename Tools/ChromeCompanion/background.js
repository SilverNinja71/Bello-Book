// BelloBook Companion: keeps Chrome's bookmarks and open tabs in step with the browser in
// BelloBook. Chrome's own sync is closed to other browsers, so the two meet at a file,
// "BelloBook Browser.json", in a folder you choose on a WebDAV or self-hosted server: the same
// folder BelloBook syncs its notebooks with. The rules are in sync-core.js.
importScripts("sync-core.js");

const Sync = self.BelloBookSync;
const PERIODIC = "bellobook-periodic";
const SOON = "bellobook-soon";

const now = () => Math.round(Date.now() / 1000);

async function settings() {
  const stored = await chrome.storage.local.get(["folderUrl", "username", "password", "deviceName", "deviceId"]);
  if (!stored.deviceId) {
    stored.deviceId = "chrome-" + crypto.randomUUID();
    await chrome.storage.local.set({ deviceId: stored.deviceId });
  }
  return stored;
}

function headers(config, extra) {
  const all = Object.assign({}, extra);
  if (config.username || config.password) {
    // Basic auth, with the name and password as UTF-8.
    const bytes = new TextEncoder().encode(`${config.username || ""}:${config.password || ""}`);
    all.Authorization = "Basic " + btoa(String.fromCharCode(...bytes));
  }
  return all;
}

async function openTabs() {
  const tabs = await chrome.tabs.query({});
  return tabs
    .filter((tab) => /^https?:/i.test(tab.url || "") && !tab.incognito)
    .map((tab) => ({ url: tab.url, title: tab.title || "" }));
}

// Finds (or makes) the Chrome folder for a folder path and returns its id.
async function folderId(folder) {
  const place = Sync.placement(folder);
  let parent = place.root;
  for (const name of place.names) {
    const children = await chrome.bookmarks.getChildren(parent);
    const found = children.find((child) => !child.url && child.title === name);
    parent = found ? found.id : (await chrome.bookmarks.create({ parentId: parent, title: name })).id;
  }
  return parent;
}

async function apply(steps) {
  for (const step of steps.remove) {
    try { await chrome.bookmarks.remove(step.id); } catch (_) { /* already gone */ }
  }
  for (const entry of steps.create) {
    await chrome.bookmarks.create({ parentId: await folderId(entry.folder), title: entry.title, url: entry.url });
  }
  for (const step of steps.rename) {
    await chrome.bookmarks.update(step.id, { title: step.title });
  }
  for (const step of steps.move) {
    await chrome.bookmarks.move(step.id, { parentId: await folderId(step.folder) });
  }
}

let running = null;

// One sync at a time; a request that arrives while one is running waits for it and reuses it.
function syncNow() {
  if (!running) running = runSync().finally(() => { running = null; });
  return running;
}

async function runSync() {
  const config = await settings();
  if (!config.folderUrl) {
    return report({ ok: false, message: "Choose your sync folder in the companion's options first." });
  }
  const address = Sync.fileUrl(config.folderUrl);
  try {
    // 1. What the shared file says now. No file yet is fine: this sync creates it.
    let remote = null;
    const response = await fetch(address, { headers: headers(config), cache: "no-store" });
    if (response.ok) {
      try { remote = await response.json(); } catch (_) { throw new Error("The shared file isn't valid. Delete it and let BelloBook write it again."); }
    } else if (response.status !== 404) {
      throw new Error(response.status === 401 || response.status === 403
        ? "The server refused the name and password."
        : `The server answered ${response.status}.`);
    }

    // 2. What Chrome has, against what it had at the last sync.
    const stored = await chrome.storage.local.get(["known"]);
    const current = Sync.flatten(await chrome.bookmarks.getTree());
    const device = { id: config.deviceId, name: config.deviceName || "Chrome", tabs: await openTabs() };
    const local = Sync.localDocument(current, stored.known || {}, device, now());

    // 3. Combine, bring Chrome into line, and remember the result.
    const merged = Sync.merge(local, remote || {}, now());
    const steps = Sync.plan(merged, current);
    await apply(steps);
    await chrome.storage.local.set({ known: Sync.remember(merged), devices: merged.devices });

    // 4. Write the file back if it would change.
    if (!Sync.sameAsRemote(remote, merged, config.deviceId)) {
      const put = await fetch(address, {
        method: "PUT",
        headers: headers(config, { "Content-Type": "application/json" }),
        body: JSON.stringify(merged, null, 2)
      });
      if (!put.ok) throw new Error(`The server answered ${put.status} when saving.`);
    }
    const live = merged.bookmarks.filter((entry) => !entry.deleted).length;
    const changed = steps.create.length + steps.remove.length + steps.rename.length + steps.move.length;
    return report({ ok: true, message: `${live} bookmarks in step` + (changed ? `, ${changed} changed in Chrome just now.` : ".") });
  } catch (error) {
    const offline = error instanceof TypeError; // fetch couldn't reach the server at all
    return report({ ok: false, message: offline ? "Couldn't reach the sync folder. Check its address and that Chrome may access it." : error.message });
  }
}

async function report(status) {
  status.at = Date.now();
  await chrome.storage.local.set({ status });
  return status;
}

// Changes are gathered up: a burst of bookmark or tab events leads to one sync shortly after.
function soon() {
  chrome.alarms.create(SOON, { delayInMinutes: 0.5 });
}

chrome.runtime.onInstalled.addListener(() => {
  chrome.alarms.create(PERIODIC, { periodInMinutes: 10 });
  syncNow();
});
chrome.runtime.onStartup.addListener(() => {
  chrome.alarms.create(PERIODIC, { periodInMinutes: 10 });
  syncNow();
});
chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === PERIODIC || alarm.name === SOON) syncNow();
});

chrome.bookmarks.onCreated.addListener(soon);
chrome.bookmarks.onRemoved.addListener(soon);
chrome.bookmarks.onChanged.addListener(soon);
chrome.bookmarks.onMoved.addListener(soon);
chrome.tabs.onRemoved.addListener(soon);
chrome.tabs.onUpdated.addListener((_id, change) => {
  if (change.url || change.title) soon();
});

// The popup and the options page ask for a sync and wait for how it went.
chrome.runtime.onMessage.addListener((message, _sender, respond) => {
  if (message && message.type === "sync") {
    syncNow().then(respond);
    return true; // the answer comes later
  }
  return false;
});
