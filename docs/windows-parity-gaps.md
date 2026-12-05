# Windows 7-Zip parity: menus and options

This is an audit of the app against Windows 7-Zip 25: its Explorer context menu, the 7-Zip File Manager (7zFM) menus, toolbar and columns, and Tools › Options.

Status:
- **done**: works as on Windows.
- **mapped**: a native macOS equivalent.
- **skipped**: not possible or not meaningful on macOS (the reason is given).
- **existing**: already matched before this audit.

## Keyboard shortcuts

Finder's keys are used, not Windows' (F3–F7, Shift+Enter and the like were dropped; F2 still renames):

| Key | Command |
|---|---|
| Double-click, ⌘↓ | Open (folders, archives inside, files with their app) |
| ⌥⌘↓ | Open Inside (archives with other extensions, e.g. .docx, .jar, .apk) |
| Return, F2 | Rename |
| Space, ⌘Y | Quick Look |
| ⌘⌫ | Delete |
| ⌘I | Get Info (Properties) |
| ⇧⌘N | New Folder |
| ⌘[ / ⌘] / ⌘↑ | Back / Forward / Enclosing Folder |
| ⌘R | Refresh |
| ⌥⌘A | Deselect All |
| ⌃⌥⌘1 / 2 / 5 / 6 | Sort by Name / Type / Date / Size |

## Explorer context menu → Finder menu

| Item | Status |
|---|---|
| Open archive | existing |
| Open archive › (`*`, `#`, 7z, zip, …) | Finder menu *Open as archive ›* (off by default, Settings › Finder Menu) |
| Extract files… / Extract Here / Extract to "name/" | existing |
| Test archive | existing |
| Add to archive… | existing |
| Compress and email… | **done** (the Add dialog, then a new Mail message) |
| Add to "name.7z" / "name.zip" and the email variants | existing. Windows item order is now used. |
| Name avoids an existing file (test.7z → test_2.7z) | **done** in the menu titles and in the created archive |
| CRC SHA › CRC-32, CRC-64, XXH64, MD5, SHA-1, SHA-256, SHA-384, SHA-512, SHA3-256, BLAKE2sp, * | **done** (before: CRC-32, CRC-64, SHA-1, SHA-256, *) |
| CRC SHA › SHA-256 -> name.sha256 | **done** (7-Zip's hash handler writes `<hash> *<name>`) |
| CRC SHA › Test archive : Checksum | **done** for .sha256, .md5, .sha1, … files (`7zz t`) |
| Folder: Add to archive…, Compress and email…, Add to / Compress to "x.7z" / "x.zip", CRC SHA | done |

## Checksum information window

Done as Marek decided:
- Window title "Checksum information"; the window is resizable.
- A Name | Value list. Rows: Name (single file only), Files, Size ("252023 bytes : 246 KiB"), then `<ALG> checksum for data` / `… for data and names`. Values keep 7-Zip's `-0000000N` suffix.
- For * the order is 7-Zip's: CRC32, CRC64, SHA256, SHA1, BLAKE2sp, MD5, XXH64, SHA384, SHA512, SHA3-256.
- Right-click → Copy, ⌘C, Copy All. Double-click a row: a small window with the full value, word-wrapped and selectable, with a Copy button.
- OK and Cancel buttons.

## Progress, test results and prompts

| Item | Status |
|---|---|
| Progress window title `[Paused ]NN% [Background ]Compressing <path>` (also Extracting, Testing) | **done**; the path is truncated in the middle |
| Elapsed / Remaining / Files, Total size / Speed / Processed / Compressed size / Compression ratio | **done** |
| Operation verb (Adding, Extracting, Testing) and current file as folder/ + name | **done** |
| Background / Foreground | **done**: runs 7zz at background priority and shows % in the Dock; the window stays (minimize it separately) |
| Pause / Continue (fixed width), Cancel | **done** |
| Test OK: "Testing" dialog with Archives, Packed Size, Folders, Files, Size, "There are no errors" | **done** |
| Test errors: window stays at "100% Testing <path>", Errors: N, numbered list (1 = archive), Close | **done** (unit tests use flipped-byte 7z/zip, truncated and non-archive files) |
| Drop into an open archive: confirmation with "Don't ask again" | **done**; Settings › List › "Ask before adding dropped files" turns it back on |
| Adding an archive to itself | **done**: same file (symlinks and file identity) is detected first; alone: "Can't add an archive to itself."; with other items: skipped and reported. Also in the Add dialog and Finder "Add to". |
| Delete in an archive: "Confirm File Delete" | **done** ("Are you sure you want to delete '<name>'?" / "these N items?", Delete is destructive) |
| Drag out to Finder | existing: extracts at once, no dialog (progress only if it takes a while) |

## 7zFM toolbar, address bar and columns

| Item | Status |
|---|---|
| Add, Extract, Test, Delete, Info | existing |
| Copy, Move | **dropped** (see below) |
| Address bar with Up button | existing (a breadcrumb path bar) |
| Columns Name, Size, Packed Size, Modified, Attributes, CRC, Encrypted, Method | existing |
| Columns Block, Folders, Files | **done** (sortable; right-click the header to hide them) |

## File menu (= the list's context menu)

| Item | Status |
|---|---|
| Open | existing |
| Open Inside | **done** (⌥⌘↓). Open Inside * / # **dropped** (see below) |
| Open Outside | **mapped**: Open With › (see below) |
| View (F3) | **mapped**: Quick Look (Space, ⌘Y) |
| Edit (F4) | **mapped**: Open With › an editor; edits are written back as with double-click |
| Diff (two files) | **dropped** (see below) |
| Rename | existing |
| Copy To… / Move To… | **dropped** (see below) |
| Delete | existing |
| Split file… / Combine files… | **done**: files on disk, name.001, .002, … The volume size accepts K/M/G. |
| Properties | existing |
| Comment… | **mapped**: shows the archive's or item's comment. 7zz has no switch to write comments. |
| CRC › | existing; the methods list is extended |
| Create Folder / Create File | New Folder existing; Create File **dropped** |
| Link… | **skipped**: creates file-system links on disk; there is no file-system panel here |
| Alternate streams | **skipped**: 7zz on macOS does not expose extended attributes as streams |
| Exit | existing (7-Zip › Quit) |

## Edit menu

| Item | Status |
|---|---|
| Select All | existing |
| Deselect All, Invert Selection | **done** |
| Select… / Deselect… (mask) | **done** (wildcards, e.g. `*.txt`) |
| Select by Type / Deselect by Type | **done** (the extension of the last selected item) |

## View menu

| Item | Status |
|---|---|
| Large Icons / Small Icons | **dropped** (16 pt icons, as in Finder's list) |
| List / Details | **mapped**: the list is always Details; NSTableView has no List or Icon mode here |
| Sort by Name / Type / Date / Size / Unsorted | **done** (clicking a column header also sorts) |
| Flat View | **done**: all files below the current folder, with relative paths |
| 2 Panels (F9) | **skipped**: use two windows, or window tabs (Window › Merge All Windows) |
| Time › date / minutes / seconds / 7 digits / UTC | **dropped**: dates as in Finder ("Today at 10:22", "3 Dec 2026 at 10:22") |
| Toolbars › Archive / Standard Toolbar | **mapped**: one customizable toolbar (Customize Toolbar…) |
| Toolbars › Show Buttons Text | **mapped**: right-click the toolbar (Icon and Text / Icon Only) |
| Toolbars › Large Buttons | **skipped**: macOS toolbars have one size |
| Open Root Folder | **done**: Go › Top Level (also leaves nested archives) |
| Up One Level | existing: Go › Enclosing Folder (⌘↑) |
| Folders History… | **mapped**: Go › Back / Forward (⌘[ / ⌘]), also across nested archives; File › Open Recent for archives |
| Refresh | existing |
| Auto Refresh | **done**: a toggle; the list reloads when the archive changes on disk |

## Favorites

| Item | Status |
|---|---|
| Add folder to Favorites as › Bookmark 0–9 | **dropped** (see below) |
| Bookmark list with shortcuts | **dropped** |

## Tools and Help

| Item | Status |
|---|---|
| Options… | existing (7-Zip › Settings…, ⌘,) |
| Benchmark | **done**: runs `7zz b` with Cancel, then shows the report |
| Delete Temporary Files… | **dropped**: the app removes its temp files on quit and, after a crash, on the next launch |
| Help › Contents… | **mapped**: opens 7-zip.org |
| About 7-Zip | existing (app menu and Help) |

## Options

| Tab / option | Status |
|---|---|
| System: per-type associations with select all | existing (Settings › Permissions: "Set as Default…" for all types or one at a time; RAR only in Full). macOS cannot remove an association without choosing another app. |
| 7-Zip: Integrate to context menu | existing (Finder extension status + Manage…) |
| 7-Zip: Cascaded context menu | existing |
| 7-Zip: Icons in context menu | **done** |
| 7-Zip: Eliminate duplication of root folder | **done**: a Settings toggle (Extraction tab) |
| 7-Zip: Propagate Zone.Id (No / Yes / Office files) | **mapped**: copies the archive's `com.apple.quarantine` attribute to the extracted files (Extract, Extract Here/To, Copy To, drag out, files opened from the archive). Default: Yes. |
| 7-Zip: context menu items checklist | existing; the new items are added |
| Folders: working folder, temp folder | **dropped**: the system temp folder is used |
| Editor: View, Editor, Diff programs | **dropped**: Open With › |
| Settings: Show ".." item | **dropped** (Go › Enclosing Folder, ⌘↑) |
| Settings: Show real file icons | **done** |
| Settings: Full row select | **mapped**: always on (macOS lists) |
| Settings: Show grid lines | **dropped** |
| Settings: Single-click to open an item | **dropped** |
| Settings: Alternative selection mode | **skipped**: Windows-specific (Insert/Space marking); macOS selection uses ⌘/⇧-click |
| Settings: Show system menu | **skipped**: no Windows system menu on macOS |
| Settings: Use large memory pages | **skipped**: a Windows privilege; not available to 7zz on macOS |
| Settings: Max RAM for extraction | **done** (7zz `-smemx<N>g`) |
| Language | existing |

Already matching before this audit: Extract conflict handling and Auto Rename.

## Dropped for macOS idiom

Marek decided to follow macOS conventions where Windows 7-Zip's way only adds
options a Mac user does not expect:

- **View / Edit / Open Outside / Diff and Settings › Editor** → **Open With ›** in the File menu and the list's menu: the apps that open the file type (default first) and Other…. Files are extracted to a temp folder like a double-click, and saved changes are offered back to the archive. Quick Look (Space, ⌘Y) replaces View.
- **Open Inside * / #** → one **Open Inside** (⌥⌘↓) for archives with other extensions (.docx, .jar, .apk…). 7-Zip detects the format itself. The Finder submenu *Open as archive ›* (forced type) is back as an option, off by default.
- **F3–F7, Shift+Enter, Gray +/−, ⌘\\** → Finder keys (table above). F2 renames, as on Windows.
- **Favorites (Bookmarks 0–9) and Folders History** → Go › Back / Forward / Enclosing Folder and File › Open Recent.
- **Copy To / Move To** (menu and toolbar) → Extract, or drag items to Finder.
- **Create File** → removed; New Folder stays.
- **Settings › Folders** (working folder, temp folder) and **Tools › Delete Temporary Files** → the system temp folder; each running copy of the app uses its own folder, removed on quit and, if the app did not quit normally, on the next launch.
- **List options** (".." item, single-click to open, grid lines, Large/Small Icons, date formats) → Finder's list behavior.

Old settings of these features are removed from the app's preferences on launch.
