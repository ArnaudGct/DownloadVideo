import Foundation

struct WidgetSettings: Equatable {
  var enabled: Bool
  var seconds: Int
  var hideAfterDrop: Bool

  init(defaults: UserDefaults = .standard) {
    enabled = defaults.object(forKey: "deliveryWidget") as? Bool ?? true
    seconds = min(3600, max(0, defaults.integer(forKey: "deliveryWidgetSeconds")))
    hideAfterDrop = defaults.object(forKey: "deliveryWidgetHideAfterDrop") as? Bool ?? true
  }

  func save(to defaults: UserDefaults = .standard) {
    defaults.set(enabled, forKey: "deliveryWidget")
    defaults.set(seconds, forKey: "deliveryWidgetSeconds")
    defaults.set(hideAfterDrop, forKey: "deliveryWidgetHideAfterDrop")
  }

  static let durations = [0, 5, 10, 15, 20, 30, 45, 60, 120, 300, 600, 900, 1800, 3600]
  static func label(_ seconds: Int) -> String {
    switch seconds {
    case 0: return "Illimitée"
    case 60: return "1 minute"
    case 3600: return "1 heure"
    case 60... where seconds.isMultiple(of: 60): return "\(seconds / 60) minutes"
    default: return "\(seconds) secondes"
    }
  }
}
