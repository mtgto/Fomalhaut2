// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa
import ZIPFoundation

/// `archive` is not thread-safe. After `init` it is only used on the serial `operationQueue`.
public final class ZipArchiver: Archiver, @unchecked Sendable {
  public static let utis: [String] = ["com.pkware.zip-archive", "net.mtgto.Fomalhaut2.cbz"]
  public static let extensions: [String] = ["zip", "cbz"]
  private let archive: Archive
  private let entries: [Entry]
  private let operationQueue: OperationQueue

  public init(url: URL) throws {
    let archive = try Archive(url: url, accessMode: .read, pathEncoding: .shiftJIS)
    self.archive = archive
    self.entries = archive.sorted { (lhs, rhs) -> Bool in
      lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
    }.filter { (entry) -> Bool in
      if entry.path.contains("__MACOSX/") || entry.uncompressedSize == 0 {
        return false
      }
      let path = entry.path.lowercased()
      return ArchiverImage.supportedExtensions.contains { ext in
        path.hasSuffix(".\(ext)")
      }
    }
    self.operationQueue = OperationQueue()
    self.operationQueue.maxConcurrentOperationCount = 1
  }

  public func pageCount() -> Int {
    return self.entries.count
  }
}

extension ZipArchiver: ImageDataProviding {
  public func imageData(at page: Int) async throws -> Data {
    return try await self.operationQueue.run {
      let entry = self.entries[page]
      var rawData = Data()
      do {
        // Set bufferSize as uncomressed size to reduce the number of calls closure.
        // TODO: assert max bufferSize
        _ = try self.archive.extract(entry, bufferSize: Int(max(entry.uncompressedSize, 1)), skipCRC32: true) {
          (data) in
          // log.debug("size of data = \(data.count)")
          rawData.append(data)
        }
      } catch {
        log.error("Error while extracting at \(page): \(error, privacy: .public)")
        throw ArchiverError.brokenFile
      }
      guard rawData.count >= entry.uncompressedSize else {
        log.error("Extracted data at \(page) is shorter than expected")
        throw ArchiverError.brokenFile
      }
      return rawData
    }
  }
}
