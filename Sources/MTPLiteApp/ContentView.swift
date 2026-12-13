import SwiftUI
import UniformTypeIdentifiers
import MTPCore

struct ContentView: View {
    @EnvironmentObject var model: BrowserModel
    @State private var showImporter = false
    @State private var showFolderImporter = false
    @Namespace private var breadcrumbNamespace

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.isConnected {
                breadcrumb
                if let pending = model.pendingMove {
                    moveBar(pending)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Divider().opacity(0.5)
                list
                if !model.transfers.isEmpty {
                    transferPanel
                }
            } else {
                disconnectedState
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.pendingMove?.id)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.transfers.isEmpty)
        .background(Color(nsColor: .windowBackgroundColor))
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { model.upload(fileURL: url) }
        }
        .fileImporter(isPresented: $showFolderImporter, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.uploadFolder(folderURL: url) }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 26, height: 26)
                    Image(systemName: "arrow.up.arrow.down.square.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text("MTP Lite")
                    .font(.system(.headline, design: .rounded))
            }

            if model.isConnected {
                connectionBadge
            }

            Spacer()

            if model.isConnected {
                storagePicker
                Divider().frame(height: 16)
                headerButton(systemImage: "square.and.arrow.up", help: "Send file…") { showImporter = true }
                headerButton(systemImage: "folder.badge.plus", help: "Send folder…") { showFolderImporter = true }
                headerButton(systemImage: "arrow.clockwise", help: "Refresh") { Task { await model.refresh() } }
                headerButton(systemImage: "doc.on.clipboard", help: "Copy folder tree") { model.copyTreeToClipboard() }
                headerButton(systemImage: "eject.fill", help: "Disconnect", tint: .red) { model.disconnect() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var connectionBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Color.green)
                .frame(width: 6, height: 6)
            Text("Connected")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.green.opacity(0.12)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: connected to Switch")
    }

    private func headerButton(systemImage: String, help: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private var storagePicker: some View {
        Menu {
            ForEach(model.storages) { storage in
                Button {
                    model.selectStorage(storage)
                } label: {
                    if storage.id == model.currentStorageId {
                        Label(storage.description, systemImage: "checkmark")
                    } else {
                        Text(storage.description)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "externaldrive.fill")
                Text(model.storages.first { $0.id == model.currentStorageId }?.description ?? "Storage")
                    .lineLimit(1)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Current storage")
    }

    // MARK: - Disconnected hero state

    private var disconnectedState: some View {
        VStack(spacing: 20) {
            Spacer()
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.18), Color.accentColor.opacity(0.04)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .frame(width: 120, height: 120)
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(spacing: 6) {
                Text("No device connected")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                Text(model.statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Button {
                model.connect()
            } label: {
                Text("Connect to Switch")
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityHint("Searches for and connects to a Nintendo Switch via MTP")

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Move banner

    private func moveBar(_ entry: MTPEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "scissors")
                .foregroundStyle(Color.accentColor)
            Text("Moving ")
                .font(.callout)
                .foregroundColor(.secondary)
            + Text("\"\(entry.name)\"")
                .font(.callout.weight(.medium))
            Spacer()
            Button("Move here") { model.confirmMoveHere() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button("Cancel") { model.cancelMove() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.1))
    }

    // MARK: - Breadcrumb

    private var breadcrumb: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.path.enumerated()), id: \.offset) { idx, item in
                    Button(item.name) { model.goTo(index: idx) }
                        .buttonStyle(.plain)
                        .font(.callout.weight(idx == model.path.count - 1 ? .semibold : .regular))
                        .foregroundStyle(idx == model.path.count - 1 ? .primary : .secondary)
                    if idx < model.path.count - 1 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - File list

    private var list: some View {
        List(model.entries) { entry in
            fileRow(entry)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay {
            if model.entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("Empty folder")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func fileRow(_ entry: MTPEntry) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(entry.isFolder ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
                    .frame(width: 28, height: 28)
                Image(systemName: entry.isFolder ? "folder.fill" : "doc.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(entry.isFolder ? Color.accentColor : .secondary)
            }

            Text(entry.name)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            if !entry.isFolder {
                Text(byteString(entry.size))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                rowIconButton("arrow.down.circle", help: "Download") { downloadToDownloadsFolder(entry) }
            }

            rowIconButton("scissors", help: "Move") { model.beginMove(entry) }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.0001)) // keeps the clickable/hover area without changing the List's background
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if entry.isFolder { model.open(entry) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(entry.isFolder ? [.isButton] : [])
        .accessibilityLabel("\(entry.isFolder ? "Folder" : "File") \(entry.name)" + (entry.isFolder ? "" : ", \(byteString(entry.size))"))
    }

    private func rowIconButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - Transfers

    private var transferPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.transfers) { t in
                    transferRow(t)
                }
            }
            .padding(10)
        }
        .background(.bar)
        .frame(maxHeight: 140)
    }

    private func transferRow(_ t: BrowserModel.Transfer) -> some View {
        HStack(spacing: 8) {
            statusIcon(for: t)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(t.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                if let error = t.error {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else if !t.done {
                    ProgressView(value: t.progress)
                        .progressViewStyle(.linear)
                        .tint(Color.accentColor)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func statusIcon(for t: BrowserModel.Transfer) -> some View {
        if t.error != nil {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
        } else if t.done {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            Image(systemName: "arrow.up.arrow.down.circle")
                .foregroundStyle(Color.accentColor)
        }
    }

    // MARK: - Helpers

    private func downloadToDownloadsFolder(_ entry: MTPEntry) {
        guard let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        model.download(entry, to: dir)
    }

    private func byteString(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
