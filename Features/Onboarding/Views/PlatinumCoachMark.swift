import AppKit
import SwiftUI

/// Pointer-free Platinum callout. Same copy, identifiers, and actions as `CoachMarkView`.
struct PlatinumCoachMarkView: View {
    @ObservedObject var preferences: PreferencesStore
    let router: AppRouter
    let variant: CoachMarkView.Variant
    private let presentationID: UUID?
    @Environment(\.platinumTokens) private var tokens

    static func platinumStyle(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        PlatinumSurface.coachMark.style(tokens: tokens)
    }

    init(preferences: PreferencesStore, router: AppRouter) {
        self.preferences = preferences
        self.router = router
        variant = preferences.onboarding.checkpoint == .welcomeClosed ? .welcomeClosed : .standard
        presentationID = preferences.onboarding.deferredSetupID
    }

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(alignment: .leading, spacing: 8) {
            Text(variant.title)
                .font(PlatinumFontRegistration.font(.systemEmphasized))
                .foregroundStyle(tokens.color(tokens.textPrimary))
                .accessibilityAddTraits(.isHeader)
            Text(variant.message)
                .font(PlatinumFontRegistration.font(.application))
                .foregroundStyle(tokens.color(tokens.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            if preferences.persistenceFailure != nil {
                Text("Couldn’t save. Try again.")
                    .font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
            }
            HStack(spacing: 8) {
                Spacer()
                if variant == .welcomeClosed {
                    PlatinumPushButton(title: "Not Now") {
                        if let presentationID {
                            CoachMarkView.notNow(preferences: preferences, router: router, presentationID: presentationID)
                        }
                    }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("onboarding.deferred.notNow")
                    PlatinumPushButton(title: "Finish Setup", prominent: true) {
                        if let presentationID {
                            CoachMarkView.finishSetup(preferences: preferences, router: router, presentationID: presentationID)
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("onboarding.deferred.finishSetup")
                } else {
                    PlatinumPushButton(title: "Got It", prominent: true) {
                        CoachMarkView.acknowledge(preferences: preferences, router: router)
                    }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Got It")
                }
            }
        }
        .padding(12)
        .frame(width: variant.size.width, height: variant.size.height, alignment: .topLeading)
        .background(tokens.color(tokens.menuBg))
        .overlay(Rectangle().strokeBorder(tokens.color(tokens.windowFrame), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(variant.title)
    }
}

/// Borderless panel under the status item. Closing it does not acknowledge the coach mark.
@MainActor
final class PlatinumCoachMarkPanel: NSPanel {
    var onDismiss: (() -> Void)?
    private var monitor: Any?

    static func present(preferences: PreferencesStore, router: AppRouter, relativeTo button: NSView) -> PlatinumCoachMarkPanel {
        let mark = PlatinumCoachMarkView(preferences: preferences, router: router)
        let size = mark.variant.size
        let content = mark
            .environment(\.wattTheme, .platinum)
            .environment(\.platinumTokens, PlatinumTokens.resolve(
                accent: preferences.platinumAccent,
                colorScheme: button.window?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light,
                increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast))
        let panel = PlatinumCoachMarkPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentViewController = NSHostingController(rootView: content)
        panel.setContentSize(size)
        panel.place(under: button)
        panel.orderFrontRegardless()
        panel.armDismissal()
        return panel
    }

    func place(under button: NSView) {
        guard let buttonWindow = button.window else { return }
        let rect = button.convert(button.bounds, to: nil)
        let screenRect = buttonWindow.convertToScreen(rect)
        var frame = frameRect(forContentRect: NSRect(origin: .zero, size: contentView?.frame.size ?? frame.size))
        frame.origin.x = screenRect.midX - frame.width / 2
        frame.origin.y = screenRect.minY - frame.height
        setFrame(frame, display: true)
    }

    func armDismissal() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                self.dismissWithoutAction()
                return nil
            }
            if event.window === self { return event }
            self.dismissWithoutAction()
            return event
        }
    }

    func dismissWithoutAction() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        orderOut(nil)
        let notify = onDismiss
        onDismiss = nil
        notify?()
    }

}
