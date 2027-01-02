// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa
import Foundation
import SevenZip

/// `archive` is not thread-safe. After `init` it is only used on the serial `operationQueue`.
public final class SevenZipArchiver: Archiver, @unchecked Sendable {
  public static let utis: [String] = ["org.7-zip.7-zip-archive", "net.mtgto.Fomalhaut2.cb7"]
  public static let extensions: [String] = ["7z", "cb7"]
  private let archive: Archive
  private let entries: [Entry]
  private let operationQueue: OperationQueue

  public required init?(url: URL) {
    do {
      self.archive = try Archive(fileURL: url)
      self.entries = self.archive.entries.sorted { (lhs, rhs) -> Bool in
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
    } catch {
      log.log("Failed to open with LzmaArchiver: \(error, privacy: .public)")
      return nil
    }
  }

  public func pageCount() -> Int {
    return self.entries.count
  }
}

extension SevenZipArchiver: ImageDataProviding {
  public func imageData(at page: Int) async throws -> Data {
    return try await self.operationQueue.run {
      do {
        return try self.archive.extract(entry: self.entries[page])
      } catch {
        log.error("Error while extracting at \(page): \(error, privacy: .public)")
        throw ArchiverError.brokenFile
      }
    }
  }
}
