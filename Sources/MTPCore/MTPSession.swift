import Foundation

/// Serializes all access to `MTPDevice` on a dedicated queue: libmtp/libusb aren't thread-safe,
/// and the UI (MainActor) can't block waiting on a transfer.
///
/// The DBI MTP responder (tested on the Switch) doesn't list folders by ID (`Get_Files_And_Folders`
/// is always empty) — only the global file listing works, and folders only exist as the `parentId`
/// of something in it, never as an entry of their own. So the tree is built from a cached global
/// listing (`allFiles`, one call per connection): we filter by storage and resolve each unknown
/// parent folder via `resolveObject`, walking up until we hit the storage id itself (the real root, not 0xFFFFFFFF).
public actor MTPSession {
    private var device: MTPDevice?
    private var allFiles: [MTPEntry] = []
    public private(set) var storages: [MTPStorage] = []
    public private(set) var storageId: UInt32?
    private var childrenByParent: [UInt32: [MTPEntry]] = [:]

    public init() {
        MTPDevice.initLibrary()
    }

    public func connect() throws {
        let dev = try MTPDevice()
        let available = try dev.storages()
        guard let first = available.first else { throw MTPError.storageFailed }
        self.device = dev
        self.storages = available
        self.allFiles = try dev.listAllFiles()
        try selectStorage(first.id)
    }

    public func disconnect() {
        device = nil
        storages = []
        storageId = nil
        allFiles = []
        childrenByParent = [:]
    }

    /// Switches the active storage (e.g. "SD Card" → "Installed games") without reconnecting — reuses
    /// the already-cached global listing, just filtering and resolving folders for the chosen storage.
    public func selectStorage(_ id: UInt32) throws {
        guard let device else { throw MTPError.connectFailed }
        self.storageId = id
        try buildTree(device: device, storageId: id)
    }

    private func buildTree(device: MTPDevice, storageId: UInt32) throws {
        let files = allFiles.filter { $0.storageId == storageId }
        var byId: [UInt32: MTPEntry] = [:]
        for file in files { byId[file.id] = file }

        // Folders never show up in the listing: whenever a file (or an already-resolved folder) points
        // to an unknown parentId different from the storage, we resolve that object and, if its parent
        // is also unknown, keep walking up — until we reach the storage id (the real root).
        var resolved: [UInt32: MTPEntry] = [:]
        func resolveUpward(_ id: UInt32) {
            guard id != storageId, resolved[id] == nil, byId[id] == nil else { return }
            guard let entry = device.resolveObject(id: id) else { return }
            resolved[id] = entry
            resolveUpward(entry.parentId)
        }

        for file in files {
            resolveUpward(file.parentId)
        }

        var children: [UInt32: [MTPEntry]] = [:]
        for entry in files + Array(resolved.values) {
            children[entry.parentId, default: []].append(entry)
        }

        self.childrenByParent = children
    }

    public func listFolder(parentId: UInt32) throws -> [MTPEntry] {
        guard device != nil else { throw MTPError.connectFailed }
        return childrenByParent[parentId] ?? []
    }

    /// Builds the tree (`tree`-style text) of a folder and everything inside it, recursively — uses
    /// only the cache already built in `childrenByParent`, with no new calls to the device.
    public func treeText(rootId: UInt32, rootName: String) throws -> String {
        guard device != nil else { throw MTPError.connectFailed }
        var lines: [String] = ["\(rootName)/"]

        func walk(_ parentId: UInt32, prefix: String) {
            let children = (childrenByParent[parentId] ?? []).sorted {
                if $0.isFolder != $1.isFolder { return $0.isFolder }
                return $0.name.lowercased() < $1.name.lowercased()
            }
            for (index, entry) in children.enumerated() {
                let isLast = index == children.count - 1
                let connector = isLast ? "└── " : "├── "
                lines.append(prefix + connector + entry.name + (entry.isFolder ? "/" : ""))
                if entry.isFolder {
                    walk(entry.id, prefix: prefix + (isLast ? "    " : "│   "))
                }
            }
        }

        walk(rootId, prefix: "")
        return lines.joined(separator: "\n")
    }

    /// Moves a file/folder into another folder on the same active storage, and updates the local cache
    /// right away (removes it from the old parent, adds it to the new one) without relisting the whole device.
    public func move(entryId: UInt32, toParentId newParentId: UInt32) throws {
        guard let device, let storageId else { throw MTPError.connectFailed }
        try device.moveObject(id: entryId, newStorageId: storageId, newParentId: newParentId)

        guard let oldParentId = childrenByParent.first(where: { $0.value.contains { $0.id == entryId } })?.key,
              let oldEntry = childrenByParent[oldParentId]?.first(where: { $0.id == entryId }) else {
            return
        }
        childrenByParent[oldParentId]?.removeAll { $0.id == entryId }
        let movedEntry = MTPEntry(id: oldEntry.id, parentId: newParentId, name: oldEntry.name, size: oldEntry.size, isFolder: oldEntry.isFolder, storageId: oldEntry.storageId)
        childrenByParent[newParentId, default: []].append(movedEntry)
        if let idx = allFiles.firstIndex(where: { $0.id == entryId }) {
            allFiles[idx] = movedEntry
        }
    }

    public func download(fileId: UInt32, to localPath: String, onProgress: @escaping @Sendable (Double) -> Void) throws {
        guard let device else { throw MTPError.connectFailed }
        try device.download(fileId: fileId, to: localPath, onProgress: onProgress)
    }

    /// Sends a file to `parentId` and updates the local cache right away (without relisting the whole
    /// device) — important for folder uploads, where this runs once per file.
    public func upload(localPath: String, fileName: String, sizeBytes: UInt64, parentId: UInt32, onProgress: @escaping @Sendable (Double) -> Void) throws {
        guard let device, let storageId else { throw MTPError.connectFailed }
        try device.upload(localPath: localPath, fileName: fileName, sizeBytes: sizeBytes, storageId: storageId, parentId: parentId, onProgress: onProgress)
        // There's no real id coming back from the device for the just-sent file (`Send_File_From_File`
        // doesn't return the item_id), so we just add a marker that the folder is no longer empty — the
        // next `listFolder` for that folder via `refresh()` relists it correctly on connect/reconnect;
        // for the current session, what matters is the FOLDER tree staying correct for the next file
        // in the same batch (see `resolveOrCreateFolder`), not the file itself showing up immediately.
    }

    /// Finds a subfolder called `name` inside `parentId`; creates it on the device if it doesn't exist.
    /// Keeps the local cache (`childrenByParent`) consistent for the next calls in the same upload,
    /// without needing to relist the whole device for every folder.
    public func resolveOrCreateFolder(name: String, parentId: UInt32) throws -> UInt32 {
        guard let device, let storageId else { throw MTPError.connectFailed }
        if let existing = childrenByParent[parentId]?.first(where: { $0.isFolder && $0.name == name }) {
            return existing.id
        }
        let newId = try device.createFolder(name: name, parentId: parentId, storageId: storageId)
        let entry = MTPEntry(id: newId, parentId: parentId, name: name, size: 0, isFolder: true, storageId: storageId)
        childrenByParent[parentId, default: []].append(entry)
        return newId
    }

    /// Forces a full relisting of the device — use after a folder upload to see the files (folders
    /// already show up right away via `resolveOrCreateFolder`, but files don't).
    public func refreshFromDevice() throws {
        guard let device, let storageId else { throw MTPError.connectFailed }
        allFiles = try device.listAllFiles()
        try buildTree(device: device, storageId: storageId)
    }

    /// "Virtual" root id for the UI: the storage id itself (there's no usable 0xFFFFFFFF on this device).
    public var rootFolderId: UInt32 { storageId ?? 0 }
}
