# Third-party notices

7-Zip for macOS (this repository) is © 2026 Marek Kijo and licensed under the
GNU General Public License, version 3 or (at your option) any later version
(GPL-3.0-or-later), see [LICENSE](LICENSE).

This is an **unofficial** project. It is not affiliated with or endorsed by
7-zip.org or Igor Pavlov. "7-Zip" is the name of Igor Pavlov's software; the
license of this repository grants no rights to that name.

## 7-Zip (engine)

7-Zip Copyright (C) 1999-2026 Igor Pavlov. https://www.7-zip.org/

The app does not link 7-Zip code. It runs the `7zz` console program as a
separate process.

- **Full variant:** bundles the **unmodified** official `7zz` binary for macOS
  from 7-zip.org (`Contents/MacOS/7zz`), downloaded by `Tools/fetch_7zz.sh`.
  Its complete license text, `License.txt` from the same archive, is included
  in the app as `Contents/Resources/7-Zip License.txt`.
- **Lite variant:** bundles no 7-Zip code; it uses a separately installed
  `7zz` (Homebrew formula `sevenzip`). It contains no RAR code either: to read
  RAR archives it runs a tool the user installed, if found — the official `7zz`
  from 7-zip.org, or `unar`/`lsar` (The Unarchiver's command line tools,
  Homebrew formula `unar`, GNU LGPL 2.1 or later, https://github.com/MacPaw/XADMaster).
  Neither is distributed with the app.

Licenses of `7zz`:

- GNU LGPL 2.1 or later, for most of the code
- GNU LGPL with the unRAR license restriction, for the RAR decompression code
- BSD 3-clause, for LZFSE and ZSTD decompression
  (Copyright (c) 2015-2016 Apple Inc., Copyright (c) Facebook, Inc.,
  Copyright (c) 2023-2026 Igor Pavlov)
- BSD 2-clause, for XXH64
  (Copyright (c) 2012-2021 Yann Collet, Copyright (c) 2023-2026 Igor Pavlov)

**Source code:** the corresponding 7-Zip source (`7zXXXX-src.tar.xz` for the
bundled version) is attached to every GitHub release that contains the Full
variant, and is also available at https://www.7-zip.org/download.html.

### unRAR license restriction

The decompression engine for RAR archives was developed using source code of
unRAR program. All copyrights to original unRAR code are owned by Alexander
Roshal. The license for original unRAR code has the following restriction:

> The unRAR sources cannot be used to re-create the RAR compression algorithm,
> which is proprietary. Distribution of modified unRAR sources in separate form
> or as a part of other software is permitted, provided that it is clearly
> stated in the documentation and source comments that the code may not be
> used to develop a RAR (WinRAR) compatible archiver.

## 7-Zip translations

Some UI strings are taken from 7-Zip's `Lang/*.txt` files (Copyright (C)
Igor Pavlov and the 7-Zip translators). They remain under the GNU LGPL 2.1 or
later.

## License texts

- [LICENSE](LICENSE): GNU General Public License, version 3
- [licenses/LGPL-2.1.txt](licenses/LGPL-2.1.txt): GNU Lesser General Public
  License, version 2.1 (7-Zip, its translations, `unar`)
- `7-Zip License.txt` (Full variant only): 7-Zip's own license file, with the
  BSD and unRAR terms

The app includes `LICENSE`, `THIRD_PARTY_NOTICES.md` and `LGPL-2.1.txt` in
`Contents/Resources`.
