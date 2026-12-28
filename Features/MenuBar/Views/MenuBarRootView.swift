import AppKit
import SwiftUI

struct MenuBarRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var powerStore: PowerReadingStore
    @EnvironmentObject private var preferences: PreferencesStore
    @State private var setupPresentationID: UUID?
    @State private var energyImpact: AppEnergyImpact = .measuring
    @State private var energyPanelActive = false
    // Keep the selection when the panel switches between fitted and scrolling layouts.
    @State private var historyWindow = PowerHistoryWindow.hours
    @State private var showingBatteryHealth = false

    private var batteryHistory: BatteryHistoryPanelSection? {
        guard preferences.showBatteryHistoryInPanel,
              MenuBarBatteryAvailability.isPresent(powerStore.currentReading) else { return nil }
        return BatteryHistoryPanelSection(samples: powerStore.history?.samples ?? [],
                                          failure: powerStore.history?.failure,
                                          health: BatteryHealthView(powerStore: powerStore, inPanel: true),
                                          window: $historyWindow, showingHealth: $showingBatteryHealth)
    }

    private var chargerDescription: String? {
        #if DEBUG
        if J64FixtureLaunch.requested {
            "67 W USB-C charger"
        } else if (J111FixtureLaunch.requested || J63FixtureLaunch.requested || J62FixtureLaunch.requested || J61FixtureLaunch.requested || C01FixtureLaunch.requested || J17FixtureLaunch.requested || J18FixtureLaunch.requested) {
            "96 W USB-C charger"
        } else {
            nil
        }
        #else
        // Release copy comes from the system reading. Fixture strings stay in Debug.
        nil
        #endif
    }

    private var includesComponents: Bool {
        #if DEBUG
        if J61FixtureLaunch.requested || J62FixtureLaunch.requested || J63FixtureLaunch.requested
            || J64FixtureLaunch.requested || J65FixtureLaunch.requested { return false }
        if LaunchMode.isHarness(ProcessInfo.processInfo.arguments) { return true }
        #endif
        return router.settingsHelperSetup.hasHelperForComponents
    }

    private var energyEnabled: Bool {
        preferences.appEnergyImpactEnabled && router.settingsHelperSetup.canEnableAppEnergyImpact
    }

    var body: some View {
        if let mode = router.lowPowerMode {
            StatusPanelPowerModeHost(mode: mode, content: panel(for:))
        } else {
            panel(for: nil)
        }
    }

    private func panel(for mode: LowPowerModeModel.Presentation?) -> some View {
        let expectedSetup = preferences.onboarding
        let presentationID = setupPresentationID
        return StatusPanelView(reading: powerStore.statusReading, chargerDescription: chargerDescription,
                        helperSwitchedOff: router.settingsHelperSetup.componentsHeldOff,
                        componentReadingsEnabled: preferences.componentReadings,
                        helperResponding: router.settingsHelperSetup.helperResponding,
                        includesComponents: includesComponents,
                        appEnergyImpact: energyEnabled && !SetupPromptPresentation.canPresent(expectedSetup) ? energyImpact : nil,
                        batteryHistory: batteryHistory,
                        previousComponentEstimate: powerStore.previousComponentEstimateForAppEnergy,
                        componentSampleFailure: powerStore.componentFailure,
                        setupIncomplete: SetupPromptPresentation.canPresent(expectedSetup),
                        setupSaveFailed: preferences.persistenceFailure != nil,
                        insufficientChargerMinimumDuration: preferences.insufficientChargerDuration,
                        helperInstallOffered: router.settingsHelperSetup.canInstallHelper,
                        helperInstallSubtitle: router.settingsHelperSetup.componentsInstallSubtitle,
                        lowPowerMode: mode,
                        componentReadingsUnavailable: unavailableComponents(for: mode),
                        lowPowerModeSetupAction: lowPowerModeSetupAction(for: mode),
                        lowPowerModeSetupBusy: lowPowerModeSetupBusy(for: mode),
                        lowPowerModeSetupFeedback: router.settingsHelperSetup.installResult,
                        onLowPowerModeSetup: { recoverLowPowerMode(mode) }, onLowPowerModeRetry: {
                            Task { await router.lowPowerMode?.retry() }
                        }, helperInstallButtonTitle: router.settingsHelperSetup.helperInstallButtonTitle, onInstallHelper: {
                            Task { await router.settingsHelperSetup.installFromInterface(preferences: preferences) }
                            return
                        },
                        onContinueSetup: {
            router.continuePanelSetup(preferences: preferences, expected: expectedSetup,
                                      presentationID: presentationID)
        }, onRetry: {
            Task { await powerStore.refresh() }
        }, isRetrying: powerStore.isRefreshing) {
            router.showSettings()
        } onQuit: {
            NSApplication.shared.terminate(nil)
        }
        .background(StatusPanelFitHost())
        .wattThemeEnvironment(preferences)
        #if DEBUG
        .background { if J111FixtureLaunch.requested || J32FixtureLaunch.requested || J18FixtureLaunch.requested { J18PanelCaptureView() } }
        #endif
        .onChange(of: router.settingsHelperSetup.helperResponding) { _ in
            router.lowPowerMode?.systemDidChange()
        }
        .onAppear {
            setupPresentationID = router.beginPanelSetupPresentation()
            energyPanelActive = true
            Task { await router.settingsHelperSetup.probeForMenuBar(preferences: preferences) }
        }
        .onDisappear {
            energyPanelActive = false
            energyImpact = .measuring
            router.endPanelSetupPresentation(setupPresentationID)
            setupPresentationID = nil
        }
        .task(id: energyEnabled && energyPanelActive && !SetupPromptPresentation.canPresent(expectedSetup)) {
            guard energyEnabled, energyPanelActive, !SetupPromptPresentation.canPresent(expectedSetup) else { return }
            while !Task.isCancelled && router.statusPanelPresented && energyEnabled {
                energyImpact = .measuring
                let result = await powerStore.sampleAppEnergy()
                guard !Task.isCancelled, router.statusPanelPresented, energyEnabled else { return }
                energyImpact = result
                if result == .helperUpdateRequired || result == .helperUnavailable { return }
                // Refresh only while the panel remains visible; a busy helper does not queue work.
                try? await Task.sleep(for: .seconds(result == .busy ? 2 : 12))
            }
        }
    }

    private func lowPowerModeSetupAction(for mode: LowPowerModeModel.Presentation?) -> String {
        guard mode?.control == .helperUpdateRequired else { return "Set Up Helper…" }
        if router.settingsHelperSetup.canUpdateConnectedHelper { return "Update Helper…" }
        return router.updateUnavailableReason == nil ? "Check for Updates…" : "Open Watt? Releases…"
    }

    private func lowPowerModeSetupBusy(for mode: LowPowerModeModel.Presentation?) -> Bool {
        let setup = router.settingsHelperSetup
        if setup.isInstalling || setup.isLoading { return true }
        return mode?.control == .helperUpdateRequired && !setup.canUpdateConnectedHelper
            && router.updateUnavailableReason == nil && !router.canCheckForUpdates
    }

    private func recoverLowPowerMode(_ mode: LowPowerModeModel.Presentation?) {
        let setup = router.settingsHelperSetup
        if mode?.control == .helperUpdateRequired {
            if setup.canUpdateConnectedHelper {
                Task {
                    await setup.repairHelper(connectedIncompatible: true)
                    router.lowPowerMode?.systemDidChange()
                }
            } else if router.updateUnavailableReason == nil {
                router.checkForUpdatesNow()
            } else {
                NSWorkspace.shared.open(AppLinks.githubReleases)
            }
        } else if setup.canInstallHelper {
            Task { await setup.installFromInterface(preferences: preferences) }
        } else {
            router.showSettings()
        }
    }

    private func unavailableComponents(for mode: LowPowerModeModel.Presentation?) -> String? {
        guard mode?.showsSetup == true, !router.settingsHelperSetup.helperResponding else { return nil }
        if router.settingsHelperSetup.helperServiceAvailable { return "Helper unavailable" }
        return router.settingsHelperSetup.componentsInstallSubtitle
    }
}

private struct StatusPanelPowerModeHost<Content: View>: View {
    @ObservedObject var mode: LowPowerModeModel
    let content: (LowPowerModeModel.Presentation) -> Content

    var body: some View {
        content(mode.presentation)
            .task {
                while !Task.isCancelled {
                    await mode.refresh()?.value
                    try? await Task.sleep(for: .seconds(4))
                }
            }
    }
}

/// The dropdown's content size. Height follows the fitted panel and is clamped
/// to the visible screen only when the rows would not fit.
enum StatusPanelMetrics {
    fileprivate static let measurementHeightLimit: CGFloat = 8_000

    static func contentSize(fitting: CGSize, visibleHeight: CGFloat) -> NSSize {
        let width = max(WattSpacing.panelWidth, fitting.width.rounded(.up))
        let fittedHeight = max(1, fitting.height.rounded(.up))
        guard visibleHeight > 1 else { return NSSize(width: width, height: fittedHeight) }
        let limit = max(1, visibleHeight.rounded(.down))
        return NSSize(width: width, height: min(fittedHeight, limit))
    }

    static func clampsToVisibleScreen(fitting: CGSize, visibleHeight: CGFloat) -> Bool {
        visibleHeight > 1 && fitting.height.rounded(.up) > visibleHeight.rounded(.down) + 0.5
    }

    @MainActor
    static func visibleHeight(for view: NSView) -> CGFloat {
        view.window?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 0
    }

    /// Measure the current SwiftUI tree independently of the popover's
    /// existing frame, giving grouped forms room for their full content.
    @MainActor
    static func fittedContentSize(of controller: NSViewController) -> CGSize? {
        guard let measuring = controller as? StatusPanelContentMeasuring else { return nil }
        let fitted = measuring.statusPanelContentSize()
        guard fitted.width > 1, fitted.height > 1, fitted.height < measurementHeightLimit else { return nil }
        return fitted
    }

    /// Applies the fitted size to the open popover or menu-bar window.
    /// A matching size is left alone so layout does not loop.
    @MainActor
    static func fit(_ view: NSView) {
        guard let host = hostingView(from: view), let window = host.window else { return }
        host.layoutSubtreeIfNeeded()
        let fitted = window.contentViewController.flatMap(fittedContentSize(of:)) ?? host.fittingSize
        guard fitted.width > 1, fitted.height > 1 else { return }
        let visible = visibleHeight(for: host)
        let size = contentSize(fitting: fitted, visibleHeight: visible)
        if let popover = StatusPanelAnchor.popover(from: host) {
            guard abs(popover.contentSize.width - size.width) > 0.5
                    || abs(popover.contentSize.height - size.height) > 0.5 else { return }
            host.window?.contentViewController?.preferredContentSize = size
            popover.contentSize = size
            return
        }
        let current = window.contentRect(forFrameRect: window.frame).size
        guard abs(current.width - size.width) > 0.5 || abs(current.height - size.height) > 0.5 else { return }
        let contentFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        var frame = window.frame
        let growth = contentFrame.height - frame.height
        frame.size = contentFrame.size
        frame.origin.y -= growth
        window.setFrame(frame, display: true, animate: false)
    }

    private static func hostingView(from view: NSView) -> NSView? {
        var current: NSView? = view
        var host: NSView?
        while let next = current {
            let typeName = String(describing: type(of: next))
            if typeName.contains("NSHostingView") || NSStringFromClass(type(of: next)).contains("NSHostingView") {
                host = next
            }
            current = next.superview
        }
        return host
    }
}

/// Remembers the popover that presents the dropdown so a later layout can resize it.
private final class StatusPanelAnchorKey: NSObject, @unchecked Sendable {
    static let shared = StatusPanelAnchorKey()
}

enum StatusPanelAnchor {
    private static var key: UnsafeRawPointer {
        UnsafeRawPointer(Unmanaged.passUnretained(StatusPanelAnchorKey.shared).toOpaque())
    }

    static func register(_ popover: NSPopover) {
        guard let controller = popover.contentViewController else { return }
        objc_setAssociatedObject(controller, key, StatusPanelPopoverBox(popover), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    static func popover(from view: NSView) -> NSPopover? {
        if let controller = view.window?.contentViewController,
           let box = objc_getAssociatedObject(controller, key) as? StatusPanelPopoverBox {
            return box.popover
        }
        var responder: NSResponder? = view
        while let current = responder {
            if let controller = current as? NSViewController,
               let box = objc_getAssociatedObject(controller, key) as? StatusPanelPopoverBox {
                return box.popover
            }
            responder = current.nextResponder
        }
        return nil
    }
}

@MainActor
private protocol StatusPanelContentMeasuring: AnyObject {
    func statusPanelContentSize() -> CGSize
}

@MainActor
extension NSHostingController: StatusPanelContentMeasuring {
    func statusPanelContentSize() -> CGSize {
        sizeThatFits(in: CGSize(width: WattSpacing.panelWidth, height: StatusPanelMetrics.measurementHeightLimit))
    }
}

private final class StatusPanelPopoverBox: NSObject {
    weak var popover: NSPopover?
    init(_ popover: NSPopover) { self.popover = popover }
}

/// Asks the open dropdown to adopt the panel's fitted height after each layout.
private struct StatusPanelFitHost: NSViewRepresentable {
    func makeNSView(context _: Context) -> StatusPanelFitView { StatusPanelFitView() }
    func updateNSView(_ view: StatusPanelFitView, context _: Context) { view.scheduleFit() }
}

private final class StatusPanelFitView: NSView {
    private var scheduled = false

    func scheduleFit() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.scheduled = false
            guard let self else { return }
            StatusPanelMetrics.fit(self)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleFit()
    }

    override func layout() {
        super.layout()
        scheduleFit()
    }
}
