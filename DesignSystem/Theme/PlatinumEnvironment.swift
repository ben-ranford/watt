import AppKit
import SwiftUI

private struct WattThemeKey: EnvironmentKey {
    static let defaultValue = WattTheme.standard
}

private struct PlatinumTokensKey: EnvironmentKey {
    static let defaultValue: PlatinumTokens? = nil
}

private struct WattPaletteKey: EnvironmentKey {
    static let defaultValue = WattPalette.standard
}

extension EnvironmentValues {
    var wattTheme: WattTheme {
        get { self[WattThemeKey.self] }
        set { self[WattThemeKey.self] = newValue }
    }

    var platinumTokens: PlatinumTokens? {
        get { self[PlatinumTokensKey.self] }
        set { self[PlatinumTokensKey.self] = newValue }
    }

    var wattPalette: WattPalette {
        get { self[WattPaletteKey.self] }
        set { self[WattPaletteKey.self] = newValue }
    }
}

/// Standard colours match `WattColors`. Platinum fills the same roles from tokens.
struct WattPalette {
    var accent: Color
    var primaryLabel: Color
    var secondaryLabel: Color
    var disabledLabel: Color
    var windowBackground: Color
    var rowFill: Color
    var separator: Color
    var focusRing: Color
    var success: Color
    var destructive: Color
    var platinum: PlatinumTokens?

    static var standard: WattPalette {
        WattPalette(
            accent: WattColors.accent,
            primaryLabel: WattColors.primaryLabel,
            secondaryLabel: WattColors.secondaryLabel,
            disabledLabel: WattColors.disabledLabel,
            windowBackground: WattColors.windowBackground,
            rowFill: WattColors.rowFill,
            separator: WattColors.separator,
            focusRing: WattColors.focusRing,
            success: WattColors.success,
            destructive: WattColors.destructive,
            platinum: nil)
    }

    static func platinum(_ tokens: PlatinumTokens) -> WattPalette {
        WattPalette(
            accent: tokens.color(tokens.controlAccent),
            primaryLabel: tokens.color(tokens.textPrimary),
            secondaryLabel: tokens.color(tokens.textSecondary),
            disabledLabel: tokens.color(tokens.textDisabled),
            windowBackground: tokens.color(tokens.windowBg),
            rowFill: tokens.color(tokens.fieldBg),
            separator: tokens.color(tokens.bevelShadow),
            focusRing: tokens.color(tokens.focusRing),
            success: tokens.color(tokens.success),
            destructive: tokens.color(tokens.alertStop),
            platinum: tokens)
    }
}

/// Injects the saved theme. A nil document title leaves window chrome alone (the status panel).
struct WattThemeEnvironmentModifier: ViewModifier {
    @ObservedObject var preferences: PreferencesStore
    var documentTitle: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityContrast) private var contrast

    func body(content: Content) -> some View {
        let tokens = resolvedTokens
        content
            .environment(\.wattTheme, preferences.theme)
            .environment(\.platinumTokens, tokens)
            .environment(\.wattPalette, tokens.map(WattPalette.platinum) ?? .standard)
            .modifier(PlatinumDocumentChrome(tokens: tokens, title: documentTitle))
            .onAppear { WattThemeCenter.apply(theme: preferences.theme, accent: preferences.platinumAccent) }
            .onChange(of: preferences.theme) { _ in WattThemeCenter.apply(theme: preferences.theme, accent: preferences.platinumAccent) }
            .onChange(of: preferences.platinumAccent) { _ in WattThemeCenter.apply(theme: preferences.theme, accent: preferences.platinumAccent) }
    }

    private var resolvedTokens: PlatinumTokens? {
        guard preferences.theme == .platinum else { return nil }
        return PlatinumTokens.resolve(
            accent: preferences.platinumAccent,
            colorScheme: colorScheme,
            increaseContrast: contrast == .increased)
    }
}

extension View {
    func wattThemeEnvironment(_ preferences: PreferencesStore, documentTitle: String? = nil) -> some View {
        modifier(WattThemeEnvironmentModifier(preferences: preferences, documentTitle: documentTitle))
    }

    /// Reads the environment theme. Hosts that already applied `wattThemeEnvironment` use this.
    func platinumDocumentChrome(title: String) -> some View {
        modifier(PlatinumDocumentChromeReader(title: title))
    }
}

private struct PlatinumDocumentChromeReader: ViewModifier {
    var title: String
    @Environment(\.platinumTokens) private var tokens

    func body(content: Content) -> some View {
        content.modifier(PlatinumDocumentChrome(tokens: tokens, title: title))
    }
}

/// Square window fill, 1 pt frame, hard shadow and a Platinum title bar.
/// Standard theme returns the content untouched.
struct PlatinumDocumentChrome: ViewModifier {
    var tokens: PlatinumTokens?
    var title: String?

    func body(content: Content) -> some View {
        if let tokens, let title {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    PlatinumTitleBar(title: title, tokens: tokens)
                }
                .background(tokens.color(tokens.windowBg))
                .overlay(PlatinumFrame(tokens: tokens))
                .background(PlatinumWindowBridge(tokens: tokens, title: title))
                .background(PlatinumControlStyler(tokens: tokens))
        } else if let tokens {
            content.background(PlatinumControlStyler(tokens: tokens))
        } else {
            content
        }
    }
}

struct PlatinumFrame: View {
    var tokens: PlatinumTokens

    var body: some View {
        Rectangle()
            .strokeBorder(tokens.color(tokens.windowFrame), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

struct PlatinumTitleBar: View {
    var title: String
    var tokens: PlatinumTokens
    var utility = false

    var body: some View {
        let height = utility ? PlatinumMetrics.utilityTitleBar : PlatinumMetrics.titleBar
        ZStack {
            tokens.color(tokens.titlebarBg)
            HStack(spacing: 6) {
                PlatinumWindowButton(kind: .close, tokens: tokens, side: utility ? 9 : 11)
                PlatinumStripes(tokens: tokens)
                Text(title)
                    .font(PlatinumFontRegistration.font(utility ? .small : .system))
                    .foregroundStyle(tokens.color(tokens.textPrimary))
                    .lineLimit(1)
                PlatinumStripes(tokens: tokens)
                PlatinumWindowButton(kind: .zoom, tokens: tokens, side: utility ? 9 : 11)
                PlatinumWindowButton(kind: .collapse, tokens: tokens, side: utility ? 9 : 11)
            }
            .padding(.horizontal, utility ? 3 : 6)
        }
        .frame(height: height)
        .overlay(alignment: .bottom) {
            Rectangle().fill(tokens.color(tokens.windowFrame)).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title.isEmpty ? "Window" : title)
    }
}

struct PlatinumStripes: View {
    var tokens: PlatinumTokens

    var body: some View {
        Canvas { context, size in
            var y: CGFloat = 0
            var dark = true
            while y < size.height {
                let rect = CGRect(x: 0, y: y, width: size.width, height: 1)
                context.fill(Path(rect), with: .color(tokens.color(dark ? tokens.titlebarStripeDark : tokens.titlebarStripeLight)))
                dark.toggle()
                y += 1
            }
        }
        .frame(height: 11)
        .accessibilityHidden(true)
    }
}

enum PlatinumWindowButtonKind { case close, zoom, collapse }

struct PlatinumWindowButton: View {
    var kind: PlatinumWindowButtonKind
    var tokens: PlatinumTokens
    var side: CGFloat

    var body: some View {
        Button(action: perform) {
            ZStack {
                RoundedRectangle(cornerRadius: 1)
                    .fill(tokens.color(tokens.controlFace))
                RoundedRectangle(cornerRadius: 1)
                    .strokeBorder(tokens.color(tokens.controlBorder), lineWidth: 1)
                mark
            }
            .frame(width: side, height: side)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch kind {
        case .close: return "Close"
        case .zoom: return "Zoom"
        case .collapse: return "Minimize"
        }
    }

    @ViewBuilder private var mark: some View {
        switch kind {
        case .close:
            EmptyView()
        case .zoom:
            RoundedRectangle(cornerRadius: 0.5)
                .strokeBorder(tokens.color(tokens.controlMark), lineWidth: 1)
                .padding(2)
        case .collapse:
            Rectangle()
                .fill(tokens.color(tokens.controlMark))
                .frame(height: 2)
                .padding(.horizontal, 1)
        }
    }

    private func perform() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        switch kind {
        case .close: window.performClose(nil)
        case .zoom: window.zoom(nil)
        case .collapse: window.miniaturize(nil)
        }
    }
}
