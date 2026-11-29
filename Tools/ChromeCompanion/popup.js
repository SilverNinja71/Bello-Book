const status = document.getElementById("status");

function show(result) {
  if (!result) return;
  const when = result.at ? new Date(result.at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) : "";
  status.textContent = result.message + (when ? ` (${when})` : "");
  status.className = result.ok ? "" : "problem";
}

// Tabs open in BelloBook (and in other browsers running the companion).
async function listDevices() {
  const stored = await chrome.storage.local.get(["devices", "deviceId", "status"]);
  show(stored.status);
  const holder = document.getElementById("devices");
  holder.textContent = "";
  for (const [id, device] of Object.entries(stored.devices || {})) {
    if (id === stored.deviceId || !(device.tabs || []).length) continue;
    const heading = document.createElement("h2");
    heading.textContent = "Open on " + device.name;
    const list = document.createElement("ul");
    for (const tab of device.tabs.slice(0, 12)) {
      // Only web pages are opened: the file comes from a server and isn't to be trusted with more.
      if (!/^https?:/i.test(tab.url)) continue;
      const item = document.createElement("li");
      const link = document.createElement("a");
      link.textContent = tab.title || tab.url;
      link.title = tab.url;
      link.href = "#";
      link.addEventListener("click", (event) => {
        event.preventDefault();
        chrome.tabs.create({ url: tab.url });
      });
      item.appendChild(link);
      list.appendChild(item);
    }
    holder.append(heading, list);
  }
}

document.getElementById("sync").addEventListener("click", async () => {
  status.textContent = "Syncing…";
  status.className = "";
  show(await chrome.runtime.sendMessage({ type: "sync" }));
  listDevices();
});
document.getElementById("options").addEventListener("click", (event) => {
  event.preventDefault();
  chrome.runtime.openOptionsPage();
});
listDevices();
