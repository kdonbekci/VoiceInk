import Foundation

/// Fork: a thinking level a mode can opt into for AI enhancement.
/// No stored level means "Default": upstream's request, unchanged.
enum ThinkingLevel: String, Codable, CaseIterable, Sendable {
    case off
    case minimal
    case low
    case medium
    case high
    case xhigh
    case max

    var title: String {
        switch self {
        case .off: return String(localized: "Off")
        case .minimal: return String(localized: "Minimal")
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        case .xhigh: return String(localized: "Extra high")
        case .max: return String(localized: "Max")
        }
    }

    /// Levels above this usually take several seconds or more.
    var isSlow: Bool {
        switch self {
        case .off, .minimal, .low: return false
        case .medium, .high, .xhigh, .max: return true
        }
    }
}
