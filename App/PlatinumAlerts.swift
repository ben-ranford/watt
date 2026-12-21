import AppKit
import SwiftUI

/// Platinum alert (section 6.17). Returns the same modal responses as `NSAlert`.
@MainActor
enum PlatinumModal {
    struct ButtonSpec {
        var title: String
        var prominent: Bool
        var destructive = false
        var response: NSApplication.ModalResponse
    }

    @discardableResult
    static func run(message: String, detail: String, buttons: [ButtonSpec], caution: Bool = true) -> NSApplication.ModalResponse {
        let box = ResponseBox()
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 180),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.level = .modalPanel
        window.hasShadow = false
        window.backgroundColor = .clear
        window.isOpaque = false
        let root = PlatinumAlertCard(message: message, detail: detail, buttons: buttons, caution: caution) { response in
            box.value = response
            NSApp.stopModal(withCode: response)
        }
        .environment(\.wattTheme, .platinum)
        .environment(\.platinumTokens, PlatinumTokens.resolve(
            accent: WattThemeCenter.accent,
            colorScheme: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light,
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast))
        let host = NSHostingView(rootView: root)
        host.frame.size = host.fittingSize
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.center()
        NSApp.runModal(for: window)
        window.orderOut(nil)
        return box.value
    }

    private final class ResponseBox {
        var value: NSApplication.ModalResponse = .alertSecondButtonReturn
    }
}

struct PlatinumAlertCard: View {
    var message: String
    var detail: String
    var buttons: [PlatinumModal.ButtonSpec]
    var caution: Bool
    var onChoose: (NSApplication.ModalResponse) -> Void
    @Environment(\.platinumTokens) private var tokens

    static func platinumStyle(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        PlatinumSurface.dialog.style(tokens: tokens)
    }

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                CautionTriangleShape()
                    .fill(tokens.color(caution ? tokens.alertCaution : tokens.controlAccent))
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(message)
                        .font(PlatinumFontRegistration.font(.systemEmphasized))
                        .foregroundStyle(tokens.color(tokens.textPrimary))
                    Text(detail)
                        .font(PlatinumFontRegistration.font(.application))
                        .foregroundStyle(tokens.color(tokens.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in
                    PlatinumPushButton(title: button.title, prominent: button.prominent, destructive: button.destructive) {
                        onChoose(button.response)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(tokens.color(tokens.windowBg))
        .overlay(Rectangle().strokeBorder(tokens.color(tokens.windowFrame), lineWidth: 1))
        .overlay(Rectangle().strokeBorder(tokens.color(tokens.controlBorder), lineWidth: 2).padding(3))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message)
    }
}

struct CautionTriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

@MainActor
enum PlatinumDeniedAlert {
    static func present(router: AppRouter, preferences: PreferencesStore) {
        let response = PlatinumModal.run(
            message: HelperNotApprovedAlert.title,
            detail: HelperNotApprovedAlert.message,
            buttons: [
                .init(title: HelperNotApprovedAlert.primary, prominent: true, response: .alertFirstButtonReturn),
                .init(title: HelperNotApprovedAlert.secondary, prominent: false, response: .alertSecondButtonReturn)
            ])
        if response == .alertFirstButtonReturn {
            router.openSettingsAfterApprovalFailure(preferences: preferences)
        } else {
            router.skipUnapprovedHelper(preferences: preferences)
        }
        router.helperNotApprovedPresented = false
    }
}

@MainActor
enum PlatinumAboutWindow {
    static func show() {
        if let existing = NSApp.windows.first(where: { $0.identifier?.rawValue == "watt.platinum-about" }) {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("watt.platinum-about")
        window.title = "About Watt?"
        window.isReleasedWhenClosed = false
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let root = PlatinumAboutView(version: "\(version) (\(build))", onWhatsNew: { AboutPanel.presentWhatsNew() }, onSponsor: {
            NSWorkspace.shared.open(AppLinks.githubSponsors)
        })
        window.contentView = NSHostingView(rootView: root.environment(\.wattTheme, .platinum).environment(\.platinumTokens, liveTokens()))
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    private static func liveTokens() -> PlatinumTokens {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return PlatinumTokens.resolve(
            accent: WattThemeCenter.accent,
            colorScheme: dark ? .dark : .light,
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }
}

struct PlatinumAboutView: View {
    var version: String
    var onWhatsNew: () -> Void
    var onSponsor: () -> Void
    @Environment(\.platinumTokens) private var tokens

    static func platinumStyle(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        PlatinumSurface.about.style(tokens: tokens)
    }

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(spacing: 8) {
            PlatinumIcon(side: 32)
            Text("Watt?")
                .font(PlatinumFontRegistration.font(.systemEmphasized))
                .foregroundStyle(tokens.color(tokens.textPrimary))
            Text(version)
                .font(PlatinumFontRegistration.font(.application))
                .foregroundStyle(tokens.color(tokens.textSecondary))
            Button(AboutPanel.whatsNewTitle, action: onWhatsNew)
                .buttonStyle(.plain)
                .font(PlatinumFontRegistration.font(.application))
                .underline()
                .foregroundStyle(tokens.color(tokens.textPrimary))
            Button(AboutPanel.sponsorTitle, action: onSponsor)
                .buttonStyle(.plain)
                .font(PlatinumFontRegistration.font(.application))
                .underline()
                .foregroundStyle(tokens.color(tokens.textPrimary))
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tokens.color(tokens.windowBg))
    }
}

struct PlatinumWhatsNewView: View {
    var version: String
    var notes: String?
    var strikeAnchor: FinishSetupStrikeAnchor
    var needsConfiguration = false
    var onClose: () -> Void
    @Environment(\.platinumTokens) private var tokens

    static func platinumStyle(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        PlatinumSurface.whatsNew.style(tokens: tokens)
    }

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(alignment: .leading, spacing: 12) {
            PlatinumStepHeader(title: WhatsNewView.headline(version: version), message: WhatsNewView.summary(version: version))
            Text(UpdateAvailableContent.changesHeading)
                .font(PlatinumFontRegistration.font(.applicationEmphasized))
                .foregroundStyle(tokens.color(tokens.textSecondary))
                .accessibilityLabel(UpdateAvailableContent.changesHeading)
            ReleaseNotesBlock(notes: notes)
                .accessibilityIdentifier("whatsNew.notes")
            if needsConfiguration {
                Text("Carbon-aware use").font(PlatinumFontRegistration.font(.applicationEmphasized))
                Text("A new optional feature is ready to configure.").foregroundStyle(tokens.color(tokens.textSecondary))
            }
            HStack {
                Spacer()
                PlatinumPushButton(title: needsConfiguration ? "Next" : WhatsNewView.closeTitle, prominent: true, action: onClose)
                    .accessibilityIdentifier("whatsNew.done")
                    .finishSetupStrikeAnchor(strikeAnchor)
            }
        }
        .padding(16)
        .frame(width: 520)
        .frame(minHeight: 280)
        .background(tokens.color(tokens.windowBg))
    }
}
