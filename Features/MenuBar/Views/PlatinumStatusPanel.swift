import AppKit
import SwiftUI

/// Borderless Platinum status panel. Same readings, identifiers and actions as the native panel.
struct PlatinumStatusPanel: View {
    var model: StatusPanelModel
    var reading: PowerReading
    var accessibilityPrefix: String
    var lowPowerMode = StatusPanelLowPowerModePresentation()
    var appEnergyImpact: AppEnergyImpact? = nil
    var batteryHistory: BatteryHistoryPanelSection? = nil
    var onContinueSetup: () -> Void
    var onRetry: () -> Void
    var isRetrying: Bool
    var onInstallHelper: () -> Void
    var onSettings: () -> Void
    var onQuit: () -> Void
    @Environment(\.platinumTokens) private var tokens
    @Environment(\.carbonSession) private var carbonSession

    static func platinumStyle(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        PlatinumSurface.statusPanel.style(tokens: tokens)
    }

    private var panelHeight: CGFloat? {
        if batteryHistory != nil || carbonSession?.enabled == true || appEnergyImpact != nil { return nil }
        return lowPowerMode.isOn || lowPowerMode.recovery != nil ? nil : model.panelHeight
    }

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(alignment: .leading, spacing: 8) {
            if model.setupIncomplete {
                setupBox(tokens)
                    .accessibilityIdentifier("J5.2.setup")
            }
            header(tokens)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(model.summaryLabel)
                .accessibilityValue(lowPowerMode.accessibilitySummary(model.voiceOverSummary))
                .accessibilityIdentifier("\(accessibilityPrefix).summary")
            PlatinumSeparator()
            if let recovery = lowPowerMode.recovery {
                recoveryBlock(recovery, tokens: tokens)
            }
            if model.hasNoReading {
                HStack {
                    Text(NoReadingPresentation.retryLabel)
                        .font(PlatinumFontRegistration.font(.system))
                        .foregroundStyle(tokens.color(tokens.textPrimary))
                    Spacer()
                    PlatinumPushButton(title: NoReadingPresentation.retryAction, enabled: !isRetrying, action: onRetry)
                        .accessibilityIdentifier("J8.1.retry")
                }
            }
            if model.showsPowerRows {
                VStack(alignment: .leading, spacing: 8) {
                    readingRow(tokens, content: model.chargerAccessibilityRow, connector: model.chargerConnector)
                    if !model.hasNoReading {
                        readingRow(tokens, label: "System draw", value: model.system)
                        batteryRow(tokens)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Power")
            }
            if model.showsComponents, model.showsComponentSection {
                PlatinumSeparator()
                Text("Components")
                    .font(PlatinumFontRegistration.font(.applicationEmphasized))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .accessibilityAddTraits(.isHeader)
                componentBlock(tokens)
            }
            if let appEnergyImpact {
                PlatinumSeparator()
                AppEnergyImpactView(impact: appEnergyImpact)
                    .foregroundStyle(tokens.color(tokens.textPrimary))
            }
            if let batteryHistory {
                PlatinumSeparator()
                batteryHistory
            }
            if let session = carbonSession, session.enabled {
                PlatinumSeparator()
                CarbonPanelSection(session: session)
            }
            PlatinumSeparator()
            HStack {
                PlatinumPushButton(title: "Settings…", action: onSettings)
                    .keyboardShortcut(",", modifiers: .command)
                    .accessibilityIdentifier("\(accessibilityPrefix).settings")
                Spacer()
                PlatinumPushButton(title: "Quit Watt?", action: onQuit)
                    .keyboardShortcut("q", modifiers: .command)
                    .accessibilityIdentifier("\(accessibilityPrefix).quit")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(width: WattSpacing.panelWidth, height: panelHeight, alignment: .top)
        .background(tokens.color(tokens.menuBg))
        .overlay(Rectangle().strokeBorder(tokens.color(tokens.windowFrame), lineWidth: 1))
        .background(alignment: .bottomTrailing) {
            tokens.color(tokens.bevelDarkShadow)
                .frame(width: WattSpacing.panelWidth, height: panelHeight ?? 8)
                .offset(x: PlatinumMetrics.menuShadow, y: PlatinumMetrics.menuShadow)
                .zIndex(-1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Watt? live power panel")
    }

    private func header(_ tokens: PlatinumTokens) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                stateMark(tokens)
                Text(model.title)
                    .font(PlatinumFontRegistration.font(.systemEmphasized))
                    .foregroundStyle(tokens.color(tokens.textPrimary))
            }
            Text(model.headlineValue)
                .font(PlatinumFontRegistration.font(.readingLarge))
                .foregroundStyle(tokens.color(tokens.textPrimary))
                .lineLimit(1)
            if let subtitle = model.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(PlatinumFontRegistration.font(.application))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if lowPowerMode.isOn {
                Label(StatusPanelLowPowerModePresentation.onLabel, systemImage: "leaf")
                    .font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .accessibilityIdentifier("panel.lowPowerMode.on")
            }
        }
    }

    private func recoveryBlock(_ recovery: StatusPanelLowPowerModePresentation.Recovery,
                               tokens: PlatinumTokens) -> some View {
        VStack(alignment: .leading, spacing: WattSpacing.xs) {
            Text(recovery.title)
                .font(PlatinumFontRegistration.font(.systemEmphasized))
                .foregroundStyle(tokens.color(tokens.textPrimary))
                .fixedSize(horizontal: false, vertical: true)
            Text(recovery.message)
                .font(PlatinumFontRegistration.font(.small))
                .foregroundStyle(tokens.color(tokens.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            if let feedback = recovery.feedback {
                Text(feedback)
                    .font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            PlatinumPushButton(title: recovery.buttonTitle, enabled: !recovery.working, action: recovery.perform)
                .accessibilityLabel(recovery.action)
                .accessibilityIdentifier("panel.lowPowerMode.recovery")
        }
    }

    @ViewBuilder private func stateMark(_ tokens: PlatinumTokens) -> some View {
        if model.hasInsufficientCharger || model.hasNoReading || model.showsHelperOff {
            CautionMark()
                .fill(tokens.color(model.hasInsufficientCharger || model.showsHelperOff ? tokens.alertCaution : tokens.textPrimary))
                .frame(width: 12, height: 12)
        } else if model.isDesktop || reading.batteryState == .discharging {
            BatteryGlyph(level: CGFloat(reading.batteryPercentage ?? 0) / 100, charging: false)
                .foregroundStyle(tokens.color(tokens.textPrimary))
                .frame(width: 16, height: 12)
        } else {
            BoltShape()
                .fill(tokens.color(tokens.textPrimary))
                .frame(width: 12, height: 12)
        }
    }

    private func readingRow(_ tokens: PlatinumTokens, label: String, value: String, detail: String? = nil) -> some View {
        readingRow(tokens, content: StatusPanelAccessibilityRow(label: label, value: value, subtitle: detail))
    }

    private func readingRow(_ tokens: PlatinumTokens, content: StatusPanelAccessibilityRow,
                            connector: ChargerConnector? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(content.label).font(PlatinumFontRegistration.font(.system)).foregroundStyle(tokens.color(tokens.textPrimary))
                Spacer()
                Text(content.value).font(PlatinumFontRegistration.font(.mono)).foregroundStyle(tokens.color(tokens.textPrimary))
            }
            if let subtitle = content.subtitle, !subtitle.isEmpty {
                HStack(spacing: WattSpacing.xxs) {
                    if let connector {
                        ChargerConnectorIcon(connector: connector)
                    }
                    Text(subtitle)
                }
                .font(PlatinumFontRegistration.font(.small))
                .foregroundStyle(tokens.color(tokens.textSecondary))
            }
            if let serial = content.serialLine {
                Text(serial)
                    .font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.label)
        .accessibilityValue(content.spokenValue)
    }

    private func batteryRow(_ tokens: PlatinumTokens) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            readingRow(tokens, label: "Battery", value: model.battery)
            HStack {
                Spacer()
                PlatinumProgressBar(fraction: batteryFraction)
                    .frame(width: 160)
                    .accessibilityLabel("Battery")
            }
        }
    }

    private var batteryFraction: Double {
        Double(reading.batteryPercentage ?? 0) / 100
    }

    @ViewBuilder private func componentBlock(_ tokens: PlatinumTokens) -> some View {
        if model.showsHelperOff {
            VStack(alignment: .leading, spacing: 6) {
                Text(HelperOffPresentation.title).font(PlatinumFontRegistration.font(.application)).foregroundStyle(tokens.color(tokens.textPrimary))
                Text(HelperOffPresentation.subtitle).font(PlatinumFontRegistration.font(.small)).foregroundStyle(tokens.color(tokens.textSecondary))
                PlatinumPushButton(title: HelperOffPresentation.action, action: onSettings)
                    .accessibilityIdentifier("J3.2.fix")
            }
        } else if model.displayedComponents.isEmpty && model.componentsNeedInstall {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.unavailableComponentsSubtitle)
                    .font(PlatinumFontRegistration.font(.application))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                PlatinumPushButton(title: "Install Helper…", action: onInstallHelper)
                    .accessibilityIdentifier("panel.helper.install")
            }
        } else if model.displayedComponents.isEmpty {
            readingRow(tokens, label: "Components", value: model.componentsPowerLabel ?? model.unavailableComponentsValue,
                       detail: model.componentsPowerLabel == nil ? model.unavailableComponentsSubtitle : "Waiting for a component sample.")
        } else {
            ForEach(model.displayedComponents) { component in
                readingRow(tokens, label: component.name, value: PowerFormatter.watts(component.watts, signed: false))
            }
            if let label = model.previousComponentsLabel {
                Text(label).font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle(tokens.color(tokens.textSecondary)).fixedSize(horizontal: false, vertical: true)
            }
            if reading.componentEstimate != nil {
                Text("Apple’s power estimates. Display, SSD and Other are unavailable.")
                    .font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func setupBox(_ tokens: PlatinumTokens) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SetupPromptPresentation.title).font(PlatinumFontRegistration.font(.systemEmphasized))
                    Text(SetupPromptPresentation.subtitle).font(PlatinumFontRegistration.font(.application)).foregroundStyle(tokens.color(tokens.textSecondary))
                }
                Spacer()
                PlatinumPushButton(title: SetupPromptPresentation.action, prominent: true, action: onContinueSetup)
                    .accessibilityIdentifier("J5.2.continue")
            }
            if model.setupSaveFailed {
                Text(SetupPromptPresentation.failure)
                    .font(PlatinumFontRegistration.font(.application))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
            }
        }
        .padding(8)
        .overlay(Rectangle().strokeBorder(tokens.color(tokens.controlBorder), lineWidth: 1))
    }
}

struct BatteryGlyph: View {
    var level: CGFloat
    var charging: Bool
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .leading) {
                BatteryOutline().stroke(lineWidth: 1)
                Rectangle()
                    .frame(width: max(0, (w - 5) * min(1, max(0, level))), height: max(1, h - 6))
                    .offset(x: 2, y: 0)
                if charging {
                    BoltShape().fill().frame(width: w * 0.45, height: h * 0.7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

private struct BatteryOutline: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let body = CGRect(x: rect.minX, y: rect.minY + 1, width: rect.width - 3, height: rect.height - 2)
        path.addRect(body)
        path.addRect(CGRect(x: body.maxX, y: rect.midY - 2, width: 2, height: 4))
        return path
    }
}

private struct CautionMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Pixel bolt or battery plus a VT323 reading for the SwiftUI menu bar host.
struct PlatinumMenuBarLabel: View {
    var text: String?
    var showsSymbol: Bool
    var symbolIsBattery: Bool
    var batteryLevel: CGFloat
    var charging: Bool
    var tint: Color
    var reserveCandidates: [String]
    var percentage: MenuBarPercentageSlot?
    var symbolTint: Color? = nil

    var body: some View {
        HStack(spacing: WattSpacing.xs) {
            if showsSymbol {
                Group {
                    if symbolIsBattery {
                        BatteryGlyph(level: batteryLevel, charging: charging)
                            .frame(width: 16, height: 12)
                    } else {
                        BoltShape().frame(width: 12, height: 12)
                    }
                }
                .foregroundStyle(symbolTint ?? tint)
            }
            if let text {
                ZStack {
                    ForEach(reserveCandidates, id: \.self) { candidate in
                        Text(candidate).hidden().accessibilityHidden(true)
                    }
                    Text(text)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            if let percentage {
                MenuBarPercentageSlotView(slot: percentage)
            }
        }
        .font(PlatinumFontRegistration.font(.mono))
        .foregroundStyle(tint)
    }

    static func tint(for presentation: MenuBarBatteryTint?, tokens: PlatinumTokens) -> Color {
        switch presentation {
        case .lowBattery: return tokens.color(tokens.alertStop)
        case .lowPower: return tokens.color(tokens.alertCaution)
        case .template, nil: return tokens.color(tokens.textPrimary)
        }
    }
}

/// Borderless panel under the status item.
/// An accessory app is not active, so the panel must not hide on deactivate
/// and must sit above normal windows. Status-bar level is clipped to the menu bar.
@MainActor
final class PlatinumStatusPanelWindow: NSPanel {
    var onDismiss: (() -> Void)?
    private weak var anchor: NSView?
    private var monitors: [Any] = []
    private var armed = false
    private var dismissing = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static func frame(anchoredTo anchorOnScreen: NSRect, size: NSSize) -> NSRect {
        NSRect(x: anchorOnScreen.midX - size.width / 2,
               y: anchorOnScreen.minY - size.height,
               width: size.width,
               height: size.height)
    }

    static func orderFront(content: NSViewController, anchoredTo anchor: NSView?) -> PlatinumStatusPanelWindow {
        let panel = PlatinumStatusPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: WattSpacing.panelWidth, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.alphaValue = 1
        panel.contentViewController = content
        content.view.layoutSubtreeIfNeeded()
        StatusPanelMetrics.fit(content.view)
        if panel.frame.width < 2 || panel.frame.height < 2 {
            let fitted = content.view.fittingSize
            let size = NSSize(width: max(WattSpacing.panelWidth, fitted.width),
                              height: max(120, fitted.height))
            panel.setContentSize(size)
        }
        panel.anchor = anchor
        if let anchor {
            panel.place(under: anchor)
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.armDismissal()
        return panel
    }

    func place(under anchor: NSView) {
        guard let window = anchor.window else { return }
        let anchorOnScreen = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let frame = Self.frame(anchoredTo: anchorOnScreen, size: frame.size)
        setFrame(frame, display: true)
    }

    func dismiss() {
        guard !dismissing else { return }
        dismissing = true
        disarm()
        orderOut(nil)
        let notify = onDismiss
        onDismiss = nil
        notify?()
    }

    private func armDismissal() {
        disarm()
        armed = false
        let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.armed else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                self.dismiss()
                return nil
            }
            if event.window === self || self.clickHitsAnchor() { return event }
            self.dismiss()
            return event
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.armed, !self.clickHitsAnchor() else { return }
            self.dismiss()
        }
        monitors = [local, global]
        DispatchQueue.main.async { [weak self] in self?.armed = true }
    }

    private func disarm() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        armed = false
    }

    private func clickHitsAnchor() -> Bool {
        guard let anchor, let window = anchor.window else { return false }
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        return rect.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
    }
}
