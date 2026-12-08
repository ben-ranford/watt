import AppKit
import SwiftUI

struct OnboardingFlowView: View {
    var welcomeVariant: WelcomeView.Variant = .standard
    var closeAction: (() -> Void)? = nil
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if preferences.theme == .platinum {
                PlatinumOnboardingFlow(welcomeVariant: welcomeVariant, closeAction: closeAction)
            } else {
                nativeSteps
            }
        }
        .background(OnboardingWindowSizer())
        .background(OnboardingRestorationBlock())
        .background {
            OnboardingCloseObserver {
                Self.closeWelcome(preferences: preferences, router: router)
            }
        }
        .onExitCommand { close() }
    }

    private var nativeSteps: some View {
        Group {
            // Saving moves the checkpoint on while the strike is still playing.
            // Keep That's it up until the strike closes the window.
            if (preferences.onboarding.checkpoint == .allSet || router.finishSetupStrikePlaying)
                && (router.finishSetupStrikePlaying || !preferences.onboarding.completed) {
                AllSetView()
            } else if OnboardingWindowRouting.route(for: preferences.onboarding) != nil {
                OnboardingRouteAway(close: close)
            } else {
                setupPage
            }
        }
    }

    @ViewBuilder
    private var setupPage: some View {
        if preferences.onboarding.checkpoint == .welcome {
            WelcomeView(variant: welcomeVariant) {
                Self.continueWelcome(preferences: preferences)
            }
        } else if preferences.onboarding.checkpoint == .picker {
            ChooseMenuReadingView()
        } else if preferences.onboarding.checkpoint == .helperOffer {
            OfferComponentReadingsView()
        } else if preferences.onboarding.checkpoint == .approval {
                if router.settingsHelperSetup.helperServiceAvailable {
                    WaitingForApprovalView()
                } else {
                    OfferComponentReadingsView()
                }
        } else if preferences.onboarding.checkpoint == .preview {
                if router.settingsHelperSetup.helperServiceAvailable {
                    ComponentPreviewView()
                } else {
                    OfferComponentReadingsView()
                }
        } else if preferences.onboarding.checkpoint == .allSet {
            AllSetView()
        } else {
            OnboardingRouteAway(close: close)
        }
    }

    static func continueWelcome(preferences: PreferencesStore) {
        let previous = preferences.onboarding
        guard !previous.completed, previous.checkpoint == .welcome else { return }
        var next = previous
        next.checkpoint = .helperOffer
        preferences.transitionOnboarding(from: previous, to: next)
    }

    @discardableResult
    static func closeWelcome(preferences: PreferencesStore, router: AppRouter) -> Bool {
        let previous = preferences.onboarding
        guard !previous.completed, previous.checkpoint == .welcome else { return false }
        var next = previous
        next.checkpoint = .welcomeClosed
        next.deferredSetupID = UUID()
        guard preferences.transitionOnboarding(from: previous, to: next, displayMode: .draw) else { return false }
        router.showCoachMark()
        return true
    }

    private func close() {
        if !preferences.onboarding.completed, preferences.onboarding.checkpoint == .welcome {
            guard Self.closeWelcome(preferences: preferences, router: router) else { return }
        }
        if let closeAction { closeAction() } else { dismiss() }
    }
}

/// Observe only this window's native close. SwiftUI retains ownership of its window delegate.
struct OnboardingCloseObserver: NSViewRepresentable {
    let onClose: () -> Void
    func makeNSView(context: Context) -> OnboardingCloseView {
        let view = OnboardingCloseView()
        view.onClose = onClose
        return view
    }
    func updateNSView(_ view: OnboardingCloseView, context: Context) { view.onClose = onClose }
}

/// Grows or shrinks only the production setup window so each step, including
/// the final Open at login row, fits at the default text size.
struct OnboardingWindowSizer: NSViewRepresentable {
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.schedule() }

    final class Marker: NSView {
        override var intrinsicContentSize: NSSize { .zero }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            schedule()
        }
        func schedule() { DispatchQueue.main.async { [weak self] in self?.apply() } }
        func apply() {
            guard let window, window.identifier?.rawValue == "watt.onboarding",
                  let content = window.contentView else { return }
            content.layoutSubtreeIfNeeded()
            let fitted = content.fittingSize
            guard fitted.width > 1, fitted.height > 1 else { return }
            let size = NSSize(width: max(fitted.width, WattSpacing.onboardingWidth), height: fitted.height + 28)
            let current = window.contentRect(forFrameRect: window.frame).size
            guard abs(current.width - size.width) > 1 || abs(current.height - size.height) > 1 else { return }
            window.setContentSize(size)
        }
    }
}

final class OnboardingCloseView: NSView {
    var onClose: (() -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose),
                name: NSWindow.willCloseNotification, object: window)
        }
    }
    @objc private func windowWillClose(_ notification: Notification) { onClose?() }
}

/// Completed setup and the checkpoints after the setup pages leave this window.
/// A setup page stays. There is no placeholder for the steps that have moved on.
enum OnboardingRoute: Equatable {
    case coachMark
    case livePanel
    case deferredSetup
    case completedSetup
}

@MainActor
enum OnboardingWindowRouting {
    /// Nil while the window should keep showing a setup page.
    static func route(for state: OnboardingState) -> OnboardingRoute? {
        switch state.checkpoint {
        case .welcome, .picker, .helperOffer, .approval, .preview, .allSet:
            return state.completed ? .completedSetup : nil
        case .coachMark:
            return .coachMark
        case .livePanel:
            return .livePanel
        case .welcomeClosed, .runningDefaults:
            return .deferredSetup
        }
    }

    static func perform(_ route: OnboardingRoute, preferences: PreferencesStore, router: AppRouter) {
        switch route {
        case .coachMark:
            router.showCoachMark()
        case .livePanel:
            router.showStatusPanel()
        case .deferredSetup:
            // Launch shows a pending welcome-closed coach mark and leaves
            // running defaults quiet. The panel's Finish setup row continues
            // that step. Reopen is what resumes the pages.
            let state = preferences.onboarding
            if CoachMarkView.canPresent(state) {
                router.showCoachMark()
            } else if state.completed {
                router.showSettings()
            }
        case .completedSetup:
            router.showSettings()
        }
    }
}

/// Closes a setup window that appeared for a step it does not show, then routes.
struct OnboardingRouteAway: View {
    let close: () -> Void
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        OnboardingRouteRepresentable { window in
            guard !router.finishSetupStrikePlaying else { return }
            guard let route = OnboardingWindowRouting.route(for: preferences.onboarding) else { return }
            guard OnboardingRouteMark.claim(window) else { return }
            OnboardingWindowRouting.perform(route, preferences: preferences, router: router)
            close()
            window.isRestorable = false
            window.close()
        }
        .frame(width: 1, height: 1)
        .accessibilityHidden(true)
    }
}

private struct OnboardingRouteRepresentable: NSViewRepresentable {
    let action: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> OnboardingRouteView {
        let view = OnboardingRouteView()
        view.action = action
        return view
    }

    func updateNSView(_ view: OnboardingRouteView, context: Context) {
        view.action = action
    }
}

private final class OnboardingRouteMark: NSObject, @unchecked Sendable {
    static let shared = OnboardingRouteMark()

    static func claim(_ window: NSWindow) -> Bool {
        let key = Unmanaged.passUnretained(shared).toOpaque()
        if objc_getAssociatedObject(window, key) != nil { return false }
        objc_setAssociatedObject(window, key, shared, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return true
    }
}

private final class OnboardingRouteView: NSView {
    var action: (@MainActor (NSWindow) -> Void)?
    private var didRoute = false

    override var intrinsicContentSize: NSSize { .zero }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.isRestorable = false
        guard window != nil, !didRoute else { return }
        didRoute = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { return }
                window.isRestorable = false
                self.action?(window)
            }
        }
    }
}

/// AppKit must not write this window into the restorable state.
private struct OnboardingRestorationBlock: NSViewRepresentable {
    func makeNSView(context: Context) -> OnboardingRestorationView { OnboardingRestorationView() }
    func updateNSView(_ view: OnboardingRestorationView, context: Context) { view.apply() }

    final class OnboardingRestorationView: NSView {
        override var intrinsicContentSize: NSSize { .zero }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        func apply() {
            window?.isRestorable = false
            DispatchQueue.main.async { [weak self] in
                self?.window?.isRestorable = false
            }
        }
    }
}

/// J1.1: system typography, the app icon, and the native default action.
struct WelcomeView: View {
    enum Variant: CaseIterable {
        case standard, desktop
        @MainActor var message: String {
            switch self {
            case .standard: return WelcomeView.message
            case .desktop: return "Watt? sits in your menu bar and shows what your Mac is using."
            }
        }
    }
    var variant: Variant = .standard
    let continueAction: () -> Void
    static let desktopIconAsset = "WattAppIcon"
    static let title = "Welcome to Watt?"
    static let message = "Watt? sits in your menu bar and shows what your Mac is using and what the charger is giving."

    var body: some View {
        VStack(spacing: WattSpacing.lg) {
            welcomeIcon
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(Self.title)
                .font(WattTypography.welcomeTitle)
                .accessibilityAddTraits(.isHeader)
            Text(variant.message)
                .font(WattTypography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Continue", action: continueAction)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .wattControlLabel("Continue")
                    .accessibilityIdentifier("onboarding.welcome.continue")
            }
        }
        .padding(.horizontal, WattSpacing.lg * 2)
        .padding(.vertical, WattSpacing.md * 2)
        .frame(width: WattSpacing.onboardingWidth)
    }

    private var welcomeIcon: Image {
        switch variant {
        case .standard:
            Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSApplication.shared.applicationIconImage)
        case .desktop:
            Image(Self.desktopIconAsset)
        }
    }
}

/// J1.2 uses the same native radio picker as the shared component specimens.
struct ChooseMenuReadingView: View {
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var powerStore: PowerReadingStore
    @EnvironmentObject private var router: AppRouter

    static let title = "Pick one number for the menu bar"
    static let message = "Change it any time. Right-click Watt? or open Settings."

    enum Variant: Equatable {
        case standard, noBattery

        init(reading: PowerReading) {
            self = reading.batteryState == .noBattery && reading.capabilities.battery == .unsupported
                ? .noBattery : .standard
        }

        @MainActor var message: String {
            self == .noBattery ? "No battery here, so it’s Draw or Components." : ChooseMenuReadingView.message
        }
    }

    static func unavailableModes(reading: PowerReading, helperAvailable: Bool = true) -> Set<WattDisplayMode> {
        var modes: Set<WattDisplayMode> = helperAvailable ? [] : [.components]
        guard Variant(reading: reading) == .noBattery else { return modes }
        modes.formUnion([.delta, .charger])
        if reading.capabilities.components != .available { modes.insert(.components) }
        return modes
    }

    static func prepareSelection(preferences: PreferencesStore, reading: PowerReading,
                                 helperAvailable: Bool = true) {
        guard preferences.onboarding.checkpoint == .picker else { return }
        if Variant(reading: reading) == .noBattery,
           preferences.displayMode == .iconOnly || unavailableModes(reading: reading, helperAvailable: helperAvailable)
            .contains(preferences.displayMode) {
            preferences.displayMode = .draw
        } else if !helperAvailable && preferences.displayMode == .components {
            preferences.displayMode = .draw
        }
    }

    static func options(reading: PowerReading, helperAvailable: Bool = true, installOffered: Bool = false) -> [ReadingPicker.Option] {
        let componentDescription = helperAvailable
            ? "Optional CPU and GPU readings."
            : installOffered
            ? "The helper isn’t installed. Go back to install it."
            : "CPU and GPU readings aren’t available in this copy."
        if Variant(reading: reading) == .noBattery {
            return [
                .init(mode: .draw, description: "What your Mac uses right now. " +
                      PowerFormatter.watts(reading.value(for: .draw), signed: false)),
                .init(mode: .components, description: componentDescription),
                .init(mode: .delta, description: "This Mac doesn’t have a battery."),
                .init(mode: .charger, description: "This Mac doesn’t have a battery.")
            ]
        }
        return [
            .init(mode: .delta, description: "How fast the battery fills or drains. " +
                  PowerFormatter.watts(reading.value(for: .delta))),
            .init(mode: .charger, description: "What the charger is giving. " +
                  PowerFormatter.watts(reading.capabilities.charger == .available ? reading.chargerWatts : nil,
                                       signed: false, precision: .whole)),
            .init(mode: .draw, description: "What your Mac uses right now. " +
                  PowerFormatter.watts(reading.value(for: .draw), signed: false)),
            .init(mode: .components, description: componentDescription)
        ]
    }

    static func back(preferences: PreferencesStore, returnToInstall: Bool = false) {
        guard preferences.onboarding.checkpoint == .picker else { return }
        preferences.onboarding.checkpoint = returnToInstall ? .helperOffer : .welcome
    }

    /// The helper step has already run. Continue moves on from the helper's live state.
    static func advance(preferences: PreferencesStore, helperOn: Bool = false, requiresApproval: Bool = false) {
        guard preferences.onboarding.checkpoint == .picker else { return }
        if helperOn {
            preferences.onboarding.checkpoint = .preview
        } else if requiresApproval {
            preferences.onboarding.checkpoint = .approval
        } else {
            preferences.onboarding.checkpoint = .allSet
        }
    }

    var body: some View {
        VStack(spacing: WattSpacing.md) {
            Text(Self.title)
                .font(WattTypography.title)
                .accessibilityAddTraits(.isHeader)
            Text(Variant(reading: powerStore.currentReading).message)
                .font(WattTypography.body)
                .foregroundStyle(.secondary)
            ReadingPicker(selection: $preferences.displayMode,
                          unavailableModes: Self.unavailableModes(reading: powerStore.currentReading,
                                                                  helperAvailable: router.settingsHelperSetup.helperServiceAvailable),
                          options: Self.options(reading: powerStore.currentReading,
                                                helperAvailable: router.settingsHelperSetup.helperServiceAvailable,
                                                installOffered: router.settingsHelperSetup.canInstallHelper))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .accessibilityIdentifier("onboarding.reading.picker")
            HStack {
                Spacer()
                WattActionButton(title: "Back") {
                    Self.back(preferences: preferences,
                              returnToInstall: !router.settingsHelperSetup.helperServiceAvailable
                                  && router.settingsHelperSetup.canInstallHelper)
                }
                    .accessibilityIdentifier("onboarding.reading.back")
                WattActionButton(title: "Continue", style: .prominent) {
                    Self.advance(preferences: preferences,
                                 helperOn: router.settingsHelperSetup.helperOn,
                                 requiresApproval: router.settingsHelperSetup.state == .requiresApproval)
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding.reading.continue")
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 24)
        .padding(.bottom, 24)
        .frame(width: WattSpacing.onboardingWidth)
        .onAppear {
            Self.prepareSelection(preferences: preferences, reading: powerStore.currentReading,
                                  helperAvailable: router.settingsHelperSetup.helperServiceAvailable)
        }
        .onChange(of: powerStore.currentReading) { reading in
            Self.prepareSelection(preferences: preferences, reading: reading,
                                  helperAvailable: router.settingsHelperSetup.helperServiceAvailable)
        }
    }
}

/// J1.3 offers the optional helper. Approval stays with the helper service.
struct OfferComponentReadingsView: View {
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter

    static let title = "CPU and GPU readings"
    static let message = "The helper is optional. It adds CPU and GPU readings."
    static let unavailableTitle = "CPU and GPU readings aren’t available"
    static let installMessage = HelperPurpose.explanation + " Everything else works without it."
    static func unavailableMessage(for reason: HelperUnavailableReason) -> String {
        switch reason {
        case .missingBundle:
            return "This copy of Watt? doesn’t include the helper. Everything else still works."
        case .signingRequired:
            return "This copy of Watt? can’t turn the helper on. Everything else still works."
        case .verificationFailed:
            return "Watt? couldn’t check the helper. Reinstall Watt? and try again."
        case .configurationFailed:
            return "Watt? couldn’t set up the helper. Quit and open it again."
        case .installationRequired:
            return "The helper isn’t installed. Everything else still works."
        }
    }

    enum Action: CaseIterable { case notNow, turnOn }

    static func perform(_ action: Action, preferences: PreferencesStore, helperAvailable: Bool = true) {
        guard preferences.onboarding.checkpoint == .helperOffer
                || (!helperAvailable && (preferences.onboarding.checkpoint == .approval
                    || preferences.onboarding.checkpoint == .preview)) else { return }
        guard action != .turnOn || helperAvailable else { return }
        var state = preferences.onboarding
        switch action {
        case .notNow:
            state.helperOptIn = false
            // Skipping the offer still reaches the reading step. A helper that
            // disappeared during approval or preview keeps the existing exit.
            state.checkpoint = state.checkpoint == .helperOffer ? .picker : .allSet
        case .turnOn:
            // Intent only. Approval/connection must be established by the helper service.
            state.helperOptIn = true
            state.checkpoint = .approval
        }
        preferences.onboarding = state
    }

    private var helperReady: Bool { router.settingsHelperSetup.helperServiceAvailable }
    private var installOffered: Bool { router.settingsHelperSetup.canInstallHelper }

    var body: some View {
        VStack(spacing: WattSpacing.md) {
            VStack(spacing: WattSpacing.md) {
                Image("WattAppIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                Text(helperReady || installOffered ? Self.title : Self.unavailableTitle)
                    .font(WattTypography.title)
                    .accessibilityAddTraits(.isHeader)
                Text(helperReady ? Self.message : installOffered ? Self.installMessage : Self.unavailableMessage(for: router.settingsHelperSetup.unavailableReason))
                    .font(WattTypography.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if installOffered || router.settingsHelperSetup.isInstalling {
                    if router.settingsHelperSetup.isInstalling {
                        HStack(spacing: WattSpacing.sm) {
                            ProgressView().controlSize(.small)
                            Text(HelperPurpose.installing)
                        }
                        .font(WattTypography.body)
                        .accessibilityIdentifier("onboarding.helper.installing")
                    } else if let result = router.settingsHelperSetup.installResult {
                        Text(result)
                            .font(WattTypography.body)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("onboarding.helper.installResult")
                    }
                }
            }
            .padding(.horizontal, 32)
            HStack {
                Spacer()
                Button { Self.perform(.notNow, preferences: preferences,
                                      helperAvailable: router.settingsHelperSetup.helperServiceAvailable) } label: {
                    Text(helperReady || installOffered ? "Not Now" : "Continue")
                }
                    .buttonStyle(.bordered)
                    .wattControlLabel(helperReady || installOffered ? "Not Now" : "Continue")
                    .accessibilityIdentifier("onboarding.helper.notNow")
                if helperReady {
                    Button { Self.perform(.turnOn, preferences: preferences,
                                          helperAvailable: router.settingsHelperSetup.helperServiceAvailable) } label: {
                        Text("Turn On…")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .wattControlLabel("Turn On…")
                    .accessibilityIdentifier("onboarding.helper.turnOn")
                } else if installOffered {
                    Button { Task { await installHelper() } } label: { Text(router.settingsHelperSetup.helperInstallButtonTitle) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(router.settingsHelperSetup.isInstalling)
                        .wattControlLabel(router.settingsHelperSetup.helperInstallButtonTitle)
                        .accessibilityIdentifier("onboarding.helper.install")
                }
            }
            .padding(.horizontal, 32)
        }
        .padding(.vertical, 24)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: WattSpacing.onboardingWidth)
    }

    /// Install succeeded. The reading step comes next, once the helper is actually on or waiting for approval.
    static func finishInstall(preferences: PreferencesStore, helperOn: Bool, requiresApproval: Bool) {
        guard preferences.onboarding.checkpoint == .helperOffer else { return }
        var state = preferences.onboarding
        state.helperOptIn = true
        if helperOn || requiresApproval {
            state.checkpoint = .picker
        }
        preferences.onboarding = state
    }

    private func installHelper() async {
        let failure = await router.settingsHelperSetup.installFromInterface(preferences: preferences)
        guard failure == nil else { return }
        Self.finishInstall(preferences: preferences,
                           helperOn: router.settingsHelperSetup.helperOn,
                           requiresApproval: router.settingsHelperSetup.state == .requiresApproval)
    }
}

/// J1.4 owns only the pending presentation; macOS owns approval and notifications.
struct WaitingForApprovalView: View {
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter

    static let title = "Allow the helper"
    static let message = "Turn on Watt? Helper in Login Items & Extensions."

    static func openSettings(preferences: PreferencesStore, router: AppRouter) {
        guard preferences.onboarding.checkpoint == .approval else { return }
        router.openApprovalSettings()
    }

    static func cancel(preferences: PreferencesStore, router: AppRouter) {
        guard preferences.onboarding.checkpoint == .approval else { return }
        router.cancelOnboardingApproval()
        router.approvalNotGiven(.cancelled, preferences: preferences)
    }

    var body: some View {
        VStack(spacing: WattSpacing.lg) {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(Self.title)
                .accessibilityIdentifier("onboarding.approval.progress")
            Text(Self.title)
                .font(WattTypography.title)
                .accessibilityAddTraits(.isHeader)
            Text(Self.message)
                .font(WattTypography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { Self.cancel(preferences: preferences, router: router) }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .wattControlLabel("Cancel")
                    .accessibilityIdentifier("onboarding.approval.cancel")
                Button("Open System Settings") { Self.openSettings(preferences: preferences, router: router) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .wattControlLabel("Open System Settings")
                    .accessibilityIdentifier("onboarding.approval.openSettings")
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 16)
        .padding(.bottom, 24)
        // The native titlebar supplies the remaining 32 points of the 224-point window.
        .frame(width: WattSpacing.onboardingWidth, height: 192)
        .task {
            // Scene-owned deadline: closing cancels it; timeout is local withdrawal, not OS denial.
            do { try await Task.sleep(nanoseconds: 120_000_000_000) } catch { return }
            guard !Task.isCancelled,
                  router.settingsHelperSetup.approvals.checkpoint.origins[.onboarding]?.interested == true else { return }
            router.approvalNotGiven(.timedOut, preferences: preferences)
        }
        .modifier(HelperNotApprovedPresentation(router: router, preferences: preferences, origin: .onboarding))
    }
}

/// J1.6 completes setup; the next coach-mark story owns its separate presentation.
struct AllSetView: View {
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @State private var strikeAnchor = FinishSetupStrikeAnchor()
    @Environment(\.wattTheme) private var theme

    static let title = "That’s it"
    static let message = "Watt? is in your menu bar. Click it to see more, or right-click to change the number."

    static func finish(preferences: PreferencesStore, router: AppRouter, dismiss: () -> Void) {
        guard complete(preferences: preferences) else { return }
        dismiss()
        router.showCoachMark()
    }

    /// Done from the window: saves first, then plays the lightning strike and
    /// closes the window when the strike says so. Saving can only succeed
    /// once, so the strike plays once.
    static func finish(preferences: PreferencesStore, router: AppRouter, strike: any FinishSetupStrikePlaying,
                       request: FinishSetupStrikeRequest, dismiss: @escaping () -> Void) {
        guard complete(preferences: preferences) else { return }
        router.finishSetupStrikePlaying = true
        strike.play(request) {
            dismiss()
            router.finishSetupStrikePlaying = false
            router.showCoachMark()
        }
    }

    private static func complete(preferences: PreferencesStore) -> Bool {
        guard preferences.onboarding.checkpoint == .allSet, !preferences.onboarding.completed else { return false }
        let previous = preferences.onboarding
        var state = previous
        state.completed = true
        state.checkpoint = .coachMark
        preferences.onboarding = state
        guard preferences.persistenceFailure == nil else {
            preferences.onboarding = previous
            return false
        }
        return true
    }

    var body: some View {
        VStack(spacing: WattSpacing.md) {
            Image("WattAppIcon")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text(Self.title)
                .font(WattTypography.title)
                .accessibilityAddTraits(.isHeader)
            Text(Self.message)
                .font(WattTypography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                Section {
                    if theme == .platinum {
                        PlatinumCheckbox(title: "Open at login", isOn: $preferences.openAtLogin)
                            .wattControlLabel("Open at login")
                            .accessibilityIdentifier("onboarding.allSet.openAtLogin")
                    } else {
                        Toggle("Open at login", isOn: $preferences.openAtLogin)
                            .toggleStyle(.switch)
                            .wattControlLabel("Open at login")
                            .accessibilityIdentifier("onboarding.allSet.openAtLogin")
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            HStack {
                if preferences.persistenceFailure != nil {
                    Text("Couldn’t save your preferences. Try again.")
                        .font(WattTypography.body)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") {
                    Self.finish(preferences: preferences, router: router, strike: FinishSetupStrikeController.shared,
                                request: strikeAnchor.request(router: router)) { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .wattControlLabel("Done")
                .accessibilityIdentifier("onboarding.allSet.done")
                .finishSetupStrikeAnchor(strikeAnchor)
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 24)
        .padding(.bottom, 36)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: WattSpacing.onboardingWidth)
    }
}

/// J1.5 presents service-supplied readings; navigation never establishes helper approval.
struct ComponentPreviewView: View {
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var powerStore: PowerReadingStore

    static let title = "The helper is on"
    static let message = "CPU and GPU show up together."

    static let componentNames = ["CPU", "GPU", "Display"]

    static func value(for name: String, reading: PowerReading) -> String {
        guard reading.capabilities.components == .available,
              reading.freshness == .fresh, reading.source != .unavailable else {
            return PowerFormatter.watts(nil, signed: false)
        }
        return PowerFormatter.watts(reading.components.first { $0.name == name || $0.id == name.lowercased() }?.watts, signed: false)
    }

    static func advance(preferences: PreferencesStore) {
        guard preferences.onboarding.checkpoint == .preview else { return }
        preferences.onboarding.checkpoint = .allSet
    }

    var body: some View {
        VStack(spacing: WattSpacing.md) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 28))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(Self.title)
                .font(WattTypography.title)
                .accessibilityAddTraits(.isHeader)
            Text(Self.message)
                .font(WattTypography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                Section {
                    ForEach(Self.componentNames, id: \.self) { name in
                        LabeledContent(name, value: Self.value(for: name, reading: powerStore.statusReading))
                            .accessibilityIdentifier("onboarding.preview." + name.lowercased())
                    }
                }
            }
            .formStyle(.columns)
            .accessibilityIdentifier("onboarding.preview.readings")
            HStack {
                Spacer()
                Button("Continue") { Self.advance(preferences: preferences) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .wattControlLabel("Continue")
                    .accessibilityIdentifier("onboarding.preview.continue")
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .frame(width: WattSpacing.onboardingWidth)
    }
}

/// J1.7 / J5.1 content only. NSPopover supplies native chrome and arrow geometry.
struct CoachMarkView: View {
    @ObservedObject var preferences: PreferencesStore
    let router: AppRouter
    let variant: Variant
    private let presentationID: UUID?
    static let title = "Watt? is up here"
    static let message = "Click it to see more, or right-click to change the number."

    @MainActor enum Variant {
        case standard, welcomeClosed
        var title: String { self == .standard ? CoachMarkView.title : "Watt? is on, showing System Draw." }
        var message: String {
            self == .standard ? CoachMarkView.message : "Setup can wait. It’s two steps whenever you’re ready."
        }
        var size: NSSize {
            self == .standard
                ? NSSize(width: WattSpacing.coachMarkWidth, height: WattSpacing.coachMarkHeight)
                : NSSize(width: WattSpacing.deferredCoachMarkWidth, height: WattSpacing.deferredCoachMarkHeight)
        }
    }

    init(preferences: PreferencesStore, router: AppRouter) {
        self.preferences = preferences
        self.router = router
        variant = preferences.onboarding.checkpoint == .welcomeClosed ? .welcomeClosed : .standard
        presentationID = preferences.onboarding.deferredSetupID
    }

    static func canPresent(_ state: OnboardingState) -> Bool {
        (state.completed && state.checkpoint == .coachMark)
            || (!state.completed && state.checkpoint == .welcomeClosed && state.deferredSetupID != nil)
    }

    static func notNow(preferences: PreferencesStore, router: AppRouter, presentationID: UUID) {
        respondToDeferredSetup(preferences: preferences, router: router, presentationID: presentationID,
                               finish: false)
    }

    static func finishSetup(preferences: PreferencesStore, router: AppRouter, presentationID: UUID) {
        respondToDeferredSetup(preferences: preferences, router: router, presentationID: presentationID,
                               finish: true)
    }

    private static func respondToDeferredSetup(preferences: PreferencesStore, router: AppRouter,
                                               presentationID: UUID, finish: Bool) {
        let previous = preferences.onboarding
        guard !previous.completed, previous.checkpoint == .welcomeClosed,
              previous.deferredSetupID == presentationID else { return }
        var next = previous
        next.checkpoint = finish ? .helperOffer : .runningDefaults
        next.deferredSetupID = nil
        guard preferences.transitionOnboarding(from: previous, to: next) else { return }
        if finish { router.beginOnboarding() } else { router.showStatusPanel() }
    }

    static func acknowledge(preferences: PreferencesStore, router: AppRouter) {
        guard preferences.onboarding.completed, preferences.onboarding.checkpoint == .coachMark else { return }
        let previous = preferences.onboarding
        preferences.onboarding.checkpoint = .livePanel
        guard preferences.persistenceFailure == nil else {
            preferences.onboarding = previous
            return
        }
        router.showStatusPanel()
    }

    static func makePopover(preferences: PreferencesStore, router: AppRouter) -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        let content = CoachMarkView(preferences: preferences, router: router)
        // J5.1 explicitly requests the light native surface, including on a dark desktop.
        if content.variant == .welcomeClosed { popover.appearance = NSAppearance(named: .aqua) }
        popover.contentViewController = NSHostingController(rootView: content.wattThemeEnvironment(preferences))
        popover.contentSize = content.variant.size
        return popover
    }

    var body: some View {
        VStack(alignment: .leading, spacing: WattSpacing.xs) {
            Text(variant.title).font(WattTypography.headline).accessibilityAddTraits(.isHeader)
            Text(variant.message).font(WattTypography.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if preferences.persistenceFailure != nil {
                Text("Couldn’t save. Try again.").font(WattTypography.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if variant == .welcomeClosed {
                    Button("Not Now") {
                        if let presentationID {
                            Self.notNow(preferences: preferences, router: router, presentationID: presentationID)
                        }
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .wattControlLabel("Not Now")
                    .accessibilityIdentifier("onboarding.deferred.notNow")
                    Button("Finish Setup") {
                        if let presentationID {
                            Self.finishSetup(preferences: preferences, router: router, presentationID: presentationID)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .wattControlLabel("Finish Setup")
                    .accessibilityIdentifier("onboarding.deferred.finishSetup")
                } else {
                    Button("Got It") { Self.acknowledge(preferences: preferences, router: router) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .wattControlLabel("Got It")
                        .accessibilityIdentifier("onboarding.coachMark.gotIt")
                }
            }.padding(.top, WattSpacing.sm)
        }
        .padding(WattSpacing.xl)
        .frame(width: variant.size.width)
        .frame(minHeight: variant.size.height)
    }
}

/// Anchors the coach mark to a status button.
/// A missing button cannot show it, so that step is acknowledged.
/// A button that is not in a window yet is still on its way to the menu bar.
@MainActor
enum CoachMarkPlacement {
    @discardableResult
    static func show(preferences: PreferencesStore, router: AppRouter,
                     button: NSView?, existing: NSPopover?,
                     acknowledgeIfPending: Bool = false) -> NSPopover? {
        if existing?.isShown == true { return existing }
        guard CoachMarkView.canPresent(preferences.onboarding) else { return nil }
        guard let button else {
            acknowledgeUnanchored(preferences: preferences, router: router)
            return nil
        }
        guard buttonIsOnScreen(button) else {
            if acknowledgeIfPending { acknowledgeUnanchored(preferences: preferences, router: router) }
            return nil
        }
        let popover = CoachMarkView.makePopover(preferences: preferences, router: router)
        let anchor = NSRect(x: button.bounds.maxX - 1, y: button.bounds.minY,
                            width: 1, height: button.bounds.height)
        popover.show(relativeTo: anchor, of: button, preferredEdge: .minY)
        // A popover that does not appear yet is retried. Only the last attempt acknowledges it.
        guard popover.isShown else {
            if acknowledgeIfPending { acknowledgeUnanchored(preferences: preferences, router: router) }
            return nil
        }
        return popover
    }

    /// The status item exists before AppKit puts its button on a screen.
    static func buttonIsOnScreen(_ button: NSView) -> Bool {
        guard let window = button.window, window.screen != nil else { return false }
        return button.bounds.width > 1 && button.bounds.height > 1
    }

    private static func acknowledgeUnanchored(preferences: PreferencesStore, router: AppRouter) {
        guard preferences.onboarding.completed, preferences.onboarding.checkpoint == .coachMark else { return }
        CoachMarkView.acknowledge(preferences: preferences, router: router)
    }
}

/// Shows the coach mark once the status button is in a window.
/// Launch creates the item before AppKit has given that button a window.
@MainActor
final class CoachMarkShowAttempt {
    private var pending: DispatchWorkItem?
    private var resume: (() -> Void)?
    private let limit = 30
    private let interval: TimeInterval = 0.1

    func cancel() {
        pending?.cancel()
        pending = nil
        resume = nil
    }

    func start(preferences: PreferencesStore, router: AppRouter,
               button: @escaping () -> NSView?,
               existing: @escaping () -> NSPopover?,
               assign: @escaping (NSPopover?) -> Void,
               platinum: ((PlatinumCoachMarkPanel?) -> Void)? = nil) {
        cancel()
        if preferences.theme == .platinum {
            stepPlatinum(remaining: limit, preferences: preferences, router: router,
                         button: button, assign: assign, retain: platinum ?? { _ in })
            return
        }
        step(remaining: limit, preferences: preferences, router: router,
             button: button, existing: existing, assign: assign)
    }

    private func stepPlatinum(remaining: Int, preferences: PreferencesStore, router: AppRouter,
                              button: @escaping () -> NSView?,
                              assign: @escaping (NSPopover?) -> Void,
                              retain: @escaping (PlatinumCoachMarkPanel?) -> Void) {
        guard CoachMarkView.canPresent(preferences.onboarding) else { return }
        let current = button()
        guard let current else {
            _ = CoachMarkPlacement.show(preferences: preferences, router: router, button: nil, existing: nil)
            assign(nil)
            retain(nil)
            return
        }
        guard CoachMarkPlacement.buttonIsOnScreen(current) else {
            if remaining == 0 {
                _ = CoachMarkPlacement.show(preferences: preferences, router: router,
                                            button: current, existing: nil, acknowledgeIfPending: true)
                assign(nil)
                retain(nil)
                return
            }
            schedulePlatinum(remaining: remaining, preferences: preferences, router: router,
                             button: button, assign: assign, retain: retain)
            return
        }
        let panel = PlatinumCoachMarkPanel.present(preferences: preferences, router: router, relativeTo: current)
        guard panel.isVisible else {
            panel.dismissWithoutAction()
            if remaining > 0 {
                schedulePlatinum(remaining: remaining, preferences: preferences, router: router,
                                 button: button, assign: assign, retain: retain)
                return
            }
            _ = CoachMarkPlacement.show(preferences: preferences, router: router,
                                        button: current, existing: nil, acknowledgeIfPending: true)
            assign(nil)
            retain(nil)
            return
        }
        resume = nil
        assign(nil)
        retain(panel)
    }

    private func schedulePlatinum(remaining: Int, preferences: PreferencesStore, router: AppRouter,
                                  button: @escaping () -> NSView?,
                                  assign: @escaping (NSPopover?) -> Void,
                                  retain: @escaping (PlatinumCoachMarkPanel?) -> Void) {
        resume = { [weak self] in
            self?.stepPlatinum(remaining: remaining - 1, preferences: preferences, router: router,
                               button: button, assign: assign, retain: retain)
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.resume?() }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
    }

    private func step(remaining: Int, preferences: PreferencesStore, router: AppRouter,
                      button: @escaping () -> NSView?,
                      existing: @escaping () -> NSPopover?,
                      assign: @escaping (NSPopover?) -> Void) {
        guard CoachMarkView.canPresent(preferences.onboarding) else { return }
        let current = button()
        let waiting = current != nil && !CoachMarkPlacement.buttonIsOnScreen(current!)
        if waiting, remaining > 0 {
            schedule(remaining: remaining, preferences: preferences, router: router,
                     button: button, existing: existing, assign: assign)
            return
        }
        let popover = CoachMarkPlacement.show(preferences: preferences, router: router,
                                              button: current, existing: existing(),
                                              acknowledgeIfPending: remaining == 0)
        if popover == nil, remaining > 0, current != nil,
           CoachMarkView.canPresent(preferences.onboarding) {
            schedule(remaining: remaining, preferences: preferences, router: router,
                     button: button, existing: existing, assign: assign)
            return
        }
        resume = nil
        assign(popover)
    }

    private func schedule(remaining: Int, preferences: PreferencesStore, router: AppRouter,
                          button: @escaping () -> NSView?,
                          existing: @escaping () -> NSPopover?,
                          assign: @escaping (NSPopover?) -> Void) {
        resume = { [weak self] in
            self?.step(remaining: remaining - 1, preferences: preferences, router: router,
                       button: button, existing: existing, assign: assign)
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.resume?() }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
    }
}
