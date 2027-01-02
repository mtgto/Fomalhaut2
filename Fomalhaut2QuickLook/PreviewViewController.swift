// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Cocoa
import Quartz
import Shared

let log = Shared.log
let firstImageViewMouseUpNotificationName = Notification.Name("firstImageViewMouseUp")
let secondImageViewMouseUpNotificationName = Notification.Name("secondImageViewMouseUp")

class PreviewViewController: NSViewController, QLPreviewingController {
  private var archiver: Archiver? = nil
  private var pageCount: Int = 0
  private var pageOrder: PageOrder = .rtl
  private var currentPageIndex: Int = 0
  private var shiftedSignlePage: Bool = false
  private var loadTask: Task<Void, Never>? = nil
  private var swipeDeltaX: CGFloat = 0
  private var swipeDeltaY: CGFloat = 0

  @IBOutlet weak var imageStackView: NSStackView!
  @IBOutlet weak var firstImageView: BookImageView!
  @IBOutlet weak var secondImageView: BookImageView!

  override var nibName: NSNib.Name? {
    return NSNib.Name("PreviewViewController")
  }

  override func loadView() {
    super.loadView()
    // Do any additional setup after loading the view.
    self.imageStackView.userInterfaceLayoutDirection = .rightToLeft
    self.firstImageView.notificationName = firstImageViewMouseUpNotificationName
    self.secondImageView.notificationName = secondImageViewMouseUpNotificationName

    NotificationCenter.default.addObserver(
      self, selector: #selector(firstImageViewMouseUp(_:)), name: firstImageViewMouseUpNotificationName, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(secondImageViewMouseUp(_:)), name: secondImageViewMouseUpNotificationName, object: nil)
  }

  @objc private func firstImageViewMouseUp(_ notification: Notification) {
    let shiftPressed = notification.userInfo?[BookImageView.shiftPressed] as? Bool ?? false
    if self.secondImageView.isHidden && !shiftPressed {
      self.forwardPage()
    } else {
      self.backwardPage()
    }
  }

  @objc private func secondImageViewMouseUp(_ notification: Notification) {
    let shiftPressed = notification.userInfo?[BookImageView.shiftPressed] as? Bool ?? false
    if shiftPressed {
      self.backwardPage()
    } else {
      self.forwardPage()
    }
  }

  /// Show the images of the page. It cancels the previous call if that is still loading.
  @discardableResult
  private func showPage(at pageIndex: Int) -> Task<Void, Never>? {
    self.loadTask?.cancel()
    self.currentPageIndex = pageIndex
    guard let archiver = self.archiver else { return nil }
    let pageCount = self.pageCount
    let maxImageCount = pageIndex == 0 && !self.shiftedSignlePage ? 1 : 2
    let task = Task {
      var images: [NSImage] = []
      for page in pageIndex..<min(pageIndex + 2, pageCount) where images.count < maxImageCount {
        do {
          images.append(try await archiver.image(at: page))
          log.debug("success to load image at \(page)")
        } catch {
          // do nothing (= skip broken page)
          // TODO: Remember error index in ZipDocument not to reload same error page
          log.error("fail to load image at \(page): \(error, privacy: .public)")
        }
        if Task.isCancelled { return }
      }
      self.display(images)
    }
    self.loadTask = task
    return task
  }

  private func display(_ images: [NSImage]) {
    // TODO: It might be empty if all files are broken
    guard let firstImage = images.first else { return }
    self.firstImageView.image = firstImage
    if images.count >= 2 {
      self.firstImageView.imageAlignment = self.pageOrder == .rtl ? .alignLeft : .alignRight
      self.secondImageView.imageAlignment = self.pageOrder == .rtl ? .alignRight : .alignLeft
      self.secondImageView.image = images[1]
      self.secondImageView.isHidden = false
    } else {
      self.firstImageView.imageAlignment = .alignCenter
      self.secondImageView.isHidden = true
    }
  }

  // increment page (two page increment)
  func forwardPage() {
    let incremental = self.currentPageIndex == 0 && !self.shiftedSignlePage ? 1 : 2
    if self.currentPageIndex + incremental < self.pageCount {
      self.showPage(at: self.currentPageIndex + incremental)
    }
  }

  func forwardSinglePage() {
    if self.canForwardPage() {
      self.showPage(at: self.currentPageIndex + 1)
      self.shiftedSignlePage = !self.shiftedSignlePage
    }
  }

  // decrement page (two page decrement)
  func backwardPage() {
    let decremental = self.currentPageIndex == 1 ? 1 : 2
    if self.currentPageIndex - decremental >= 0 {
      self.showPage(at: self.currentPageIndex - decremental)
    }
  }

  func backwardSinglePage() {
    if self.canBackwardPage() {
      self.showPage(at: self.currentPageIndex - 1)
      self.shiftedSignlePage = !self.shiftedSignlePage
    }
  }

  func canForwardPage() -> Bool {
    return self.currentPageIndex + 1 < self.pageCount
  }

  func canBackwardPage() -> Bool {
    return self.currentPageIndex - 1 >= 0
  }

  func firstPage() {
    self.showPage(at: 0)
  }

  func setPageOrder(_ pageOrder: PageOrder) {
    self.imageStackView.userInterfaceLayoutDirection =
      pageOrder == .rtl ? .rightToLeft : .leftToRight
    self.pageOrder = pageOrder
  }

  override func scrollWheel(with event: NSEvent) {
    switch event.phase {
    case .began:
      self.swipeDeltaX = 0
      self.swipeDeltaY = 0
    case .stationary:
      self.swipeDeltaX += event.scrollingDeltaX
      self.swipeDeltaY += event.scrollingDeltaY
      break
    case .changed:
      self.swipeDeltaX += event.scrollingDeltaX
      self.swipeDeltaY += event.scrollingDeltaY
      break
    case .ended:
      if abs(self.swipeDeltaX) > abs(self.swipeDeltaY) {
        if self.swipeDeltaX < -50 {
          // go left page
          self.pageOrder == .ltr ? self.forwardPage() : self.backwardPage()
        } else if swipeDeltaX > 50 {
          // go right page
          self.pageOrder == .rtl ? self.forwardPage() : self.backwardPage()
        }
      } else {
        if self.swipeDeltaY < -50 {
          self.forwardPage()
        } else if swipeDeltaY > 50 {
          self.backwardPage()
        }
      }
      self.swipeDeltaX = 0
      self.swipeDeltaY = 0
    default:
      self.swipeDeltaX = 0
      self.swipeDeltaY = 0
    }
  }

  func preparePreviewOfFile(at url: URL) async throws {
    // Add the supported content types to the QLSupportedContentTypes array in the Info.plist of the extension.

    // Perform any setup necessary in order to prepare the view.

    // Quick Look will display a loading spinner until this method returns.

    if !["zip", "cbz", "rar", "cbr"].contains(url.pathExtension.lowercased()) {
      throw ArchiverError.brokenFile
    }
    guard let archiver = CombineArchiver(from: url, ofType: "") else {
      throw ArchiverError.brokenFile
    }
    self.pageCount = archiver.pageCount()
    if self.pageCount == 0 {
      throw ArchiverError.noImage
    }
    self.archiver = archiver
    await self.showPage(at: 0)?.value
  }
}
