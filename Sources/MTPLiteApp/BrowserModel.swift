import Foundation
import AppKit
import MTPCore

/// State for the single window: current folder (Switch side), connection status and ongoing transfers.
@MainActor
final class BrowserModel: ObservableObject {
    @Published var entries: [MTPEntry] = []
    @Published var path: [(id: UInt32, name: String)] = []
    @Published var statusMessage: String = "Disconnected"
    @Published var isConnected: Bool = false
    @Published var transfers: [Transfer] = []
    @Published var storages: [MTPStorage] = []
    @Published var currentStorageId: UInt32?
    @Published var pendingMove: MTPEntry?

    struct Transfer: Identifiable {
        let id = UUID()
        let name: String
        var progress: Double
        var done: Bool = false
        var error: String?
    }

    private let session = MTPSession()

    var currentFolderId: UInt32 { path.last?.id ?? 0 }

    /// Ends the connection and resets all UI state: current folder, storages, transfers
    /// (including failed ones) and the status message — as if the app had just launched.
    func disconnect() {
        Task { await session.disconnect() }
        entries = []
        path = []
        storages = []
        currentStorageId = nil
        transfers = []
        isConnected = false
        statusMessage = "Disconnected"
    }

    func connect() {
        Task {
            statusMessage = "Connecting…"
            do {
                try await session.connect()
                storages = await session.storages
                currentStorageId = await session.storageId
                path = [(await session.rootFolderId, "Switch")]
                isConnected = true
                statusMessage = "Connected"
                await refresh()
            } catch {
                isConnected = false
                statusMessage = (error as? MTPError)?.errorDescription ?? "Error connecting: \(error.localizedDescription)"
            }
        }
    }

    /// Switches the active storage (e.g. "SD Card" → "Installed games") and resets navigation to its root.
    func selectStorage(_ storage: MTPStorage) {
        guard storage.id != currentStorageId else { return }
        Task {
            do {
                try await session.selectStorage(storage.id)
                currentStorageId = storage.id
                path = [(await session.rootFolderId, storage.description)]
                await refresh()
            } catch {
                statusMessage = (error as? MTPError)?.errorDescription ?? "Error switching storage: \(error.localizedDescription)"
            }
        }
    }

    func refresh() async {
        guard isConnected else { return }
        do {
            entries = try await session.listFolder(parentId: currentFolderId).sorted {
                if $0.isFolder != $1.isFolder { return $0.isFolder }
                return $0.name.lowercased() < $1.name.lowercased()
            }
        } catch {
            statusMessage = (error as? MTPError)?.errorDescription ?? "Error listing files: \(error.localizedDescription)"
        }
    }

    /// Marks a file/folder as "cut", to be moved once the user navigates to the destination.
    func beginMove(_ entry: MTPEntry) {
        pendingMove = entry
    }

    func cancelMove() {
        pendingMove = nil
    }

    /// Moves the cut item into the current folder (wherever the user has navigated to).
    func confirmMoveHere() {
        guard let entry = pendingMove else { return }
        guard entry.id != currentFolderId, entry.parentId != currentFolderId else {
            statusMessage = "Already in that folder."
            pendingMove = nil
            return
        }
        let targetParentId = currentFolderId
        Task {
            do {
                try await session.move(entryId: entry.id, toParentId: targetParentId)
                pendingMove = nil
                await refresh()
            } catch {
                statusMessage = (error as? MTPError)?.errorDescription ?? "Error moving: \(error.localizedDescription)"
            }
        }
    }

    /// Recursively copies the current folder's tree (`tree`-style text) to the clipboard.
    func copyTreeToClipboard() {
        guard isConnected else { return }
        let folderId = currentFolderId
        let folderName = path.last?.name ?? "Switch"
        Task {
            do {
                let text = try await session.treeText(rootId: folderId, rootName: folderName)
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
                statusMessage = "Folder tree copied to clipboard"
            } catch {
                statusMessage = (error as? MTPError)?.errorDescription ?? "Error copying tree: \(error.localizedDescription)"
            }
        }
    }

    func open(_ entry: MTPEntry) {
        guard entry.isFolder else { return }
        path.append((entry.id, entry.name))
        Task { await refresh() }
    }

    func goTo(index: Int) {
        guard index < path.count - 1 else { return }
        path.removeSubrange((index + 1)...)
        Task { await refresh() }
    }

    func download(_ entry: MTPEntry, to directory: URL) {
        guard !entry.isFolder else { return }
        let dest = directory.appendingPathComponent(entry.name).path
        let transferId = UUID()
        transfers.append(Transfer(name: entry.name, progress: 0))
        let idx = transfers.count - 1
        Task {
            do {
                try await session.download(fileId: entry.id, to: dest) { progress in
                    Task { @MainActor in
                        if idx < self.transfers.count { self.transfers[idx].progress = progress }
                    }
                }
                transfers[idx].progress = 1
                transfers[idx].done = true
            } catch {
                transfers[idx].error = (error as? MTPError)?.errorDescription ?? error.localizedDescription
            }
        }
        _ = transferId
    }

    func upload(fileURL: URL) {
        let transferId = transfers.count
        transfers.append(Transfer(name: fileURL.lastPathComponent, progress: 0))
        Task {
            do {
                let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
                let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
                try await session.upload(localPath: fileURL.path, fileName: fileURL.lastPathComponent, sizeBytes: size, parentId: currentFolderId) { progress in
                    Task { @MainActor in
                        if transferId < self.transfers.count { self.transfers[transferId].progress = progress }
                    }
                }
                try await session.refreshFromDevice()
                transfers[transferId].progress = 1
                transfers[transferId].done = true
                await refresh()
            } catch {
                transfers[transferId].error = (error as? MTPError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    /// Sends an entire folder (recursively): creates every subfolder on the device and sends each file
    /// in the right place. The progress bar is a single entry, with progress aggregated by bytes.
    func uploadFolder(folderURL: URL) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: folderURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else { return }

        struct LocalFile { let url: URL; let relativeDirs: [String]; let size: UInt64 }
        var files: [LocalFile] = []
        var totalBytes: UInt64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            guard values?.isDirectory == false else { continue }
            // Lixo de metadado do macOS que o device recusa de qualquer forma (ex.: ".DS_Store is not allowed").
            if url.lastPathComponent == ".DS_Store" || url.lastPathComponent.hasPrefix("._") { continue }
            let size = UInt64(values?.fileSize ?? 0)
            let relativeDirs = url.deletingLastPathComponent().pathComponents.suffix(from: folderURL.pathComponents.count - 1).map { $0 }
            files.append(LocalFile(url: url, relativeDirs: Array(relativeDirs), size: size))
            totalBytes += size
        }
        guard !files.isEmpty else {
            statusMessage = "Empty folder, nothing to send."
            return
        }

        let transferId = transfers.count
        transfers.append(Transfer(name: folderURL.lastPathComponent, progress: 0))
        let rootParentId = currentFolderId
        Task {
            do {
                var folderIdCache: [String: UInt32] = [:]
                var sentBytes: UInt64 = 0
                for file in files {
                    var parentId = rootParentId
                    var pathKey = ""
                    for folderName in file.relativeDirs {
                        pathKey += "/\(folderName)"
                        if let cached = folderIdCache[pathKey] {
                            parentId = cached
                        } else {
                            let id = try await session.resolveOrCreateFolder(name: folderName, parentId: parentId)
                            folderIdCache[pathKey] = id
                            parentId = id
                        }
                    }
                    let fileBaseBytes = sentBytes
                    try await session.upload(localPath: file.url.path, fileName: file.url.lastPathComponent, sizeBytes: file.size, parentId: parentId) { progress in
                        Task { @MainActor in
                            guard transferId < self.transfers.count, totalBytes > 0 else { return }
                            let done = Double(fileBaseBytes) + Double(file.size) * progress
                            self.transfers[transferId].progress = done / Double(totalBytes)
                        }
                    }
                    sentBytes += file.size
                }
                try await session.refreshFromDevice()
                transfers[transferId].progress = 1
                transfers[transferId].done = true
                await refresh()
            } catch {
                transfers[transferId].error = (error as? MTPError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
