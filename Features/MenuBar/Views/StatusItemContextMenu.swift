import AppKit
import Combine

/// Native secondary-click menu attached to the single SwiftUI status item.
@MainActor
enum StatusItemContextMenu {
    // These are native NSMenu metrics, not custom row geometry. AppKit owns
    // the menu material, typography, separators, hit targets, keyboard
    // navigation and accessibility semantics.
    static let referenceMenuWidth: CGFloat = 230
    static let referenceReadingsMenuWidth: CGFloat = 190
    static let unavailableReadingsMenuWidth: CGFloat = 250

    static func makeMenu(
        router: AppRouter, preferences: PreferencesStore,
        componentsAvailable: @escaping () -> Bool = { false },
        onAbout: @escaping () -> Void = { AboutPanel.show() },
        onQuit: @escaping () -> Void = { NSApplication.shared.terminate(nil) }
    ) -> NSMenu {
        let presentationID = router.beginMenuSetupPresentation()
        let menu = SetupContextMenu { router.endMenuSetupPresentation(presentationID) }
        menu.minimumWidth = referenceMenuWidth
        menu.showsStateColumn = true
        func add(_ title: String, key: String = "", to menu: NSMenu, action: @escaping () -> Void) {
            let item = ActionMenuItem(title: title) {
                defer { router.endMenuSetupPresentation(presentationID) }
                action()
            }
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = key.isEmpty ? [] : .command
            menu.addItem(item)
        }
        if let mode = router.lowPowerMode {
            let toggle = ActionMenuItem(title: "Low Power Mode", isEnabled: {
                mode.presentation.canToggle
            }) {
                router.endMenuSetupPresentation(presentationID)
                Task { await mode.toggle() }
            }
            let setup = ActionMenuItem(title: "Set Up Helper…") {
                mode.showHelperSetup()
                if !router.statusPanelPresented { router.showStatusPanel() }
            }
            let retry = ActionMenuItem(title: "Try Again") {
                router.endMenuSetupPresentation(presentationID)
                Task { await mode.retry() }
            }
            menu.addItem(toggle)
            menu.addItem(setup)
            menu.addItem(retry)
            menu.addItem(.separator())
            menu.lowPowerModeObservation = mode.$presentation.sink { [weak toggle, weak setup, weak retry] state in
                guard let toggle, let setup, let retry else { return }
                switch state.control {
                case .checking: toggle.title = "Checking Low Power Mode…"
                case .unknown: toggle.title = "Status unavailable"
                case .unsupported: toggle.title = "Low Power Mode unsupported"
                case .applying(let enabled): toggle.title = enabled ? "Turning on…" : "Turning off…"
                case .failed: toggle.title = "Low Power Mode change failed"
                case .helperRequired, .helperUpdateRequired, .ready: toggle.title = "Low Power Mode"
                }
                toggle.isEnabled = state.canToggle
                toggle.state = state.active == .low ? .on : .off
                setup.title = state.control == .helperUpdateRequired ? "Update Helper…" : "Set Up Helper…"
                setup.isHidden = !state.control.needsHelper && !state.showsSetup
                if case .failed = state.control {
                    retry.isHidden = state.showsSetup
                } else {
                    retry.isHidden = true
                }
            }
            mode.refresh()
        }
        if !preferences.onboarding.completed {
            let expected = preferences.onboarding
            add("Finish Setup…", to: menu) {
                router.finishSetupFromMenu(preferences: preferences, expected: expected,
                                           presentationID: presentationID)
            }
            menu.addItem(.separator())
        }
        let helperDown = router.settingsHelperSetup.componentsHeldOff
        let componentsOn = preferences.componentReadings || router.settingsHelperSetup.helperResponding
        let effectiveMode: WattDisplayMode = helperDown ? .delta : preferences.displayMode
        let componentsCanBeSelected = !helperDown && componentsOn && componentsAvailable()
        let readings = NSMenu()
        // Unavailable component readings use the wider menu (250pt). Available
        // readings use the compact menu (190pt). AppKit still owns all row
        // metrics and material.
        if componentsCanBeSelected {
            readings.minimumWidth = referenceReadingsMenuWidth
        } else {
            readings.minimumWidth = unavailableReadingsMenuWidth
        }
        readings.showsStateColumn = true
        readings.autoenablesItems = false
        for mode in WattDisplayMode.allCases {
            if mode == .iconOnly { readings.addItem(.separator()) }
            add(mode.title, to: readings) {
                guard mode != .components || (!router.settingsHelperSetup.componentsHeldOff
                    && (preferences.componentReadings || router.settingsHelperSetup.helperResponding)
                    && componentsAvailable()) else { return }
                preferences.displayMode = mode
            }
            readings.items.last?.isEnabled = mode != .components || componentsCanBeSelected
            readings.items.last?.state = effectiveMode == mode ? .on : .off
            readings.items.last?.setAccessibilityLabel(mode.title)
        }
        if router.settingsHelperSetup.componentsHeldOff || !componentsOn || !componentsAvailable() {
            readings.addItem(.separator())
            add("Turn On Helper…", to: readings, action: router.showSettings)
        }
        let parent = NSMenuItem(title: "Show in Menu Bar", action: nil, keyEquivalent: "")
        parent.keyEquivalentModifierMask = []
        parent.submenu = readings
        menu.addItem(parent)
        menu.addItem(.separator())
        add("Open Watt?", to: menu, action: router.showStatusPanel)
        add("Settings…", key: ",", to: menu, action: router.showSettings)
        menu.addItem(.separator())
        add("About Watt?", to: menu, action: onAbout)
        let offerInstall = router.offersReadyInstall
        let check = ActionMenuItem(
            title: offerInstall ? "Install Update…" : "Check for Updates…",
            isEnabled: { router.offersReadyInstall || router.canCheckForUpdates }
        ) {
            if router.offersReadyInstall {
                router.present(.softwareUpdate)
            } else {
                router.checkForUpdatesFromMenu(presentationID: presentationID)
            }
        }
        check.keyEquivalentModifierMask = []
        check.isEnabled = offerInstall || router.canCheckForUpdates
        menu.addItem(check)
        menu.addItem(.separator())
        add("Quit Watt?", key: "q", to: menu, action: onQuit)
        PlatinumMenuChrome.apply(menu)
        PlatinumMenuChrome.apply(readings)
        return menu
    }

    /// Call after synchronous native popup tracking returns, including cancellation.
    /// menuDidClose can precede the selected item's action, so it is not this boundary.
    static func endPresentation(_ menu: NSMenu) {
        (menu as? SetupContextMenu)?.endPresentation()
    }
}

private final class SetupContextMenu: NSMenu {
    let endPresentation: () -> Void
    var lowPowerModeObservation: AnyCancellable?

    init(endPresentation: @escaping () -> Void) {
        self.endPresentation = endPresentation
        super.init(title: "")
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

private final class ActionMenuItem: NSMenuItem, NSMenuItemValidation {
    private let handler: () -> Void
    private let isActionEnabled: () -> Bool

    init(title: String, isEnabled: @escaping () -> Bool = { true }, action: @escaping () -> Void) {
        handler = action
        isActionEnabled = isEnabled
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { isActionEnabled() }
    @objc private func invoke() { guard isActionEnabled() else { return }; handler() }
}
