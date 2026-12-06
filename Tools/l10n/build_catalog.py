#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Builds Sources/Shared/Localizable.xcstrings.

Keys: every localizable string the compiler extracted (SWIFT_EMIT_LOC_STRINGS)
in Debug and Debug-Lite builds. Translations:
  - 7-Zip's own Lang/*.txt files (GNU LGPL, by the 7-Zip translators), where
    the app's English string matches a 7-Zip string (or a template below);
  - Tools/l10n/pl_app.py for Polish app-specific strings;
  - Tools/l10n/app/<code>.json for app-specific strings in other languages
    (English key -> translation; these win over 7-Zip's Lang files).
Other strings fall back to English.

Usage:
  xcodebuild ... -configuration Debug -derivedDataPath build/dbg build
  (and -configuration Debug-Lite with the Lite scheme, for Lite-only strings)
  python3 Tools/l10n/build_catalog.py <7-Zip Lang dir> [build/dbg]
  (without a Lang folder, e.g. "-", existing translations are kept and only
  new keys and pl_app.py are applied)

The Lang folder ships with the Windows 7-Zip installer (7zXXXX-x64.exe opens
with 7zz: `7zz e 7z2301-x64.exe 'Lang/*' -oLang`).
"""
import glob
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from pl_app import PL  # noqa: E402

# Language code -> {English key: translation}, from Tools/l10n/app/<code>.json.
APP = {os.path.splitext(os.path.basename(p))[0]: json.load(open(p, encoding="utf-8"))
       for p in sorted(glob.glob(os.path.join(HERE, "app", "*.json")))}
APP["pl"] = PL

# 7-Zip Lang file name -> Apple language code (None = skip).
LANG_CODES = {
    "zh-cn": "zh-Hans", "zh-tw": "zh-Hant", "pt-br": "pt-BR", "sr-spc": "sr", "sr-spl": "sr-Latn",
    "ku-ckb": "ckb", "uz-cyrl": "uz-Cyrl", "pa-in": "pa", "va": None, "mng": "mn-Mong", "mng2": None,
}

# App key -> (7-Zip string id, replacement for "{0}", suffix appended to the translation)
TEMPLATES = {
    'Extract to "%@/"': (2327, '"%@/"', ""),
    'Add to "%@"': (2328, '"%@"', ""),
    'Compress to "%@" and email': (2330, '"%@"', ""),
    "Bookmark %lld": (None, None, ""),
    "Are you sure you want to delete these %lld items?": (6105, "%lld", ""),
    "Are you sure you want to delete '%@'?": (6103, "%@", ""),
    "Cannot open %@ as an archive": (3005, "%@", ""),
    "%@ bytes": (3504, "%@", ""),
    "Add to Archive": (4000, None, ""),
    "Calculating checksums…": (7500, None, ""),
    "Reenter password": (3802, None, ""),
    "Passwords do not match.": (3804, None, "."),
    "Wrong password.": (3729, None, "."),
    "Calculate": (553, None, ""),
}


def parse_lang(path):
    text = open(path, encoding="utf-8-sig").read().replace("\r\n", "\n")
    d, cur = {}, None
    for ln in text.split("\n"):
        if ln.startswith(";"):
            continue
        if re.fullmatch(r"\d+", ln.strip()):
            cur = int(ln.strip())
            continue
        if cur is None:
            continue
        d[cur] = ln
        cur += 1
    return d


def norm(s):
    s = s.replace("&&", "\0").replace("&", "").replace("\0", "&")
    return s.replace("...", "…").strip()


def clean_translation(s):
    s = norm(s).replace("\\n", "\n")
    return s


def extracted_keys(build_dir):
    keys = set()
    pattern = os.path.join(build_dir, "Build/Intermediates.noindex/*.build/Debug*/*.build/Objects-normal/*/*.stringsdata")
    for f in glob.glob(pattern):
        d = json.load(open(f))
        for entries in d.get("tables", {}).values():
            for e in entries:
                keys.add(e["key"])
    return {k for k in keys if re.search(r"[A-Za-z]", k)}


def specifiers(s):
    """Format specifiers, without positions (%2$@ counts as %@)."""
    return [re.sub(r"\d+\$", "", m) for m in re.findall(r"%(?:\d+\$)?(?:llu|lld|ld|d|@|f|%)", s)]


def main():
    lang_dir = sys.argv[1]
    build_dir = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "build/dbg")
    keys = sorted(extracted_keys(build_dir))
    if not keys:
        sys.exit("no extracted strings found; build Debug with SWIFT_EMIT_LOC_STRINGS=YES first")

    out = os.path.join(ROOT, "Sources/Shared/Localizable.xcstrings")
    if not os.path.exists(os.path.join(lang_dir, "en.ttt")):
        # No 7-Zip Lang folder at hand: keep the catalog's existing translations,
        # add the new keys (Polish from pl_app.py) and drop keys no longer used.
        old = json.load(open(out, encoding="utf-8"))["strings"]
        strings = {}
        for key in keys:
            loc = dict(old.get(key, {}).get("localizations", {}))
            for code, tr in APP.items():
                if key in tr and tr[key] != key and sorted(specifiers(tr[key])) == sorted(specifiers(key)):
                    loc[code] = {"stringUnit": {"state": "translated", "value": tr[key]}}
            strings[key] = {"localizations": loc} if loc else {}
        catalog = {"sourceLanguage": "en", "strings": strings, "version": "1.0"}
        with open(out, "w", encoding="utf-8") as f:
            json.dump(catalog, f, ensure_ascii=False, indent=2, sort_keys=True)
            f.write("\n")
        missing_pl = [k for k in keys if "pl" not in strings[k].get("localizations", {})]
        print(f"{len(keys)} keys (existing translations kept); missing pl: {missing_pl}")
        return

    en = parse_lang(os.path.join(lang_dir, "en.ttt"))
    en_index = {}
    for i, v in sorted(en.items()):
        n = norm(v)
        if n and "{" not in n:
            en_index.setdefault(n, i)
            en_index.setdefault(n.lower(), i)

    langs = {}
    for path in sorted(glob.glob(os.path.join(lang_dir, "*.txt"))):
        name = os.path.splitext(os.path.basename(path))[0]
        code = LANG_CODES.get(name, name)
        if code:
            langs[code] = parse_lang(path)

    strings = {}
    stats = {}
    for key in keys:
        entry = {}
        tpl = TEMPLATES.get(key)
        sid = tpl[0] if tpl else en_index.get(key, en_index.get(key.lower()))
        for code, tr in sorted(langs.items()):
            value = None
            if key in APP.get(code, {}):
                value = APP[code][key]
            elif sid is not None and tr.get(sid, "").strip():
                value = clean_translation(tr[sid])
                if tpl:
                    if tpl[1] is not None:
                        if "{0}" not in value:
                            value = None
                        else:
                            value = value.replace("{0}", tpl[1])
                    if value is not None:
                        value += tpl[2]
                # Keep the English letter case style of short labels ("Open archive").
            if value is None or sorted(specifiers(value)) != sorted(specifiers(key)):
                continue
            if value == key and code != "pl":
                continue
            entry[code] = {"stringUnit": {"state": "translated", "value": value}}
            stats[code] = stats.get(code, 0) + 1
        strings[key] = {"localizations": entry} if entry else {}
        if not entry:
            strings[key] = {}

    catalog = {"sourceLanguage": "en", "strings": strings, "version": "1.0"}
    with open(out, "w", encoding="utf-8") as f:
        json.dump(catalog, f, ensure_ascii=False, indent=2, sort_keys=True)
        f.write("\n")
    missing_pl = [k for k in keys if "pl" not in strings[k].get("localizations", {})]
    print(f"{len(keys)} keys, {len(stats)} languages; pl: {stats.get('pl', 0)}")
    if missing_pl:
        print("missing Polish:", *missing_pl, sep="\n  ")


if __name__ == "__main__":
    main()
