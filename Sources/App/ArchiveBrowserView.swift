// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import SevenZipKit

/// Main content of an archive window: path bar, file table, status bar.
struct ArchiveBrowserView: View {
    @ObservedObject var model: ArchiveViewModel

    var body: some View {
        VStack(spacing: 0) {
            PathBar(model: model)
            Divider()
            ZStack {
                ArchiveTableView(model: model)
                if model.listing == nil {
                    if let error = model.loadError {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 40)).foregroundStyle(.orange)
                            Text("Cannot open “\(model.archiveName)”").font(.title3)
                            Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                            Button("Try Again") { model.reload() }
                        }
                        .padding(30)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                    } else if model.isLoading {
                        ProgressView("Opening…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.background)
                    }
                }
            }
            Divider()
            StatusBar(model: model)
        }
        .sheet(item: $model.extractRequest) { request in
            ExtractDialog(model: model, request: request)
        }
        .sheet(isPresented: $model.showInfo) {
            InfoSheet(model: model)
        }
    }
}

struct PathBar: View {
    @ObservedObject var model: ArchiveViewModel

    var body: some View {
        HStack(spacing: 6) {
            Button { model.goUp() } label: {
                // Borderless buttons only react on the glyph itself, so give it a real target.
                Image(systemName: "chevron.up")
                    .frame(width: 26, height: 22)
                    .contentShape(Rectangle())
            }
                .buttonStyle(.borderless)
                .disabled(model.currentFolder?.parent == nil && !model.isNested)
                .help("Up one level")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    let crumbs = model.crumbs
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { i, c in
                        if i > 0 {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        crumb(c, isLast: i == crumbs.count - 1)
                    }
                }
            }
            Spacer(minLength: 8)
            if model.hasUnsavedNestedChanges {
                Label("Modified", systemImage: "pencil.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("The outer archive could not be updated with the changes. It will be tried again when you leave this archive.")
            } else if let reason = model.readOnlyReason {
                Label("Read-only", systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(reason)
            }
            TextField("Filter", text: $model.filterText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func crumb(_ c: ArchiveViewModel.Crumb, isLast: Bool) -> some View {
        Button { model.open(crumb: c) } label: {
            Label(c.title, systemImage: c.isArchive ? "archivebox" : "folder").lineLimit(1)
                .padding(.horizontal, 4)
                .frame(minHeight: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(isLast ? .primary : .secondary)
    }
}

struct StatusBar: View {
    @ObservedObject var model: ArchiveViewModel

    var body: some View {
        HStack {
            Text(model.statusText)
            Spacer()
            if let l = model.listing {
                Text([l.type, model.headersEncrypted ? String(localized: "encrypted") : nil,
                      String(localized: "\(l.root.fileCount) files"), SizeFormat.human(l.root.size)]
                    .compactMap { $0 }.joined(separator: " · "))
            }
            if model.isBusy { ProgressView().controlSize(.small) }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }
}

/// Properties of the archive and selected items.
struct InfoSheet: View {
    @ObservedObject var model: ArchiveViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Properties").font(.title2)
            List {
                ForEach(Array(model.infoRows().enumerated()), id: \.offset) { _, section in
                    Section(section.0) {
                        ForEach(Array(section.1.enumerated()), id: \.offset) { _, kv in
                            HStack(alignment: .top) {
                                Text(kv.key).foregroundStyle(.secondary).frame(width: 140, alignment: .leading)
                                Text(kv.value).textSelection(.enabled)
                                Spacer()
                            }
                        }
                    }
                }
            }
            .frame(minWidth: 520, minHeight: 360)
            HStack {
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}
