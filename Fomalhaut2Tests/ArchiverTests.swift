// SPDX-FileCopyrightText: 2026 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Shared
import XCTest

class ArchiverTests: XCTestCase {
  // 10.png (10x1), 2.png (2x1), 3.png (not an image), 4.png (declared size is larger than the actual size), note.txt
  private static let zip = """
    UEsDBBQAAAAIAAAAIVzVcNegPgAAAEQAAAAGAAAAMTAucG5n6wzwc+flkuJiYGDg9fRwCQLSIDYjB5BgODQvYRGQ4vZ0cQypuJWc
    0cDMIN3Nypgx8U02SNrT1c9lnVNCEwBQSwMEFAAAAAgAAAAhXKrs+ko9AAAARAAAAAUAAAAyLnBuZ+sM8HPn5ZLiYmBg4PX0cAkC
    0kxAzMgBJBgueiqEASluTxfHkIpbyRkZQIlmRsbuiaGfQNKern4u65wSmgBQSwMEFAAAAAgAAAAhXHSsq+IIAAAABgAAAAUAAAAz
    LnBuZ0sqys9OzQMAUEsDBBQAAAAIAAAAIVxu2SFtPwAAAEQAAAAFAAAANC5wbmfrDPBz5+WS4mJgYOD19HAJAtIsQMzIASQY7oQH
    CAIpbk8Xx5CKW8kZDEwMrKxMjPbfQ++CpD1d/VzWOSU0AQBQSwMEFAAAAAgAAAAhXIMW3IwDAAAAAQAAAAgAAABub3RlLnR4dKsA
    AFBLAQIUAxQAAAAIAAAAIVzVcNegPgAAAEQAAAAGAAAAAAAAAAAAAACAAQAAAAAxMC5wbmdQSwECFAMUAAAACAAAACFcquz6Sj0A
    AABEAAAABQAAAAAAAAAAAAAAgAFiAAAAMi5wbmdQSwECFAMUAAAACAAAACFcdKyr4ggAAAAGAAAABQAAAAAAAAAAAAAAgAHCAAAA
    My5wbmdQSwECFAMUAAAACAAAACFcbtkhbT8AAACoAAAABQAAAAAAAAAAAAAAgAHtAAAANC5wbmdQSwECFAMUAAAACAAAACFcgxbc
    jAMAAAABAAAACAAAAAAAAAAAAAAAgAFPAQAAbm90ZS50eHRQSwUGAAAAAAUABQADAQAAeAEAAAAA
    """

  private var url: URL!

  override func setUpWithError() throws {
    self.url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
    try XCTUnwrap(Data(base64Encoded: Self.zip, options: .ignoreUnknownCharacters)).write(to: self.url)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: self.url)
  }

  private func pixelsWide(_ archiver: CombineArchiver, at page: Int) async throws -> Int? {
    return try await archiver.image(at: page).representations.first?.pixelsWide
  }

  private func assertBrokenFile(_ archiver: CombineArchiver, at page: Int) async {
    do {
      _ = try await archiver.image(at: page)
      XCTFail("Page \(page) should not be loaded")
    } catch {
      XCTAssertEqual(error as? ArchiverError, .brokenFile)
    }
  }

  func testImagesAreInNumericOrder() async throws {
    let archiver = try XCTUnwrap(CombineArchiver(from: self.url, ofType: ""))
    XCTAssertEqual(archiver.pageCount(), 4)
    let first = try await self.pixelsWide(archiver, at: 0)
    XCTAssertEqual(first, 2)
    let last = try await self.pixelsWide(archiver, at: 3)
    XCTAssertEqual(last, 10)
  }

  func testBrokenPagesThrow() async throws {
    let archiver = try XCTUnwrap(CombineArchiver(from: self.url, ofType: ""))
    await self.assertBrokenFile(archiver, at: 1)
    await self.assertBrokenFile(archiver, at: 2)
  }

  func testConcurrentLoadsReturnRequestedPages() async throws {
    let archiver = try XCTUnwrap(CombineArchiver(from: self.url, ofType: ""))
    try await withThrowingTaskGroup(of: (Int, Int?).self) { group in
      for i in 0..<100 {
        let page = i % 2 == 0 ? 0 : 3
        group.addTask { (page, try await archiver.image(at: page).representations.first?.pixelsWide) }
      }
      for try await (page, width) in group {
        XCTAssertEqual(width, page == 0 ? 2 : 10)
      }
    }
  }
}
