import XCTest
@testable import MTPCore

final class MTPEntrySortTests: XCTestCase {
    func testEntryCarriesFolderFlagAndSize() {
        let entry = MTPEntry(id: 1, parentId: 0, name: "a.txt", size: 10, isFolder: false, storageId: 0x10001)
        XCTAssertFalse(entry.isFolder)
        XCTAssertEqual(entry.size, 10)
    }
}
