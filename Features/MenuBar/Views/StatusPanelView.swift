import Foundation
import SwiftUI

enum StatusPanelState: Equatable {
    case noReading
    case standard
    case optimisedChargingHold(percentage: Int)
    case fullOnAdapter
    case insufficientCharger
}

/// Presentation only: unavailable capabilities never turn into fabricated zero readings.
struct StatusPanelModel {
    let reading: PowerReading
    var chargerDescription: String? = nil
    var helperSwitchedOff = false
    var componentReadingsEnabled = true
    /// The helper is installed or enabled and answering in this process.
    /// Components leaves "off" as soon as this is true, without a relaunch.
    var helperResponding = false
    var includesComponents = true
    var setupIncomplete = false
    var setupSaveFailed = false
    /// Matches the notification's configured deficit. The default is the historical five minutes.
    var insufficientChargerMinimumDuration: TimeInterval = PowerReading.defaultInsufficientChargerDuration
    var hasReading: Bool {
        reading.hasCurrentSample
    }
    var state: StatusPanelState {
        guard hasReading else { return .noReading }
        // A battery/source status without measured watts is not a power reading.
        // Keep independently valid charger/system telemetry visible while the
        // battery state is temporarily unknown. On battery, measured system
        // draw keeps the rows live when the battery rate itself is missing.
        let hasIndependentTelemetry = [.chargerInput, .systemDraw].contains(reading.mode) &&
            (reading.value(for: .charger) != nil || reading.value(for: .draw) != nil)
        let hasOnBatterySystemDraw = reading.mode == .onBattery && reading.watts == nil
            && reading.value(for: .draw) != nil
        guard reading.value(for: isDesktop ? .draw : .delta) != nil ||
                hasIndependentTelemetry ||
                hasOnBatterySystemDraw ||
                (reading.mode == .perComponent && !components.isEmpty) else { return .noReading }
        if reading.hasInsufficientCharger(minimumDuration: insufficientChargerMinimumDuration) { return .insufficientCharger }
        guard hasReading, reading.freshness == .fresh,
              reading.capabilities.battery == .available,
              reading.capabilities.charger == .available,
              reading.capabilities.systemDraw == .available,
              reading.watts == 0, reading.chargerWatts != nil, reading.systemWatts != nil,
              let percentage = reading.batteryPercentage,
              (try? reading.validate()) != nil else { return .standard }
        if reading.batteryState == .full, percentage == 100 {
            return .fullOnAdapter
        }
        if reading.batteryState == .chargingHold,
           reading.chargingHoldReason == .optimisedBatteryCharging {
            return .optimisedChargingHold(percentage: percentage)
        }
        return .standard
    }
    var hasOptimisedChargingHold: Bool {
        if case .optimisedChargingHold = state { return true }
        return false
    }
    var hasInsufficientCharger: Bool { state == .insufficientCharger }
    var hasFullOnAdapter: Bool { state == .fullOnAdapter }
    var hasNoReading: Bool { state == .noReading }
    func available(_ capability: Capability) -> Bool { hasReading && capability == .available }
    var battery: String { PowerFormatter.watts(available(reading.capabilities.battery) ? reading.watts : nil).replacingOccurrences(of: "-", with: "−") }
    var charger: String {
        if hasReading && reading.batteryState == .discharging && reading.capabilities.charger == .disconnected {
            return "Unplugged"
        }
        return PowerFormatter.watts(available(reading.capabilities.charger) ? reading.chargerWatts : nil, signed: false)
    }
    var system: String { PowerFormatter.watts(available(reading.capabilities.systemDraw) ? reading.systemWatts : nil, signed: false) }
    /// An earlier loss stays on screen only until the helper answers again.
    private var helperBlocksComponents: Bool { helperSwitchedOff && !helperResponding }
    /// Installed, approved, and answering wins over a saved off preference.
    /// Otherwise Remove Helper, or a helper that has stopped answering, leaves Components off.
    private var readingsOn: Bool { componentReadingsEnabled || helperResponding }
    var componentReadingsUnavailable: String?
    var previousComponentEstimate: ComponentEstimatePair? = nil
    var componentSampleFailure: ServiceFailure? = nil
    var components: [PowerComponent] { componentReadingsUnavailable == nil && !helperBlocksComponents && readingsOn && reading.freshness == .fresh && available(reading.capabilities.components) ? reading.components : [] }
    var previousComponents: [PowerComponent] {
        guard components.isEmpty, helperResponding, !helperBlocksComponents,
              readingsOn, componentReadingsUnavailable == nil, !componentsNeedInstall,
              !componentSampleFailed else { return [] }
        return previousComponentEstimate?.components ?? []
    }
    var displayedComponents: [PowerComponent] { components.isEmpty ? previousComponents : components }
    var previousComponentsLabel: String? {
        previousComponents.isEmpty ? nil : "Last component sample. Refreshing after app energy sampling."
    }
    var componentsOff: Bool { helperBlocksComponents || !readingsOn }
    var showsHelperOff: Bool { showsComponents && helperBlocksComponents && componentReadingsUnavailable == nil }
    /// Absent when Components is off. The helper-off status row is the one exception.
    var showsComponentSection: Bool {
        guard showsComponents else { return false }
        if helperBlocksComponents || componentReadingsUnavailable != nil { return true }
        return readingsOn
    }
    private var componentSampleFailed: Bool {
        componentSampleFailure != nil && componentSampleFailure != .busy
    }
    /// The helper has not delivered a sample yet, or another capture is busy.
    var componentsPowerLabel: String? {
        guard showsComponents, helperResponding, !componentsOff, displayedComponents.isEmpty,
              !componentsNeedInstall, componentReadingsUnavailable == nil, !componentSampleFailed else { return nil }
        return "Measuring…"
    }
    var isDesktop: Bool { reading.batteryState == .noBattery && reading.capabilities.battery == .unsupported }
    /// A full battery has no charging delta, so the useful default headline is
    /// the measured draw from the adapter. Keep the battery delta available in
    /// the Battery row and leave explicit menu-bar display modes untouched.
    var headlineValue: String {
        if hasNoReading { return NoReadingPresentation.value }
        if isDesktop || hasFullOnAdapter { return system }
        return battery
    }
    var headlineNumber: Double? {
        if hasNoReading { return nil }
        if isDesktop || hasFullOnAdapter { return systemNumber }
        return batteryNumber
    }
    var chargerNumber: Double? {
        if hasReading && reading.batteryState == .discharging && reading.capabilities.charger == .disconnected {
            return nil
        }
        return finite(available(reading.capabilities.charger) ? reading.chargerWatts : nil)
    }
    var systemNumber: Double? { finite(available(reading.capabilities.systemDraw) ? reading.systemWatts : nil) }
    var batteryNumber: Double? { finite(available(reading.capabilities.battery) ? reading.watts : nil) }
    var structure: StatusPanelStructure {
        StatusPanelStructure(
            state: state,
            showsComponents: showsComponents,
            componentIDs: displayedComponents.map(\.id),
            helperSwitchedOff: helperSwitchedOff,
            helperResponding: helperResponding,
            componentsOff: componentsOff,
            componentsNeedInstall: componentsNeedInstall,
            setupIncomplete: setupIncomplete,
            setupSaveFailed: setupSaveFailed,
            hasSubtitle: subtitle?.isEmpty == false)
    }
    private func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }
    var summaryLabel: String {
        if hasNoReading {
            NoReadingPresentation.title
        } else if isDesktop {
            "System draw status"
        } else {
            "Battery status"
        }
    }
    var showsComponents: Bool { includesComponents && !setupIncomplete && !hasNoReading && !hasOptimisedChargingHold && !hasFullOnAdapter && !hasInsufficientCharger }
    /// Compact states contain only the three-row power table. Let the native
    /// Form report its content height instead of constraining it to a fixed
    /// frame, which made the Form's scroll container compete with the rows
    /// for vertical space.
    /// The component list uses the same content height. A fixed frame made the
    /// grouped Form scroll instead of growing the dropdown.
    var showsUnavailableComponents: Bool {
        showsComponents && displayedComponents.isEmpty && !componentsOff
    }
    var componentsNeedInstall: Bool = false
    /// What the helper install state actually is, so an unfinished or other-copy
    /// install is not reported as "not installed".
    var componentsInstallSubtitle: String = HelperInstallPresence.notInstalled.componentsSubtitle
    var unavailableComponentsValue: String { componentsNeedInstall ? "Install" : "—" }
    var unavailableComponentsSubtitle: String { componentsNeedInstall ? componentsInstallSubtitle : "Unavailable" }
    var usesIntrinsicPowerTableHeight: Bool {
        if setupIncomplete { return false }
        // Readings on, readings off, and the helper-off status all hug the rows
        // that are actually on screen. A fixed height is what made the list scroll.
        if showsComponents { return true }
        return !isDesktop && (hasNoReading || !showsComponents)
    }
    var panelHeight: CGFloat? {
        if setupIncomplete { return setupSaveFailed ? WattSpacing.setupPanelErrorHeight : WattSpacing.setupPanelHeight }
        // Let the native retry Form size its content without clipping controls.
        if hasNoReading { return nil }
        if usesIntrinsicPowerTableHeight { return nil }
        if hasInsufficientCharger { return WattSpacing.insufficientChargerPanelHeight }
        if hasOptimisedChargingHold { return WattSpacing.chargingHoldPanelHeight }
        if hasFullOnAdapter || !includesComponents { return WattSpacing.compactPanelHeight }
        return if isDesktop {
            WattSpacing.desktopPanelHeight
        } else if componentsOff {
            WattSpacing.panelComponentsOffHeight
        } else {
            WattSpacing.panelHeight
        }
    }
    var subtitle: String? {
        if hasNoReading { return NoReadingPresentation.subtitle }
        if hasInsufficientCharger { return reading.insufficientChargerMessage(minimumDuration: insufficientChargerMinimumDuration) }
        if hasFullOnAdapter { return "100% · running straight off the charger" }
        if hasOptimisedChargingHold {
            return "Because Optimised Battery Charging is on. Charging resumes before you usually unplug."
        }
        if isDesktop { return reading.detail ?? "No battery, so it’s all draw" }
        guard available(reading.capabilities.battery) else { return nil }
        if reading.batteryState == .discharging && reading.watts == nil { return nil }
        return [reading.batteryPercentage.map { "\($0)%" }, reading.detail].compactMap { $0 }.joined(separator: " · ")
    }
    var chargerSubtitle: String? {
        guard hasReading || hasVerifiedChargerIdentity, reading.capabilities.charger != .disconnected else { return nil }
        // Fixture launches pass a description. A system reading carries its own.
        if let chargerDescription {
            return available(reading.capabilities.charger) ? chargerDescription : nil
        }
        let connector = chargerConnector?.rawValue
        if let connector, chargerSerial != nil, let watts = reading.adapterSerialRatedWatts {
            return "\(watts) W Apple · \(connector)"
        }
        if let connector, reading.adapterName == "\(connector) charger" {
            return reading.adapterSubtitle
        }
        // These generic names are aliases for adapter descriptions such as
        // "pd charger". Only the observed Mac port may identify the connection.
        let adapter: String?
        switch reading.adapterName {
        case "USB-C charger", "MagSafe charger":
            adapter = PowerSourceCopy.chargerSubtitle(ratedWatts: reading.adapterRatedWatts, name: nil)
        default:
            adapter = reading.adapterSubtitle
        }
        let parts = [adapter, connector].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    private var hasVerifiedChargerIdentity: Bool {
        (reading.chargerConnector != nil || reading.adapterSerial != nil)
            && reading.capabilities.charger != .disconnected && reading.hasCurrentObservation
    }
    var chargerConnector: ChargerConnector? {
        hasVerifiedChargerIdentity ? reading.chargerConnector : nil
    }
    var chargerSerial: String? {
        hasVerifiedChargerIdentity ? reading.adapterSerial : nil
    }
    var showsPowerRows: Bool { !isDesktop && (!hasNoReading || hasVerifiedChargerIdentity) }
    var chargerAccessibilityRow: StatusPanelAccessibilityRow {
        StatusPanelAccessibilityRow(label: "Charger input", value: charger, subtitle: chargerSubtitle, serial: chargerSerial)
    }
    var title: String {
        if hasNoReading { return NoReadingPresentation.title }
        if hasInsufficientCharger { return InsufficientChargerPresentation.title }
        if hasFullOnAdapter { return "Full" }
        if case .optimisedChargingHold(let percentage) = state { return "Holding at \(percentage)%" }
        if isDesktop { return "Drawing" }
        switch reading.batteryState {
        case .charging: return "Charging"
        case .discharging: return "On battery"
        case .full: return "Fully Charged"
        case .chargingHold: return "Charging Paused"
        case .noBattery: return "No Battery"
        case .unknown:
            if reading.watts == 0, reading.capabilities.battery == .available { return "Not charging" }
            return "Power"
        }
    }
    var accessibilitySummary: String {
        if hasNoReading {
            return [NoReadingPresentation.title, NoReadingPresentation.subtitle,
                    reading.freshness == .stale ? "Stale reading" : nil]
                .compactMap { $0 }.joined(separator: ", ")
        }
        return [title, headlineValue, subtitle, reading.freshness == .stale ? "Stale reading" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// VoiceOver reads the panel summary as one phrase. Keep the visible
    /// presentation summary above for existing callers and tests.
    var voiceOverSummary: String {
        if hasNoReading {
            return accessibilitySummary
        }
        let destination: String
        switch reading.batteryState {
        case .charging: destination = "Into battery"
        case .discharging: destination = "From battery"
        default: return accessibilitySummary
        }
        let detail = (subtitle?.isEmpty == false ? subtitle! : "No additional detail")
            .replacingOccurrences(of: "full in about ", with: "full in ")
        return [title, headlineValue, destination + " · " + detail]
            .joined(separator: ", ")
    }

    var accessibilityRows: [StatusPanelAccessibilityRow] {
        var rows: [StatusPanelAccessibilityRow] = []
        if showsPowerRows {
            rows.append(chargerAccessibilityRow)
            if !hasNoReading {
                rows += [
                    StatusPanelAccessibilityRow(label: "System draw", value: system),
                    StatusPanelAccessibilityRow(label: "Battery", value: battery)
                ]
            }
        }
        if showsComponentSection {
            if let componentReadingsUnavailable {
                rows.append(StatusPanelAccessibilityRow(label: "Unavailable", value: "—",
                                                        subtitle: componentReadingsUnavailable))
            } else if !displayedComponents.isEmpty {
                rows += displayedComponents.map { StatusPanelAccessibilityRow(label: $0.name, value: PowerFormatter.watts($0.watts, signed: false), subtitle: previousComponentsLabel) }
            } else if showsHelperOff {
                rows.append(StatusPanelAccessibilityRow(label: "Components", value: "Off", subtitle: HelperOffPresentation.subtitle))
            } else if let componentsPowerLabel {
                rows.append(StatusPanelAccessibilityRow(label: "Components", value: componentsPowerLabel,
                    subtitle: "Waiting for a component sample."))
            } else {
                rows.append(StatusPanelAccessibilityRow(label: "Components",
                    value: componentsNeedInstall ? unavailableComponentsSubtitle : unavailableComponentsValue,
                    subtitle: componentsNeedInstall ? nil : unavailableComponentsSubtitle))
            }
        }
        return rows
    }
}

/// Identity of rows and sections. Watt values are deliberately absent so a
/// sample can roll its digits without settling the whole panel again.
struct StatusPanelStructure: Equatable {
    var state: StatusPanelState
    var showsComponents: Bool
    var componentIDs: [String]
    var helperSwitchedOff: Bool
    var helperResponding: Bool
    var componentsOff: Bool
    var componentsNeedInstall: Bool
    var setupIncomplete: Bool
    var setupSaveFailed: Bool
    var hasSubtitle: Bool
}

struct StatusPanelAccessibilityRow: Equatable {
    let label: String
    let value: String
    let subtitle: String?
    let serial: String?

    init(label: String, value: String, subtitle: String? = nil, serial: String? = nil) {
        self.label = label
        self.value = value
        self.subtitle = subtitle
        self.serial = serial
    }

    var serialLine: String? { serial.map { "Serial \($0)" } }

    var spokenValue: String {
        [value == "—" ? "Unavailable" : value, subtitle, serialLine]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

struct StatusPanelLowPowerModePresentation {
    struct Recovery {
        let title: String
        let message: String
        let action: String
        var feedback: String? = nil
        var working = false
        let perform: () -> Void

        var buttonTitle: String { working ? "Working…" : action }
    }

    static let onLabel = "Low Power Mode on"
    var isOn = false
    var recovery: Recovery? = nil

    func accessibilitySummary(_ base: String) -> String {
        isOn ? base + ", " + Self.onLabel : base
    }
}

struct BatteryHistoryPanelSection: View {
    let samples: [PowerHistorySample]
    let failure: ServiceFailure?
    let health: BatteryHealthView?
    @Binding var window: PowerHistoryWindow
    @Binding var showingHealth: Bool
    @Environment(\.wattTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: WattSpacing.sm) {
            if showingHealth, let health {
                health
            } else {
                PowerHistoryControls(samples: samples, failure: failure, window: $window,
                                     accessibilityPrefix: "panel.history")
            }
            if health != nil {
                Group {
                    if theme == .platinum {
                        PlatinumSegmentedControl(selection: $showingHealth, options: [false, true]) {
                            $0 ? BatteryHistoryPicker.healthTitle : BatteryHistoryPicker.chargeTitle
                        }
                        .accessibilityLabel("Battery history")
                    } else {
                        BatteryHistoryPicker(showingHealth: $showingHealth)
                    }
                }
                .accessibilityIdentifier("panel.history.metric")
            } else {
                Text("Battery History")
                    .wattThemedFont(.subheadline, role: .applicationEmphasized)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("panel.history")
    }
}

/// SwiftUI's segmented picker hugs its labels and keeps the system accent.
private struct BatteryHistoryPicker: NSViewRepresentable {
    @Binding var showingHealth: Bool
    static let chargeTitle = "Charge History"
    static let healthTitle = "Battery Health"

    func makeCoordinator() -> Coordinator { Coordinator(showingHealth: $showingHealth) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let picker = NSSegmentedControl(labels: [Self.chargeTitle, Self.healthTitle], trackingMode: .selectOne,
                                        target: context.coordinator, action: #selector(Coordinator.selectPage(_:)))
        picker.segmentDistribution = .fillEqually
        picker.selectedSegmentBezelColor = .systemGray
        picker.setContentHuggingPriority(.defaultLow, for: .horizontal)
        picker.setAccessibilityLabel("Battery history")
        return picker
    }

    func updateNSView(_ picker: NSSegmentedControl, context: Context) {
        context.coordinator.showingHealth = $showingHealth
        picker.selectedSegment = showingHealth ? 1 : 0
    }

    @MainActor
    final class Coordinator: NSObject {
        var showingHealth: Binding<Bool>

        init(showingHealth: Binding<Bool>) { self.showingHealth = showingHealth }

        @objc func selectPage(_ sender: NSSegmentedControl) {
            showingHealth.wrappedValue = sender.selectedSegment == 1
        }
    }
}

struct StatusPanelView: View {
    let reading: PowerReading
    var chargerDescription: String? = nil
    var helperSwitchedOff = false
    var componentReadingsEnabled = true
    var helperResponding = false
    var includesComponents = true
    var appEnergyImpact: AppEnergyImpact? = nil
    var batteryHistory: BatteryHistoryPanelSection? = nil
    var previousComponentEstimate: ComponentEstimatePair? = nil
    var componentSampleFailure: ServiceFailure? = nil
    var setupIncomplete = false
    var setupSaveFailed = false
    var insufficientChargerMinimumDuration: TimeInterval = PowerReading.defaultInsufficientChargerDuration
    var helperInstallOffered = false
    var helperInstallSubtitle = HelperInstallPresence.notInstalled.componentsSubtitle
    var lowPowerMode: LowPowerModeModel.Presentation?
    var componentReadingsUnavailable: String?
    var lowPowerModeSetupAction = "Set Up Helper…"
    var lowPowerModeSetupBusy = false
    var lowPowerModeSetupFeedback: String?
    var onLowPowerModeSetup: () -> Void = OptionalCallback.ignore
    var onLowPowerModeRetry: () -> Void = OptionalCallback.ignore
    var helperInstallButtonTitle = "Install Helper…"
    var onInstallHelper: () -> Void = OptionalCallback.ignore
    var onContinueSetup: () -> Void = OptionalCallback.ignore
    var onRetry: () -> Void = OptionalCallback.ignore
    var isRetrying = false
    let onSettings: () -> Void
    let onQuit: () -> Void
    @Environment(\.wattMotionSuppressed) private var motionSuppressed
    @Environment(\.wattTheme) private var theme
    @Environment(\.carbonSession) private var carbonSession
    @State private var surfaceVisible = false
    private var motionEnabled: Bool { surfaceVisible && !motionSuppressed }
    private var accessibilityPrefix: String {
        if setupIncomplete {
            "J5.2"
        } else if model.hasNoReading {
            "J8.1"
        } else if model.hasInsufficientCharger {
            "J6.4"
        } else if model.hasFullOnAdapter {
            "J6.3"
        } else if model.hasOptimisedChargingHold {
            "J6.2"
        } else if !includesComponents {
            if reading.batteryState == .discharging {
                "J6.5"
            } else {
                "J6.1"
            }
        } else if model.isDesktop {
            "J4.3"
        } else if reading.batteryState == .discharging {
            "C02"
        } else {
            "C01"
        }
    }
    private var model: StatusPanelModel { StatusPanelModel(reading: reading, chargerDescription: chargerDescription, helperSwitchedOff: helperSwitchedOff, componentReadingsEnabled: componentReadingsEnabled, helperResponding: helperResponding, includesComponents: includesComponents, setupIncomplete: setupIncomplete, setupSaveFailed: setupSaveFailed, insufficientChargerMinimumDuration: insufficientChargerMinimumDuration, componentReadingsUnavailable: componentReadingsUnavailable, previousComponentEstimate: previousComponentEstimate, componentSampleFailure: componentSampleFailure, componentsNeedInstall: helperInstallOffered, componentsInstallSubtitle: helperInstallSubtitle) }

    private var modeOn: Bool { lowPowerMode?.active == .low }
    var lowPowerPresentation: StatusPanelLowPowerModePresentation {
        StatusPanelLowPowerModePresentation(isOn: modeOn, recovery: recovery)
    }
    var panelAccessibilitySummary: String {
        lowPowerPresentation.accessibilitySummary(model.voiceOverSummary)
    }
    private var recovery: StatusPanelLowPowerModePresentation.Recovery? {
        guard let lowPowerMode else { return nil }
        if lowPowerMode.showsSetup {
            let enabled = lowPowerMode.requestedEnabled ?? !modeOn
            let message = lowPowerMode.control == .helperUpdateRequired
                ? "Update Watt’s helper to change Low Power Mode."
                : "Set up Watt’s helper to change Low Power Mode."
            return .init(title: enabled ? "Turn on Low Power Mode" : "Turn off Low Power Mode",
                         message: message, action: lowPowerModeSetupAction,
                         feedback: lowPowerModeSetupFeedback, working: lowPowerModeSetupBusy,
                         perform: onLowPowerModeSetup)
        }
        if case .failed(let enabled) = lowPowerMode.control {
            let status: String
            switch lowPowerMode.active {
            case .low: status = "Low Power Mode is on."
            case .automatic, .high: status = "Low Power Mode is off."
            case nil: status = "Low Power Mode status is unavailable."
            }
            let title: String
            if let active = lowPowerMode.active, (active == .low) == enabled {
                title = "Couldn’t confirm the change on both power sources"
            } else {
                title = enabled ? "Couldn’t turn on Low Power Mode" : "Couldn’t turn off Low Power Mode"
            }
            return .init(title: title, message: "\(status) Try again.", action: "Try Again",
                         perform: onLowPowerModeRetry)
        }
        return nil
    }

    private var needsScrollFallback: Bool {
        batteryHistory != nil || carbonSession?.enabled == true
    }

    private var usesIntrinsicPowerTableHeight: Bool {
        model.usesIntrinsicPowerTableHeight || appEnergyImpact != nil || needsScrollFallback
    }

    var body: some View {
        if needsScrollFallback {
            ViewThatFits(in: .vertical) {
                panelContents.fixedSize(horizontal: false, vertical: true)
                ScrollView { panelContents }
                    .frame(width: WattSpacing.panelWidth)
            }
        } else {
            panelContents
        }
    }

    @ViewBuilder private var panelContents: some View {
        if theme == .platinum {
            PlatinumStatusPanel(model: model, reading: reading, accessibilityPrefix: accessibilityPrefix,
                                lowPowerMode: lowPowerPresentation, appEnergyImpact: appEnergyImpact,
                                batteryHistory: batteryHistory,
                                onContinueSetup: onContinueSetup, onRetry: onRetry, isRetrying: isRetrying,
                                onInstallHelper: onInstallHelper, onSettings: onSettings, onQuit: onQuit)
        } else {
            standardBody
        }
    }

    private var standardBody: some View {
        column
            .wattAnimate(.settle, value: model.structure, enabled: motionEnabled)
            .frame(width: WattSpacing.panelWidth, height: appEnergyImpact == nil && !needsScrollFallback ? model.panelHeight.map {
                $0 + (modeOn ? 18 : 0) + (recovery == nil ? 0 : 83)
            } : nil)
            .wattObserveSurface($surfaceVisible)
            // The MenuBarExtra window supplies its own native material and rounded chrome.
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Watt? live power panel")
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: WattSpacing.md) {
            if setupIncomplete {
                GroupBox {
                    VStack(alignment: .leading, spacing: WattSpacing.xs) {
                        HStack {
                            VStack(alignment: .leading, spacing: WattSpacing.xxs) {
                                Text(SetupPromptPresentation.title).font(WattTypography.body)
                                Text(SetupPromptPresentation.subtitle)
                                    .font(WattTypography.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(SetupPromptPresentation.action, action: onContinueSetup)
                                .buttonStyle(.borderedProminent)
                                .wattControlLabel(SetupPromptPresentation.action)
                                .accessibilityIdentifier("J5.2.continue")
                        }
                        if setupSaveFailed {
                            Text(SetupPromptPresentation.failure)
                                .font(WattTypography.subheadline).foregroundStyle(.secondary)
                                .wattFade(when: setupSaveFailed, enabled: motionEnabled)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("J5.2.setup")
                .padding(.horizontal, WattSpacing.xl)
                .padding(.top, WattSpacing.lg)
                .wattFade(.settle, when: setupIncomplete, enabled: motionEnabled)
            }
            VStack(alignment: .leading, spacing: WattSpacing.xs) {
                if model.hasNoReading {
                    Label {
                        Text(model.title)
                    } icon: {
                        Image(systemName: NoReadingPresentation.symbol)
                    }
                    .font(WattTypography.headline)
                    .wattFade(.state, when: model.state, enabled: motionEnabled)
                } else if model.hasInsufficientCharger {
                    Label(model.title, systemImage: InsufficientChargerPresentation.symbol)
                        .font(WattTypography.bodyEmphasized)
                        .wattTextMotion(displayed: model.title, number: nil, enabled: motionEnabled)
                        .wattFade(.state, when: model.state, enabled: motionEnabled)
                } else {
                    Text(model.title).font(WattTypography.bodyEmphasized).foregroundStyle(.secondary)
                        .wattTextMotion(displayed: model.title, number: nil, enabled: motionEnabled)
                        .wattFade(.state, when: model.state, enabled: motionEnabled)
                }
                Text(model.headlineValue).font(WattTypography.largeTitle).monospacedDigit()
                    .wattTextMotion(displayed: model.headlineValue, number: model.headlineNumber, enabled: motionEnabled)
                if let subtitle = model.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(WattTypography.subheadline).foregroundStyle(.secondary)
                        .wattTextMotion(displayed: subtitle, number: nil, enabled: motionEnabled)
                        .wattFade(.state, when: model.structure.hasSubtitle, enabled: motionEnabled)
                }
                if modeOn {
                    Label(StatusPanelLowPowerModePresentation.onLabel, systemImage: "leaf")
                        .font(WattTypography.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("panel.lowPowerMode.on")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.summaryLabel)
            .accessibilityValue(panelAccessibilitySummary)
            .accessibilitySortPriority(4)
            .accessibilityIdentifier("\(accessibilityPrefix).summary")
            .padding(.horizontal, WattSpacing.xl)
            .padding(.top, setupIncomplete ? 0 : WattSpacing.lg)

            if let recovery {
                VStack(alignment: .leading, spacing: WattSpacing.xs) {
                    Text(recovery.title)
                        .font(WattTypography.bodyEmphasized)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(recovery.message)
                        .font(WattTypography.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let feedback = recovery.feedback {
                        Text(feedback)
                            .font(WattTypography.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(recovery.buttonTitle, action: recovery.perform)
                        .buttonStyle(.borderless)
                        .disabled(recovery.working)
                        .wattControlLabel(recovery.action)
                        .accessibilityIdentifier("panel.lowPowerMode.recovery")
                }
                .padding(.horizontal, WattSpacing.xl)
                .accessibilitySortPriority(3.5)
            }

            Form {
                if model.hasNoReading {
                    LabeledContent(NoReadingPresentation.retryLabel) {
                        Button(NoReadingPresentation.retryAction, action: onRetry)
                            .buttonStyle(.bordered)
                            .disabled(isRetrying)
                            .wattControlLabel(NoReadingPresentation.retryAction)
                            .accessibilityIdentifier("J8.1.retry")
                    }
                    .wattFade(.state, when: model.hasNoReading, enabled: motionEnabled)
                }
                if model.showsPowerRows {
                    Section {
                        row(model.chargerAccessibilityRow, number: model.chargerNumber, connector: model.chargerConnector)
                        if !model.hasNoReading {
                            row("System draw", value: model.system, number: model.systemNumber)
                            row("Battery", value: model.battery, number: model.batteryNumber)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Power")
                    .accessibilitySortPriority(3)
                    .wattFade(.state, when: model.isDesktop, enabled: motionEnabled)
                }

                if model.showsComponents, model.showsComponentSection {
                    Section {
                        if let componentReadingsUnavailable {
                            row("Unavailable", value: "—", subtitle: componentReadingsUnavailable)
                        } else if model.showsHelperOff {
                            LabeledContent {
                                Button(HelperOffPresentation.action, action: onSettings)
                                    .buttonStyle(.bordered)
                                    .wattControlLabel(HelperOffPresentation.action)
                                    .accessibilityIdentifier("J3.2.fix")
                            } label: {
                                VStack(alignment: .leading, spacing: WattSpacing.xxs) {
                                    Label(HelperOffPresentation.title, systemImage: HelperOffPresentation.symbol)
                                        .font(WattTypography.body)
                                    Text(HelperOffPresentation.subtitle)
                                        .font(WattTypography.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else if model.displayedComponents.isEmpty && model.componentsNeedInstall {
                            LabeledContent {
                                Button(helperInstallButtonTitle) { onInstallHelper() }
                                    .buttonStyle(.bordered)
                                    .wattControlLabel(helperInstallButtonTitle)
                                    .accessibilityIdentifier("panel.helper.install")
                            } label: {
                                VStack(alignment: .leading, spacing: WattSpacing.xxs) {
                                    Text("Components")
                                    Text(model.unavailableComponentsSubtitle)
                                        .font(WattTypography.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else if model.displayedComponents.isEmpty, let power = model.componentsPowerLabel {
                            row("Components", value: power, subtitle: "Waiting for a component sample.")
                                .wattFade(.reveal, when: power, enabled: motionEnabled)
                        } else if model.displayedComponents.isEmpty {
                            row("Components", value: model.unavailableComponentsValue, subtitle: model.unavailableComponentsSubtitle)
                                .wattFade(.reveal, when: model.displayedComponents.isEmpty, enabled: motionEnabled)
                        } else {
                            ForEach(model.displayedComponents) { component in
                                row(component.name, value: PowerFormatter.watts(component.watts, signed: false),
                                     number: component.watts.isFinite ? component.watts : nil)
                                    .wattFade(.reveal, when: component.id, enabled: motionEnabled)
                            }
                            if let label = model.previousComponentsLabel {
                                Text(label)
                                    .font(WattTypography.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if reading.componentEstimate != nil {
                                Text("Apple’s power estimates. Display, SSD and Other are unavailable.")
                                    .font(WattTypography.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .wattFade(.reveal, when: reading.componentEstimate != nil, enabled: motionEnabled)
                            }
                        }
                    } header: {
                        Text("Components")
                            .accessibilityAddTraits(.isHeader)
                    }
                    .accessibilitySortPriority(2)
                    .wattFade(.reveal, when: model.showsComponents, enabled: motionEnabled)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(usesIntrinsicPowerTableHeight)
            .fixedSize(horizontal: false, vertical: usesIntrinsicPowerTableHeight)

            if let appEnergyImpact {
                AppEnergyImpactView(impact: appEnergyImpact)
                    .padding(.horizontal, WattSpacing.xl)
            }
            if let batteryHistory {
                batteryHistory
                    .padding(.horizontal, WattSpacing.xl)
                    .accessibilitySortPriority(1.5)
            }
            if let session = carbonSession, session.enabled {
                CarbonPanelSection(session: session).padding(.horizontal, WattSpacing.xl)
            }
            HStack {
                Button("Settings…", action: onSettings)
                    .keyboardShortcut(",", modifiers: .command)
                    .wattControlLabel("Settings…")
                    .accessibilityIdentifier("\(accessibilityPrefix).settings")
                    .wattPointerFeedback(enabled: motionEnabled)
                Spacer()
                Button("Quit Watt?", action: onQuit)
                    .keyboardShortcut("q", modifiers: .command)
                    .wattControlLabel("Quit Watt?")
                    .accessibilityIdentifier("\(accessibilityPrefix).quit")
                    .wattPointerFeedback(enabled: motionEnabled)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, WattSpacing.xl)
            .padding(.bottom, WattSpacing.lg)
            .accessibilitySortPriority(1)
        }
    }

    private func row(_ label: String, value: String, number: Double? = nil, subtitle: String? = nil) -> some View {
        row(StatusPanelAccessibilityRow(label: label, value: value, subtitle: subtitle), number: number)
    }

    private func row(_ content: StatusPanelAccessibilityRow, number: Double?,
                     connector: ChargerConnector? = nil) -> some View {
        LabeledContent {
            Text(content.value).foregroundStyle(.secondary).monospacedDigit()
                .wattTextMotion(displayed: content.value, number: number, enabled: motionEnabled)
        } label: {
            VStack(alignment: .leading, spacing: WattSpacing.xxs) {
                Text(content.label)
                if let subtitle = content.subtitle {
                    Group {
                        if let connector {
                            HStack(spacing: WattSpacing.xxs) {
                                ChargerConnectorIcon(connector: connector)
                                Text(subtitle)
                            }
                        } else {
                            Text(subtitle)
                        }
                    }
                    .font(WattTypography.subheadline)
                    .foregroundStyle(.secondary)
                }
                if let serial = content.serialLine {
                    Text(serial)
                        .font(WattTypography.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .alignmentGuide(.firstTextBaseline) { dimensions in
                let first = dimensions[.firstTextBaseline]
                guard connector != nil || content.serial != nil else { return first }
                return (first + dimensions[.lastTextBaseline]) / 2
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.label)
        .accessibilityValue(content.spokenValue)
    }
}

enum SetupPromptPresentation {
    static let title = "Finish setup"
    static let subtitle = "2 steps left"
    static let action = "Continue…"
    static let failure = "Couldn’t save. Try again."

    static func canPresent(_ state: OnboardingState) -> Bool {
        !state.completed && [.welcomeClosed, .runningDefaults].contains(state.checkpoint)
    }
}


// The filled warning triangle maps to this native SF Symbol.
enum HelperOffPresentation {
    static let title = "Helper is off"
    static let subtitle = "Showing Delta until it’s back."
    static let action = "Fix…"
    static let symbol = "exclamationmark.triangle.fill"
}


struct AppEnergyImpactView: View {
    let impact: AppEnergyImpact

    private var measurementDescription: String {
        let description = "Approximate, platform-weighted relative impact from powermetrics during the last sample."
        switch impact {
        case .ranked(_, .appCoalitions):
            return description + " Includes identifiable app coalitions."
        case .ranked(_, .mainProcesses):
            return description + " Main app processes only. Helper activity is excluded."
        default:
            return description
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("App energy impact")
                .font(WattTypography.bodyEmphasized)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint(measurementDescription)
                .help(measurementDescription)
            switch impact {
            case .measuring: Text("Measuring…")
            case .busy: Text("Waiting for the helper…")
            case .helperUpdateRequired: Text("Update the helper to see app energy impact.")
            case .helperUnavailable: Text("Install the optional helper in Settings to see app energy impact.")
            case .unavailable: Text("App energy impact is unavailable.")
            case .ranked(let rows, _):
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.name).lineLimit(1)
                        Spacer()
                        Text(row.score.formatted(.number.precision(.significantDigits(3))))
                            .monospacedDigit()
                    }
                }
            }
        }
        .font(WattTypography.body)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("panel.appEnergyImpact")
    }
}
