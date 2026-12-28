import AppKit
import Combine
import SwiftUI
import UserNotifications
#if SWIFT_PACKAGE
import WattHelperShared
#endif

/// Production menu bar item. The normal launch does not also build MenuBarExtra:
/// that scene creates a second status item and, when it is not inserted, persists
/// the automatic Item-0 entry as hidden. This type uses the native status button
/// and NSPopover; no custom menu-bar chrome or pixel drawing is introduced.
@MainActor
final class WattFallbackStatusItem: NSObject, NSPopoverDelegate, NSWindowDelegate {
    private let router: AppRouter
    private let powerStore: PowerReadingStore
    private let preferences: PreferencesStore
    private let openedAtLogin: Bool
    private let owner = StatusItemOwner<NSStatusItem>()
    private var item: NSStatusItem? { owner.item }
    private var panel: NSPopover?
    private var statusPanelWindow: NSPanel?
    private var platinumPanel: PlatinumStatusPanelWindow?
    private var platinumCoachMark: PlatinumCoachMarkPanel?
    private var coachMark: NSPopover?
    private let coachMarkAttempt = CoachMarkShowAttempt()
    private var fallbackWindow: NSWindow?
    private var fallbackWindowDestination: AppDestination?
    private var allowsDeferredWindowRestore = true
    private var contextMenuMonitor: Any?
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var powerStateObserver: NSObjectProtocol?
    private var observedPowerSource: PowerModeSource?
    private var observations = Set<AnyCancellable>()
    private var samplingTask: Task<Void, Never>?
    private var buttonUpdateScheduled = false
    /// Widest text width shown since the display mode, precision, unit, or font changed.
    private var textHighWater: CGFloat = 0
    private var widthIdentity: MenuBarStatusWidthIdentity?

    init(router: AppRouter, powerStore: PowerReadingStore, preferences: PreferencesStore,
         openedAtLogin: Bool = false) {
        self.router = router
        self.powerStore = powerStore
        self.preferences = preferences
        self.openedAtLogin = openedAtLogin
        super.init()
    }

    func install() {
        guard WattIntentSession.role != .satellite else {
            WattIntentLog.notice("status item skipped for the intent satellite pid=\(getpid())")
            return
        }
        guard item == nil else { return }
        // Clear stale automatic visibility before the status item exists.
        // AppKit assigns Item-0 at creation and would restore a hidden entry
        // before the stable name is applied. A hide stored for that stable
        // name is left in place.
        // Window scenes can also promote an LSUIElement process to the regular
        // activation policy during launch. Restore the accessory policy before
        // creating the item so AppKit gives it a real menu-bar slot instead of
        // a zero-height NSStatusBarWindow.
        let decision = StatusItemVisibilityDecision.make(from: .standard())
        NSApp.setActivationPolicy(.accessory)
        // Publish the named item before giving it a visible width. Menu bar
        // managers can otherwise discover its temporary automatic identity.
        let statusItem = NSStatusBar.system.statusItem(withLength: 0)
        owner.claim(statusItem, decision: decision)
        if let button = item?.button {
            button.setAccessibilityIdentifier(StatusItemAutosave.name)
            button.target = self
            button.action = #selector(handleStatusClick)
            button.sendAction(on: [.leftMouseUp])
            button.font = MenuBarStatusFont.menuBar()
            updateButton()
        }

        // MenuBarExtra is not built on a production launch, so this item owns
        // sampling. Leaving the sampler only on the SwiftUI label would keep
        // the visible widget on the placeholder reading.
        // Install the policy first so the component loop does not arm a timer
        // before it knows the panel is hidden.
        powerStore.setComponentSamplingPolicy { [weak self] in
            guard let self else { return false }
            self.powerStore.retainComponentRowsWhileHelperAnswers(self.router.settingsHelperSetup.helperResponding)
            return self.componentSamplingNeeded
        }
        startSampling()

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.powerStore.observesSystemWake else { return }
                self.powerStore.handleWake()
                self.powerStore.carbonSession?.handleWake()
                self.router.lowPowerMode?.systemDidChange()
                await self.powerStore.refresh()
            }
        }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.powerStore.carbonSession?.resetReading()
                self?.powerStore.carbonSession?.flush()
            }
        }
        powerStateObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleButtonUpdate()
                self?.router.lowPowerMode?.systemDidChange()
            }
        }

        contextMenuMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard let self, let button = self.item?.button,
                  event.window === button.window,
                  button.frame.contains(event.locationInWindow),
                  event.type == .rightMouseDown || event.modifierFlags.contains(.control) else { return event }
            let menu = StatusItemContextMenu.makeMenu(router: self.router,
                preferences: self.preferences,
                componentsAvailable: {
                    !self.router.settingsHelperSetup.componentsHeldOff
                        && !self.powerStore.availableComponentIDs.isEmpty
                })
            button.highlight(true)
            defer {
                StatusItemContextMenu.endPresentation(menu)
                button.highlight(false)
            }
            NSMenu.popUpContextMenu(menu, with: event, for: button)
            return nil
        }

        router.present = { [weak self] destination in
            if destination != .coachMark { self?.closeCoachMark() }
            switch destination {
            case .statusPanel: _ = self?.showPanel()
            case .coachMark: self?.presentCoachMark()
            case .settings:
                guard let self else { return }
                // The AppKit fallback is used when MenuBarExtra has not
                // materialised. In that mode macOS can report
                // `showSettingsWindow:` as handled without creating the
                // SwiftUI Settings scene, leaving the panel apparently dead.
                // Present the same native SettingsRootView directly instead.
                self.closePanel()
                self.showFallbackWindow(destination: .settings, title: SettingsRootView.title,
                                        size: NSSize(width: WattSpacing.settingsWidth,
                                                     height: WattSpacing.settingsContentHeight),
                                        content: SettingsRootView()
                                            .environmentObject(self.router)
                                            .environmentObject(self.powerStore)
                                            .environmentObject(self.preferences)
                                            .environment(\.carbonSession, self.powerStore.carbonSession)
                                            .environment(\.nativeCarbonCloseManaged, true)
                                            .wattThemeEnvironment(self.preferences, documentTitle: SettingsRootView.title))
            case .onboarding:
                guard let self else { return }
                self.showFallbackWindow(destination: .onboarding, title: "Watt? Setup", fitContent: true, suppressRestoration: true,
                                        content: OnboardingFlowView()
                    .environmentObject(self.router)
                    .environmentObject(self.powerStore)
                    .environmentObject(self.preferences)
                    .environment(\.carbonSession, self.powerStore.carbonSession)
                    .environment(\.nativeCarbonCloseManaged, true)
                    .wattThemeEnvironment(self.preferences, documentTitle: ""))
            case .softwareUpdate:
                guard let self else { return }
                let window = SoftwareUpdateWindowMetrics.makeWindow(
                    content: UpdateRootView(softwareUpdate: true).environmentObject(self.router))
                self.presentFallbackWindow(window, destination: .softwareUpdate)
            case .update:
                guard let self else { return }
                self.showFallbackWindow(destination: .update, title: "Watt? Update", content: UpdateRootView()
                    .environmentObject(self.router)
                    .environmentObject(self.powerStore)
                    .environmentObject(self.preferences))
            case .whatsNew:
                guard let self else { return }
                if self.router.whatsNewCarbonOffer { self.closePanel() }
                self.showFallbackWindow(destination: .whatsNew, title: "What’s New", fitContent: true, content: WhatsNewScene()
                    .environmentObject(self.router)
                    .environmentObject(self.preferences)
                    .environment(\.carbonSession, self.powerStore.carbonSession)
                    .environment(\.nativeCarbonCloseManaged, true)
                    .wattThemeEnvironment(self.preferences, documentTitle: "What’s New"))
            }
        }
        WattIntentSession.statusPanelPresenter = { [weak self] in self?.showPanel() ?? false }
        WattIntentSession.notePresenterReady()

        powerStore.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleButtonUpdate() }
            .store(in: &observations)
        powerStore.carbonSession?.$isLowerCarbonWindow
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleButtonUpdate() }
            .store(in: &observations)
        powerStore.$currentReading
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if let mode = self.router.lowPowerMode {
                    let source = PowerModeSource.current()
                    if source != self.observedPowerSource {
                        self.observedPowerSource = source
                        mode.systemDidChange()
                    }
                }
                Task { await PowerNotificationDelivery.deliver(store: self.powerStore, router: self.router) }
            }
            .store(in: &observations)
        preferences.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleButtonUpdate() }
            .store(in: &observations)

        // The fallback status item owns sampling on the production host. Its
        // Task is outside SwiftUI's task(id:) lifecycle, so restart it when the
        // native Settings picker changes instead of waiting for the old sleep
        // interval to expire.
        preferences.$updateInterval
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in self?.startSampling() }
            }
            .store(in: &observations)
        preferences.$displayMode
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in self?.powerStore.refreshComponentSamplingNeed() }
            }
            .store(in: &observations)
        preferences.$theme
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    self?.closePanel()
                }
            }
            .store(in: &observations)
        preferences.$componentReadings
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in self?.powerStore.refreshComponentSamplingNeed() }
            }
            .store(in: &observations)
        // Helper install, enable, and IPC answers publish here. The sampling
        // policy and the status item both read that live state, not the value
        // from launch. objectWillChange arrives before the new value, so the
        // refresh waits until this turn finishes.
        router.settingsHelperSetup.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    self?.powerStore.refreshComponentSamplingNeed()
                    self?.scheduleButtonUpdate()
                }
            }
            .store(in: &observations)

        // The normal launch does not mount the SwiftUI status-item bridge, so
        // route persisted setup here after installing its presentation handler.
        router.startAutomaticUpdates(preferences: preferences)
        router.launch(preferences: preferences, openedAtLogin: openedAtLogin)
        if !openedAtLogin { router.applyPendingUpdateInterface() }
    }

    func uninstall(preservingStatusItem: Bool = false) {
        samplingTask?.cancel()
        samplingTask = nil
        powerStore.carbonSession?.flush()
        observations.removeAll()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        sleepObserver = nil
        if let powerStateObserver { NotificationCenter.default.removeObserver(powerStateObserver) }
        powerStateObserver = nil
        if let contextMenuMonitor { NSEvent.removeMonitor(contextMenuMonitor) }
        contextMenuMonitor = nil
        closePanel()
        WattIntentSession.statusPanelPresenter = nil
        closeCoachMark()
        closeFallbackWindowWithoutRestore()
        // An update handoff is a process exit. Let AppKit retire the item
        // with its process instead of explicitly deleting its registration.
        if !preservingStatusItem {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            owner.release()
        }
    }

    private func presentCoachMark() {
        closePanel()
        coachMarkAttempt.start(preferences: preferences, router: router,
                               button: { [weak self] in self?.item?.button },
                               existing: { [weak self] in self?.coachMark },
                               assign: { [weak self] popover in self?.coachMark = popover },
                               platinum: { [weak self] panel in
            self?.platinumCoachMark?.dismissWithoutAction()
            panel?.onDismiss = { [weak self] in self?.platinumCoachMark = nil }
            self?.platinumCoachMark = panel
        })
    }

    private func closeCoachMark() {
        coachMarkAttempt.cancel()
        coachMark?.close()
        coachMark = nil
        platinumCoachMark?.dismissWithoutAction()
        platinumCoachMark = nil
    }

    @objc private func handleStatusClick() {
        if CoachMarkView.canPresent(preferences.onboarding) {
            presentCoachMark()
        } else if router.presentPendingCarbonOffer() {
            // The existing configuration window may be behind other apps.
            // Bring it forward without recreating its transient consent state.
            fallbackWindow?.deminiaturize(nil)
            fallbackWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            router.cancelDeferredCarbonRestore()
            togglePanel()
        }
    }

    private func togglePanel() {
        closeCoachMark()
        if panel?.isShown == true || statusPanelWindow?.isVisible == true || platinumPanel?.isVisible == true {
            closePanel()
            return
        }
        guard let button = item?.button else { return }
        if preferences.theme == .platinum {
            _ = showPlatinumPanel(anchoredTo: button)
            return
        }
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        _ = showPopover(anchoredTo: button)
    }

    /// Programmatic requests can arrive while the status item has no real
    /// menu-bar slot. A native panel remains usable when AppKit declines the
    /// popover. Repeated requests bring the current panel forward.
    func showPanel() -> Bool {
        closeCoachMark()
        let button = onScreenStatusButton()
        if preferences.theme == .platinum {
            if panel != nil || statusPanelWindow != nil { closePanel() }
            return showPlatinumPanel(anchoredTo: button)
        }
        if platinumPanel != nil { closePanel() }
        if let panel, panel.isShown, let window = panel.contentViewController?.view.window,
           isOnScreen(window) { return true }
        if let window = statusPanelWindow, window.isVisible {
            if !isOnScreen(window) { window.center() }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            return isOnScreen(window)
        }
        if let button, showPopover(anchoredTo: button, requireOnScreen: true) { return true }
        panel?.close()
        panel?.contentViewController = nil
        panel = nil
        return showPanelWindow()
    }

    private func onScreenStatusButton() -> NSStatusBarButton? {
        guard let button = item?.button, let window = button.window else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return !frame.isEmpty && NSScreen.screens.contains(where: { $0.frame.contains(frame) }) ? button : nil
    }

    private func makePanelContent() -> NSViewController {
        NSHostingController(rootView:
            MenuBarRootView()
                .environmentObject(router)
                .environmentObject(powerStore)
                .environmentObject(preferences)
                .environment(\.carbonSession, powerStore.carbonSession))
    }

    private func showPopover(anchoredTo button: NSStatusBarButton, requireOnScreen: Bool = false) -> Bool {
        let popover = panel ?? NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let host = makePanelContent()
        popover.contentViewController = host
        StatusPanelAnchor.register(popover)
        panel = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let onScreen = host.view.window.map(isOnScreen) ?? false
        guard popover.isShown, !requireOnScreen || onScreen else {
            popover.close()
            popover.contentViewController = nil
            panel = nil
            return false
        }
        host.view.layoutSubtreeIfNeeded()
        StatusPanelMetrics.fit(host.view)
        router.statusPanelPresented = true
        powerStore.refreshComponentSamplingNeed()
        WattIntentLog.notice("status panel shown=true surface=popover pid=\(getpid())")
        return true
    }

    private func showPanelWindow() -> Bool {
        guard let screen = NSScreen.main else { return false }
        let host = makePanelContent()
        let size = StatusPanelMetrics.contentSize(fitting: host.view.fittingSize,
                                                  visibleHeight: screen.visibleFrame.height - 48)
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Watt? Status Panel"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.contentViewController = host
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        guard isOnScreen(window) else {
            window.close()
            WattIntentLog.notice("status panel shown=false surface=window pid=\(getpid())")
            return false
        }
        statusPanelWindow = window
        router.statusPanelPresented = true
        powerStore.refreshComponentSamplingNeed()
        WattIntentLog.notice("status panel shown=true surface=window pid=\(getpid())")
        return true
    }

    private func isOnScreen(_ window: NSWindow) -> Bool {
        window.isVisible && NSScreen.screens.contains { $0.visibleFrame.intersects(window.frame) }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === statusPanelWindow {
            statusPanelWindow = nil
            router.statusPanelPresented = false
            powerStore.refreshComponentSamplingNeed()
            return
        }
        // NSHostingView may remain alive after its window closes. Own the
        // window lifecycle directly, and never cancel another window's setup.
        guard window === fallbackWindow, let destination = fallbackWindowDestination else { return }
        let restore = allowsDeferredWindowRestore
        fallbackWindow = nil
        fallbackWindowDestination = nil
        window.delegate = nil
        switch destination {
        case .settings, .onboarding, .whatsNew:
            powerStore.carbonSession?.cancelDetection()
        default:
            break
        }
        if destination == .whatsNew {
            router.carbonOfferWindowDidClose(restoreDeferredInterface: restore)
        }
    }

    /// The popover is reused, but its SwiftUI tree is not. Leaving the hosting
    /// controller in place invalidates the hidden panel on every menu-bar sample.
    func popoverDidClose(_ _: Notification) {
        if panel?.contentViewController != nil {
            panel?.contentViewController = nil
        }
        router.statusPanelPresented = false
        powerStore.refreshComponentSamplingNeed()
    }

    /// Component watts are visible in the open panel, and in the status item
    /// when that display mode is selected. Either one keeps the helper sampler.
    /// Sampling stays off while Components is held off. Once the helper answers,
    /// it starts again so the dropdown can leave "off" without a relaunch.
    static func componentSamplingNeeded(componentReadings: Bool, helperResponding: Bool = false,
                                        helperHeldOff: Bool, panelPresented: Bool,
                                        showsComponentsInMenuBar: Bool) -> Bool {
        guard (componentReadings || helperResponding), !helperHeldOff else { return false }
        if panelPresented { return true }
        return showsComponentsInMenuBar
    }

    private var componentSamplingNeeded: Bool {
        Self.componentSamplingNeeded(
            componentReadings: preferences.componentReadings,
            helperResponding: router.settingsHelperSetup.helperResponding,
            helperHeldOff: router.settingsHelperSetup.componentsHeldOff,
            panelPresented: router.statusPanelPresented,
            showsComponentsInMenuBar: preferences.displayMode == .components)
    }

    private func updateButton() {
        // Visibility is applied once, when the item is created. Setting it
        // again on each sample would undo Allow in the Menu Bar.
        if let pair = powerStore.freshComponentEstimate {
            router.settingsHelperSetup.confirmRecoveredComponents(PowerReading.unavailable.presenting(pair))
        }
        guard let button = item?.button else { return }
        let font = preferences.theme == .platinum ? PlatinumFontRegistration.nsFont(.mono) : MenuBarStatusFont.menuBar()
        button.font = font
        let label = MenuBarStatusLabel(reading: powerStore.statusReading,
                                       preferences: preferences,
                                       helperSwitchedOff: router.settingsHelperSetup.componentsHeldOff,
                                       helperResponding: router.settingsHelperSetup.helperResponding,
                                       lowerCarbonWindow: powerStore.carbonSession?.isLowerCarbonWindow == true)
        if preferences.theme == .platinum {
            button.image = platinumStatusImage(label)
        } else if let image = label.batteryStatusBarImage() {
            button.image = image
        } else {
            button.image = label.statusSymbolImage()
        }
        let showsTitle = label.text != nil || label.percentagePlainTitle != nil
        button.imagePosition = if label.showsSymbol {
            if showsTitle {
                .imageLeading
            } else {
                .imageOnly
            }
        } else {
            .noImage
        }
        button.title = label.text ?? ""
        if let percentTitle = label.percentagePlainTitle {
            button.title = percentTitle
        }
        // Shorter readings sit in the middle of the reserved width.
        (button.cell as? NSButtonCell)?.alignment = .center
        button.toolTip = label.accessibilityAnnouncement
        MenuBarStatusAccessibility.apply(to: button, label: label)
        button.sizeToFit()

        // The watt reading keeps its two-digit reserve. A percent shown on its
        // own has no watt text, so it reserves nothing for watts and leaves the
        // watt high-water alone for when the reading comes back.
        var wattSlack: CGFloat = 0
        if label.showsWattText {
            let identity = label.statusWidthIdentity(font: font)
            let references = label.statusWidthReferences
            let title = label.text ?? ""
            let metrics = MenuBarFontMetrics.measuring(font, covering: [title] + references)
            let resolved = MenuBarStatusWidth.resolve(.init(
                displayed: title,
                references: references,
                metrics: metrics,
                highWater: textHighWater,
                keepHighWater: widthIdentity == identity
            ))
            textHighWater = resolved.highWater
            widthIdentity = identity
            wattSlack = resolved.textWidth - resolved.displayedTextWidth
        }
        // The percent keeps its own slot, wide enough for "100%". This slack is
        // separate from the watt-reading reserve, so 9%, 87% and 100% stay the same width.
        let percentSlack = label.percentageSlotSlack(font: font)
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        item?.length = MenuBarStatusWidth.itemLength(
            intrinsicWidth: button.intrinsicContentSize.width,
            textSlack: wattSlack + percentSlack,
            scale: scale
        )
    }

    private func startSampling() {
        samplingTask?.cancel()
        let powerStore = self.powerStore
        let preferences = self.preferences
        samplingTask = Task { [powerStore, preferences] in
            await powerStore.runSampling(interval: { preferences.updateIntervalSeconds })
        }
    }

    /// `ObservableObject.objectWillChange` is emitted before an `@Published`
    /// value is assigned. Defer and coalesce the AppKit update so the native
    /// status item reads the completed snapshot rather than the previous one.
    private func scheduleButtonUpdate() {
        guard !buttonUpdateScheduled else { return }
        buttonUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.buttonUpdateScheduled = false
            self.updateButton()
        }
    }

    private func closePanel() {
        panel?.performClose(nil)
        panel = nil
        statusPanelWindow?.close()
        statusPanelWindow = nil
        platinumPanel?.dismiss()
        platinumPanel = nil
        router.statusPanelPresented = false
        powerStore.refreshComponentSamplingNeed()
    }

    private func showPlatinumPanel(anchoredTo button: NSStatusBarButton?) -> Bool {
        if let platinumPanel {
            if isOnScreen(platinumPanel) {
                platinumPanel.orderFrontRegardless()
                platinumPanel.makeKey()
                return isOnScreen(platinumPanel)
            }
            platinumPanel.dismiss()
        }
        guard NSScreen.main != nil else { return false }
        let panel = PlatinumStatusPanelWindow.orderFront(content: makePanelContent(), anchoredTo: button)
        guard isOnScreen(panel) else {
            panel.dismiss()
            return false
        }
        panel.onDismiss = { [weak self] in
            guard let self else { return }
            self.platinumPanel = nil
            if self.panel == nil {
                self.router.statusPanelPresented = false
                self.powerStore.refreshComponentSamplingNeed()
            }
        }
        platinumPanel = panel
        router.statusPanelPresented = true
        powerStore.refreshComponentSamplingNeed()
        WattIntentLog.notice("status panel shown=true surface=platinum pid=\(getpid())")
        return true
    }

    private func platinumStatusImage(_ label: MenuBarStatusLabel) -> NSImage {
        if let battery = label.batteryStatusBarImage() { return battery }
        let lowerCarbon = label.showsLowerCarbonBolt
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 7, y: 12))
            path.line(to: NSPoint(x: 2, y: 5))
            path.line(to: NSPoint(x: 5.5, y: 5))
            path.line(to: NSPoint(x: 4, y: 0))
            path.line(to: NSPoint(x: 10, y: 7))
            path.line(to: NSPoint(x: 6.5, y: 7))
            path.line(to: NSPoint(x: 8, y: 12))
            path.close()
            (lowerCarbon ? NSColor.systemGreen : NSColor.labelColor).setFill()
            path.fill()
            return true
        }
        image.isTemplate = !lowerCarbon
        return image
    }

    private func showFallbackWindow<Content: View>(destination: AppDestination, title: String,
                                                   size: NSSize = NSSize(width: 420, height: 560),
                                                   fitContent: Bool = false,
                                                   suppressRestoration: Bool = false,
                                                   content: Content) {
        let host = NSHostingView(rootView: content)
        let resolved: NSSize
        if fitContent {
            let fitted = host.fittingSize
            let height = fitted.height > 1 ? fitted.height + 28 : 460
            resolved = NSSize(width: max(fitted.width, WattSpacing.onboardingWidth), height: height)
        } else {
            resolved = size
        }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: resolved),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = title
        if fitContent { window.identifier = NSUserInterfaceItemIdentifier("watt.onboarding") }
        if suppressRestoration { window.isRestorable = false }
        window.isReleasedWhenClosed = false
        window.contentView = host
        presentFallbackWindow(window, destination: destination)
    }

    private func presentFallbackWindow(_ window: NSWindow, destination: AppDestination) {
        closeFallbackWindowWithoutRestore()
        fallbackWindow = window
        fallbackWindowDestination = destination
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeFallbackWindowWithoutRestore() {
        allowsDeferredWindowRestore = false
        fallbackWindow?.close()
        allowsDeferredWindowRestore = true
    }
}
