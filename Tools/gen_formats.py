#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Single source of truth for the archive formats the app opens.

Generates:
  Sources/App/Info-Full.plist        Info.plist of the Full variant (bundled 7zz, with RAR)
  Sources/App/Info-Lite.plist        Info.plist of the Lite variant (Homebrew 7zz; RAR via unar or an official 7zz)
  Sources/Shared/ArchiveFormats.swift  extension sets used by the app and the Finder extension
  Tools/doc-icons.txt                icon name + label for Tools/make_doc_icons.swift
  Tools/doc-icons.xcfilelist         the .icns files the "Document icons" build phase writes

Run after editing FORMATS:  python3 Tools/gen_formats.py
"""
import os
import plistlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PREFIX = "com.marekkijo.sevenzipmanager."

# Types macOS itself declares; everything else gets an imported declaration so
# LaunchServices knows it even when no other app declares it.
SYSTEM_UTIS = {
    "public.zip-archive", "public.tar-archive", "public.iso-image", "public.bzip2-archive",
    "public.z-archive", "public.cpio-archive", "org.gnu.gnu-zip-archive", "org.gnu.gnu-zip-tar-archive",
    "public.tar-bzip2-archive", "com.apple.disk-image-udif", "com.sun.java-archive", "com.apple.xar-archive",
}

# (icon/label, type name, UTI, extensions, role, rar_only)
# rar_only: declared by both variants (Lite reads RAR with a tool the user installs
# and explains how to get one), but Lite's Finder menu offers it only once a tool is found.
# role: Editor = 7-Zip can update the archive; Viewer = open/extract only.
FORMATS = [
    ("7Z", "7-Zip archive", "org.7-zip.7-zip-archive", ["7z"], "Editor", False),
    ("ZIP", "ZIP archive", "public.zip-archive", ["zip"], "Editor", False),
    ("ZIPX", "ZIPX archive", "com.winzip.zipx-archive", ["zipx"], "Viewer", False),
    ("Z01", "Split ZIP archive", PREFIX + "zip-split", ["z01"], "Viewer", False),
    ("001", "Split archive (first volume)", PREFIX + "split-archive", ["001"], "Viewer", False),
    ("TAR", "TAR archive", "public.tar-archive", ["tar"], "Editor", False),
    ("GZ", "GZIP archive", "org.gnu.gnu-zip-archive", ["gz", "gzip"], "Viewer", False),
    ("TGZ", "TAR.GZ archive", "org.gnu.gnu-zip-tar-archive", ["tgz"], "Viewer", False),
    ("BZ2", "BZIP2 archive", "public.bzip2-archive", ["bz2", "bzip2"], "Viewer", False),
    ("TBZ", "TAR.BZ2 archive", "public.tar-bzip2-archive", ["tbz", "tbz2"], "Viewer", False),
    ("XZ", "XZ archive", "org.tukaani.xz-archive", ["xz"], "Viewer", False),
    ("TXZ", "TAR.XZ archive", "org.tukaani.tar-xz-archive", ["txz"], "Viewer", False),
    ("LZMA", "LZMA archive", "org.tukaani.lzma-archive", ["lzma"], "Viewer", False),
    ("LZ", "LZIP archive", "public.lzip-archive", ["lz"], "Viewer", False),
    ("TLZ", "TAR.LZ archive", "public.lzip-tar-archive", ["tlz"], "Viewer", False),
    ("ZST", "Zstandard archive", "com.facebook.zstandard-archive", ["zst"], "Viewer", False),
    ("TZST", "TAR.ZST archive", "com.facebook.zstandard-tar-archive", ["tzst"], "Viewer", False),
    ("Z", "Z archive", "public.z-archive", ["z"], "Viewer", False),
    ("TAZ", "TAR.Z archive", PREFIX + "tar-z-archive", ["taz"], "Viewer", False),
    ("WIM", "WIM image", "com.microsoft.wim-archive", ["wim"], "Editor", False),
    ("SWM", "Split WIM image", PREFIX + "swm-archive", ["swm"], "Viewer", False),
    ("ESD", "ESD image", PREFIX + "esd-archive", ["esd"], "Viewer", False),
    ("ISO", "ISO image", "public.iso-image", ["iso"], "Viewer", False),
    ("DMG", "Disk image", "com.apple.disk-image-udif", ["dmg", "img"], "Viewer", False),
    ("UDF", "UDF image", PREFIX + "udf-image", ["udf"], "Viewer", False),
    ("IMG", "Virtual disk image", PREFIX + "disk-image", ["vhd", "vhdx", "vmdk", "vdi", "qcow", "qcow2"], "Viewer", False),
    ("FS", "File system image", PREFIX + "fs-image", ["fat", "ntfs", "hfs", "apfs", "ext", "ext2", "ext3", "ext4", "mbr", "gpt"], "Viewer", False),
    ("SQFS", "SquashFS image", "com.plougher.squashfs-archive", ["squashfs"], "Viewer", False),
    ("CAB", "CAB archive", "com.microsoft.cab", ["cab"], "Viewer", False),
    ("MSI", "Windows Installer package", PREFIX + "msi-archive", ["msi", "msp"], "Viewer", False),
    ("CHM", "Compiled HTML Help", PREFIX + "chm-archive", ["chm", "chi", "chq", "chw"], "Viewer", False),
    ("ARJ", "ARJ archive", PREFIX + "arj-archive", ["arj"], "Viewer", False),
    ("LZH", "LZH archive", "public.archive.lha", ["lzh", "lha"], "Viewer", False),
    ("CPIO", "CPIO archive", "public.cpio-archive", ["cpio"], "Viewer", False),
    ("RPM", "RPM package", PREFIX + "rpm-archive", ["rpm"], "Viewer", False),
    ("DEB", "DEB package", PREFIX + "deb-archive", ["deb"], "Viewer", False),
    ("JAR", "Java archive", "com.sun.java-archive", ["jar"], "Editor", False),
    ("WAR", "Web application archive", "com.sun.web-application-archive", ["war"], "Editor", False),
    ("EAR", "Enterprise application archive", PREFIX + "ear-archive", ["ear"], "Editor", False),
    ("APK", "Android package", "public.archive.apk", ["apk"], "Editor", False),
    ("XPI", "XPI add-on", PREFIX + "xpi-archive", ["xpi"], "Editor", False),
    ("XAR", "XAR archive", "com.apple.xar-archive", ["xar"], "Viewer", False),
    # RAR: Full bundles the official 7zz with the RAR codec; Lite uses unar or an official 7zz.
    # ".partN.rar" volumes are ".rar".
    ("RAR", "RAR archive", "com.rarlab.rar-archive", ["rar"], "Viewer", True),
    ("R00", "RAR volume", PREFIX + "rar-volume", ["r%02d" % i for i in range(100)], "Viewer", True),
]


# Checksum files (7-Zip's hash handler): double-click verifies the listed files.
# (icon/label, type name, UTI, extensions)
CHECKSUMS = [
    ("SHA256", "SHA-256 checksum file", PREFIX + "checksum-sha256", ["sha256"]),
    ("SHA1", "SHA-1 checksum file", PREFIX + "checksum-sha1", ["sha1"]),
    ("SHA512", "SHA-512 checksum file", PREFIX + "checksum-sha512", ["sha512"]),
    ("MD5", "MD5 checksum file", PREFIX + "checksum-md5", ["md5"]),
]


def icon_name(label):
    return "Doc-" + label


def info_plist(full):
    with open(os.path.join(ROOT, "Tools", "Info.base.plist"), "rb") as f:
        info = plistlib.load(f)
    doc_types, imported = [], []
    for label, name, uti, exts, role, rar_only in FORMATS:
        doc_types.append({
            "CFBundleTypeName": name,
            "CFBundleTypeRole": role,
            "CFBundleTypeIconFile": icon_name(label),
            "LSHandlerRank": "Alternate",
            "LSItemContentTypes": [uti],
            "NSDocumentClass": "ArchiveDocument",
        })
        if uti not in SYSTEM_UTIS:
            imported.append({
                "UTTypeConformsTo": ["public.data", "public.archive"],
                "UTTypeDescription": name,
                "UTTypeIdentifier": uti,
                "UTTypeIconFile": icon_name(label),
                "UTTypeTagSpecification": {"public.filename-extension": exts},
            })
    for label, name, uti, exts in CHECKSUMS:
        doc_types.append({
            "CFBundleTypeName": name,
            "CFBundleTypeRole": "Viewer",
            "CFBundleTypeIconFile": icon_name(label),
            "LSHandlerRank": "Alternate",
            "LSItemContentTypes": [uti],
            "NSDocumentClass": "ArchiveDocument",
        })
        imported.append({
            # Not public.text: Finder would draw a text thumbnail instead of our icon.
            "UTTypeConformsTo": ["public.data", "public.content"],
            "UTTypeDescription": name,
            "UTTypeIdentifier": uti,
            "UTTypeIconFile": icon_name(label),
            "UTTypeTagSpecification": {"public.filename-extension": exts},
        })
    # Any file (rank None: never the default app, only opened on request) for
    # "Open as archive ›" and File › Open… of files with other extensions.
    doc_types.append({
        "CFBundleTypeName": "Any file",
        "CFBundleTypeRole": "Viewer",
        "LSHandlerRank": "None",
        "LSItemContentTypes": ["public.data", "public.item"],
        "NSDocumentClass": "ArchiveDocument",
    })
    info["CFBundleDocumentTypes"] = doc_types
    info["UTImportedTypeDeclarations"] = imported
    return info


def swift_set(exts):
    items = sorted(set(exts))
    lines, line = [], "       "
    for e in items:
        piece = ' "%s",' % e
        if len(line) + len(piece) > 110:
            lines.append(line)
            line = "       "
        line += piece
    lines.append(line)
    return "\n".join(lines)


def main():
    for full, name in ((True, "Info-Full.plist"), (False, "Info-Lite.plist")):
        with open(os.path.join(ROOT, "Sources", "App", name), "wb") as f:
            plistlib.dump(info_plist(full), f, sort_keys=False)

    common = [e for f in FORMATS if not f[5] for e in f[3]]
    rar = [e for f in FORMATS if f[5] for e in f[3]]
    swift = f"""// SPDX-License-Identifier: GPL-3.0-or-later
// Generated by Tools/gen_formats.py — do not edit by hand.

/// File name extensions of the archive formats the app opens.
enum ArchiveFormats {{
    /// Opened by every variant.
    static let commonExtensions: Set<String> = [
{swift_set(common)}
    ]

    /// RAR archives and old-style volumes; Lite reads them only with a tool the user installed.
    static let rarExtensions: Set<String> = [
{swift_set(rar)}
    ]

    #if LITE
    static let extensions = commonExtensions
    #else
    static let extensions = commonExtensions.union(rarExtensions)
    #endif
}}
"""
    with open(os.path.join(ROOT, "Sources", "Shared", "ArchiveFormats.swift"), "w") as f:
        f.write(swift)

    with open(os.path.join(ROOT, "Tools", "doc-icons.txt"), "w") as f:
        for label, *_ in FORMATS + CHECKSUMS:
            f.write(f"{icon_name(label)}\t{label}\n")
    # Declared outputs of the build phase, so Xcode signs the app again when only icons change.
    with open(os.path.join(ROOT, "Tools", "doc-icons.xcfilelist"), "w") as f:
        for name in sorted({icon_name(label) for label, *_ in FORMATS + CHECKSUMS}):
            f.write(f"$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/{name}.icns\n")
    print("generated Info-Full.plist, Info-Lite.plist, ArchiveFormats.swift, doc-icons.txt, doc-icons.xcfilelist")


if __name__ == "__main__":
    main()
