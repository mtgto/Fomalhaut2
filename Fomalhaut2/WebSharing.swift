// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa
import NIO
import RealmSwift
import RxRealm
import RxRelay
import RxSwift
import Shared
import Swiftra
import ZIPFoundation

private let cacheControlKey = "Cache-Control"
private let noCache = "no-cache"
private let contentTypeJpeg = "image/jpeg"

/// Route handlers run on the event loop threads of the web server.
/// `lock` guards the mutable states and `assetArchive` shared with them.
final class WebSharing: NSObject, @unchecked Sendable {
  static let shared = WebSharing()
  let remoteAddress = PublishRelay<String>()
  let started = BehaviorRelay<Bool>(value: false)
  private let server = App()
  private var _collections: [Collection] = []
  private var _books: [Book] = []
  // Elements are frozen
  private var collections: [Collection] {
    get { self.lock.withLock { self._collections } }
    set { self.lock.withLock { self._collections = newValue } }
  }
  private var books: [Book] {
    get { self.lock.withLock { self._books } }
    set { self.lock.withLock { self._books = newValue } }
  }
  private let cache = NSCache<NSString, CombineArchiver>()
  private let assetArchive: Archive!
  private let remoteIpAddress = PublishRelay<String>()
  private let lock = NSRecursiveLock()
  private let disposeBag = DisposeBag()
  private let notFound = Response(text: "Not Found", status: .notFound)
  private let internalServerError = Response(text: "Internal Server Error", status: .internalServerError)
  private let badRequest = Response(text: "Bad Request", status: .badRequest)
  private let jsonDecoder = JSONDecoder()
  private let jsonEncoder = JSONEncoder()

  enum WebServerError: Error {
    case badBookURL
    case notFoundAsset
    case failedToResizeImage
  }

  override init() {
    let assetsURL = Bundle.main.url(forResource: "assets", withExtension: "zip")!
    self.assetArchive = try! Archive(url: assetsURL, accessMode: .read, pathEncoding: nil)
    self.cache.countLimit = 1
    self.jsonEncoder.dateEncodingStrategy = .iso8601
    super.init()
    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") {
      self.server.defaultHeaders = [
        ("Server", "Fomalhaut2/\(version)"),
        ("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'"),
      ]
    }
    self.server.addRoutes {
      futureGet("/") { req in
        self.recordAccess(req)
        return self.defaultHtml(req)
      }

      futureGet("/books/:id") { req in
        self.recordAccess(req)
        return self.defaultHtml(req)
      }

      futureGet("/collections/:id") { req in
        self.recordAccess(req)
        return self.defaultHtml(req)
      }

      futureGet("/filters/:id") { req in
        self.recordAccess(req)
        return self.defaultHtml(req)
      }

      futureGet("/assets/:filename") { req in
        self.recordAccess(req)
        guard let filename = req.params("filename") else {
          return req.eventLoop.makeSucceededFuture(self.notFound)
        }
        let contentType: String
        if filename.hasSuffix(".js") {
          contentType = "text/javascript; charset=utf-8"
        } else if filename.hasSuffix(".map") {
          contentType = ContentType.applicationJson.withCharset()
        } else if filename.hasSuffix(".ico") {
          contentType = "image/x-ico"
        } else {
          contentType = ContentType.applicationOctetStream.rawValue
        }
        return self.loadAsset(filename, request: req)
          .map { Response(data: $0, contentType: contentType) }
      }

      get("/api/v1/collections") { req in
        self.recordAccess(req)
        return Response(json: self.collections, headers: [(cacheControlKey, noCache)], jsonEncoder: self.jsonEncoder)
          ?? self.internalServerError
      }

      get("/api/v1/collections/:id") { req in
        self.recordAccess(req)
        guard let collection = self.collections.first(where: { $0.id == req.params("id") }) else {
          return self.notFound
        }
        return Response(json: collection, headers: [(cacheControlKey, noCache)], jsonEncoder: self.jsonEncoder)
          ?? self.internalServerError
      }

      post("/api/v1/collections/:id") { req in
        struct Hoge: Decodable {
          let bookId: String
        }
        self.recordAccess(req)
        guard let body = req.data(), let json = try? self.jsonDecoder.decode(Hoge.self, from: body) else {
          return self.badRequest
        }
        guard let realm = try? threadLocalRealm() else {
          return self.internalServerError
        }
        guard let collection = realm.object(ofType: Collection.self, forPrimaryKey: req.params("id")) else {
          return self.notFound
        }
        guard let book = realm.object(ofType: Book.self, forPrimaryKey: json.bookId) else {
          return self.badRequest
        }
        do {
          try realm.write {
            collection.books.append(book)
          }
        } catch {
          return self.internalServerError
        }
        return Response(json: collection, jsonEncoder: self.jsonEncoder) ?? self.internalServerError
      }

      post("/api/v1/books/:id/like") { req in
        self.recordAccess(req)
        guard let realm = try? threadLocalRealm() else {
          return self.internalServerError
        }
        guard let book = realm.object(ofType: Book.self, forPrimaryKey: req.params("id")) else {
          return self.notFound
        }
        do {
          try realm.write {
            book.like = true
          }
        } catch {
          return self.internalServerError
        }
        return Response(json: book, jsonEncoder: self.jsonEncoder) ?? self.internalServerError
      }

      post("/api/v1/books/:id/dislike") { req in
        self.recordAccess(req)
        guard let realm = try? threadLocalRealm() else {
          return self.internalServerError
        }
        guard let book = realm.object(ofType: Book.self, forPrimaryKey: req.params("id")) else {
          return self.notFound
        }
        do {
          try realm.write {
            book.like = false
          }
        } catch {
          return self.internalServerError
        }
        return Response(json: book, jsonEncoder: self.jsonEncoder) ?? self.internalServerError
      }

      get("/api/v1/books") { req in
        self.recordAccess(req)
        return Response(json: self.books, headers: [(cacheControlKey, noCache)], jsonEncoder: self.jsonEncoder)
          ?? self.internalServerError
      }

      get("/images/books/:id/thumbnail") { req in
        self.recordAccess(req)
        guard let book = self.books.first(where: { $0.id == req.params("id") }) else {
          return self.notFound
        }
        if let thumbnail = book.thumbnailData {
          return Response(
            data: thumbnail, contentType: contentTypeJpeg, headers: [(cacheControlKey, "private, max-age=1440")])
        } else {
          let url = Bundle.main.url(forResource: "defaultThumbnail", withExtension: "jpg")!
          let data = try! Data(contentsOf: url)
          return Response(data: data, contentType: contentTypeJpeg, headers: [(cacheControlKey, "private, max-age=60")])
        }
      }

      futureGet("/images/books/:id/pages/:page") { req in
        self.recordAccess(req)
        guard let book = self.books.first(where: { $0.id == req.params("id") }) else {
          return req.eventLoop.makeSucceededFuture(self.notFound)
        }
        let page = req.params("page").flatMap { Int($0) } ?? 0
        guard let archiver = self.archiver(from: book) else {
          return req.eventLoop.makeSucceededFuture(self.internalServerError)
        }
        if page < 0 || archiver.pageCount() <= page {
          return req.eventLoop.makeSucceededFuture(self.notFound)
        }
        let promise = req.eventLoop.makePromise(of: Data.self)
        promise.completeWithTask { try await Self.resizedPageData(of: archiver, at: page) }
        return promise.futureResult
          .map {
            Response(data: $0, contentType: contentTypeJpeg, headers: [(cacheControlKey, "private, max-age=1440")])
          }
          .recover { error in
            log.warning("Fail to load a page image: \(error, privacy: .public)")
            return self.internalServerError
          }
      }
    }

    self.remoteIpAddress
      .throttle(.seconds(30), scheduler: MainScheduler.asyncInstance)
      .observe(on: MainScheduler.asyncInstance)
      .subscribe { event in
        if let ipAddress = event.element {
          WebSharing.shared.remoteAddress.accept(ipAddress)
        }
      }
      .disposed(by: self.disposeBag)

    Schema.shared.state
      .skip { $0 != .finish }
      .withUnretained(self)
      .subscribe(onNext: { owner, _ in
        owner.setup()
      })
      .disposed(by: self.disposeBag)
  }

  func start(port: Int = 8080) throws {
    try self.server.start(port)
    log.log("WebServer started. port = \(port)")
    self.started.accept(true)
  }

  func stop() async throws {
    guard self.started.value else { return }
    log.log("WebServer is stopping.")
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      self.server.stop { (error) in
        log.log("WebServer is stopped")
        self.started.accept(false)
        if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume()
        }
      }
    }
  }

  private func setup() {
    let realm = try! threadLocalRealm()
    Observable.array(from: realm.objects(Collection.self).sorted(byKeyPath: "order"))
      .withUnretained(self)
      .subscribe(onNext: { owner, collections in
        owner.collections = collections.map { $0.freeze() }
      })
      .disposed(by: self.disposeBag)
    Observable.array(from: realm.objects(Book.self).sorted(byKeyPath: "createdAt"))
      .withUnretained(self)
      .subscribe(onNext: { owner, books in
        owner.books = books.map { $0.freeze() }
      })
      .disposed(by: self.disposeBag)
  }

  private func recordAccess(_ request: Request) {
    if let ipAddress = request.remoteAddress?.ipAddress {
      // ref. https://stackoverflow.com/a/54401485/6945346
      self.lock.lock()
      self.remoteIpAddress.accept(ipAddress)
      self.lock.unlock()
    }
  }

  private func defaultHtml(_ request: Request) -> EventLoopFuture<Response> {
    return self.loadAsset("index.html", request: request)
      .map { Response(data: $0, contentType: ContentType.textHtml.withCharset()) }
      .recover { _ in
        Response(text: "Error", status: .internalServerError, contentType: ContentType.textPlain.withCharset())
      }
  }

  private func loadAsset(_ filename: String, request: Request) -> EventLoopFuture<Data> {
    let promise = request.eventLoop.makePromise(of: Data.self)
    self.lock.lock()
    defer { self.lock.unlock() }
    guard let entry = self.assetArchive[filename] else {
      promise.fail(WebServerError.notFoundAsset)
      return promise.futureResult
    }
    var data: Data = Data()
    do {
      _ = try self.assetArchive.extract(
        entry, bufferSize: Int(entry.uncompressedSize), skipCRC32: true, progress: nil
      ) { (html) in
        data.append(html)
      }
      promise.succeed(data)
    } catch {
      log.warning("Error while loading asset \(filename): \(error, privacy: .public)")
      promise.fail(error)
    }
    return promise.futureResult
  }

  /// Resize with ImageIO without decoding the full-size image if possible. Otherwise decode the full-size image.
  private static func resizedPageData(of archiver: CombineArchiver, at page: Int) async throws -> Data {
    if let provider = archiver.imageDataProvider {
      let rawData = try await provider.imageData(at: page)
      if let data = NSImage.thumbnailJPEGData(from: rawData, maxPixelsWide: 1024, maxPixelsHigh: 1024) {
        return data
      }
      log.log("Fail to resize image with ImageIO. Fall back to decoding the full-size image")
    }
    let image = try await archiver.image(at: page)
    guard let data = image.resizedImageFixedAspectRatio(maxPixelsWide: 1024, maxPixelsHigh: 1024) else {
      throw WebServerError.failedToResizeImage
    }
    return data
  }

  private func archiver(from book: Book) -> CombineArchiver? {
    if let archiver = self.cache.object(forKey: book.id as NSString) {
      return archiver
    }
    var bookmarkDataIsStale: Bool = false
    guard let url = try? book.resolveURL(bookmarkDataIsStale: &bookmarkDataIsStale) else {
      log.error("Error while resolve URL from a book")
      return nil
    }
    _ = url.startAccessingSecurityScopedResource()
    do {
      let typeName = try url.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier ?? ""
      if let archiver = CombineArchiver(from: url, ofType: typeName) {
        self.cache.setObject(archiver, forKey: book.id as NSString)
        return archiver
      }
    } catch {
      log.error("Error while getting type from file: \(error, privacy: .public)")
    }
    return nil
  }
}

// MARK: - NSCacheDelegate
extension WebSharing: NSCacheDelegate {
  func cache(_ cache: NSCache<AnyObject, AnyObject>, willEvictObject obj: Any) {
    if let document = obj as? NSDocument {
      document.fileURL?.stopAccessingSecurityScopedResource()
    }
  }
}
