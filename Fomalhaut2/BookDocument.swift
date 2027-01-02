// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa
import RealmSwift
import Shared

class BookDocument: NSDocument {
  // `read(from:ofType:)` sets these on a background thread before the document is handed to the main thread.
  nonisolated(unsafe) private var archiver: CombineArchiver! = nil
  nonisolated(unsafe) var book: Book?  // should be frozen
  nonisolated static let thumbnailMaxWidth: Int = 220  // number of pixel of width
  nonisolated static let thumbnailMaxHeight: Int = 340  // width * (2 ^ 0.5) + delta

  // AppKit creates documents on a background thread because they are read concurrently.
  // Without `nonisolated`, the runtime isolation check of the Swift 6 language mode crashes there.
  nonisolated override init() {
    super.init()
  }

  nonisolated override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool {
    return true
  }

  override func makeWindowControllers() {
    // Returns the Storyboard that contains your Document window.
    let storyboard = NSStoryboard(name: NSStoryboard.Name("Book"), bundle: nil)
    let windowController =
      storyboard.instantiateController(
        withIdentifier: NSStoryboard.SceneIdentifier("Document Window Controller"))
      as! NSWindowController
    //windowController.document = self
    windowController.contentViewController?.representedObject = self
    if let book = self.book {
      windowController.windowFrameAutosaveName = "Book\(book.id)"
    }
    self.addWindowController(windowController)
  }

  func storeViewerStatus(
    lastPageIndex: Int, isRightToLeft: Bool, shiftedSinglePage: Bool, manualViewHeight: CGFloat?,
    viewStyle: BookViewStyle
  ) throws {
    if let selfBook = self.book {
      let realm = try threadLocalRealm()
      if let book = realm.object(ofType: Book.self, forPrimaryKey: selfBook.id) {
        try realm.write {
          book.lastPageIndex = lastPageIndex
          book.isRightToLeft = isRightToLeft
          book.shiftedSinglePage = shiftedSinglePage
          book.manualViewHeight = manualViewHeight.flatMap(Double.init)
          if selfBook.pageCount == 0 {
            book.pageCount = self.archiver.pageCount()
          }
          book.viewStyle = viewStyle.rawValue
        }
      }
    }
  }

  func setLike(_ like: Bool) throws {
    if let selfBook = self.book {
      let realm = try threadLocalRealm()
      if let book = realm.object(ofType: Book.self, forPrimaryKey: selfBook.id) {
        try realm.write {
          book.like = like
        }
      }
    }
  }

  override func read(from url: URL, ofType typeName: String) throws {
    guard let archiver = CombineArchiver(from: url, ofType: typeName) else {
      log.error("Failed to open a file \(url.path)")
      throw ArchiverError.brokenFile
    }
    if archiver.pageCount() == 0 {
      log.error("No image is found in a file \(url.path)")
      throw ArchiverError.noImage
    }
    self.archiver = archiver
    let realm = try threadLocalRealm()
    if let book = realm.objects(Book.self).filter("filePath = %@", url.path).first {
      if book.readCount == 0 {
        try realm.write {
          book.isRightToLeft = Preferences.standard.defaultPageOrder == .rtl
        }
      }
      self.book = book.freeze()
    } else {
      let book = Book()
      book.isRightToLeft = Preferences.standard.defaultPageOrder == .rtl
      try book.setURL(url)
      try realm.write {
        realm.add(book)
      }
      self.book = book.freeze()
    }
  }

  func image(at page: Int) async throws -> NSImage {
    let imageCacheKey = ImageCacheKey(archiveURL: self.fileURL!, pageIndex: page)
    if let image = imageCache.object(forKey: imageCacheKey) {
      log.debug("success to load from cache at \(page)")
      if page == 0 && self.needsThumbnail() {
        // Resize on the main thread because the cached image might be on screen
        try? self.saveThumbnail(Self.thumbnailData(of: image))
      }
      return image
    }
    log.debug("fail to load from cache at \(page)")
    let image = try await self.archiver.image(at: page)
    if page == 0 && self.needsThumbnail() {
      try? self.saveThumbnail(await Self.makeThumbnailData(of: image))
    }
    imageCache.setObject(image, forKey: imageCacheKey, cost: image.estimatedMemoryCost)
    return image
  }

  /// Generate the thumbnail of the first page and save it.
  /// If the archiver can provide the raw image data, the full-size image is neither decoded nor put into the image cache.
  /// Otherwise it falls back to loading the first page.
  func generateThumbnail() async throws {
    if let provider = self.archiver.imageDataProvider, self.pageCount() > 0 {
      let data = try await provider.imageData(at: 0)
      if let thumbnail = await Self.makeThumbnailData(from: data) {
        if self.needsThumbnail() {
          try self.saveThumbnail(thumbnail)
        }
        return
      }
      log.log("Failed to create a thumbnail with ImageIO. Fall back to loading the first page")
    }
    _ = try await self.image(at: 0)
  }

  private func needsThumbnail() -> Bool {
    guard let realm = try? threadLocalRealm(), let id = self.book?.id,
      let book = realm.object(ofType: Book.self, forPrimaryKey: id)
    else {
      return false
    }
    return book.thumbnailData == nil
  }

  private func saveThumbnail(_ thumbnail: Data?) throws {
    guard let thumbnail, let id = self.book?.id else { return }
    let realm = try threadLocalRealm()
    if let book = realm.object(ofType: Book.self, forPrimaryKey: id) {
      try realm.write {
        book.thumbnailData = thumbnail
      }
    }
  }

  nonisolated private static func thumbnailData(of image: NSImage) -> Data? {
    return image.resizedImageFixedAspectRatio(maxPixelsWide: thumbnailMaxWidth, maxPixelsHigh: thumbnailMaxHeight)
  }

  @concurrent nonisolated private static func makeThumbnailData(of image: NSImage) async -> Data? {
    return thumbnailData(of: image)
  }

  @concurrent nonisolated private static func makeThumbnailData(from data: Data) async -> Data? {
    return NSImage.thumbnailJPEGData(from: data, maxPixelsWide: thumbnailMaxWidth, maxPixelsHigh: thumbnailMaxHeight)
  }

  func pageCount() -> Int {
    return self.archiver.pageCount()
  }

  func lastPageIndex() -> Int? {
    return self.book?.lastPageIndex
  }

  func isLike() -> Bool? {
    return self.book?.like
  }

  func lastPageOrder() -> PageOrder? {
    guard let book = self.book else {
      return nil
    }
    return book.isRightToLeft ? .rtl : .ltr
  }

  func shiftedSinglePage() -> Bool? {
    return book?.shiftedSinglePage
  }

  func viewStyle() -> BookViewStyle? {
    guard let book = self.book else {
      return nil
    }
    switch book.viewStyle {
    case BookViewStyle.spread.rawValue:
      return .spread
    case BookViewStyle.single.rawValue:
      return .single
    default:
      fatalError("Unsupported value \(book.viewStyle) found in BookViewStyle")
    }
  }
}
