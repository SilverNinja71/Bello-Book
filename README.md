# BelloBook

BelloBook is a free, privacy-first handwriting and note-taking app for iPad, with a Mac app that syncs with it. It has document and freeform canvases, on-device handwriting-to-text conversion, a checker that follows your work line by line, scratch-out gestures, spaced-repetition active recall, PDF annotation, and a fully customizable hand-drawn personalization kit. It's completely free, with no ads or subscriptions.

> BelloBook used to be called Parchment. The repository, the Xcode project, the `Parchment/` source folder and the `.parchment` file type keep the old name, so existing notebooks, links and sync folders carry on working.

BelloBook is a community project, and contributions of every size are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) to get started.

- **Write** with Apple Pencil on lined, grid, dotted, dotted-lined or blank paper.
  - **Document** pages grow downward as you write.
  - **Freeform** pages are an endless canvas.
- **Tools**: pen (ballpoint, pen, fountain), highlighter, eraser (whole stroke or pixel), lasso, ruler, undo/redo.
- **Type text**: pick the **Type** tool and tap anywhere to add a text box, using the on-screen keyboard or a hardware keyboard. On Document pages, text boxes span the page and wrap like paragraphs.
- **MyScript-style gestures**:
  - Scribble over ink to erase it (scratch-out).
  - Double-tap Apple Pencil to switch to the eraser.
  - Apple Pencil writes and your finger scrolls (turn on *Draw with Finger* to write with a finger).
- **Convert to text**: circle handwriting with the Convert tool and it becomes typed text. Recognition runs on the iPad with Apple's Vision framework, so it's free and private.
  - **Reflowing text**: on Document pages, converted text becomes a paragraph that spans the page and rewraps as it grows. Converting the line right below a paragraph continues that paragraph.
  - **Live Text**: while you write on a Document page, a chip at the bottom shows what BelloBook reads from your current line. Tap **Convert** to turn it into text in one step. Turn it off in Settings.
- **Solve math**: circle a handwritten calculation with the **Solve** tool. It handles + − × ÷, powers, square roots, percent, π and parentheses. You can fix misread symbols before solving. **Add Answer** writes "= answer" beside your handwriting; **Convert** types the whole thing.
- **Check your work as you write**: BelloBook reads each line and checks it against the line above.
  - Arithmetic and chained equalities (`12 × 3 + 4 = 36 + 4 = 40`), percentages, units (`5 m + 30 cm = 5.3 m`), and trig in degrees or radians.
  - Algebra, step by step: after `2x + 6 = 14`, the line `2x = 20` is flagged as a sign slip and `2x = 8` is offered instead. Expansions, quadratics with two solutions and `x = 2 or x = 3` are followed too.
  - Answers rounded to the places you wrote (`22/7 = 3.14`) count as right. One slip doesn't make the lines after it look wrong, and a new problem starts fresh.
  - In prose it catches repeated words and common slips such as "could of".
  - A badge in the margin shows each result. Tap **Fix** to correct a slip or **Add** to write an answer in. Turn the checker on or off with the seal button in the toolbar, or **Settings → Check Work As You Write**. It runs on the iPad.
- **Clean up diagrams**: circle rough shapes with the **Shapes** tool and BelloBook redraws them neatly in the same ink: straight lines (snapped level or upright when close), circles, ellipses, triangles, rectangles and polygons. Undo restores your original strokes.
- **Search inside handwriting**: the library search also finds words you wrote by hand and typed text. Tap a result to jump to that page. BelloBook reads your pages in the background on the iPad; the search index never leaves your device.
- **Study, built on active recall**:
  - **Recall Practice**: pick a subject or notebook. Each page appears with a timer so you can memorize it. Tap **Hide & Rewrite**, the page turns white, and you rewrite everything from memory. Tap **Done** to see the original and your rewrite side by side, then rate yourself 1–5.
  - **Flashcards (like Anki)**: decks with New and Due counts. You see the front, flip it, write the answer from memory, and tap a 1–5 rating at the bottom. **Done** then shows the correct answer next to yours.
  - Both use spaced repetition: anything you rate 1–2 comes back in the same session, and things you know come back after longer and longer gaps. Each rating button shows when you'll see it next.
  - **Checked for you**: after a rewrite, BelloBook compares it with the original, lists the key terms you recalled and missed, checks any calculations in it, and suggests a rating.
  - **Anki**: long-press a deck to **Export for Anki (.txt)**, or **Push to Anki** on your computer through the AnkiConnect add-on. Cards with `{{c1::cloze}}` text export as a prompt and its answer.
- **Textbook view**: typed text is shown as a formatted page, with Markdown headings, `> [!theorem]` style callouts, `#tags`, LaTeX (`$x^2$`, `$$…$$`) and `[[wiki-links]]` that open the notebook they name. Notebooks that link to this one are listed underneath. You can also export a notebook as Markdown.
- **Media & File Vault**: attach photos, audio, videos and documents to a page, preview them, and play audio in a mini player while you write. Attachments travel with the notebook when you sync or share it.
- **Covers**:
  - The two-pane **New Notebook** screen has the notebook details on the left and a live 3D cover you can tilt on the right.
  - Cover options: 8 named colors, 6 finishes (Smooth, Leather, Linen, Grid Emboss, Geometric, My Doodle), a **Cover Library** of 16 designs in 4 categories, or your own photo.
  - Change a cover any time: the palette button on a notebook card, **Customize Cover** when you long-press a notebook, or the palette button in the editor.
- **Paper**: Lined, Grid, Dotted, Blank and **Dotted-Lined**, a solid baseline with a dashed midline for neat handwriting. You pick paper from visual cards that show the real pattern.
- **Welcome to BelloBook**: on first launch, a 4-page hands-on notebook walks you through scratch-out, convert to text, paper styles and covers, with a pulsing spotlight on each tool.
- **Subjects**: a Notability-style sidebar files notebooks into subjects, and lets you study a whole subject at once.
- **Import PDFs** and write on them. Export any notebook as a PDF or as a `.parchment` file you can AirDrop.
- **Sync** to iCloud Drive, OneDrive, Google Drive, Dropbox, WebDAV/Nextcloud, your own self-hosted server, an Obsidian vault, or any storage app in the Files app (Box, pCloud, Proton Drive…). You sign in, then save notes in any folder you choose. You can **sync to several places at once**, and each one keeps a full copy. Flashcards, study progress, subjects and your drawn theme are backed up along with the notebooks.
- **A browser beside the page**: tap the globe in a notebook and a web browser opens next to what you're writing. It searches with Google, clips pages into Obsidian, shares bookmarks and tabs with Chrome, and you can restyle it down to drawing your own icons. See [Browse beside your notes](#5-browse-beside-your-notes).
- **Pwedo, a vault of Markdown notes**: typed notes kept as plain `.md` files, with links between notes, tables that work like a small spreadsheet, and sync to the same places as your notebooks, an Obsidian vault included. See [Pwedo, the vault](#7-pwedo-the-vault).
- **On a Mac**: the same app runs on a Mac and keeps in step with your iPad through the sync folder you choose. See [BelloBook on a Mac](#6-bellobook-on-a-mac).
- **In a browser**: a web version of the Work Checker, Textbook view and flashcards lives in [`docs/`](docs/). See [Try it in a browser](#4-try-it-in-a-browser).
- **Personalization Kit**: a sheet you draw on to replace the app's name, logo, toolbar icons, notebook covers and title lettering with your own drawings.

---

## 1. Put it on your iPad

### Option A — no Xcode: Swift Playgrounds on the iPad

Swift Playgrounds is Apple's free app that builds and runs real apps right on an iPad. It uses no space on your Mac.

1. On the iPad, install **Swift Playgrounds** from the App Store. BelloBook needs iPadOS 17 or later.
2. On a Mac, run `zsh Tools/make_playground.sh` to build `Playground/Parchment.swiftpm.zip`, then AirDrop the zip to the iPad. In Finder, right-click it → **Share** → **AirDrop**.
3. On the iPad, open the **Files** app → **Downloads**. Tap the zip to unzip it, then tap **Parchment**. It opens in Swift Playgrounds.
   - No AirDrop? Copy the zip into iCloud Drive on the Mac, then open it from Files on the iPad.
4. Tap **Run** (▶). The first build takes a minute. Tap the full-screen button to use it like a normal app.

Your notebooks are saved inside BelloBook between runs.

**Differences from an Xcode build:**
- BelloBook runs inside Swift Playgrounds, so it doesn't get its own Home Screen icon.
  - The fix is a paid Apple Developer account. Then, in Swift Playgrounds, tap **App Settings → Upload to App Store Connect** and install it from TestFlight.
- Files can't open in BelloBook straight from AirDrop or other apps. Use the **Import** button in the library instead.
- In the browser pane, only `https://` pages load. Plain `http://` pages, and a server or Anki on your own network, need the Xcode build.
- When a web page asks for a file, choose **Photo Library** or **Choose File**, not **Take Photo or Video**: the Playgrounds build has no permission to use the camera, and iPadOS closes an app that tries. (Adding the Camera and Microphone capabilities in Swift Playgrounds' **App Settings** fixes that; the Xcode build already has them.)

If you change the code on the Mac, rebuild the package and AirDrop the new zip:

```bash
zsh Tools/make_playground.sh
```

No Mac? `Tools/make_playground.py` builds the same zip on any computer with Python 3:

```bash
python3 Tools/make_playground.py
```

### Option B — Xcode on a Mac

You need **Xcode 16 or newer**. It needs about 40 GB of free space. Xcode can also live on an external SSD: download it from <https://developer.apple.com/download/applications/> and expand it onto the drive.

1. Open `Parchment.xcodeproj` in Xcode.
2. Click the **Parchment** project → **Parchment** target → **Signing & Capabilities**:
   - **Team**: choose your Apple Account. A free account works, but the app expires after 7 days. A paid developer account lasts a year.
   - **Bundle Identifier**: change `com.example.parchment` to something unique, e.g. `com.yourname.parchment`.
3. Plug in your iPad and trust the Mac. Turn on **Settings → Privacy & Security → Developer Mode** on the iPad.
4. Pick your iPad at the top of Xcode and press **Run** (⌘R).

The Xcode build gets its own Home Screen icon. AirDropped kits and `.parchment` files also open in it directly.

## 2. Personalize it (AirDrop the kit)

The kit is already generated in [`Kit/`](Kit/):

| File | What it's for |
| --- | --- |
| `BelloBook Personalization Kit.parchmentkit` | AirDrop this to your iPad. It opens straight in BelloBook. |
| `BelloBook Personalization Kit (preview).pdf` | The same pages as a regular PDF, to preview or print. |

Every box shows BelloBook's current look faintly — the standard icon, the "BelloBook" title, the app logo, the cover colors and each letter — so you can see what you're replacing. Trace over it, change it, or ignore it; only your ink is used.

It has 5 pages and 107 boxes:

1. **Your mark & toolbar**: the app's name, a logo, and 18 icons (pen, highlighter, eraser, lasso, convert, ruler, undo, redo, add page, pages, share, more, library, new notebook, import PDF, sync, settings, delete).
2. **Covers & doodles**: 6 notebook covers and a doodle for the empty library.
3. **A–Z**: your capital letters.
4. **a–z, 0–9**: your lowercase letters and numbers. BelloBook uses these to write notebook titles in your handwriting.
5. **Study & subjects**:
   - 12 more icons (study, flashcards, recall, timer, flip, hide, show answer, done, next, subjects, deck, all notes)
   - your own **1–5 rating buttons**
   - a doodle for **"All caught up!"**

**How to use it:**

1. Install BelloBook on the iPad first (step 1).
2. AirDrop a kit file to the iPad:
   - **Swift Playgrounds (Option A):** AirDrop the **preview PDF**. Save it to Files, then in BelloBook tap **Import** and choose it. BelloBook recognizes it as a kit.
   - **Xcode build (Option B):** AirDrop the `.parchmentkit` file. It opens straight into BelloBook.
3. It opens as a notebook with a **Kit** badge. Draw inside each dashed box. Ink outside a box is ignored.
4. Tap **Apply to BelloBook**. Your drawings replace the standard look right away. You can edit the kit and apply again any time.

No AirDrop handy? Go to **Settings → Personalize BelloBook → Start a Personalization Kit** on the iPad.

**Drew it in Procreate (or another app)?**
1. Export each finished page as a PNG, JPEG or PDF. Export the whole page at its full size, with your drawing on top of the kit.
2. In BelloBook, go to **Settings → Personalize → Import Pages Drawn in Procreate or Other Apps** and pick the files.
3. BelloBook works out which page each one is and keeps only your ink. Boxes you left empty keep BelloBook's standard look.

Darker ink works best. Very pale colors can get filtered out along with the faint guides.

If you leave the logo box empty, BelloBook uses its standard logo in its own colors.

Under Settings → Personalize you can also:
- turn your icons or handwritten titles on and off
- keep your ink colors on icons
- reset to the standard look

The two kit files in `Kit/` were generated before the app was renamed, so their pages still say "Parchment". They work as they are; regenerating them brings the wording up to date.

To regenerate the kit, or after changing its layout (`Parchment/Personalization/KitLayout.swift`):

```bash
swiftc -O -o /tmp/kitgen Tools/KitGen/*.swift Parchment/Personalization/KitLayout.swift Parchment/Personalization/KitPDFRenderer.swift Parchment/Model/Notebook.swift && /tmp/kitgen Kit
```

## 3. Turn on sync

On the iPad: **Settings → Sync**, then tap a service.

| Service | Sign-in | Developer setup |
| --- | --- | --- |
| **iCloud Drive** | The Apple Account already on the iPad. Pick any folder. | None |
| **Other Apps** (Box, pCloud, Proton Drive, Synology…) | Inside that provider's own app. Then pick any of its folders in the Files picker. | None |
| **WebDAV / Nextcloud** | Server address, username, app password | None |
| **BelloBook / Amphi Server** | Your own server's address, with a username and password if it needs them | None |
| **Obsidian Vault** | Pick your vault's folder in the Files picker | None |
| **OneDrive** | Microsoft sign-in page | Free app ID, see below |
| **Google Drive** | Google sign-in page | Free app ID, see below |
| **Dropbox** | Dropbox sign-in page | Free app key, see below |

After signing in you can browse your folders, make a new one, and tap **Save Notes in "…"**.

Each notebook is saved as one `.parchment` file in that folder, with its Media Vault attachments inside. Flashcards, study progress, subjects and your drawn theme go in one more file, `Parchment Library.parchmentlibrary`.

**How sync works:**
- Notebooks you change on the iPad are uploaded.
- Files changed somewhere else (like another iPad) are downloaded.
- If a notebook changed in both places, the cloud copy is kept as "(conflict)" so nothing is lost.
- Deleting a notebook on the iPad never deletes the cloud copy.
- When *Sync Automatically* is on, BelloBook syncs 15 seconds after you stop writing, and again when you open or leave the app.
- Turn on *Also Save PDF Copies* to save a readable PDF next to each notebook.
- Once you have used the browser, its bookmarks and open tabs are saved alongside as `BelloBook Browser.json` (see [Browse beside your notes](#5-browse-beside-your-notes)).
- The first time an iPad syncs with a place that already has flashcards and study progress, the two are merged, so nothing made on either side is lost.

**Your own server (BelloBook / Amphi Server):**
- Use an `https://` address. Plain `http://` is only accepted for a server on your own network (`localhost`, a `.local` name, or a private address such as `192.168.x.x`), because the password is sent with every request.
- BelloBook lists files with `GET <address>/notes`, which must answer with a JSON array of `{ "id", "name", "path", "isFolder", "modified", "size" }`, and reads and writes each file with `GET` and `PUT` at `<address>/<path>`.

**Obsidian Vault:**
- Besides the `.parchment` backups, each notebook's typed text is written into the vault as a Markdown note (`<title>.md`) with YAML frontmatter, so it opens in Obsidian with its `[[wiki-links]]`, callouts, tags and LaTeX.
- This goes one way: a note is rewritten when its notebook changes on the iPad, so edit in BelloBook, not in the note. Handwriting stays in the `.parchment` file.
- BelloBook only ever replaces notes it wrote. If the vault already has a note with a notebook's name, the notebook's note gets a number after its name instead.

OneDrive, Google and Dropbox each need you to register BelloBook once with them, for free. Each one gives you an ID to paste into [`Parchment/Sync/CloudCredentials.swift`](Parchment/Sync/CloudCredentials.swift). These are public IDs and BelloBook never uses client secrets. Until you add an ID, tapping that service explains what's missing.

### OneDrive (Microsoft)

1. Go to <https://entra.microsoft.com> → **App registrations** → **New registration**.
2. **Name**: BelloBook. **Supported account types**: *Accounts in any organizational directory and personal Microsoft accounts*.
3. Leave the Redirect URI blank and click **Register**. Then go to **Authentication → Add a platform → Mobile and desktop applications** and tick the redirect URI that looks like `msal<your client ID>://auth`.
4. **API permissions** → Add → Microsoft Graph → *Delegated* → `Files.ReadWrite`, `User.Read`, `offline_access`.
5. Copy the **Application (client) ID** into `oneDriveClientID`.

### Google Drive

1. Go to <https://console.cloud.google.com> and create a project.
2. **APIs & Services → Library** → enable **Google Drive API**.
3. **OAuth consent screen**:
   - choose **External** and fill in the app name
   - add the scope `https://www.googleapis.com/auth/drive`
   - add your own Google account under **Test users**
4. **Credentials → Create credentials → OAuth client ID** → type **iOS** → enter `com.example.parchment` (or your own bundle ID).
5. Copy the **Client ID** (ends in `.apps.googleusercontent.com`) into `googleClientID`.

> Google treats full-Drive access as a "restricted" scope. It works right away for up to 100 test users. To publish publicly, Google requires a verification review.
>
> To avoid that, you can switch the scope in `GoogleDriveProvider.swift` to `drive.file`. The catch: BelloBook could then only see folders it created itself.

### Dropbox

1. Go to <https://www.dropbox.com/developers/apps> → **Create app** → *Scoped access* → **Full Dropbox** → name it.
2. On the **Permissions** tab, tick these and click **Submit**:
   - `account_info.read`
   - `files.metadata.read`
   - `files.content.read`
   - `files.content.write`
3. On the **Settings** tab, copy the **App key** into `dropboxAppKey`.
4. If Dropbox reports an invalid redirect URI when you sign in, add `db-<APP KEY>://2/token` under **OAuth 2 → Redirect URIs**.

Development apps work for up to 500 users. Apply for production in the console when you're ready to share it widely.

## 4. Try it in a browser

[`docs/index.html`](docs/index.html) is a web version you can open without an iPad. With GitHub Pages turned on it is at <https://silverninja71.github.io/Parchment/>.

- **Work Checker** on typed lines, with the same checks as the iPad app, plus **Fix Slips** to apply every correction at once.
- **Textbook View** with Markdown, callouts, wiki-links and LaTeX (KaTeX when online, a plain-text fallback offline).
- **Anki Cards** with spaced repetition, cloze cards, `.txt` export and AnkiConnect.
- **Obsidian Sync**: pick a vault folder (Chrome, Edge or Arc) to write every notebook as Markdown and read the vault's notes back in. In any browser you can import `.md` files and download a notebook as Markdown.
- **Media Vault**, pen and highlighter ink, and **Export PDF**, which prints just the page.

Everything is saved in the browser's own storage, so it is still there after a reload. To move it or back it up, open **Server Sync**:
- **Download .bellobook.json** saves the whole library as one file, and **Restore from File** reads one back.
- **Save & Upload** sends that file to your own server with `PUT <address>/BelloBook-Library.bellobook.json`, and **Fetch from Server** reads it back and merges it in. The server has to allow requests from the page (CORS).

The web version keeps its own library; it does not read `.parchment` files from the iPad app.

## 5. Browse beside your notes

In a notebook, tap the **globe** in the top bar. The browser opens beside the page; drag the bar between them to resize it, and tap the globe again to close it. It stays open as you move between notebooks, and its tabs are still there next time.

This is BelloBook's own browser. It is not Chrome: like every browser on iPad it is built on the web engine iPadOS provides (WebKit). Type words in the address bar to search with **Google**, or an address to go straight there. You can switch to DuckDuckGo, Bing, Brave Search or any search address under **Browser Settings → Search**.

**Tabs, three ways** (browser menu → Top / Vertical / Tree Tabs):
- **Top**: a strip of tabs above the page.
- **Vertical**: a list down the side.
- **Tree**: a list down the side where a tab opened from a link sits under the tab it came from. Tap the arrow to fold away everything under a tab. Long-press a tab to move it in or out a level, pin it, or close it together with the tabs under it.

**Make it yours** (browser menu → Browser Settings):
- **Layout**: which side of the page the browser sits on, which side the tab list sits on and how wide it is, toolbar at the top or bottom, compact or comfortable spacing, rounded, pill or square tabs, and lines, dots or plain indents for the tree.
- **Look**: seven color sets, or pick your own accent, toolbar and selected-tab colors.
- **Draw Your Own Theme**: draw each toolbar icon, a backdrop that runs across the toolbar, and a picture for the start page, with Apple Pencil. Your drawings replace the standard look right away and can be redrawn any time.

**Clipping to Obsidian.** Tap the **paperclip** to clip the page you're on. BelloBook finds the article, turns it into Markdown and shows you the note before it goes anywhere. Select text first to clip just that. Notes are built by [Obsidian Web Clipper](https://obsidian.md/clipper) templates, and BelloBook reads them with the extension's own template engine: the same `{{variables}}`, `|filters`, `{% if %}` and `{% for %}` logic, properties and triggers, and the same default template, so a clip made here looks like one made with the extension on your computer.
- **Send it to** the **Obsidian app** (handed over on the clipboard, the way Web Clipper does it), straight into your **vault folder** (if an Obsidian Vault is one of your sync places; Obsidian doesn't need to be open), onto the **notebook page** beside the browser as a quote with its source, or out through the **share sheet** as a `.md` file.
- **Your Web Clipper templates work here.** In the extension, go to Settings → Templates → ⋯ → **Export**, get the `-clipper.json` file onto the iPad, and import it under **Browser Settings → Clipping Templates**. You can also edit templates on the iPad and export them back.
- **Highlights**: select text, then browser menu → **Highlight Selection**. Highlights are remembered per page, shown again when you come back, written into clips as `==highlighted==`, and available to templates as `{{highlights}}`.
- **Linked to your notebook**: with *Link Clips to the Open Notebook* on, each clip gets a `notebook` property pointing at the notebook you had open, which is its own note in the vault if you sync with an Obsidian Vault.
- If Obsidian says it can't read the clipboard, open iPad **Settings → Apps → Obsidian** and set **Paste from Other Apps** to **Allow**.
- If a template has a mistake in it (a missing `}}`, say), the clip sheet tells you what and where.
- Not covered: Web Clipper's AI Interpreter prompts are left blank, the `html_to_json` and `remove_html` filters do nothing, `markdown` only converts HTML that came from the page, and pictures are linked to where they live on the web, not copied. BelloBook finds the article with its own reader, so the body can differ a little from the extension's on unusual pages.

**Chrome.** Google keeps Chrome's own sync closed to other browsers, so no other browser can sign in to it. BelloBook shares with Chrome in two other ways:
- **Once, by file**: in Chrome open Bookmark Manager → ⋮ → **Export bookmarks**, then **Browser Settings → Google Chrome → Import Bookmarks from Chrome**. **Export Bookmarks for Chrome** makes a file Chrome can import.
- **Kept in step, with the companion extension**: BelloBook writes its bookmarks and open tabs to a small file, `BelloBook Browser.json`, in each place it syncs with. The **BelloBook Companion** extension in [`Tools/ChromeCompanion`](Tools/ChromeCompanion) makes Chrome read and write the same file, so a bookmark added, renamed, moved or removed in one browser follows in the other, and each shows the other's open tabs.
  1. Sync BelloBook with a folder Chrome can reach by web address: **WebDAV / Nextcloud** or your own server (section 3).
  2. In Chrome open `chrome://extensions`, turn on **Developer mode**, choose **Load unpacked** and pick the `Tools/ChromeCompanion` folder.
  3. Open the extension's **Options**, enter the same folder address, username and password you gave BelloBook, and choose **Save & Sync**.
- What is shared is bookmarks and open tabs. History, passwords and site sign-ins are not shared in either direction. Turn off **Share My Open Tabs** to keep this iPad's tabs out of the file. A bookmark removed in one browser is removed in the other for up to 90 days afterwards; a browser that hasn't synced for longer than that brings its old bookmarks back.

Cookies, cached pages and history stay on the iPad and are cleared with **Browser Settings → Clear Browsing Data**.

---

## 6. BelloBook on a Mac

The Mac app is the iPad app built for the Mac (Mac Catalyst), so it has the same notebooks, tools, study features and browser pane. It needs macOS 14 (Sonoma) or later and runs on Apple silicon and Intel Macs. It is new: if something doesn't behave, please open an issue.

**Build and run it**

1. Open `Parchment.xcodeproj` in Xcode 16 or newer.
2. Under **Signing & Capabilities**, choose your **Team** (the same step as for the iPad; a free Apple Account works). The Mac app needs it to keep sign-ins and server passwords in the keychain.
3. At the top of the Xcode window, choose **My Mac (Mac Catalyst)** as the place to run, and press **Run** (⌘R).
4. To keep the app, choose **Product → Archive**, then **Distribute App → Custom → Copy App**, and drag **BelloBook** into Applications.

**Sync it with your iPad**

The two sync with each other by syncing with the same place.

1. On the iPad: **Settings → Sync → iCloud Drive**, choose or make a folder (say, *BelloBook*), and tap **Save Notes in "BelloBook"**.
2. On the Mac: **BelloBook → Settings… (⌘,) → Sync → iCloud Drive**, and choose the same folder.
3. Each one downloads what the other has. Notebooks, flashcards, study progress, subjects, your drawn theme, and the browser's bookmarks and open tabs all travel.

Any other sync place works the same way (WebDAV, your own server, OneDrive, Google Drive, Dropbox): connect both devices to the same folder.

When changes travel:
- when you close a notebook, and when you leave the app (on a Mac, when you switch to another app);
- on a Mac, half a minute after you stop writing, even with the notebook still open;
- every five minutes while the app is open, to pick up what the other device did;
- whenever you choose **File → Sync Now** (⌘S).

Good to know:
- iCloud Drive takes a little while to carry a file from one device to the other; BelloBook can only see it once it has arrived. Give it a moment before you carry on with the same notebook on the other device.
- A notebook that is open on screen is never replaced under your hands. If the other device changed it, a banner says so; close the notebook to load the newer version.
- If the same notebook is changed on both devices before they sync, both versions are kept, one of them marked "(conflict)". Nothing is merged page by page.
- Deleting a notebook on one device doesn't delete it on the other, or in the sync folder.
- Quitting the Mac app straight after writing leaves the last half minute's work to be sent the next time it opens.
- If you pick a different folder later, BelloBook starts over with it as with a first sync: it compares what is there with what you have and keeps both.

**What's different on a Mac**

- There is no Apple Pencil, so the mouse or trackpad is the pen: press and drag to write. Scroll with two fingers or the scroll wheel. Lines come out at an even width, since a mouse doesn't feel pressure.
- Because the pointer is the pen, clicking typed text writes on it. To edit typed text, choose the **Text** tool and click it.
- Zoom with a pinch on a trackpad, or with **Page → Zoom In / Zoom Out / Fit Width** (⌘=, ⌘−, ⌘0).
- What a swipe on a row does on iPad (delete, remove), a right-click does on a Mac.
- Exporting shows **Save to Folder…** and **Share…** in place of the iPad's share sheet.
- It is meant to be used in one window. The menu bar has **Sync Now** (⌘S) and **Settings…** (⌘,), and ⌘K opens the command palette.
- Double-click a `.parchment` file or a Personalization Kit in Finder to open it.
- The browser pane asks for pages as a Mac does (the desktop versions), and hands clips to Obsidian for Mac.

## 7. Pwedo, the vault

**Pwedo** is BelloBook's vault: a folder of plain Markdown notes, beside your handwritten notebooks. Open it from the sidebar. The notes are ordinary `.md` files, so any Markdown app can read them, and nothing about them is locked to BelloBook. It is new: if something doesn't behave, please open an issue.

**The screen.** Files and folders are on the left, the note you are in is in the middle with your other open notes as tabs, and on the right are the note's outline, the notes that link to it, the notes it links to, and the vault's tags. The search box finds notes by name, by words, or by `#tag`.

**Two ways to see a note**, switched at the top:
- **Rich** shows the note as it reads: headings, lists with boxes you can tick, callouts, properties, and tables as grids. Tap any piece to edit it, and use the bar above for bold, headings, lists, links, tables and callouts.
- **Markdown** shows the file exactly as it is written, in one plain text box.

Both edit the same text. Nothing is stored anywhere else.

**Linking.** Write `[[Note name]]` to link to a note, or `[[Note name|shown words]]`. Tapping a link opens the note, and makes it if it isn't there yet.

**Tables are small spreadsheets.** Tap a cell to type. Columns are lettered and rows numbered, as in a spreadsheet, with the header as row 1. A cell that starts with `=` is a formula: `=B2*C2`, `=SUM(B2:B9)`, and also `AVERAGE`, `MIN`, `MAX` and `COUNT`. A column's letter opens a menu to sort, align, add or delete; a row's number does the same for rows. In the file the table stays an ordinary Markdown table, so other apps show it as one (they show a formula as written, not its answer). A `.csv` file in the vault opens as one big table.

**Pictures.** Tap the photo button in the formatting bar to add a picture from your photo library or from a file. It is kept in the vault's **Attachments** folder and written into the note the way Obsidian does it, `![[Picture.jpg]]`, so both apps show it.
- `![[Picture.jpg|300]]` shows it 300 points wide. `![a caption](Picture.jpg)` and `![](https://…)` (a picture on the web) work too.
- Pictures show in Rich view, in paragraphs. In lists, quotes and tables they stay as text.
- Big photos are shrunk to 2400 points across and saved as JPEG, so the vault stays quick to sync. PNG, JPEG, GIF, HEIC, WebP, BMP and TIFF files already in a vault are shown as they are.
- Pictures are listed with the notes on the left (tap one to see it), and they sync like notes.

**Graph.** The dots button at the top shows the vault as a graph: every note a dot, every `[[link]]` a line, bigger dots for notes with more links. The open note and the notes it links with are yellow.
- Drag to move around, pinch (or use the − and + buttons) to zoom, and tap a dot to open its note.
- **Around This Note** shows only the notes within two links of the open one.
- Notes that are linked to but not written yet are dashed circles. Tap one to make the note. **Notes not written yet** hides them.

**Save a copy as** Markdown, plain text, a web page, a PDF, or the note's tables as a `.csv` spreadsheet, from the share button at the top. A web page or PDF carries the note's pictures inside it. **Import Files…** in the same menu brings Markdown, text, CSV and picture files in.

**Sync.** The vault syncs with every place under **Settings → Sync**, both ways:
- With an **Obsidian Vault**, the vault's own notes are Pwedo's notes: both apps open the very same files, and a change in either shows up in the other.
- Every other place (iCloud Drive, Google Drive, OneDrive, Dropbox, WebDAV, your own server) keeps the notes in a **BelloBook Vault** folder next to your notebooks. Connect an iPad and a Mac to the same place and they share one vault.
- If a note is changed in two places before a sync, both versions are kept, one marked "(conflict)".
- A note you delete or rename goes from iCloud Drive, an Obsidian vault, other Files-app folders and WebDAV too. Google Drive, OneDrive, Dropbox and your own server keep the old file, and it won't come back to this device.
- Deleted notes are kept in a hidden `.trash` folder inside the vault on the device.

On the device the vault is the **Pwedo** folder in BelloBook's own storage, which the Files app (iPad) shows under *On My iPad › BelloBook*.

Not there yet: attachments that aren't pictures (PDFs, audio), embedding one note inside another, Obsidian's plugins, canvases and bases, and saving as a Word or Google Docs file.

## How it's built

SwiftUI, PencilKit and WebKit, iPadOS 17+ and macOS 14+ (Mac Catalyst). There is one piece of third-party code: [knap](https://www.npmjs.com/package/knap), the template engine of Obsidian Web Clipper (MIT licence, with Day.js), which the browser uses to read clipping templates. It is bundled as text in `Parchment/Browser/ClipEngineBundle.swift` and runs in JavaScriptCore, with no access to the network, the page or your files. Nothing else comes from outside, and nothing is fetched when you build.

The project uses Xcode's synced folders, so any new `.swift` file you add under `Parchment/` is compiled automatically. One target builds both apps; the few places where the Mac differs ask `Platform.isMac` (`Parchment/App/Platform.swift`), and the Mac's permissions are in `Mac/BelloBook.entitlements`.

```
Parchment/
  App/              App entry, settings, opening AirDropped/imported files
  Model/            Notebook & page model, on-device storage, .parchment archive format
  Library/          Library grid, new notebook sheet, covers
  Editor/           Canvas (PencilKit), paper, toolbar, page list, scratch-out, convert-to-text,
                    Work Checker, Textbook view, Media Vault
  PDF/              PDF import, PDF rendering, PDF export
  Sync/             Sync engine + iCloud/Files, OneDrive, Google Drive, Dropbox, WebDAV and self-hosted
                    server providers, OAuth, Obsidian Markdown notes, library backup
  Settings/         Settings, Sync settings, folder browser, Personalize settings
  Study/            Recall practice, Anki-style flashcards, spaced-repetition scheduling, Anki export, audio deck
  Personalization/  Kit layout (shared with the Mac tool), kit PDF, extracting drawings, themed icons/text
  Browser/          The browser pane: tab tree, bookmarks, Chrome bookmark files and sync file, Obsidian Web
                    Clipper templates and their template engine, the page-reading script, web views, tab
                    layouts, theme studio, settings
Tools/              Mac command-line tools: kit generator, app icon generator, Swift Playgrounds packager,
                    and the tests
Tools/ChromeCompanion/  The Chrome extension that keeps Chrome's bookmarks and tabs in step with BelloBook
docs/               The web version, the privacy policy and the App Store listing
Kit/                The ready-to-AirDrop Personalization Kit
Playground/         Generated Swift Playgrounds package (Parchment.swiftpm + zip); don't edit, re-run the packager
```

**Storage**:
- On the iPad, each notebook is a folder: a manifest plus one PencilKit drawing per page, so saving a stroke only rewrites one small file.
- For sharing and sync, a notebook is packed into a single `.parchment` file. It's a binary property list holding the drawings, any PDF and the Media Vault attachments.

**Tests**: the Work Checker has a test suite for each engine. Run them after changing `Parchment/Editor/WorkChecker.swift`, `Parchment/Editor/InkTools.swift` or `docs/parchment-web.js`; the two engines are meant to give the same verdicts.

```bash
swiftc -parse-as-library -o /tmp/work_checker_test Tools/test_work_checker.swift Parchment/Editor/WorkChecker.swift Parchment/Editor/InkTools.swift && /tmp/work_checker_test
```

```bash
node Tools/test_web_checker.js
```

The browser's logic (tab tree, address bar, Chrome's bookmark file, sync, clipping templates) is kept free of UIKit so it can be tested the same way. The Chrome companion has to pass the same sync cases (`Tools/browser_sync_cases.json`), and the script that reads web pages is tested in a real browser.

```bash
swiftc -parse-as-library -o /tmp/browser_test Tools/test_browser.swift Parchment/Browser/BrowserModels.swift Parchment/Browser/AddressResolver.swift Parchment/Browser/ChromeBookmarks.swift Parchment/Browser/BrowserSyncDocument.swift Parchment/Browser/WebClipTemplate.swift Parchment/Browser/ClipScriptEngine.swift Parchment/Browser/ClipEngineBundle.swift Parchment/Browser/PageExtractorScript.swift && /tmp/browser_test
```

```bash
node Tools/test_chrome_companion.js
```

```bash
node Tools/test_page_extractor.js
```

The last one needs Playwright (`npm install playwright && npx playwright install chromium`).

The Swift browser test renders 280-odd templates through the bundled template engine and compares each with what Obsidian Web Clipper's engine gives (`Tools/clip_engine_cases.json`). On Linux it needs WebKitGTK's JavaScriptCore (`sudo apt install libjavascriptcoregtk-4.1-dev`) and two more flags right after `swiftc`: `-I Tools/CJavaScriptCore -Xcc -I/usr/include/webkitgtk-4.1`.

To move to a newer version of the template engine, change the version in `Tools/ClipEngine/package.json`, then rebuild the bundle and the cases, and run the browser test again:

```bash
cd Tools/ClipEngine && npm install && node build.mjs && node make_cases.mjs
```

## What's different from MyScript (for now)

MyScript's recognition engine is proprietary and paid. BelloBook uses Apple's built-in Vision recognition instead, which runs free and offline on the iPad. That affects a few things:
- **Math**: the Solve tool covers arithmetic written on one line. The Work Checker also follows equations with one unknown, such as linear and quadratic equations and expansions, one line at a time. Fractions written as stacked numbers, equations with several unknowns, and calculus aren't supported yet.
- **Diagrams** are cleaned up shape by shape. Arrows, connectors and text inside shapes aren't recognized yet.
- **Live Text** reads one line at a time and works best with clear, medium-sized handwriting.

Ideas and pull requests to improve any of these are very welcome.

## Publishing to the App Store

[docs/AppStore.md](docs/AppStore.md) has the full listing (name, description, keywords, screenshots, review notes) and a checklist. The privacy policy is [docs/privacy.html](docs/privacy.html); turn on GitHub Pages (Settings → Pages → `main` branch, `/docs` folder) to publish it at a public link.

Until OneDrive, Google Drive and Dropbox app IDs are added to `CloudCredentials.swift`, those three services are hidden in the app, so there are no buttons that don't work.

## Contributing

Pwedo's rules (cutting Markdown into blocks, tables and formulas, links and search, export, what a sync must do) are tested the same way:

```bash
swiftc -parse-as-library -o /tmp/vault_test Tools/test_vault.swift Parchment/Vault/VaultMarkdown.swift Parchment/Vault/VaultTable.swift Parchment/Vault/VaultModels.swift Parchment/Vault/VaultSyncPlan.swift Parchment/Vault/VaultExport.swift Parchment/Vault/VaultGraph.swift && /tmp/vault_test
```

Bug reports, ideas, code, icons and docs are all welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md).

## License

BelloBook is licensed under the [Mozilla Public License 2.0](LICENSE).

The bundled template engine (knap and Day.js) and a few functions taken from Obsidian Web Clipper are under the MIT License. Their notices are at the top of `Parchment/Browser/ClipEngineBundle.swift` and in the app under **Browser Settings → Clipping Templates → Acknowledgements**.
