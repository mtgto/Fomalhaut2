// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa

final class FolderArchiver: Archiver {
  public static let utis: [String] = ["public.folder"]
  public static let extensions: [String] = []
  private let entries: [URL]

  public init?(url: URL) {
    do {
      let contentUrls = try FileManager.default.contentsOfDirectory(
        at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
      self.entries =
        contentUrls
        .filter { ArchiverImage.supportedExtensions.contains($0.pathExtension.lowercased()) }
        .sorted { (lhs, rhs) -> Bool in
          lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
        }
    } catch {
      log.error("Error while fetching folder content: \(error, privacy: .public)")
      return nil
    }
  }

  func pageCount() -> Int {
    return self.entries.count
  }

  func image(at page: Int) async throws -> sending NSImage {
    guard let image = NSImage(contentsOf: self.entries[page]) else {
      log.error("Can not load a image from \(self.entries[page].path)")
      throw ArchiverError.brokenFile
    }
    return image
  }
}
