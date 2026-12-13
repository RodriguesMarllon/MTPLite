import CLibMTP
import Foundation

/// A file or folder on the MTP device, as libmtp returns it (flat list with parent id).
public struct MTPEntry: Identifiable, Hashable, Sendable {
    public let id: UInt32
    public let parentId: UInt32
    public let name: String
    public let size: UInt64
    public let isFolder: Bool
    public let storageId: UInt32
}

/// A storage on the device (e.g. "1: SD Card", "4: Installed games" on the Switch).
public struct MTPStorage: Identifiable, Hashable, Sendable {
    public let id: UInt32
    public let description: String
}

public enum MTPError: Error, LocalizedError {
    case noDeviceFound
    case connectFailed
    case storageFailed
    case listFailed
    case transferFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noDeviceFound: return "No MTP device found. Check the cable and that the Switch is in MTP mode (Server started in DBI)."
        case .connectFailed: return "Could not connect to the device."
        case .storageFailed: return "Could not read the device storage."
        case .listFailed: return "Could not list the files."
        case .transferFailed(let msg): return "Transfer failed: \(msg)"
        }
    }
}

/// Thin wrapper over the libmtp C API. One instance represents an open session with the device.
/// Not thread-safe by default: every call must come from the same queue (see `MTPCore/MTPActor`).
public final class MTPDevice {
    private var raw: UnsafeMutablePointer<LIBMTP_mtpdevice_t>

    public static func initLibrary() {
        LIBMTP_Init()
    }

    public init() throws {
        guard let dev = LIBMTP_Get_First_Device() else {
            throw MTPError.noDeviceFound
        }
        self.raw = dev
    }

    deinit {
        LIBMTP_Release_Device(raw)
    }

    /// Lists ALL files on the device (every storage), with no folder filter.
    /// The DBI MTP responder (Switch) doesn't implement per-folder listing (`Get_Files_And_Folders`
    /// always comes back empty, for any storage and any root id tried — 0xFFFFFFFF, 0, and the
    /// storage id itself); only the global listing works. See `resolveObject` for naming folders,
    /// which also don't show up here (none has `filetype == .folder` in the global listing).
    public func listAllFiles() throws -> [MTPEntry] {
        guard let files = LIBMTP_Get_Filelisting_With_Callback(raw, nil, nil) else { return [] }
        var result: [MTPEntry] = []
        var current: UnsafeMutablePointer<LIBMTP_file_t>? = files
        while let f = current {
            let name = f.pointee.filename.map { String(cString: $0) } ?? "(unnamed)"
            result.append(MTPEntry(id: f.pointee.item_id, parentId: f.pointee.parent_id, name: name, size: f.pointee.filesize, isFolder: false, storageId: f.pointee.storage_id))
            let next = f.pointee.next
            LIBMTP_destroy_file_t(f)
            current = next
        }
        return result
    }

    /// Resolves the name, type and parent of an object by ID — this is how folder names are
    /// discovered on this device, since folders never show up in any listing (see `listAllFiles`).
    public func resolveObject(id: UInt32) -> MTPEntry? {
        guard let f = LIBMTP_Get_Filemetadata(raw, id) else { return nil }
        defer { LIBMTP_destroy_file_t(f) }
        let name = f.pointee.filename.map { String(cString: $0) } ?? "(unnamed)"
        let isFolder = f.pointee.filetype == LIBMTP_FILETYPE_FOLDER
        return MTPEntry(id: f.pointee.item_id, parentId: f.pointee.parent_id, name: name, size: f.pointee.filesize, isFolder: isFolder, storageId: f.pointee.storage_id)
    }

    /// Storages available on the device (e.g. "1: SD Card", "4: Installed games" on the Switch).
    /// Deve ser chamado antes do primeiro `listAllFiles`/`upload`.
    public func storages() throws -> [MTPStorage] {
        if LIBMTP_Get_Storage(raw, LIBMTP_STORAGE_SORTBY_NOTSORTED) != 0 {
            throw MTPError.storageFailed
        }
        var result: [MTPStorage] = []
        var current: UnsafeMutablePointer<LIBMTP_devicestorage_t>? = raw.pointee.storage
        while let s = current {
            let description = s.pointee.StorageDescription.map { String(cString: $0) } ?? "Storage \(s.pointee.id)"
            result.append(MTPStorage(id: s.pointee.id, description: description))
            current = s.pointee.next
        }
        return result
    }

    /// Baixa um arquivo do dispositivo para um caminho local, reportando progresso de 0 a 1.
    public func download(fileId: UInt32, to localPath: String, onProgress: @escaping (Double) -> Void) throws {
        final class Box { let cb: (Double) -> Void; init(_ cb: @escaping (Double) -> Void) { self.cb = cb } }
        let box = Box(onProgress)
        let ctx = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<Box>.fromOpaque(ctx).release() }

        let callback: LIBMTP_progressfunc_t = { sent, total, data in
            guard let data else { return 0 }
            let box = Unmanaged<Box>.fromOpaque(data).takeUnretainedValue()
            if total > 0 { box.cb(Double(sent) / Double(total)) }
            return 0
        }

        let rc = LIBMTP_Get_File_To_File(raw, fileId, localPath, callback, ctx)
        if rc != 0 {
            throw MTPError.transferFailed("Get_File_To_File returned \(rc)")
        }
    }

    /// Envia um arquivo local para uma pasta do dispositivo, reportando progresso de 0 a 1.
    public func upload(localPath: String, fileName: String, sizeBytes: UInt64, storageId: UInt32, parentId: UInt32, onProgress: @escaping (Double) -> Void) throws {
        let fileInfo = LIBMTP_new_file_t()
        defer { LIBMTP_destroy_file_t(fileInfo) }
        fileInfo?.pointee.filesize = sizeBytes
        fileInfo?.pointee.filename = strdup(fileName)
        fileInfo?.pointee.filetype = LIBMTP_FILETYPE_UNKNOWN
        fileInfo?.pointee.parent_id = parentId
        fileInfo?.pointee.storage_id = storageId

        final class Box { let cb: (Double) -> Void; init(_ cb: @escaping (Double) -> Void) { self.cb = cb } }
        let box = Box(onProgress)
        let ctx = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<Box>.fromOpaque(ctx).release() }

        let callback: LIBMTP_progressfunc_t = { sent, total, data in
            guard let data else { return 0 }
            let box = Unmanaged<Box>.fromOpaque(data).takeUnretainedValue()
            if total > 0 { box.cb(Double(sent) / Double(total)) }
            return 0
        }

        guard let fileInfo else { throw MTPError.transferFailed("could not allocate file metadata") }
        let rc = LIBMTP_Send_File_From_File(raw, localPath, fileInfo, callback, ctx)
        if rc != 0 {
            throw MTPError.transferFailed("Send_File_From_File returned \(rc)")
        }
    }

    /// Creates a folder on the device. Returns the new id, or throws if the device refuses (0).
    public func createFolder(name: String, parentId: UInt32, storageId: UInt32) throws -> UInt32 {
        let newId = LIBMTP_Create_Folder(raw, strdup(name), parentId, storageId)
        guard newId != 0 else { throw MTPError.transferFailed("Create_Folder failed for \"\(name)\"") }
        return newId
    }

    /// Move um objeto (arquivo ou pasta) pra outra pasta, dentro da mesma storage ou entre storages.
    public func moveObject(id: UInt32, newStorageId: UInt32, newParentId: UInt32) throws {
        let rc = LIBMTP_Move_Object(raw, id, newStorageId, newParentId)
        guard rc == 0 else { throw MTPError.transferFailed("Move_Object returned \(rc)") }
    }
}
