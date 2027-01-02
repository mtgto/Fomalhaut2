// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa
import Unrar

public final class RarArchiver: Archiver {
  public static let utis: [String] = ["com.rarlab.rar-archive", "net.mtgto.Fomalhaut2.cbr"]
  public static let extensions: [String] = ["rar", "cbr"]
  private let fileURL: URL
  private let entries: [Entry]
  private let operationQueue: OperationQueue

  public init?(url: URL) {
    self.fileURL = url
    do {
      let archive = try Archive(fileURL: url)
      self.entries = (try archive.entries())
        .filter({ (entry) -> Bool in
          let path = entry.fileName.lowercased()
          return ArchiverImage.supportedExtensions.contains { ext in
            path.hasSuffix(".\(ext)")
          }
        })
        .sorted(by: { (lhs, rhs) -> Bool in
          return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
        })
    } catch {
      log.warning("Error while load Rar archive \(error, privacy: .public)")
      return nil
    }
    if self.entries.isEmpty {
      return nil
    }
    self.operationQueue = OperationQueue()
    self.operationQueue.maxConcurrentOperationCount = 1
  }

  public func pageCount() -> Int {
    return self.entries.count
  }
}

extension RarArchiver: ImageDataProviding {
  public func imageData(at page: Int) async throws -> Data {
    return try await self.operationQueue.run {
      let entry = self.entries[page]
      do {
        let archive = try Archive(path: self.fileURL.path)
        return try archive.extract(entry)
      } catch {
        log.error("Error while extracting at \(page): \(error, privacy: .public)")
        throw ArchiverError.brokenFile
      }
    }
  }
}
