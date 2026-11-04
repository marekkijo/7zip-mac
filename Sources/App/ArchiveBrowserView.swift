import SwiftUI
import SevenZipKit

/// Main content of an archive window: path bar, file table, status bar.
struct ArchiveBrowserView: View {
    @ObservedObject var model: ArchiveViewModel

    var body: some View {
        VStack(spacing: 0) {
            PathBar(model: model)
            Divider()
            if model.isNestedCopy {
                ReadOnlyCopyBanner(parentName: model.nestedParentName)
                Divider()
            }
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
            Button { model.goUp() } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless)
                .disabled(model.currentFolder?.parent == nil)
                .help("Up one level")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    crumb(title: model.archiveName, icon: "archivebox", path: "")
                    ForEach(model.currentFolder?.pathComponents ?? [], id: \.path) { node in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        crumb(title: node.name, icon: "folder", path: node.path)
                    }
                }
            }
            Spacer(minLength: 8)
            if model.isNestedCopy {
                Label("Read-only copy", systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("This archive was opened from inside another archive. Changes are not written back.")
            } else if model.listing != nil && !model.canModify {
                Label("Read-only", systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("7-Zip cannot modify archives of this type.")
            }
            TextField("Filter", text: $model.filterText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func crumb(title: String, icon: String, path: String) -> some View {
        Button { model.navigate(toPath: path) } label: {
            Label(title, systemImage: icon).lineLimit(1)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(path == model.currentPath ? .primary : .secondary)
    }
}

/// Shown above the list of an archive opened from inside another archive.
struct ReadOnlyCopyBanner: View {
    let parentName: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Read-only copy").fontWeight(.semibold)
                Group {
                    if let parentName {
                        Text("This archive was opened from inside “\(parentName)”. Changes are not saved back to that archive, and files you open from here are read-only.")
                    } else {
                        Text("This archive was opened from inside another archive. Changes are not saved back to that archive, and files you open from here are read-only.")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }
}

struct StatusBar: View {
    @ObservedObject var model: ArchiveViewModel

    var body: some View {
        HStack {
            Text(model.statusText)
            Spacer()
            if let l = model.listing {
                Text([l.type, model.headersEncrypted ? "encrypted" : nil,
                      "\(l.root.fileCount) files", SizeFormat.human(l.root.size)].compactMap { $0 }.joined(separator: " · "))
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
