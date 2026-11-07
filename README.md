# 7-Zip for macOS

*Unofficial macOS front-end using the 7-Zip engine by Igor Pavlov.*

A native macOS (Swift, SwiftUI + AppKit) front end for 7-Zip, modelled on the Windows
**7-Zip File Manager** and its **Add to Archive** / **Extract** dialogs.

Double-click an archive in Finder and you get a browser window showing what's inside, so you
can look before you extract. Archive Utility and Keka just extract straight away.

The engine is the official 7-Zip command line tool `7zz` (Homebrew formula `sevenzip`). It runs
in the background through `Process`, and no terminal window is ever shown.

## Requirements

- macOS 14 or later
- Xcode 15+ (developed with Xcode 27) and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- 7-Zip: `brew install sevenzip`

The app looks for `7zz` at `/opt/homebrew/bin/7zz`, `/usr/local/bin/7zz`, then in `PATH`.
You can set a custom path in Settings. If `7zz` is missing, the app shows a screen explaining
how to install it.

## Build

```bash
brew install xcodegen sevenzip
xcodegen generate
xcodebuild -project SevenZipManager.xcodeproj -scheme SevenZipManager -configuration Release build
```

The app ends up at `~/Library/Developer/Xcode/DerivedData/SevenZipManager-*/Build/Products/Release/7-Zip.app`.
To put it somewhere predictable, add `-derivedDataPath build`; then it is at
`build/Build/Products/Release/7-Zip.app` (or use `-derivedDataPath build/rel` like the current local build).

Tests (XCTest against the real `7zz`, using temp files):

```bash
xcodebuild -project SevenZipManager.xcodeproj -scheme SevenZipManager test -destination 'platform=macOS'
```

Debug builds also have a headless smoke test that opens an archive through the real
document and view-model code:

```bash
SEVENZIPMANAGER_SELFTEST=/path/to/archive.7z "<Debug app>/Contents/MacOS/7-Zip"
```

## Project layout

| Path | Contents |
| --- | --- |
| `project.yml` | XcodeGen spec (targets: `SevenZipKit`, `SevenZipManager`, `SevenZipKitTests`) |
| `Sources/SevenZipKit` | Engine: process runner (progress, prompts, cancel, pause), `l -slt` parser and tree, add options, commands |
| `Sources/App` | The app: NSDocument viewer, archive window, table, dialogs, settings, menus, Finder command handler |
| `Sources/FinderExtension` | Finder Sync extension (sandboxed), Finder context menu |
| `Sources/Shared` | Finder action definitions and URL format, shared by the app and the extension |
| `Sources/App/Info.plist` | Document types and UTIs (viewer role) |
| `Tests/SevenZipKitTests` | Engine and parser tests |
| `Sources/Shared/Assets.xcassets` | App icon, Graphite (app + Finder extension) and Finder menu icon |
| `Sources/App/IconVariants.xcassets` | Dark / Graphite / Light Dock icons for Settings › Appearance (runtime only; the bundle icon is unchanged) |
| `Tools/make_icon.swift` | Vector source of the icons: `swift Tools/make_icon.swift graphite out.png 1024` (dark, graphite, light) |

## Features

### Archive browser (double-click an archive)

- Registered as a **viewer** (rank *Alternate*, so it doesn't take over as the default
  handler) for 7z, zip, tar, gz/tgz, bz2/tbz2, xz/txz, wim/swm/esd, iso, cab, arj, lzh/lha, cpio,
  rpm, deb, z, lzma, zst, dmg, jar, xar, squashfs, vhd/vmdk/vdi/qcow2, apk and `.001` split
  volumes.
- A table with Name, Size, Packed Size, Modified, CRC, Encrypted, Method and Attributes. You can
  sort, resize and reorder columns, and right-click the header to show or hide them. Folders
  show their total size.
- Folder navigation: a clickable path bar (breadcrumbs), Up (⌘↑), a filter field and a status
  bar. Directories that exist only implicitly (zip files without directory entries) are filled
  in.
- **Double-click / Return / ⌘↓**:
  - folders → go into them
  - nested archives → *Open Inside* (extracted to temp, opened in a new window)
  - other files → *Open Outside* (extracted to temp, opened with the default app)
- **Editing files from an archive:** while a file you opened from the archive is open in
  another app, 7-Zip watches it. When it changes, the app asks whether to update the
  archive.
- **Space** (or ⌘Y) → **Quick Look** of the selected files.
- **Drag out to Finder** using `NSFilePromiseProvider`. Items are extracted relative to the
  current folder, and only when you drop.
- **Drag in from Finder** → adds files into the current archive folder, after a confirmation.
- **Delete** (⌫ / ⌘⌫) asks for confirmation. **Rename** (⌘R / F2). **New Folder** (⇧⌘N).
- Toolbar (customisable): Up, Add, Extract, Test, Delete, Info, plus New Folder and Quick Look.
- **Info** (⌘I): archive properties (type, method, solid, blocks, physical size, totals) and
  all raw properties of the selected items.
- **Passwords:**
  - archives with encrypted names ask for a password when opened
  - archives with encrypted contents ask when extracting
  - a wrong password asks again
  - after a delete or rename, header encryption stays on
- Archives opened from inside another archive are marked *Read-only copy*. Formats 7-Zip
  cannot update (iso, cab, …) are marked *Read-only*.
- When the archive changes on disk, the window reloads.

### Add to Archive dialog (File › New Archive…, ⌘N)

- Archive path with a browse button.
- Format: 7z, zip, tar, gzip, bzip2, xz, wim.
- Compression level: Store, Fastest, Fast, Normal, Maximum, Ultra.
- Method:
  - 7z: LZMA2, LZMA, PPMd, BZip2, Deflate, Copy
  - zip: Deflate, Deflate64, BZip2, LZMA, PPMd, Copy
- Dictionary size, word size (model order for PPMd), solid block size (non-solid, sizes,
  solid, per extension), CPU threads.
- Memory estimates for compressing and decompressing.
- Split to volumes, with the Windows presets (CD, FAT, DVD, BD), plus a free-form Parameters
  field.
- Update mode: Add and replace, Update and add, Freshen, Synchronize.
- Path mode: relative or absolute.
- Store symlinks as links. Delete files after compression (asks for confirmation).
- Encryption:
  - password with re-entry and *Show password*
  - AES-256 (7z), or ZipCrypto / AES-256 (zip)
  - *Encrypt file names* (7z)
- Settings are remembered per format, without the password.

### Extract dialog (⌘E selection, ⇧⌘E all)

- Destination with a browse button and recent destinations. The default comes from Settings;
  out of the box it is `<archive folder>/<archive name>/`.
- Path mode: full or no pathnames. *Eliminate duplication of root folder.*
- Overwrite mode: ask, overwrite, skip, auto rename, auto rename existing.
- Selected files or all files. Password. *Show in Finder when done*.
- If you extract a selection from inside a folder, paths are relative to that folder, as in
  the Windows File Manager.

### Progress and prompts

- A progress window with percentage, current file, file count and elapsed time, plus
  **Pause / Continue** and **Cancel**. It only appears for operations that take longer than
  about 0.4 s.
- A native **Confirm File Replace** dialog: Yes, Yes to All, No, No to All, Auto Rename, Cancel.
- A password prompt with *Show password*.

### Finder context menu (Finder Sync extension)

A sandboxed Finder Sync extension (`Sources/FinderExtension`) adds a **7-Zip** submenu to
Finder's right-click menu. You can switch it to a flat menu in Settings. Commands:

- **Archives only:** Open archive, Extract files…, Extract Here, Extract to "name/" (each
  archive to its own folder when several are selected), and Test archive.
- **Any selection:** Add to archive…, Add to "name.7z", Add to "name.zip", Compress to
  "name.7z" / "name.zip" and email (Mail compose via `NSSharingService`).
- **CRC SHA submenu:** CRC-32, CRC-64, SHA-1, SHA-256, and * (all methods), via `7zz h`.

How it works:

- The extension never runs `7zz`. It opens a URL like
  `sevenzipmanager://run?action=…&token=…&path=…`, and the main app does the work, with
  progress and password prompts.
- The token is a random value stored in the app's preferences. The extension reads it, and
  the app's settings, through a read-only sandbox exception for the app's defaults domain. The
  app ignores URLs without the right token, so web pages and other apps cannot trigger
  actions.
- **Quick add** ("Add to name.7z/zip") uses the remembered settings for that format. It
  never uses a password, volumes, or *delete after compression*.
- **Extract to "name/"** respects *Eliminate duplication of root folder*.
- In **Settings › Finder context menu** you can switch between the cascaded and flat menu and
  choose which items are shown. It also shows whether the extension is enabled.

**Enabling the extension:** open System Settings › General › Login Items & Extensions, then
under *Extensions* choose *File Providers / Finder* (on older macOS: *Added Extensions*) and
tick **7-Zip Finder Menu**. The *Manage…* button in Settings opens this pane.
From the command line:

```bash
pluginkit -e use -i com.marekkijo.SevenZipManager.FinderExtension
```

The app has to have been launched once from its final location, so that macOS registers the
extension. If Finder doesn't show the menu, run `killall Finder`.

### Other

- File menu: New Archive…, Open…, Open Recent.
- Archive menu: all of the commands above.
- Settings (⌘,):
  - default extract location (next to the archive in a subfolder, next to the archive, or a
    fixed folder)
  - default archive format
  - temp folder
  - custom `7zz` path and the detected version
- Temp files go to `<temp>/7-Zip/` and are removed when the app quits.

## How the engine works

`SevenZipKit` wraps `7zz` and runs it as follows:

- Switches: `-sccUTF-8 -bso1 -bse2 -bsp1` and `-spd` (no wildcard interpretation of item
  names), with `--` before paths.
- **Listing:** `7zz l -slt`, parsed into a tree with sizes summed per folder.
- **Progress:** parsed from the `-bsp1` output, with the backspace and carriage-return redraws
  stripped.
- **Prompts:** 7-Zip's `Enter password:` and *replace existing file* prompts are answered on
  stdin with your answers. Without a prompt handler, stdin is closed, so they fail instead of
  hanging.
- **Cancel:** SIGTERM, then SIGKILL after 1.5 s. 7zz ignores SIGTERM while it is blocked on a
  prompt.
- **Pause / resume:** SIGSTOP and SIGCONT.
- **Errors:** exit codes and messages are mapped to `wrongPassword`, `passwordRequired`,
  `cannotOpenArchive`, `unsupportedOperation`, `cancelled` and so on.
- **Extracting relative to a folder:** extract into a staging folder next to the destination,
  then move into place with the chosen overwrite policy.
- **Adding into an archive subfolder:** stage symlinks under `<tmp>/<folder>/` and let 7zz
  follow them.

## Differences from Windows 7-Zip (not in v1)

- **No RAR support.** The Homebrew `sevenzip` build has no RAR codec.
- No Finder toolbar button or drag-and-drop onto the Finder menu; the integration is
  right-click only.
- No self-extracting (SFX) archives. They are Windows executables, so the option is shown
  disabled.
- The Windows File Manager's two-pane file system browser, Copy/Move between panes,
  bookmarks and history aren't here. The app only browses archives; Finder covers the file
  system.
- Nested archives open as read-only temp copies. Changes inside them are not repacked into the
  parent archive, which Windows 7-Zip does.
- No Benchmark, no Split / Combine files commands, no archive comments editor. The CRC/SHA
  calculator is only in the Finder menu.
- *Create SFX*, *Compress shared files* and NTFS options are not applicable on macOS.
- The memory estimate is approximate (LZMA/LZMA2/PPMd formulas), not 7-Zip's exact numbers.
- No localisation yet (English UI).
- The app isn't signed or notarised; that is planned for distribution as a Homebrew cask.

## License note

7-Zip is © Igor Pavlov and licensed under the GNU LGPL (with the unRAR restriction).
This app does not bundle 7-Zip; it calls the separately installed `7zz`.
