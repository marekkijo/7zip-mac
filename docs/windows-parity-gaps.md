# Windows 7-Zip parity: what differs

This lists only where the app differs from Windows 7-Zip 25 (Explorer context menu, 7-Zip File Manager, Tools › Options). Everything not listed here works as on Windows.

Status:
- **mapped**: a native macOS equivalent.
- **skipped**: not possible or not meaningful on macOS (the reason is given).
- **dropped**: left out to follow macOS conventions (see the last section).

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

## Differences

| Item | Status |
|---|---|
| Explorer: Open archive › (`*`, `#`, 7z, zip, …) | Finder menu *Open as archive ›*, off by default (Settings › Finder Menu) |
| Drag out to Finder | extracts at once, no Copy dialog (progress only if it takes a while) |
| Toolbar: Copy, Move | **dropped** |
| Address bar with Up button | **mapped**: a breadcrumb path bar |
| File › Open Inside * / # | **dropped**; one Open Inside (⌥⌘↓) |
| File › Open Outside | **mapped**: Open With › |
| File › View (F3) | **mapped**: Quick Look (Space, ⌘Y) |
| File › Edit (F4) | **mapped**: Open With › an editor; edits are written back as with double-click |
| File › Diff | **dropped** |
| File › Copy To… / Move To… | **dropped** |
| File › Comment… | **mapped**: shows the archive's or item's comment; only zip archive comments can be edited (written with macOS's zip, 7zz can't write comments) |
| File › Create File | **dropped**; New Folder stays |
| File › Link… | **skipped**: creates file-system links on disk; there is no file-system panel here |
| File › Alternate streams | **skipped**: 7zz on macOS does not expose extended attributes as streams |
| View › Large Icons / Small Icons | **dropped** (16 pt icons, as in Finder's list) |
| View › List / Details | **mapped**: the list is always Details |
| View › 2 Panels (F9) | **skipped**: use two windows, or window tabs (Window › Merge All Windows) |
| View › Time › date / minutes / seconds / 7 digits / UTC | **dropped**: dates as in Finder ("Today at 10:22") |
| View › Toolbars › Archive / Standard Toolbar | **mapped**: one customizable toolbar (Customize Toolbar…) |
| View › Toolbars › Show Buttons Text | **mapped**: right-click the toolbar (Icon and Text / Icon Only) |
| View › Toolbars › Large Buttons | **skipped**: macOS toolbars have one size |
| View › Folders History… | **mapped**: Go › Back / Forward; File › Open Recent for archives |
| Favorites (Bookmarks 0–9) | **dropped** |
| Tools › Delete Temporary Files… | **dropped**: temp files are removed on quit and, after a crash, on the next launch |
| Help › Contents… | **mapped**: opens 7-zip.org |
| Options › System: associations | macOS cannot remove an association without choosing another app; RAR only in Full |
| Options › 7-Zip: Propagate Zone.Id | **mapped**: copies the archive's `com.apple.quarantine` attribute to the extracted files. Default: Yes. |
| Options › Folders: working folder, temp folder | **dropped**: the system temp folder is used |
| Options › Editor: View, Editor, Diff programs | **dropped**: Open With › |
| Options › Settings: Show ".." item | **dropped** (Go › Enclosing Folder, ⌘↑) |
| Options › Settings: Full row select | **mapped**: always on |
| Options › Settings: Show grid lines | **dropped** |
| Options › Settings: Single-click to open an item | **dropped** |
| Options › Settings: Alternative selection mode | **skipped**: Windows-specific (Insert/Space marking); macOS uses ⌘/⇧-click |
| Options › Settings: Show system menu | **skipped**: no Windows system menu on macOS |
| Options › Settings: Use large memory pages | **skipped**: a Windows privilege, not available to 7zz on macOS |

## Dropped for macOS idiom

Marek decided to follow macOS conventions where Windows 7-Zip's way only adds
options a Mac user does not expect:

- **View / Edit / Open Outside / Diff and Settings › Editor** → **Open With ›** in the File menu and the list's menu: the apps that open the file type (default first) and Other…. Files are extracted to a temp folder like a double-click, and saved changes are offered back to the archive. Quick Look (Space, ⌘Y) replaces View.
- **Open Inside * / #** → one **Open Inside** (⌥⌘↓) for archives with other extensions (.docx, .jar, .apk…). 7-Zip detects the format itself. The Finder submenu *Open as archive ›* (forced type) is an option, off by default.
- **F3–F7, Shift+Enter, Gray +/−, ⌘\\** → Finder keys (table above). F2 renames, as on Windows.
- **Favorites (Bookmarks 0–9) and Folders History** → Go › Back / Forward / Enclosing Folder and File › Open Recent.
- **Copy To / Move To** (menu and toolbar) → Extract, or drag items to Finder.
- **Create File** → removed; New Folder stays.
- **Settings › Folders** (working folder, temp folder) and **Tools › Delete Temporary Files** → the system temp folder; each running copy of the app uses its own folder, removed on quit and, if the app did not quit normally, on the next launch.
- **List options** (".." item, single-click to open, grid lines, Large/Small Icons, date formats) → Finder's list behavior.

Old settings of these features are removed from the app's preferences on launch.
