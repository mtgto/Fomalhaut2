// SPDX-FileCopyrightText: 2026 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Shared
import XCTest

@testable import Fomalhaut2

class BookDocumentTests: XCTestCase {
  @MainActor func testReadArchiveWithoutImage() throws {
    let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "empty", withExtension: "zip"))

    XCTAssertThrowsError(try BookDocument().read(from: url, ofType: ZipArchiver.utis[0])) { error in
      guard case ArchiverError.noImage = error else {
        return XCTFail("Unexpected error: \(error)")
      }
    }
  }
}
