import Foundation

/// Stored look. `standard` is the current Mac appearance. Missing keys decode as nil
/// so a preferences file from before themes still opens in Default.
enum WattTheme: String, Codable, CaseIterable, Sendable {
    case standard
    case platinum

    var title: String {
        switch self {
        case .standard: return "Default"
        case .platinum: return "Platinum"
        }
    }
}

/// Accent used while Platinum is on. Light and dark follow the system appearance.
enum PlatinumAccent: String, Codable, CaseIterable, Sendable {
    case blue
    case graphite

    var title: String {
        switch self {
        case .blue: return "Blue"
        case .graphite: return "Graphite"
        }
    }
}

/// Last theme the process applied. AppKit alerts and the About panel read this
/// because they sit outside the SwiftUI environment.
@MainActor
enum WattThemeCenter {
    static var theme: WattTheme = .standard
    static var accent: PlatinumAccent = .blue

    static func apply(theme: WattTheme, accent: PlatinumAccent) {
        self.theme = theme
        self.accent = accent
        if theme == .platinum {
            PlatinumFontRegistration.registerBundledFonts()
        }
    }
}
