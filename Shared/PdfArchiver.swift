// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa
import PDFKit

/// `pdfDocument` is not thread-safe. After `init` it is only used on the serial `operationQueue`.
public final class PdfArchiver: Archiver, @unchecked Sendable {
  public static let utis: [String] = ["com.adobe.pdf"]
  public static let extensions: [String] = ["pdf"]
  private let pdfDocument: PDFDocument
  private let numberOfPages: Int
  private let operationQueue: OperationQueue

  public init?(url: URL) {
    if let pdfDocument = PDFDocument(url: url) {
      self.pdfDocument = pdfDocument
      self.numberOfPages = pdfDocument.pageCount
    } else {
      return nil
    }
    self.operationQueue = OperationQueue()
    self.operationQueue.maxConcurrentOperationCount = 1
  }

  public func pageCount() -> Int {
    return self.numberOfPages
  }

  public func image(at page: Int) async throws -> sending NSImage {
    return try await self.operationQueue.run {
      guard let pdfPage = self.pdfDocument.page(at: page), let data = pdfPage.dataRepresentation,
        let imageRep = NSPDFImageRep(data: data)
      else {
        log.error("Error while extracting at \(page)")
        throw ArchiverError.brokenFile
      }
      let image = NSImage(size: imageRep.size)
      image.lockFocus()
      // Set background color for transparent PDF
      NSColor.white.setFill()
      NSBezierPath.fill(NSRect(origin: .zero, size: imageRep.size))
      imageRep.draw(at: .zero)
      image.unlockFocus()
      //log.debug("pdf image size \(image.size.width)x\(image.size.height)")
      return image
    }
  }
}
