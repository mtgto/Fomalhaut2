// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa

public protocol Archiver: Sendable {
  static var utis: [String] { get }
  static var extensions: [String] { get }
  func pageCount() -> Int

  func image(at page: Int) async throws -> sending NSImage
}

/// Archiver which can provide the raw (encoded) data of a page image without decoding it.
public protocol ImageDataProviding: Sendable {
  func imageData(at page: Int) async throws -> Data
}

extension Archiver where Self: ImageDataProviding {
  public func image(at page: Int) async throws -> sending NSImage {
    guard let image = NSImage(data: try await self.imageData(at: page)) else {
      throw ArchiverError.brokenFile
    }
    return image
  }
}

extension OperationQueue {
  /// Run blocking work on this queue, so that it does not occupy a thread of the Swift concurrency's cooperative pool.
  func run<T>(_ work: @escaping @Sendable () throws -> sending T) async throws -> sending T {
    return try await withCheckedThrowingContinuation { continuation in
      self.addOperation {
        do {
          continuation.resume(returning: try work())
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }
}

public final class CombineArchiver: Archiver {
  public static let utis: [String] =
    ZipArchiver.utis + RarArchiver.utis + PdfArchiver.utis + SevenZipArchiver.utis + FolderArchiver.utis
  public static let extensions: [String] =
    ZipArchiver.extensions + RarArchiver.extensions + PdfArchiver.extensions + SevenZipArchiver.extensions
  private let archiver: Archiver

  public required init?(from url: URL, ofType typeName: String) {
    let pathExtension = url.pathExtension.lowercased()
    let archiver: Archiver?
    if ZipArchiver.utis.contains(typeName) || ZipArchiver.extensions.contains(pathExtension) {
      archiver = try? ZipArchiver(url: url)
    } else if RarArchiver.utis.contains(typeName) || RarArchiver.extensions.contains(pathExtension) {
      archiver = RarArchiver(url: url)
    } else if PdfArchiver.utis.contains(typeName) || PdfArchiver.extensions.contains(pathExtension) {
      archiver = PdfArchiver(url: url)
    } else if SevenZipArchiver.utis.contains(typeName) || SevenZipArchiver.extensions.contains(pathExtension) {
      archiver = SevenZipArchiver(url: url)
    } else if FolderArchiver.utis.contains(typeName) {
      archiver = FolderArchiver(url: url)
    } else {
      log.error("Failed to open a file \(url.path)")
      return nil
    }
    if let archiver {
      self.archiver = archiver
    } else {
      return nil
    }
  }

  public func pageCount() -> Int {
    return self.archiver.pageCount()
  }

  /// Non-nil only if the underlying archiver can provide raw image data.
  public var imageDataProvider: ImageDataProviding? {
    return self.archiver as? ImageDataProviding
  }

  public func image(at page: Int) async throws -> sending NSImage {
    return try await self.archiver.image(at: page)
  }
}
