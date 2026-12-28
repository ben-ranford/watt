import AppKit
import SwiftUI

// MARK: - Bevel and buttons

struct PlatinumBevel: View {
    var tokens: PlatinumTokens
    var pressed = false
    var deep = false

    var body: some View {
        ZStack {
            edge(color: pressed ? tokens.bevelDarkShadow : tokens.bevelHighlight, top: true)
            let shadow: UInt32 = if pressed {
                tokens.bevelShadow
            } else if deep {
                tokens.bevelDarkShadow
            } else {
                tokens.bevelShadow
            }
            edge(color: shadow, top: false)
        }
        .allowsHitTesting(false)
    }

    private func edge(color: UInt32, top: Bool) -> some View {
        GeometryReader { geo in
            Path { path in
                if top {
                    path.addRect(CGRect(x: 0, y: 0, width: geo.size.width, height: 1))
                    path.addRect(CGRect(x: 0, y: 0, width: 1, height: geo.size.height))
                } else {
                    path.addRect(CGRect(x: 0, y: geo.size.height - 1, width: geo.size.width, height: 1))
                    path.addRect(CGRect(x: geo.size.width - 1, y: 0, width: 1, height: geo.size.height))
                }
            }
            .fill(tokens.color(color))
        }
    }
}

struct PlatinumPushButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false
    @Environment(\.platinumTokens) private var tokens
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        let pressed = configuration.isPressed && isEnabled
        let face = if !isEnabled {
            tokens.controlFaceDisabled
        } else if pressed {
            tokens.controlFacePressed
        } else {
            tokens.controlFace
        }
        let border = isEnabled ? tokens.controlBorder : tokens.controlBorderDisabled
        let text = if !isEnabled {
            tokens.textDisabled
        } else if pressed {
            tokens.textInverse
        } else if destructive {
            tokens.alertStop
        } else {
            tokens.textPrimary
        }
        let button = configuration.label
            .font(PlatinumFontRegistration.font(.system))
            .foregroundStyle(tokens.color(text))
            .frame(minWidth: PlatinumMetrics.pushButtonMinWidth, minHeight: PlatinumMetrics.pushButtonHeight)
            .padding(.horizontal, 12)
            .background(tokens.color(face))
            .overlay {
                if isEnabled { PlatinumBevel(tokens: tokens, pressed: pressed) }
            }
            .overlay(RoundedRectangle(cornerRadius: PlatinumMetrics.buttonRadius).strokeBorder(tokens.color(border), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: PlatinumMetrics.buttonRadius))
        if prominent {
            // 3 pt ring plus 4 pt padding around the 20 pt button is 34 pt tall.
            button
                .padding(PlatinumMetrics.defaultPadding + PlatinumMetrics.defaultRing)
                .background(tokens.color(tokens.windowBg))
                .overlay(RoundedRectangle(cornerRadius: PlatinumMetrics.defaultRadius).strokeBorder(tokens.color(border), lineWidth: PlatinumMetrics.defaultRing))
                .clipShape(RoundedRectangle(cornerRadius: PlatinumMetrics.defaultRadius))
        } else {
            button
        }
    }
}

struct PlatinumPushButton: View {
    var title: String
    var prominent = false
    var destructive = false
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(PlatinumPushButtonStyle(prominent: prominent, destructive: destructive))
            .disabled(!enabled)
            .accessibilityLabel(title)
    }
}

/// Equal-width options with the inset and raised faces used by Platinum controls.
struct PlatinumSegmentedControl<Selection: Hashable>: View {
    @Binding var selection: Selection
    var options: [Selection]
    var label: (Selection) -> String
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button {
                    selection = option
                } label: {
                    Text(label(option))
                        .font(PlatinumFontRegistration.font(selected ? .systemEmphasized : .system))
                        .foregroundStyle(tokens.color(selected ? tokens.textInverse : tokens.textPrimary))
                        .frame(maxWidth: .infinity)
                        .frame(height: 22)
                        .background(tokens.color(selected ? tokens.controlFacePressed : tokens.controlFace))
                        .overlay { PlatinumBevel(tokens: tokens, pressed: selected) }
                        .overlay(alignment: .leading) {
                            if option != options.first {
                                Rectangle().fill(tokens.color(tokens.controlBorder)).frame(width: 1)
                                    .allowsHitTesting(false)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(1)
        .background(tokens.color(tokens.controlBorder))
        .clipShape(RoundedRectangle(cornerRadius: PlatinumMetrics.buttonRadius))
        .accessibilityElement(children: .contain)
    }
}

struct PlatinumCheckbox: View {
    var title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    var enabled = true
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        Button {
            guard enabled else { return }
            isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                box(tokens)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(PlatinumFontRegistration.font(.system))
                        .foregroundStyle(tokens.color(enabled ? tokens.textPrimary : tokens.textDisabled))
                    if let detail {
                        Text(detail)
                            .font(PlatinumFontRegistration.font(.small))
                            .foregroundStyle(tokens.color(tokens.textSecondary))
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .disabled(!enabled)
    }

    private func box(_ tokens: PlatinumTokens) -> some View {
        ZStack {
            Rectangle().fill(tokens.color(enabled ? tokens.fieldBg : tokens.controlFaceDisabled))
            Rectangle().strokeBorder(tokens.color(enabled ? tokens.controlBorder : tokens.controlBorderDisabled), lineWidth: 1)
            if isOn {
                PlatinumMark(kind: .check)
                    .foregroundStyle(tokens.color(tokens.controlMark))
                    .opacity(enabled ? 1 : 0.4)
                    .padding(1)
            }
        }
        .frame(width: PlatinumMetrics.checkbox, height: PlatinumMetrics.checkbox)
    }
}

struct PlatinumRadio: View {
    var title: String
    var selected: Bool
    var enabled = true
    var action: () -> Void
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        Button(action: action) {
            HStack(spacing: 6) {
                ZStack {
                    Circle().fill(tokens.color(enabled ? tokens.fieldBg : tokens.controlFaceDisabled))
                    Circle().strokeBorder(tokens.color(enabled ? tokens.controlBorder : tokens.controlBorderDisabled), lineWidth: 1)
                    if selected {
                        Circle().fill(tokens.color(tokens.controlMark)).frame(width: 6, height: 6).opacity(enabled ? 1 : 0.4)
                    }
                }
                .frame(width: 12, height: 12)
                Text(title)
                    .font(PlatinumFontRegistration.font(.system))
                    .foregroundStyle(tokens.color(enabled ? tokens.textPrimary : tokens.textDisabled))
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

struct PlatinumPopup<Selection: Hashable>: View {
    var selection: Binding<Selection>
    var options: [Selection]
    var label: (Selection) -> String
    var enabled = true
    var width: CGFloat = PlatinumMetrics.popupWidth
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        Menu {
            ForEach(options, id: \.self) { option in
                Button(label(option)) { selection.wrappedValue = option }
            }
        } label: {
            HStack(spacing: 0) {
                Text(label(selection.wrappedValue))
                    .font(PlatinumFontRegistration.font(.system))
                    .foregroundStyle(tokens.color(enabled ? tokens.textPrimary : tokens.textDisabled))
                    .lineLimit(1)
                    .padding(.leading, 8)
                Spacer(minLength: 4)
                Rectangle().fill(tokens.color(tokens.controlBorder)).frame(width: 1, height: 18)
                PlatinumMark(kind: .popup)
                    .frame(width: 18, height: 18)
            }
            .frame(width: width, height: PlatinumMetrics.pushButtonHeight)
            .background(tokens.color(enabled ? tokens.controlFace : tokens.controlFaceDisabled))
            .overlay { if enabled { PlatinumBevel(tokens: tokens) } }
            .overlay(RoundedRectangle(cornerRadius: PlatinumMetrics.buttonRadius).strokeBorder(tokens.color(enabled ? tokens.controlBorder : tokens.controlBorderDisabled), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: PlatinumMetrics.buttonRadius))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!enabled)
        .accessibilityLabel(label(selection.wrappedValue))
    }
}

struct PlatinumSeparator: View {
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(spacing: 0) {
            tokens.color(tokens.bevelShadow).frame(height: 1)
            tokens.color(tokens.bevelHighlight).frame(height: 1)
        }
        .accessibilityHidden(true)
    }
}

struct PlatinumProgressBar: View {
    /// Nil draws the indeterminate stripe. Otherwise 0...1.
    var fraction: Double?
    var inactive = false
    @Environment(\.platinumTokens) private var tokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                tokens.color(tokens.progressTrack)
                if let fraction {
                    tokens.color(inactive ? tokens.controlBorderDisabled : tokens.progressFill)
                        .frame(width: max(0, geo.size.width * min(1, max(0, fraction))))
                        .overlay { if !inactive { PlatinumBevel(tokens: tokens) } }
                } else {
                    stripe(tokens, width: geo.size.width)
                        .offset(x: reduceMotion ? 0 : phase)
                }
            }
            .overlay { PlatinumBevel(tokens: tokens, pressed: true) }
            .overlay(Rectangle().strokeBorder(tokens.color(tokens.controlBorder), lineWidth: 1))
        }
        .frame(height: 12)
        .clipped()
        .accessibilityValue(fraction.map { "\(Int(($0 * 100).rounded())) percent" } ?? "In progress")
        .onAppear { animate() }
    }

    private func stripe(_ tokens: PlatinumTokens, width: CGFloat) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<Int(width / 6) + 4, id: \.self) { _ in
                Rectangle()
                    .fill(tokens.color(tokens.progressFill))
                    .frame(width: 6)
                    .rotationEffect(.degrees(26), anchor: .center)
            }
        }
    }

    private func animate() {
        guard fraction == nil, !reduceMotion else { return }
        withAnimation(.linear(duration: 0.6).repeatForever(autoreverses: false)) {
            phase = -12
        }
    }
}

struct PlatinumSettingRow<Control: View>: View {
    var title: String
    var detail: String? = nil
    var enabled = true
    @ViewBuilder var control: () -> Control
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(PlatinumFontRegistration.font(.system))
                    .foregroundStyle(tokens.color(enabled ? tokens.textPrimary : tokens.textDisabled))
                if let detail {
                    Text(detail)
                        .font(PlatinumFontRegistration.font(.small))
                        .foregroundStyle(tokens.color(tokens.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 4)
        .disabled(!enabled)
    }
}

struct PlatinumTabBar<Tab: Hashable>: View {
    var tabs: [Tab]
    @Binding var selection: Tab
    var title: (Tab) -> String
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        HStack(spacing: -1) {
            ForEach(tabs, id: \.self) { tab in
                let front = tab == selection
                Button { selection = tab } label: {
                    Text(title(tab))
                        .font(PlatinumFontRegistration.font(front ? .systemEmphasized : .system))
                        .foregroundStyle(tokens.color(tokens.textPrimary))
                        .padding(.horizontal, 12)
                        .frame(height: 22)
                        .background(tokens.color(front ? tokens.windowBg : tokens.controlFace))
                        .overlay { PlatinumBevel(tokens: tokens, pressed: !front) }
                        .overlay(alignment: .top) { tabBorder(tokens, front: front) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(tab))
                .accessibilityAddTraits(front ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
    }

    private func tabBorder(_ tokens: PlatinumTokens, front: Bool) -> some View {
        Rectangle().strokeBorder(tokens.color(tokens.controlBorder), lineWidth: 1)
            .padding(.bottom, front ? -1 : 0)
    }
}

struct PlatinumPane<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(alignment: .leading, spacing: 14) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tokens.color(tokens.windowBg))
        .overlay { PlatinumBevel(tokens: tokens) }
        .overlay(Rectangle().strokeBorder(tokens.color(tokens.controlBorder), lineWidth: 1))
    }
}

enum PlatinumMarkKind { case check, popup, bolt }

struct PlatinumMark: View {
    var kind: PlatinumMarkKind

    var body: some View {
        switch kind {
        case .check:
            CheckShape().fill(style: FillStyle(eoFill: false))
        case .popup:
            PopupArrows().stroke(lineWidth: 1)
        case .bolt:
            BoltShape().fill()
        }
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let s = min(rect.width, rect.height) / 10
        let o = CGPoint(x: rect.midX - 5 * s, y: rect.midY - 5 * s)
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            path.addRect(CGRect(x: o.x + x * s, y: o.y + y * s, width: w * s, height: h * s))
        }
        box(8, 1, 2, 1); box(7, 2, 2, 2); box(6, 4, 2, 1); box(1, 5, 2, 1); box(5, 5, 2, 1)
        box(2, 6, 4, 2); box(3, 8, 2, 1)
        return path
    }
}

private struct PopupArrows: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let mid = rect.midX
        path.move(to: CGPoint(x: mid, y: rect.minY + 3))
        path.addLine(to: CGPoint(x: mid - 3, y: rect.minY + 7))
        path.addLine(to: CGPoint(x: mid + 3, y: rect.minY + 7))
        path.closeSubpath()
        path.move(to: CGPoint(x: mid, y: rect.maxY - 3))
        path.addLine(to: CGPoint(x: mid - 3, y: rect.maxY - 7))
        path.addLine(to: CGPoint(x: mid + 3, y: rect.maxY - 7))
        path.closeSubpath()
        return path
    }
}

struct BoltShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 12
        let sy = rect.height / 12
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy) }
        var path = Path()
        path.move(to: p(7, 0))
        path.addLine(to: p(2, 7))
        path.addLine(to: p(5.5, 7))
        path.addLine(to: p(4, 12))
        path.addLine(to: p(10, 5))
        path.addLine(to: p(6.5, 5))
        path.addLine(to: p(8, 0))
        path.closeSubpath()
        return path
    }
}

enum PlatinumAssets {
    static func icon(pixels: Int) -> NSImage? {
        let name = pixels <= 16 ? "watt-icon-16@1x" : "watt-icon-32@1x"
        for bundle in [Bundle.main, PlatinumFontBundleToken.bundle] {
            if let url = bundle.url(forResource: name, withExtension: "png", subdirectory: "Platinum/icon")
                ?? bundle.url(forResource: name, withExtension: "png") {
                let image = NSImage(contentsOf: url)
                image?.resizingMode = .stretch
                return image
            }
        }
        return nil
    }
}

struct PlatinumIcon: View {
    var side: CGFloat = 32

    var body: some View {
        Group {
            if let image = PlatinumAssets.icon(pixels: Int(side)) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.none)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.2, green: 0.2, blue: 0.2))
                    BoltShape().fill(Color.white).padding(side * 0.22)
                }
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

struct PlatinumStepHeader: View {
    var title: String
    var message: String
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        HStack(alignment: .top, spacing: 12) {
            PlatinumIcon(side: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(PlatinumFontRegistration.font(.largeEmphasized))
                    .foregroundStyle(tokens.color(tokens.textPrimary))
                Text(message)
                    .font(PlatinumFontRegistration.font(.system))
                    .foregroundStyle(tokens.color(tokens.textPrimary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Window bridge and native control painter

struct PlatinumWindowBridge: NSViewRepresentable {
    var tokens: PlatinumTokens
    var title: String

    func makeNSView(context _: Context) -> PlatinumWindowBridgeView {
        let view = PlatinumWindowBridgeView()
        view.tokens = tokens
        view.drawnTitle = title
        return view
    }

    func updateNSView(_ view: PlatinumWindowBridgeView, context _: Context) {
        view.tokens = tokens
        view.drawnTitle = title
        view.apply()
    }
}

final class PlatinumWindowBridgeView: NSView {
    var tokens: PlatinumTokens?
    var drawnTitle = ""
    private var saved: Saved?
    private var observing = false
    private weak var buttonContainer: NSView?
    private var containerWasHidden = false

    override var intrinsicContentSize: NSSize { .zero }
    override func hitTest(_ _: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { restore() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
    }

    override func layout() {
        super.layout()
        hideSystemButtons()
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        hideSystemButtons()
    }

    func apply() {
        guard let window, let tokens else { return }
        if saved == nil { saved = Saved(window) }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        window.hasShadow = false
        window.backgroundColor = tokens.nsColor(tokens.windowBg)
        window.isOpaque = true
        if window.title.isEmpty { window.title = drawnTitle.isEmpty ? "Watt?" : drawnTitle }
        hideSystemButtons()
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)),
                                               name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)),
                                               name: NSWindow.didResizeNotification, object: window)
    }

    @objc private func windowChanged(_ _: Notification) { hideSystemButtons() }

    private func hideSystemButtons() {
        guard let window else { return }
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        var buttons: [NSButton] = []
        for kind in kinds {
            guard let button = window.standardWindowButton(kind) else { continue }
            button.isHidden = true
            button.alphaValue = 0
            buttons.append(button)
        }
        if let container = buttons.first?.superview, container !== window.contentView, container.bounds.height < 40 {
            if buttonContainer == nil {
                buttonContainer = container
                containerWasHidden = container.isHidden
            }
            container.isHidden = true
            container.alphaValue = 0
        }
    }

    func restore() {
        NotificationCenter.default.removeObserver(self)
        observing = false
        if let buttonContainer {
            buttonContainer.isHidden = containerWasHidden
            buttonContainer.alphaValue = 1
            self.buttonContainer = nil
        }
        guard let window, let saved else { return }
        saved.write(to: window)
        self.saved = nil
    }

    private struct Saved {
        var titleVisibility: NSWindow.TitleVisibility
        var titlebarAppearsTransparent: Bool
        var hasShadow: Bool
        var background: NSColor?
        var opaque: Bool
        var movable: Bool
        var closeHidden: Bool
        var miniHidden: Bool
        var zoomHidden: Bool

        init(_ window: NSWindow) {
            titleVisibility = window.titleVisibility
            titlebarAppearsTransparent = window.titlebarAppearsTransparent
            hasShadow = window.hasShadow
            background = window.backgroundColor
            opaque = window.isOpaque
            movable = window.isMovableByWindowBackground
            closeHidden = window.standardWindowButton(.closeButton)?.isHidden ?? false
            miniHidden = window.standardWindowButton(.miniaturizeButton)?.isHidden ?? false
            zoomHidden = window.standardWindowButton(.zoomButton)?.isHidden ?? false
        }

        func write(to window: NSWindow) {
            window.titleVisibility = titleVisibility
            window.titlebarAppearsTransparent = titlebarAppearsTransparent
            window.hasShadow = hasShadow
            window.backgroundColor = background
            window.isOpaque = opaque
            window.isMovableByWindowBackground = movable
            window.standardWindowButton(.closeButton)?.isHidden = closeHidden
            window.standardWindowButton(.miniaturizeButton)?.isHidden = miniHidden
            window.standardWindowButton(.zoomButton)?.isHidden = zoomHidden
        }
    }
}

struct PlatinumControlStyler: NSViewRepresentable {
    var tokens: PlatinumTokens

    func makeNSView(context _: Context) -> StylerView {
        let view = StylerView()
        view.tokens = tokens
        return view
    }

    func updateNSView(_ view: StylerView, context _: Context) {
        view.tokens = tokens
        view.schedule()
    }

    final class StylerView: NSView {
        var tokens: PlatinumTokens?
        private var scheduled = false
        override var intrinsicContentSize: NSSize { .zero }
        override func hitTest(_ _: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); schedule() }
        override func layout() { super.layout(); schedule() }

        func schedule() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.scheduled = false
                self?.restyle(self?.window?.contentView)
            }
        }

        private func restyle(_ view: NSView?) {
            guard let view, let tokens else { return }
            if let button = view as? NSButton, !(button is NSStatusBarButton), button.isBordered {
                PlatinumButtonPainter.apply(button, tokens: tokens)
            }
            for subview in view.subviews { restyle(subview) }
        }
    }
}

enum PlatinumButtonPainter {
    static func apply(_ button: NSButton, tokens: PlatinumTokens) {
        let cell: PlatinumButtonCell
        if let existing = button.cell as? PlatinumButtonCell {
            cell = existing
        } else {
            // A popup (and other specialised AppKit controls) needs its original
            // cell's private/stateful behaviour; replacing it with a plain
            // button cell can crash even while asking for the title.
            guard !(button is NSPopUpButton), let original = button.cell as? NSButtonCell,
                  type(of: original) == NSButtonCell.self else { return }
            let created = PlatinumButtonCell(textCell: button.title)
            created.target = original.target
            created.action = original.action
            created.bezelStyle = button.bezelStyle
            created.controlSize = button.controlSize
            button.cell = created
            cell = created
        }
        cell.tokens = tokens
        cell.title = button.title
        cell.isEnabled = button.isEnabled
        cell.keyEquivalent = button.keyEquivalent
        button.font = PlatinumFontRegistration.nsFont(.system)
        button.isBordered = true
        button.needsDisplay = true
    }
}

final class PlatinumButtonCell: NSButtonCell {
    var tokens: PlatinumTokens?

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let tokens else {
            super.draw(withFrame: cellFrame, in: controlView)
            return
        }
        let pressed = isHighlighted
        let enabled = isEnabled
        let prominent = keyEquivalent == "\r"
        let destructive = (controlView as? NSButton)?.hasDestructiveAction == true
        let face = if !enabled {
            tokens.controlFaceDisabled
        } else if pressed {
            tokens.controlFacePressed
        } else {
            tokens.controlFace
        }
        let border = enabled ? tokens.controlBorder : tokens.controlBorderDisabled
        let textHex = if !enabled {
            tokens.textDisabled
        } else if pressed {
            tokens.textInverse
        } else if destructive {
            tokens.alertStop
        } else {
            tokens.textPrimary
        }
        var buttonRect = cellFrame.insetBy(dx: 0.5, dy: 0.5)
        if prominent {
            let ring = NSBezierPath(roundedRect: cellFrame.insetBy(dx: 1.5, dy: 1.5), xRadius: 8, yRadius: 8)
            tokens.nsColor(tokens.windowBg).setFill()
            NSBezierPath(rect: cellFrame).fill()
            tokens.nsColor(border).setStroke()
            ring.lineWidth = 3
            ring.stroke()
            buttonRect = cellFrame.insetBy(dx: 7, dy: 7)
        }
        let path = NSBezierPath(roundedRect: buttonRect, xRadius: 4, yRadius: 4)
        tokens.nsColor(face).setFill()
        path.fill()
        tokens.nsColor(border).setStroke()
        path.lineWidth = 1
        path.stroke()
        if enabled {
            let highlight = tokens.nsColor(pressed ? tokens.bevelDarkShadow : tokens.bevelHighlight)
            let shadow = tokens.nsColor(tokens.bevelShadow)
            highlight.setFill()
            NSRect(x: buttonRect.minX, y: buttonRect.maxY - 1, width: buttonRect.width, height: 1).fill()
            NSRect(x: buttonRect.minX, y: buttonRect.minY, width: 1, height: buttonRect.height).fill()
            shadow.setFill()
            NSRect(x: buttonRect.minX, y: buttonRect.minY, width: buttonRect.width, height: 1).fill()
            NSRect(x: buttonRect.maxX - 1, y: buttonRect.minY, width: 1, height: buttonRect.height).fill()
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: PlatinumFontRegistration.nsFont(.system),
            .foregroundColor: tokens.nsColor(textHex),
            .paragraphStyle: paragraph
        ]
        let title = self.title as NSString
        let size = title.size(withAttributes: attributes)
        let textRect = NSRect(x: buttonRect.minX, y: buttonRect.midY - size.height / 2, width: buttonRect.width, height: size.height)
        title.draw(in: textRect, withAttributes: attributes)
    }
}

@MainActor
enum PlatinumMenuChrome {
    static func apply(_ menu: NSMenu) {
        guard WattThemeCenter.theme == .platinum else { return }
        PlatinumFontRegistration.registerBundledFonts()
        menu.font = PlatinumFontRegistration.nsFont(.system)
    }
}

struct SettingsThemeControls: View {
    @EnvironmentObject private var preferences: PreferencesStore

    var body: some View {
        Picker("Theme", selection: $preferences.theme) {
            ForEach(WattTheme.allCases, id: \.self) { theme in
                Text(theme.title).tag(theme)
            }
        }
        .accessibilityIdentifier("settings.theme")
        .accessibilityLabel("Theme")
        if preferences.theme == .platinum {
            Picker("Accent", selection: $preferences.platinumAccent) {
                ForEach(PlatinumAccent.allCases, id: \.self) { accent in
                    Text(accent.title).tag(accent)
                }
            }
            .accessibilityIdentifier("settings.accent")
            .accessibilityLabel("Accent")
        }
    }
}
