const fields = ["folderUrl", "username", "password", "deviceName"];
const status = document.getElementById("status");

function show(message, problem) {
  status.textContent = message;
  status.className = problem ? "problem" : "";
}

chrome.storage.local.get([...fields, "status"]).then((stored) => {
  for (const name of fields) document.getElementById(name).value = stored[name] || "";
  if (stored.status) show(stored.status.message, !stored.status.ok);
});

document.getElementById("save").addEventListener("click", async () => {
  const values = {};
  for (const name of fields) values[name] = document.getElementById(name).value.trim();

  let origin;
  try {
    origin = new URL(values.folderUrl).origin;
  } catch (_) {
    return show("That folder address isn't a web address. It should start with https://", true);
  }
  // Chrome only lets the extension talk to servers you have allowed. Asking has to happen
  // here, in answer to the click.
  const allowed = await chrome.permissions.request({ origins: [origin + "/*"] });
  if (!allowed) return show("Chrome needs your permission to reach that server.", true);

  await chrome.storage.local.set(values);
  show("Syncing…", false);
  const result = await chrome.runtime.sendMessage({ type: "sync" });
  show(result ? result.message : "Saved.", result ? !result.ok : false);
});
