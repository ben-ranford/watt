import AppKit
import SwiftUI

/// One of the four Color modes. Graphite changes accent tokens only.
enum PlatinumMode: String, CaseIterable, Equatable, Sendable {
    case blueLight
    case graphiteLight
    case blueDark
    case graphiteDark

    static func resolve(accent: PlatinumAccent, colorScheme: ColorScheme) -> Self {
        switch (accent, colorScheme) {
        case (.blue, .dark): return .blueDark
        case (.blue, _): return .blueLight
        case (.graphite, .dark): return .graphiteDark
        case (.graphite, _): return .graphiteLight
        }
    }

    var isDark: Bool {
        switch self {
        case .blueDark, .graphiteDark: return true
        case .blueLight, .graphiteLight: return false
        }
    }
}

/// The 37 semantic colour tokens, stored as opaque sRGB hex.
/// Dark bevels come from `bevelHighlight`, `bevelShadow` and `bevelDarkShadow`.
struct PlatinumTokens: Equatable, Sendable {
    var mode: PlatinumMode
    var windowBg: UInt32
    var windowContent: UInt32
    var windowFrame: UInt32
    var windowFrameInactive: UInt32
    var titlebarBg: UInt32
    var titlebarStripeLight: UInt32
    var titlebarStripeDark: UInt32
    var bevelHighlight: UInt32
    var bevelShadow: UInt32
    var bevelDarkShadow: UInt32
    var controlFace: UInt32
    var controlFacePressed: UInt32
    var controlFaceDisabled: UInt32
    var controlBorder: UInt32
    var controlBorderDisabled: UInt32
    var controlMark: UInt32
    var controlAccent: UInt32
    var controlAccentLight: UInt32
    var controlAccentDark: UInt32
    var fieldBg: UInt32
    var focusRing: UInt32
    var textPrimary: UInt32
    var textSecondary: UInt32
    var textDisabled: UInt32
    var textInverse: UInt32
    var selectionTextBg: UInt32
    var selectionItemBg: UInt32
    var menuBg: UInt32
    var menuHighlightBg: UInt32
    var scrollTrack: UInt32
    var scrollThumb: UInt32
    var progressTrack: UInt32
    var progressFill: UInt32
    var desktopBg: UInt32
    var alertStop: UInt32
    var alertCaution: UInt32
    var controlFaceTracking: UInt32
    /// Primitive `green/500`, used where the standard palette uses system green.
    var success: UInt32

    static let tokenCount = 37

    static func resolve(accent: PlatinumAccent, colorScheme: ColorScheme, increaseContrast: Bool) -> Self {
        resolve(mode: .resolve(accent: accent, colorScheme: colorScheme), increaseContrast: increaseContrast)
    }

    static func resolve(mode: PlatinumMode, increaseContrast: Bool) -> Self {
        let shared = base(dark: mode.isDark)
        var tokens = shared
        tokens.mode = mode
        applyAccent(mode, to: &tokens)
        if increaseContrast {
            tokens.textSecondary = tokens.textPrimary
            tokens.controlBorderDisabled = tokens.bevelDarkShadow
        }
        return tokens
    }

    func color(_ hex: UInt32) -> Color { Self.color(hex) }
    func nsColor(_ hex: UInt32) -> NSColor { Self.nsColor(hex) }

    static func color(_ hex: UInt32) -> Color {
        Color(red: Self.channel(hex, shift: 16), green: Self.channel(hex, shift: 8), blue: Self.channel(hex, shift: 0))
    }

    static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: Self.channel(hex, shift: 16), green: Self.channel(hex, shift: 8), blue: Self.channel(hex, shift: 0), alpha: 1)
    }

    private static func channel(_ hex: UInt32, shift: Int) -> Double {
        Double((hex >> shift) & 0xFF) / 255
    }

    /// Shared light or dark values. Accent tokens are filled in afterwards.
    private static func base(dark: Bool) -> Self {
        if dark {
            return Self(
                mode: .blueDark,
                windowBg: 0x333333, windowContent: 0x1A1A1A, windowFrame: 0x000000, windowFrameInactive: 0x555555,
                titlebarBg: 0x333333, titlebarStripeLight: 0x555555, titlebarStripeDark: 0x111111,
                bevelHighlight: 0x666666, bevelShadow: 0x222222, bevelDarkShadow: 0x000000,
                controlFace: 0x444444, controlFacePressed: 0x888888, controlFaceDisabled: 0x333333,
                controlBorder: 0x000000, controlBorderDisabled: 0x555555, controlMark: 0xEEEEEE,
                controlAccent: 0, controlAccentLight: 0, controlAccentDark: 0,
                fieldBg: 0x1A1A1A, focusRing: 0,
                textPrimary: 0xEEEEEE, textSecondary: 0xBBBBBB, textDisabled: 0x777777, textInverse: 0x000000,
                selectionTextBg: 0, selectionItemBg: 0xEEEEEE,
                menuBg: 0x333333, menuHighlightBg: 0,
                scrollTrack: 0x222222, scrollThumb: 0,
                progressTrack: 0x222222, progressFill: 0,
                desktopBg: 0, alertStop: 0xDD0000, alertCaution: 0xFFCC00, controlFaceTracking: 0x222222,
                success: 0x00BB00)
        }
        return Self(
            mode: .blueLight,
            windowBg: 0xDDDDDD, windowContent: 0xFFFFFF, windowFrame: 0x000000, windowFrameInactive: 0x888888,
            titlebarBg: 0xDDDDDD, titlebarStripeLight: 0xFFFFFF, titlebarStripeDark: 0xAAAAAA,
            bevelHighlight: 0xFFFFFF, bevelShadow: 0x888888, bevelDarkShadow: 0x555555,
            controlFace: 0xDDDDDD, controlFacePressed: 0x666666, controlFaceDisabled: 0xDDDDDD,
            controlBorder: 0x000000, controlBorderDisabled: 0x999999, controlMark: 0x000000,
            controlAccent: 0, controlAccentLight: 0, controlAccentDark: 0,
            fieldBg: 0xFFFFFF, focusRing: 0,
            textPrimary: 0x000000, textSecondary: 0x555555, textDisabled: 0x999999, textInverse: 0xFFFFFF,
            selectionTextBg: 0, selectionItemBg: 0x000000,
            menuBg: 0xDDDDDD, menuHighlightBg: 0,
            scrollTrack: 0xAAAAAA, scrollThumb: 0,
            progressTrack: 0xCCCCCC, progressFill: 0,
            desktopBg: 0, alertStop: 0xDD0000, alertCaution: 0xFFCC00, controlFaceTracking: 0x999999,
            success: 0x00BB00)
    }

    private static func applyAccent(_ mode: PlatinumMode, to tokens: inout Self) {
        switch mode {
        case .blueLight:
            tokens.controlAccent = 0x6666CC
            tokens.controlAccentLight = 0xCCCCFF
            tokens.controlAccentDark = 0x333399
            tokens.focusRing = 0x9999FF
            tokens.selectionTextBg = 0xCCCCFF
            tokens.menuHighlightBg = 0x333399
            tokens.scrollThumb = 0xCCCCFF
            tokens.progressFill = 0x6666CC
            tokens.desktopBg = 0x5B5BA8
        case .graphiteLight:
            tokens.controlAccent = 0x666666
            tokens.controlAccentLight = 0xBBBBBB
            tokens.controlAccentDark = 0x444444
            tokens.focusRing = 0x999999
            tokens.selectionTextBg = 0xBBBBBB
            tokens.menuHighlightBg = 0x555555
            tokens.scrollThumb = 0xCCCCCC
            tokens.progressFill = 0x777777
            tokens.desktopBg = 0x777777
        case .blueDark:
            tokens.controlAccent = 0x9999FF
            tokens.controlAccentLight = 0x6666CC
            tokens.controlAccentDark = 0xCCCCFF
            tokens.focusRing = 0x9999FF
            tokens.selectionTextBg = 0x333399
            tokens.menuHighlightBg = 0x9999FF
            tokens.scrollThumb = 0x6666CC
            tokens.progressFill = 0x9999FF
            tokens.desktopBg = 0x26264D
        case .graphiteDark:
            tokens.controlAccent = 0x999999
            tokens.controlAccentLight = 0x777777
            tokens.controlAccentDark = 0xBBBBBB
            tokens.focusRing = 0x888888
            tokens.selectionTextBg = 0x555555
            tokens.menuHighlightBg = 0xBBBBBB
            tokens.scrollThumb = 0x777777
            tokens.progressFill = 0x999999
            tokens.desktopBg = 0x222222
        }
    }

    /// Hex for every semantic token, in spec order, for tests.
    var semanticHex: [UInt32] {
        [windowBg, windowContent, windowFrame, windowFrameInactive, titlebarBg, titlebarStripeLight, titlebarStripeDark,
         bevelHighlight, bevelShadow, bevelDarkShadow, controlFace, controlFacePressed, controlFaceDisabled,
         controlBorder, controlBorderDisabled, controlMark, controlAccent, controlAccentLight, controlAccentDark,
         fieldBg, focusRing, textPrimary, textSecondary, textDisabled, textInverse, selectionTextBg, selectionItemBg,
         menuBg, menuHighlightBg, scrollTrack, scrollThumb, progressTrack, progressFill, desktopBg, alertStop,
         alertCaution, controlFaceTracking]
    }
}

enum PlatinumMetrics {
    static let pushButtonHeight: CGFloat = 20
    static let pushButtonMinWidth: CGFloat = 68
    static let defaultButtonHeight: CGFloat = 34
    static let defaultRing: CGFloat = 3
    static let defaultPadding: CGFloat = 4
    static let buttonRadius: CGFloat = 4
    static let defaultRadius: CGFloat = 8
    static let titleBar: CGFloat = 22
    static let utilityTitleBar: CGFloat = 13
    static let menuItem: CGFloat = 18
    static let popupWidth: CGFloat = 140
    static let checkbox: CGFloat = 12
    static let focusSpread: CGFloat = 2
    static let windowShadow: CGFloat = 1
    static let menuShadow: CGFloat = 2
}

/// Which surface a screen belongs to. Views ask this so a test can prove each one resolves Platinum.
enum PlatinumSurface: String, CaseIterable, Sendable {
    case menuBarStatus
    case statusPanel
    case contextMenu
    case onboarding
    case settings
    case softwareUpdate
    case whatsNew
    case about
    case dialog
    case coachMark

    func style(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        switch self {
        case .menuBarStatus:
            return PlatinumSurfaceStyle(background: nil, text: tokens.textPrimary, interfaceFont: .mono, readingFont: .mono)
        case .statusPanel, .contextMenu, .coachMark:
            return PlatinumSurfaceStyle(background: tokens.menuBg, text: tokens.textPrimary, interfaceFont: .system, readingFont: .readingLarge)
        case .onboarding, .settings, .softwareUpdate, .whatsNew, .about, .dialog:
            return PlatinumSurfaceStyle(background: tokens.windowBg, text: tokens.textPrimary, interfaceFont: .system, readingFont: .mono)
        }
    }
}

struct PlatinumSurfaceStyle: Equatable, Sendable {
    var background: UInt32?
    var text: UInt32
    var interfaceFont: PlatinumTextRole
    var readingFont: PlatinumTextRole
}

enum PlatinumTextRole: String, CaseIterable, Sendable {
    case system
    case systemEmphasized
    case application
    case applicationEmphasized
    case small
    case largeEmphasized
    case mono
    case readingLarge

    var pointSize: CGFloat {
        switch self {
        case .system, .systemEmphasized: return 12
        case .application, .applicationEmphasized: return 10
        case .small: return 9
        case .largeEmphasized, .mono: return 14
        case .readingLarge: return 32
        }
    }

    var isMono: Bool {
        switch self {
        case .mono, .readingLarge: return true
        default: return false
        }
    }

    var isBold: Bool {
        switch self {
        case .systemEmphasized, .applicationEmphasized, .largeEmphasized: return true
        default: return false
        }
    }
}
