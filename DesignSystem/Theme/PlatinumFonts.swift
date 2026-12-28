import AppKit
import CoreText
import SwiftUI

/// Registers Pixelify Sans and VT323 for this process the first time Platinum is used.
/// Missing files fall back to the system font and SF Mono so the UI still draws.
enum PlatinumFontRegistration {
    private static let lock = NSLock()
    // The lock above is the only writer. nonisolated(unsafe) matches that external synchronization.
    nonisolated(unsafe) private static var registered = false
    nonisolated(unsafe) private(set) static var pixelifyAvailable = false
    nonisolated(unsafe) private(set) static var vt323Available = false

    static let pixelifyFamily = "Pixelify Sans"
    static let vt323Family = "VT323"
    static let pixelifyFile = "PixelifySans-Variable"
    static let vt323File = "VT323-Regular"

    @discardableResult
    static func registerBundledFonts() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !registered else { return pixelifyAvailable || vt323Available }
        registered = true
        let candidates = bundledFontURLs()
        pixelifyAvailable = register(candidates.pixelify, family: pixelifyFamily)
        vt323Available = register(candidates.vt323, family: vt323Family)
        return pixelifyAvailable || vt323Available
    }

    /// Test hook. Registers one file and reports whether the family is then available.
    @discardableResult
    static func register(file: URL, family: String) -> Bool {
        register(file, family: family)
    }

    static func bundledFontURLs() -> (pixelify: URL?, vt323: URL?) {
        let bundles = [Bundle.main, PlatinumFontBundleToken.bundle]
        func find(_ name: String) -> URL? {
            for bundle in bundles {
                if let url = bundle.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts") { return url }
                if let url = bundle.url(forResource: name, withExtension: "ttf") { return url }
            }
            return nil
        }
        return (find(pixelifyFile), find(vt323File))
    }

    private static func register(_ url: URL?, family: String) -> Bool {
        guard let url else { return false }
        var error: Unmanaged<CFError>?
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        let names = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        if names.contains(family) { return true }
        let descriptor = CTFontDescriptorCreateWithNameAndSize(family as CFString, 12)
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        return CTFontCopyFamilyName(font) as String == family
    }

    static func nsFont(_ role: PlatinumTextRole) -> NSFont {
        registerBundledFonts()
        let size = role.pointSize
        if role.isMono {
            if vt323Available, let font = NSFont(name: vt323Family, size: size) { return font }
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
        if pixelifyAvailable {
            let weight = role.isBold ? 9 : 5
            if let font = NSFontManager.shared.font(withFamily: pixelifyFamily, traits: role.isBold ? .boldFontMask : [], weight: weight, size: size) {
                return font
            }
            if let font = NSFont(name: pixelifyFamily, size: size) {
                return role.isBold ? NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) : font
            }
        }
        return role.isBold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
    }

    static func font(_ role: PlatinumTextRole) -> Font {
        registerBundledFonts()
        let size = role.pointSize
        if role.isMono {
            if vt323Available { return .custom(vt323Family, size: size) }
            return .system(size: size, design: .monospaced)
        }
        if pixelifyAvailable {
            let base = Font.custom(pixelifyFamily, size: size)
            return role.isBold ? base.weight(.bold) : base
        }
        return role.isBold ? .system(size: size, weight: .bold) : .system(size: size)
    }
}

/// Anchor so font lookup can see the app bundle from a test host.
final class PlatinumFontBundleToken {
    static var bundle: Bundle { Bundle(for: self) }
}

extension View {
    /// Standard theme keeps `standard`. Platinum uses the role's pixel font.
    func wattThemedFont(_ standard: Font, role: PlatinumTextRole) -> some View {
        modifier(WattThemedFontModifier(standard: standard, role: role))
    }
}

private struct WattThemedFontModifier: ViewModifier {
    var standard: Font
    var role: PlatinumTextRole
    @Environment(\.wattTheme) private var theme

    func body(content: Content) -> some View {
        content.font(theme == .platinum ? PlatinumFontRegistration.font(role) : standard)
    }
}
