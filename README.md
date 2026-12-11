<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="7-Zip for macOS icon">
</p>

<h1 align="center">7-Zip for macOS</h1>

<p align="center">
  <b>The 7-Zip File Manager, made native for the Mac.</b><br>
  Look inside an archive before you extract it. Browse, preview, edit and repack, with the 7-Zip engine underneath.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple">
  <img alt="Apple silicon and Intel" src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-555">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white">
  <a href="#install"><img alt="Homebrew: coming soon" src="https://img.shields.io/badge/brew-coming%20soon-FBB040?logo=homebrew&logoColor=white"></a>
  <a href="LICENSE"><img alt="License: GPL-3.0-or-later" src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue"></a>
  <a href="#support"><img alt="Sponsor" src="https://img.shields.io/badge/Sponsor-%E2%9D%A4-ea4aaa?logo=githubsponsors&logoColor=white"></a>
</p>

<p align="center">
  <img src="docs/images/archive-window.png" width="880" alt="An archive open in 7-Zip for macOS: folders, files, sizes, packed sizes, CRC and compression method">
</p>

> [!NOTE]
> This is an **unofficial** project. It is not affiliated with or endorsed by 7-zip.org or Igor Pavlov.
> All archive work is done by the 7-Zip command line engine (`7zz`) by Igor Pavlov.

## Why

On the Mac, double-clicking an archive usually unpacks it straight away: that is what the
built-in Archive Utility does, and Keka too. On Windows, the 7-Zip File Manager opens the
archive first and lets you look inside, pick what you need and change it. Some Mac apps can
browse archives too, each in its own way. This one is a free, open-source Mac version of
7-Zip's own File Manager and dialogs, running on the 7-Zip engine:

- **Look before you extract.** Double-click any archive and browse it like a folder: sizes,
  packed sizes, dates, CRC, method, encryption. Nested archives open in place. Prefer
  the Mac way? Set double-click to extract right away instead.
- **Work inside the archive.** Quick Look with Space, drag files out to Finder or in from it,
  rename, delete, new folder. Edit a file in any app and ⌘S writes it back into the archive.
- **The 7-Zip dialogs you know.** *Add to Archive* with format, level, method, dictionary,
  word size, solid blocks, threads, volumes and AES-256; *Extract* with path and overwrite modes,
  and the option to trash the archive once everything is extracted.
- **Finder integration.** A 7-Zip submenu in Finder's right-click menu: Extract Here,
  Extract to "name/", Add to "name.7z", Compress and email, CRC SHA and more.
- **Checksums.** CRC-32 to SHA-512, SHA3 and BLAKE2sp, `.sha256` files you can create and
  double-click to verify.
- **All the formats 7-Zip reads:** 7z, zip, rar\*, tar, gz, bz2, xz, zst, iso, dmg, wim,
  cab, msi, deb, rpm, split volumes and many more, each with its own document icon.
- **Native and lightweight.** Swift, SwiftUI and AppKit, Finder-like menus and keys, dark mode,
  the 7-Zip translations for its languages.

<sub><sup><i>* RAR is read-only, as in 7-Zip itself: you can browse, test and extract RAR archives, but not create them.</i></sup></sub>

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/images/finder-menu.png" alt="7-Zip submenu in Finder's context menu for an archive"><br>
      <sub><b>Finder menu on an archive</b>: open, extract, test and hash without opening the app.</sub></td>
    <td width="50%"><img src="docs/images/finder-menu-files.png" alt="7-Zip submenu in Finder's context menu for a folder"><br>
      <sub><b>Finder menu on files and folders</b>: add to 7z or zip, compress and email, CRC SHA.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/add-to-archive.png" alt="Add to Archive dialog"><br>
      <sub><b>Add to Archive</b>: the Windows 7-Zip dialog, option for option.</sub></td>
    <td width="50%"><img src="docs/images/checksum-report.png" alt="Checksum file verification report"><br>
      <sub><b>Double-click a .sha256 file</b>: every listed archive is checked, mismatches stand out.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/checksum-files.png" alt="Checksum verification of regular files"><br>
      <sub><b>Any files, not just archives</b>: photos, PDFs, audio. A changed file is flagged at once.</sub></td>
    <td width="50%"></td>
  </tr>
</table>

### Settings

<table>
  <tr>
    <td width="50%"><img src="docs/images/settings-general.png" alt="Settings: General"><br>
      <sub><b>General</b>: language, Dock icon, the 7-Zip engine.</sub></td>
    <td width="50%"><img src="docs/images/settings-extraction.png" alt="Settings: Extraction"><br>
      <sub><b>Extraction</b>: where files go, what double-click does, trash the archive after extracting.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/settings-finder-menu.png" alt="Settings: Finder Menu"><br>
      <sub><b>Finder Menu</b>: cascaded or flat, with or without icons, and which items to show.</sub></td>
    <td width="50%"><img src="docs/images/settings-advanced.png" alt="Settings: Advanced"><br>
      <sub><b>Advanced</b>: write edited files back automatically, Trash or delete after compressing, skip macOS junk files.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/settings-support.png" alt="Settings: Support"><br>
      <sub><b>Support</b>: GitHub Sponsors, Ko-fi and a credit to the original 7-Zip.</sub></td>
    <td width="50%"></td>
  </tr>
</table>

## Install

> [!IMPORTANT]
> This is a **beta**. Builds are not yet signed with an Apple Developer ID or notarized,
> so macOS blocks the first launch. See [Opening the unsigned beta](#opening-the-unsigned-beta).
> I've applied to Apple for a Developer ID and will sign and notarize the app as soon as I get it.

Download the DMG from [Releases](https://github.com/marekkijo/7zip-mac/releases) and drag
**7-Zip** to Applications.

Homebrew is coming soon, with the first signed release:

```bash
brew install --cask marekkijo/tap/7zip
```

Homebrew will install the Lite variant, with Homebrew's `sevenzip` and `unar` (for RAR) as dependencies.

### Opening the unsigned beta

On first launch macOS says it cannot verify that 7-Zip is free of malware. To open it anyway:

1. Open 7-Zip once and close the warning.
2. Go to **System Settings › Privacy & Security**, scroll down to the message about 7-Zip and
   click **Open Anyway**, then confirm with your password or Touch ID.

Or remove the quarantine flag in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/7-Zip.app
```

You only need to do this once per downloaded version.

On first launch, 7-Zip shows a short setup screen. Follow it to turn on the Finder menu and to
make 7-Zip open your archives. You can come back to it any time in **Settings › Permissions**.

## Icons

Nine Dock icon styles to choose from in **Settings › General**: Classic, Orange, Green, Light,
Graphite, Dark, Blue, Purple and Glass. The chosen style shows in the Dock while the app is
running; Finder and Launchpad keep the icon of the release you installed.

<p align="center"><img src="docs/images/app-icons.png" width="880" alt="Dock icon styles fanned out: Classic, Orange, Green, Light, Graphite, Dark, Blue, Purple, Glass"></p>

Every archive format gets its own document icon in Finder, colored by family: 7z green, zip
yellow, rar purple, tar and compressors orange, disk images silver, packages blue, split volumes
teal, checksum files lime. Finder shows them only for formats where 7-Zip is the default app
(Settings › Permissions, or Get Info › Open with › Change All…).

<p align="center"><img src="docs/images/document-icons.png" width="820" alt="Document icons for .001, .dmg, .zip, .7z, .rar, .tar.gz, .cab and .sha256"></p>

<details>
<summary>All nine document icon sets: Graphite, Dark, Light, Classic and five Accent variants (each release comes in every set, with a matching app icon: Graphite for Graphite and Accent, Light for Light and Accent Light, Dark for Dark and Accent Dark, Classic, Glass for Accent Silver, Blue for Accent Midnight)</summary>
<p align="center"><img src="docs/images/document-icon-sets.png" width="880" alt="Document icon sets Graphite, Dark, Light, Classic, Accent, Accent Light, Accent Dark, Accent Silver and Accent Midnight for 7z, zip, rar, tar.gz, dmg, cab, 001 and sha256"></p>
</details>

<details>
<summary>Small sizes: in list view the icons switch to a simplified, pixel-aligned version that keeps the format readable</summary>
<p align="center"><img src="docs/images/document-icons-small.png" width="804" alt="Small document icons in a Finder-style list for every icon set: 7z, zip, rar, tar.gz, dmg, cab, 001 and sha256"></p>
</details>

## Features

### Archive browser (double-click an archive)

Double-clicking opens the archive here by default. In Settings › Extraction you can make it
*Extract to “name/”* or *Extract Here* instead; File › Open…, Open Recent and the Finder
menu's *Open archive* still open the browser.

- Declared for every format it opens (rank *Alternate*: it shows up in *Open With* and
  Get Info › *Change All…* without taking over): 7z, zip, zipx, tar, gz/tgz, bz2/tbz, xz/txz,
  lzma, lz/tlz, zst/tzst, z/taz, wim/swm/esd, iso, udf, dmg/img, vhd/vhdx/vmdk/vdi/qcow2, file
  system images, squashfs, cab, msi, chm, arj, lzh/lha, cpio, rpm, deb, jar/war/ear, apk, xpi,
  xar, split volumes `.001` (`.7z.001`, `.zip.001`) and `.z01`, rar and `.r00`–`.r99`
  (Lite: once `unar` or an official `7zz` is installed). Formats 7-Zip can update have the
  *Editor* role, the rest *Viewer*.
- Each format has its own document icon: a graphite page with the 7-Zip mark and the format
  label; the folded corner and a bar under the label show the format family (7z green, zip
  yellow, rar purple, tar and compressors orange, disk images silver, packages blue, split
  volumes teal, checksum files lime). Other sets can be built with the `DOC_ICON_SET` build setting: `light`,
  `dark`, `classic`, `accent`, `accent-light`, `accent-dark`, `accent-silver`, `accent-midnight` (`swift Tools/make_doc_icons.swift --preview build/icon-previews`
  renders preview sheets of all sets). Finder shows it when 7-Zip is the default app for that format (Settings ›
  Permissions › *Set as Default…*).
- A table with Name, Size, Packed Size, Modified, CRC, Encrypted, Method and Attributes. You can
  sort, resize and reorder columns, and right-click the header to show or hide them. Folders
  show their total size.
- Folder navigation: a clickable path bar (breadcrumbs), Up (⌘↑), a filter field and a status
  bar. Directories that exist only implicitly (zip files without directory entries) are filled
  in.
- **Double-click / ⌘↓**:
  - folders → go into them
  - nested archives → *Open Inside*: entered in the same window, like a folder (see below)
  - other files → *Open Outside* (extracted to temp, opened with the default app)
- **Editing files from an archive:** while a file you opened from the archive is open in
  another app, 7-Zip watches it. Right after the editor saves it (⌘S), the app asks whether
  to update the archive. The prompt has an *Update automatically without asking* checkbox.
  Two settings (Settings › Advanced › Editing files in archives, both off = ask):
  - *Auto-update easy-to-update archives*: zip, non-solid 7z, tar, wim;
  - *Auto-update archives that need a full repack*: solid 7z, tar.gz/.xz/.bz2/.zst,
    single-stream formats (gz, xz, …).
  Ticking the checkbox turns on the setting for that category. Closing the window or quitting while an
  edited file is not written back warns (*Update Archive / Discard Changes / Cancel*).
- **Space** (or ⌘Y) → **Quick Look** of the selected files.
- **Drag out to Finder.** Items are extracted relative to the
  current folder, and only when you drop.
- **Drag in from Finder** → adds files into the current archive folder, after a confirmation.
- **Delete** (⌘⌫) asks for confirmation. **Rename** (Return or F2). **New Folder** (⇧⌘N).
- Toolbar (customizable): Back, Forward, Up, Add, Extract, Test, Delete, Info, plus New Folder and Quick Look.
- **Info** (⌘I): archive properties (type, method, solid, blocks, physical size, totals) and
  all raw properties of the selected items.
- **Passwords:**
  - archives with encrypted names ask for a password when opened
  - archives with encrypted contents ask when extracting
  - a wrong password asks again
  - after a delete or rename, header encryption stays on
- **Archives inside archives** (as in Windows 7-Zip): double-click enters the nested archive in
  the same window; the path bar shows its name as a path component. You can change it (add,
  delete, rename, edit files). Changes are written back into the parent right away, all the
  way up to the archive on disk: one ⌘S in the editor (one prompt) updates the file, the
  nested archive and every parent. For an edited file, the category used for the prompt is
  the costliest archive in the chain. If a write-back fails or is declined, leaving the nested
  archive (Up at its root, a breadcrumb above it, closing the window, quitting) asks *Update
  “inner” in “outer”?* again.
- Formats 7-Zip cannot update (iso, cab, …) are marked *Read-only*.
- **CRC SHA** (File menu and right-click menu): CRC-32, CRC-64, XXH64, MD5, SHA-1, SHA-256,
  SHA-384, SHA-512, SHA3-256, BLAKE2sp or all, for the selected items (or the current folder).
  Results appear in a *Checksum information* window, as on Windows: a Name | Value list with
  Files, Size and "<ALG> checksum for data / for data and names". Right-click or ⌘C copies a
  value, and *Copy All* copies everything. Double-click shows the full value word-wrapped.
  Without an archive window, File › CRC SHA asks for files on disk.
- **Menus like Finder's:** File, Edit, View, Go, plus Archive and Tools, with Finder keys:
  Return or F2 renames, ⌘↓ or double-click opens, Space or ⌘Y is Quick Look, ⌘⌫ deletes, ⌘I is
  Get Info, ⇧⌘N is New Folder, ⌘[ / ⌘] / ⌘↑ go Back / Forward / up. **Open With ›** lists
  the apps for the file type (default first, Other…); saved changes go back to the archive.
  **Open Inside** (⌥⌘↓) opens archives with other extensions (.docx, .jar, .apk). Also:
  Split / Combine files, select by mask or type, Flat View, Comment, Benchmark. The Block,
  Folders and Files columns can be shown from the column header's menu. What was taken from
  Windows 7-Zip, and what was dropped for the Mac way, is in
  [docs/windows-parity-gaps.md](docs/windows-parity-gaps.md).
- **Quarantine:** files extracted from a downloaded archive get its `com.apple.quarantine`
  attribute (7-Zip's *Propagate Zone.Id*: No / Yes / Office files, in Settings › Extraction).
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
- **Delete the archive after extraction:** when the whole archive was extracted without errors
  or warnings, 7-Zip asks whether to move it to the Trash (with *Don't ask again*). Settings ›
  Extraction: ask, keep the archive, or always move it to the Trash. Split and nested archives
  are always kept.

### Progress and prompts

- A progress window with percentage, current file, file count and elapsed time, plus
  **Pause / Continue** and **Cancel**. It only appears for operations that take longer than
  about 0.4 s.
- A native **Confirm File Replace** dialog: Yes, Yes to All, No, No to All, Auto Rename, Cancel.
- A password prompt with *Show password*.

### Finder context menu (Finder Sync extension)

A sandboxed Finder Sync extension (`Sources/FinderExtension`) adds a **7-Zip** submenu to
Finder's right-click menu. You can switch it to a flat menu in Settings. Commands, in Windows 7-Zip's order:

- **Archives only:** Open archive, Open as archive ›, Extract files…,
  Extract Here, Extract to "name/" (each archive to its own folder when several are selected),
  and Test archive.
- **Any selection:** Add to archive…, Compress and email…, Add to "name.7z", Compress to
  "name.7z" and email, Add to "name.zip", Compress to "name.zip" and email. Mail uses the macOS
  Share service. When name.7z exists, the name becomes name_2.7z, as on Windows.
- **CRC SHA submenu:** the hash methods above via `7zz h`, plus *SHA-256 -> name.sha256*
  (writes a checksum file) and *Test archive : Checksum* (verifies a .sha256/.md5/… file).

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
- In **Settings › Finder Menu** you can switch between the cascaded and flat menu and
  choose which items are shown. It also shows whether the extension is enabled.

**Enabling the extension:** open System Settings › General › Login Items & Extensions, then
under *Extensions* choose *File Providers / Finder* (on older macOS: *Added Extensions*) and
tick **7-Zip Finder Menu**. The *Manage…* button in Settings opens this pane.
The app has to have been launched once from its final location, so that macOS registers the
extension. If Finder doesn't show the menu, run `killall Finder`.

### Other

- Menus as in Windows 7-Zip (see above); the Archive menu has Add, Extract, Test.
- Settings (⌘,), in tabs:
  - **General:** language (*System default* or any of the app's languages; the app offers to
    restart), Dock icon style, custom `7zz` path and the detected version
  - **Extraction:** what double-clicking an archive does (open it in the archive browser, the
    default; *Extract to “name/”*; *Extract Here*); default extract location; *Extract to “name/”* into a new folder
    (“name 2”) when the folder exists, like Archive Utility (off by default: 7-Zip merges and
    asks before replacing); Eliminate duplication of root folder; quarantine propagation
    (Zone.Id); max RAM for extraction (`-smemx`); after extracting a whole archive: ask,
    keep it, or move it to the Trash
  - **Finder Menu:** extension status, cascaded/flat menu, icons in the menu, items (CRC SHA
    items in a collapsible group)
  - **Permissions:** Finder extension, default app per format, Files & Folders, RAR support; each with its
    status, a button to the exact System Settings pane and instructions. Pane names follow the
    macOS system language (EN/PL), not the app's language. Shown once on first run; afterwards in
    Settings › Permissions (also *Checksum files* › Set as Default). Mail (*Compress and email*) uses the Share service
    and needs no Automation permission; Full Disk Access and notifications are not used
  - **List:** real file icons; *Ask before adding dropped files*
  - **Advanced:** editing files in archives (auto-update); *Delete files after compression*
    moves the files to the Trash (default, no prompt) or deletes them permanently, with *Warn
    before deleting* (default on; the warning has *Don't ask again*); *macOS files when
    compressing*: `.DS_Store`, `._*`, `__MACOSX`, `.Spotlight-V100`, `.Trashes`, `.fseventsd`,
    `Icon\r` and similar are kept (*Include everything*, the default, as in 7-Zip), left out of
    new and updated archives (*Skip all*) or only the chosen ones are left out (*Skip selected*)
  - **Support:** GitHub Sponsors and Ko-fi, where to report problems, and a link to the
    original 7-Zip. The same links come up once in a small window after 50 opened archives
- Temp files go to `<temp>/7-Zip/<process id>/` and are removed when the app quits (after a
  crash, on the next launch).

### Languages

English is the base language. The other languages are those of Windows 7-Zip: wherever the
app uses the same wording as 7-Zip, the translation comes from 7-Zip's `Lang/*.txt` files
(GNU LGPL, by the 7-Zip translators). The app's own strings are translated into Polish
(`Tools/l10n/pl_app.py`) and into every other language macOS itself offers: German, French,
Spanish, Italian, Portuguese (Brazil and Portugal), Dutch, Swedish, Danish, Norwegian, Finnish,
Czech, Slovak, Croatian, Hungarian, Romanian, Catalan, Turkish, Ukrainian, Russian, Greek,
Arabic, Hebrew, Hindi, Thai, Vietnamese, Indonesian, Malay, Japanese, Korean and Chinese
(Simplified and Traditional) (`Tools/l10n/app/<code>.json`). In the remaining 7-Zip languages
they fall back to English. To regenerate the catalog after changing strings:

```bash
xcodebuild -project SevenZipManager.xcodeproj -scheme SevenZipManager -configuration Debug -derivedDataPath build/dbg build
python3 Tools/l10n/build_catalog.py /path/to/7-Zip/Lang
```

## Differences from Windows 7-Zip (not in v1)

- No Finder toolbar button or drag-and-drop onto the Finder menu; the integration is
  right-click only.
- No self-extracting (SFX) archives. They are Windows executables, so the option is shown
  disabled.
- The Windows File Manager's two-pane file system browser (2 Panels) isn't here. The app only
  browses archives; Finder covers the file system.
- Archive comments are shown but cannot be edited (7zz has no switch for it).
- Skipped options: Alternative selection mode, Show system menu, Use large memory pages, Link…,
  Alternate streams. See [docs/windows-parity-gaps.md](docs/windows-parity-gaps.md).
- *Create SFX*, *Compress shared files* and NTFS options are not applicable on macOS.
- The memory estimate is approximate (LZMA/LZMA2/PPMd formulas), not 7-Zip's exact numbers.

## About this project

I used 7-Zip on Windows for many years. When I moved to the Mac, it was the first app I went
looking for, and it wasn't there. So I started writing it myself, in my spare time. With little
experience on this platform and little time, progress was slow for a long while. AI-assisted
tools finally helped me get it to a level I'm happy with. The design, the decisions and the
testing are mine, the interface follows Igor Pavlov's original, and all archive work is done by
his 7-Zip engine. — Marek

## Support

7-Zip for macOS is free. If it is useful to you, you can support its development:

[![GitHub Sponsors](https://img.shields.io/badge/Sponsor-GitHub-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/marekkijo?frequency=one-time)
[![Ko-fi](https://img.shields.io/badge/Buy%20me%20a%20coffee-Ko--fi-ff5e5b?logo=kofi&logoColor=white)](https://ko-fi.com/marekkijo)

The engine is 7-Zip by Igor Pavlov; please consider supporting [7-Zip](https://www.7-zip.org/) too.

## License

The app's own code is © 2026 Marek Kijo and licensed under the
[GNU General Public License](LICENSE), version 3 or (at your option) any later version
(`GPL-3.0-or-later`). Third-party components and their licenses are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Contributions are welcome, see
[CONTRIBUTING.md](CONTRIBUTING.md).

7-Zip is © Igor Pavlov and licensed under the GNU LGPL (with the unRAR restriction).
The Lite variant does not bundle 7-Zip; it calls the separately installed `7zz`. The Full
variant bundles the unmodified official `7zz` binary and its `License.txt` (as
`7-Zip License.txt` in the app's Resources), and every release with the Full variant
also carries the matching 7-Zip source code (`7zXXXX-src.tar.xz`). Translations taken from
7-Zip's `Lang` files are under the same license. Both variants include the license texts
(`LICENSE`, `THIRD_PARTY_NOTICES.md`, `LGPL-2.1.txt`) in the app's Resources.

## Building from source

A native macOS (Swift, SwiftUI + AppKit) front end for 7-Zip, modeled on the Windows
**7-Zip File Manager** and its **Add to Archive** / **Extract** dialogs.
The engine is the official 7-Zip command line tool `7zz`. It runs in the background through
`Process`, and no terminal window is ever shown.

### Variants

Both variants are the same app (`7-Zip.app`, same bundle id); install one of them.

| | **Full** | **Lite** |
| --- | --- | --- |
| Build configurations | `Debug`, `Release` (scheme `SevenZipManager`) | `Debug-Lite`, `Release-Lite` (scheme `SevenZipManager-Lite`) |
| Engine | official `7zz` from 7-zip.org, bundled in `Contents/MacOS/7zz` | Homebrew `7zz` (`brew install sevenzip`) |
| RAR (read-only) | built in: `.rar`, `.partN.rar`, `.r00`–`.r99` declared and opened | through `unar`/`lsar` from Homebrew (`brew install unar`; Homebrew's `sevenzip` has no RAR codec) or an official `7zz`; the same RAR types declared, with an explanation when no tool is installed |
| Info.plist | `Sources/App/Info-Full.plist` | `Sources/App/Info-Lite.plist` |

The Full build takes the binary from `Vendor/7zz` (not in git). Get it once with:

```bash
Tools/fetch_7zz.sh          # or: Tools/fetch_7zz.sh 2606 for a given version
```

It downloads `7zXXXX-mac.tar.xz` from the official 7-Zip releases (linked from 7-zip.org), prints its SHA-256 (compare it with the site)
and copies `7zz` and `License.txt` into `Vendor/`. Without `Vendor/7zz` a Full build prints a
warning and works like Lite at runtime (Homebrew `7zz`, no RAR).

### Requirements

- macOS 14 or later
- Xcode 16+ (developed with Xcode 27) and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- Lite (and Full without `Vendor/7zz`): `brew install sevenzip`, plus `brew install unar`
  for reading RAR (Homebrew's `sevenzip` has no RAR codec)

The app looks for `7zz` in this order: the custom path from Settings, the bundled one (Full),
`/opt/homebrew/bin/7zz`, `/usr/local/bin/7zz`, then `PATH`. For RAR, Lite also looks for an
official (RAR-capable) `7zz` in `~/bin` and `/Applications/7-Zip*`, and otherwise uses `unar`.
You can set a custom path in Settings. If `7zz` is missing, the app shows a screen explaining
how to install it.

### Build

```bash
brew install xcodegen sevenzip unar   # unar: RAR in Lite
xcodegen generate
Tools/fetch_7zz.sh   # Full only
xcodebuild -project SevenZipManager.xcodeproj -scheme SevenZipManager -configuration Release -derivedDataPath build/rel build
# Lite:
xcodebuild -project SevenZipManager.xcodeproj -scheme SevenZipManager-Lite -configuration Release-Lite -derivedDataPath build/rel build
```

The app ends up at `build/rel/Build/Products/Release/7-Zip.app` (Lite:
`build/rel/Build/Products/Release-Lite/7-Zip.app`).

Old build folders leave registrations of their copy of the app and the Finder extension behind
(Open With duplicates, an old Finder menu icon). Keep only one copy registered with:

```bash
Tools/clean_registrations.sh build/rel/Build/Products/Release/7-Zip.app
killall Finder
```

Tests (XCTest against the real `7zz`, using temp files):

```bash
xcodebuild -project SevenZipManager.xcodeproj -scheme SevenZipManager test -destination 'platform=macOS'
```

Debug builds also have a headless smoke test that opens an archive through the real
document and view-model code:

```bash
SEVENZIPMANAGER_SELFTEST=/path/to/archive.7z "<Debug app>/Contents/MacOS/7-Zip"
```

### Project layout

| Path | Contents |
| --- | --- |
| `project.yml` | XcodeGen spec (targets: `SevenZipKit`, `SevenZipManager`, `FinderExtension`, `SevenZipKitTests`; Full/Lite configurations) |
| `Sources/SevenZipKit` | Engine: process runner (progress, prompts, cancel, pause), `l -slt` parser and tree, add options, commands |
| `Sources/App` | The app: NSDocument viewer, archive window, table, dialogs, settings, menus, Finder command handler |
| `Sources/FinderExtension` | Finder Sync extension (sandboxed), Finder context menu |
| `Sources/Shared` | Finder action definitions and URL format, shared by the app and the extension |
| `Tools/gen_formats.py` | The list of formats: generates `Sources/App/Info-Full.plist`, `Info-Lite.plist` (document types, imported UTIs), `Sources/Shared/ArchiveFormats.swift` and `Tools/doc-icons.txt` |
| `Tools/make_doc_icons.swift` | Renders the per-format document icons at build time (set: `DOC_ICON_SET`, default `graphite`) and preview sheets (`--preview`) |
| `Tools/make_menu_icon.swift` | Renders the monochrome Finder menu icon |
| `Tools/fetch_7zz.sh`, `Tools/bundle_7zz.sh` | Official 7zz for the Full variant (download; build phase) |
| `Tools/clean_registrations.sh` | Removes stale LaunchServices / PlugInKit registrations |
| `Tools/l10n/` | Builds `Sources/Shared/Localizable.xcstrings` from 7-Zip's `Lang/*.txt` and the app's own translations |
| `Tests/SevenZipKitTests` | Engine and parser tests |
| `Sources/Shared/Assets.xcassets` | App icon, Graphite (app + Finder extension) and Finder menu icon |
| `Sources/App/IconVariants.xcassets` | Dock icons for Settings › General › Appearance: Graphite, Dark, Light, Blue, Green, Orange, Purple, Classic, Glass (runtime only; the default is the bundle icon's style) |
| `Sources/App/BundleIcons.xcassets` | Bundle app icons for release DMGs of other icon sets (build settings `APP_ICON_STYLE`, `APP_ICON_NAME`, set by `Tools/release.sh`); rendered with `swift Tools/make_icon.swift <style> icon_<size>.png <size>` |
| `Tools/make_icon.swift` | Vector source of the icons: `swift Tools/make_icon.swift graphite out.png 1024` (graphite, dark, light, blue, green, orange, purple, classic, glass) |

### How the engine works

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
