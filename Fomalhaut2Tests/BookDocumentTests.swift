// SPDX-FileCopyrightText: 2026 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Shared
import XCTest

@testable import Fomalhaut2

class BookDocumentTests: XCTestCase {
  func testReadArchiveWithoutImage() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
    // ZIP which has no entries
    try Data([0x50, 0x4b, 0x05, 0x06] + [UInt8](repeating: 0, count: 18)).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    XCTAssertThrowsError(try BookDocument().read(from: url, ofType: ZipArchiver.utis[0])) { error in
      guard case ArchiverError.noImage = error else {
        return XCTFail("Unexpected error: \(error)")
      }
    }
  }
}
