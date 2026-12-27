// SPDX-FileCopyrightText: 2020 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Shared

/// Stateless accessor of UserDefaults, so that it can be used from any thread.
struct Preferences {
  static let standard = Preferences()

  var defaultPageOrder: PageOrder {
    return PageOrder.defaultPageOrder()
  }

  var isReverseScrollDirection: Bool {
    return UserDefaults.standard.bool(forKey: ScrollDirection.userDefaultsKey)
  }

  func setDefaultPageOrder(_ pageOrder: PageOrder) {
    UserDefaults.standard.setValue(pageOrder.rawValue, forKey: PageOrder.userDefaultsKey)
  }

  func setScrollDirection(_ isReverseScrollDirection: Bool) {
    UserDefaults.standard.setValue(isReverseScrollDirection, forKey: ScrollDirection.userDefaultsKey)
  }
}
