import Foundation
import IOKit
import IOKit.ps

// Observation time is app acquisition time, not a hardware measurement timestamp.
struct SystemPowerSourceSnapshot {
    let descriptions: [[String: Any]]
    let providingSource: String?
    let timestamp: Date
    /// The public IOPS description intentionally omits live watt telemetry.
    /// AppleSmartBattery exposes the measured values through its IORegistry
    /// properties; this is collected separately and remains optional so the
    /// metadata-only path still fails closed on unsupported hardware.
    let batteryProperties: [String: Any]?
    /// `IOPSCopyExternalPowerAdapterDetails()`. Flat dictionary, often Watts only.
    /// Nil when no adapter is attached or the call returns nothing.
    let externalAdapter: [String: Any]?
    let chargerInputs: [SystemChargerInput]
    /// SMC `PSTR` in watts, when that read was usable. Nil leaves the fallback order intact.
    let systemTotalWatts: Double?
    /// SMC `PDTR` in watts. Used only when the Mac has no battery and `PSTR` is absent.
    let dcInputWatts: Double?

    struct DrawMeasurement {
        var systemTotalWatts: Double? = nil
        var dcInputWatts: Double? = nil
    }

    init(descriptions: [[String: Any]], providingSource: String?, timestamp: Date,
         batteryProperties: [String: Any]? = nil, externalAdapter: [String: Any]? = nil,
         draw: DrawMeasurement = .init(), chargerInputs: [SystemChargerInput] = []) {
        self.descriptions = descriptions
        self.providingSource = providingSource
        self.timestamp = timestamp
        self.batteryProperties = batteryProperties
        self.externalAdapter = externalAdapter
        self.chargerInputs = chargerInputs
        self.systemTotalWatts = draw.systemTotalWatts
        self.dcInputWatts = draw.dcInputWatts
    }
}

/// Where the menu-bar system-draw watts came from.
enum SystemDrawOrigin: String, Equatable, Sendable {
    /// SMC `PSTR`, or `PDTR` on a Mac with no battery.
    case smc
    /// Helper `combined_power`: CPU + GPU + ANE over that powermetrics window.
    case helper
    /// On-battery pack voltage times current.
    case gauge
    /// `PowerTelemetryData.SystemLoad`.
    case systemLoad
}

/// Menu-bar system draw, in watts.
///
/// The first source is the SMC. `PSTR` is whole-system power in watts and is
/// documented as delayed by about one second. It is read again on every
/// sample. `PowerTelemetryData.SystemLoad` and the pack current
/// (`InstantAmperage`, `Amperage`) share a slow republish, about 30 to 60
/// seconds on Apple silicon, so they cannot move a 2 second menu bar by
/// themselves. On a Mac with no battery, a missing or zero `PSTR` uses
/// `PDTR` (DC input) instead. On a laptop `PDTR` is charger input and is not
/// system draw.
///
/// The next source is a fresh helper sample's package power
/// (`combined_power`, CPU + GPU + ANE). `powermetrics` is started with
/// `-i 1000`, so that figure is a one-second integral, and the helper will
/// not start another capture until three seconds after the previous start.
/// It is not the whole Mac (display, SSD, and the rest of the board are
/// outside it). The helper is not started only to fill this number.
///
/// After that, the previous path remains. On battery the pack gauge is
/// `|Voltage × current| / 1_000_000` watts, with `InstantAmperage` preferred
/// and `Amperage` when instant current is missing or zero. `SystemLoad` is
/// the last fallback, and the cross-check when the current keys are stuck at
/// 0 while the telemetry bucket still reports real draw. On AC the gauge is
/// charge current, so this last step stays on `SystemLoad`.
///
/// IOPS `Current` and `Voltage` are not used. Adapter current and voltage
/// describe the charger, not system draw.
enum SystemDrawResolver {
    /// Below a laptop series pack in millivolts. A value in volts fails this.
    static let minimumPackMillivolts = 3_000.0
    /// Above a full series pack, with margin. A microvolt-scale value fails this.
    static let maximumPackMillivolts = 20_000.0
    /// Above a short burst on a high-power laptop. Amps stored as if they were
    /// milliamps still fit; microamps do not.
    static let maximumPackMilliamps = 30_000.0
    /// Above a laptop system draw. A desktop has no pack gauge and keeps `SystemLoad`.
    static let maximumPackWatts = 500.0
    /// Telemetry at or above this, with a zeroed gauge, means the current keys are stuck.
    static let stuckGaugeSystemWatts = 0.5

    static func systemWatts(systemLoad: Double?, batteryProperties: [String: Any]?, onBattery: Bool,
                            systemTotal: Double? = nil, dcInput: Double? = nil,
                            helperPackage: Double? = nil, hasBattery: Bool = true) -> Double? {
        choose(systemLoad: systemLoad, batteryProperties: batteryProperties, onBattery: onBattery,
               systemTotal: systemTotal, dcInput: dcInput, helperPackage: helperPackage,
               hasBattery: hasBattery).watts
    }

    static func choose(systemLoad: Double?, batteryProperties: [String: Any]?, onBattery: Bool,
                       systemTotal: Double? = nil, dcInput: Double? = nil,
                       helperPackage: Double? = nil, hasBattery: Bool = true) -> (watts: Double?, origin: SystemDrawOrigin?) {
        if let watts = SMCPowerDecoder.plausible(systemTotal) { return (watts, .smc) }
        if !hasBattery, let watts = SMCPowerDecoder.plausible(dcInput) { return (watts, .smc) }
        if let watts = SMCPowerDecoder.plausible(helperPackage) { return (watts, .helper) }
        guard onBattery, let live = packWatts(batteryProperties) else {
            if let systemLoad { return (systemLoad, .systemLoad) }
            return (nil, nil)
        }
        if live == 0, let systemLoad, systemLoad >= stuckGaugeSystemWatts { return (systemLoad, .systemLoad) }
        return (live, .gauge)
    }

    /// Helper package power replaces a slow system-draw source. An SMC reading
    /// stays. A reading that did not come from this resolver is left alone.
    static func applyingHelperPackage(_ package: Double?, to reading: PowerReading) -> PowerReading {
        let replacesSlowSource = reading.systemDrawOrigin == .gauge || reading.systemDrawOrigin == .systemLoad
        let fillsGap = reading.systemDrawOrigin == nil && reading.systemWatts == nil && reading.source == .system
        guard replacesSlowSource || fillsGap, let watts = SMCPowerDecoder.plausible(package) else { return reading }
        return reading.replacingSystemDraw(watts, origin: .helper)
    }

    /// `|Voltage × current|` in watts. Instant current wins when it is non-zero.
    static func packWatts(_ properties: [String: Any]?) -> Double? {
        guard let millivolts = finite(properties?["Voltage"]),
              (minimumPackMillivolts...maximumPackMillivolts).contains(millivolts) else { return nil }
        guard let milliamps = packMilliamps(instant: finite(properties?["InstantAmperage"]),
                                             average: finite(properties?["Amperage"])) else { return nil }
        let magnitude = abs(milliamps)
        guard magnitude <= maximumPackMilliamps else { return nil }
        let watts = millivolts * magnitude / 1_000_000
        guard watts.isFinite, (0...maximumPackWatts).contains(watts) else { return nil }
        return watts
    }

    private static func packMilliamps(instant: Double?, average: Double?) -> Double? {
        if let instant, instant != 0 { return instant }
        if let average, average != 0 { return average }
        if instant == 0 || average == 0 { return 0 }
        return nil
    }

    private static func finite(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite else { return nil }
        return value
    }
}

/// One device power source below a Mac port's Power In service.
struct SystemChargerInput {
    let portType: String?
    let connectionActive: Bool
    let hasPowerOption: Bool
    var physicalPortID: UInt64? = nil
}

// Pure parser: public IOPS keys determine state and time remaining. IORegistry
// telemetry supplies measured watts. Adapter identity comes from AdapterDetails
// or the external adapter dictionary. Missing and odd values stay hidden.
enum SystemPowerSourceParser {
    static func parse(_ snapshot: SystemPowerSourceSnapshot) throws -> PowerReading {
        let batteries = snapshot.descriptions.filter { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType }
        let present = batteries.filter { boolean($0[kIOPSIsPresentKey]) == true }
        guard present.count <= 1 else { throw ServiceFailure.invalidData }
        let battery = present.first
        let batterySource = battery?[kIOPSPowerSourceStateKey] as? String
        let knownAbsent = batteries.allSatisfy { boolean($0[kIOPSIsPresentKey]) == false }
            && snapshot.descriptions.allSatisfy { ($0[kIOPSTypeKey] as? String).map {
                $0 == kIOPSInternalBatteryType || $0 == kIOPSUPSType
            } ?? false }
        var state: BatteryState = battery == nil && knownAbsent ? .noBattery : .unknown
        if let battery {
            let charging = boolean(battery[kIOPSIsChargingKey])
            let charged = boolean(battery[kIOPSIsChargedKey])
            if charging == true && charged != true && batterySource == kIOPSACPowerValue {
                state = .charging
            } else if charging == false && batterySource == kIOPSBatteryPowerValue && charged != true {
                state = .discharging
            } else if charging == false && charged == true && batterySource == kIOPSACPowerValue {
                state = .full
            }
            // Not charging on AC is not proof of an intentional charging hold.
        }
        let sourceDetail: String? = switch snapshot.providingSource {
        case kIOPSACPowerValue: "Power source: AC"
        case kIOPSBatteryPowerValue: "Power source: Battery"
        case kIOPMUPSPowerKey: "Power source: UPS"
        default: nil
        }
        let identity = adapterIdentity(batteryProperties: snapshot.batteryProperties,
                                       externalAdapter: snapshot.externalAdapter)
        let onAC = snapshot.providingSource == kIOPSACPowerValue
        let canIdentifyCharger = onAC && batterySource != kIOPSBatteryPowerValue
        let serial = canIdentifyCharger ? serialEvidence(in: snapshot, displayedRating: identity.watts) : nil
        let minutes = reportedMinutes(battery, state: state)
        let adapterSubtitle = PowerSourceCopy.chargerSubtitle(ratedWatts: identity.watts, name: identity.name)
        // A desktop has no charger row, so the adapter name has to live in the summary.
        // On a laptop the summary keeps the time estimate, or the power source when
        // IOPS has not finished calculating one.
        let detail: String? = state == .noBattery
            ? (adapterSubtitle ?? sourceDetail)
            : (PowerSourceCopy.timeDetail(minutes: minutes, state: state) ?? sourceDetail)
        let telemetry = measurement(snapshot.batteryProperties?["PowerTelemetryData"])
        // Battery watts stay on BatteryPower. System draw prefers the SMC.
        let onBattery = state == .discharging && snapshot.providingSource == kIOPSBatteryPowerValue
        let draw = SystemDrawResolver.choose(
            systemLoad: watts(telemetry?["SystemLoad"]),
            batteryProperties: snapshot.batteryProperties,
            onBattery: onBattery,
            systemTotal: snapshot.systemTotalWatts,
            dcInput: snapshot.dcInputWatts,
            hasBattery: battery != nil)
        let systemWatts = draw.watts
        let chargerWatts = watts(telemetry?["SystemPowerIn"])
        let hasSystemDraw = systemWatts != nil
        let hasChargerInput = chargerWatts != nil && onAC
        // Battery state and power telemetry are independent. Keep a valid
        // charger/system sample visible while the battery state is briefly
        // unknown (and expose system draw on battery-less Macs).
        let mode: PowerMode = switch state {
        case .charging: .charging
        case .discharging: .onBattery
        case .full: .charged
        default:
            if hasChargerInput { .chargerInput }
            else if hasSystemDraw { .systemDraw }
            else { .noReading }
        }
        let batteryWatts = batteryWatts(telemetry?["BatteryPower"], state: state)
        let batteryCapability: Capability = if battery != nil {
            .available
        } else if knownAbsent {
            .unsupported
        } else {
            .unknown
        }
        let chargerCapability: Capability = if hasChargerInput {
            .available
        } else if snapshot.providingSource == kIOPSBatteryPowerValue {
            .disconnected
        } else {
            .unsupported
        }
        let reading = PowerReading(
            mode: mode,
            watts: batteryWatts,
            battery: .init(batteryPercentage: battery.flatMap(percentage), batteryState: state, batteryHealth: battery == nil ? nil : batteryHealth(snapshot.batteryProperties)),
            telemetry: .init(chargerWatts: hasChargerInput ? chargerWatts : nil, systemWatts: systemWatts, systemDrawOrigin: draw.origin),
            observation: .init(detail: detail, timestamp: snapshot.timestamp, capabilities: .init(battery: batteryCapability,
                                charger: chargerCapability,
                                systemDraw: hasSystemDraw ? .available : .unsupported, components: .unsupported), source: .system),
            charger: .init(adapterRatedWatts: identity.watts, adapterName: identity.name, adapterSerial: serial?.serial, chargerConnector: canIdentifyCharger ? chargerConnector(in: snapshot.chargerInputs) : nil, adapterSerialRatedWatts: serial?.ratedWatts)
        )
        try reading.validate()
        return reading
    }

    private static func batteryHealth(_ properties: [String: Any]?) -> BatteryHealth? {
        guard let properties else { return nil }
        let nested = properties["BatteryData"] as? [String: Any] ?? [:]
        func raw(_ keys: [String], minimum: Int) -> Int? {
            for key in keys {
                for dictionary in [properties, nested] {
                    guard let value = capacity(dictionary[key]), let integer = Int(exactly: value),
                          integer >= minimum else { continue }
                    return integer
                }
            }
            return nil
        }
        let health = BatteryHealth(cycleCount: raw(["CycleCount"], minimum: 0),
                                   designCapacity: raw(["DesignCapacity"], minimum: 1),
                                   fullChargeCapacity: raw(["AppleRawMaxCapacity", "FullChargeCapacity", "NominalChargeCapacity"], minimum: 1))
        return health.isValid ? health : nil
    }

    fileprivate static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func capacity(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value >= 0, value.rounded() == value else { return nil }
        return value
    }

    /// AdapterDetails, then AppleRawAdapterDetails, then the external adapter dictionary.
    /// The first usable watts and the first usable name win independently, so a zeroed
    /// Watts field does not hide a later real rating. Current, voltage, and unrelated
    /// dictionaries are not wattage.
    private static func adapterIdentity(batteryProperties: [String: Any]?,
                                        externalAdapter: [String: Any]?) -> (watts: Int?, name: String?) {
        let sources = [
            measurement(batteryProperties?["AdapterDetails"]),
            measurement(batteryProperties?["AppleRawAdapterDetails"]),
            externalAdapter
        ]
        var watts: Int?
        var name: String?
        for source in sources.compactMap({ $0 }) {
            if watts == nil { watts = ratedWatts(source[kIOPSPowerAdapterWattsKey]) }
            if name == nil { name = adapterName(in: source) }
        }
        return (watts, name)
    }

    private static func serialEvidence(in snapshot: SystemPowerSourceSnapshot,
                                       displayedRating: Int?) -> (serial: String, ratedWatts: Int?)? {
        let batteryDetails = measurement(snapshot.batteryProperties?["AdapterDetails"])
        let selected: [String: Any]?
        let other: [String: Any]?
        if let publicDetails = snapshot.externalAdapter, hasSerialField(publicDetails) {
            selected = publicDetails
            other = batteryDetails
        } else {
            selected = batteryDetails
            other = snapshot.externalAdapter
        }
        // Authorize display using one record. IOPS can publish a ratings-only
        // record or temporarily disagree with the live battery record during a swap.
        guard let selected, isAppleManufacturer(selected["Manufacturer"]),
              let serial = serial(in: selected) else { return nil }
        let selectedRating = ratedWatts(selected[kIOPSPowerAdapterWattsKey])
        guard !conflicts(selectedRating, displayedRating) else { return nil }
        if let other {
            if let manufacturer = other["Manufacturer"], !isAppleManufacturer(manufacturer) { return nil }
            if hasSerialField(other), Self.serial(in: other) != serial { return nil }
            if conflicts(selectedRating, ratedWatts(other[kIOPSPowerAdapterWattsKey])) { return nil }
            if conflicts(positiveInteger(selected[kIOPSPowerAdapterIDKey]), positiveInteger(other[kIOPSPowerAdapterIDKey])) {
                return nil
            }
            for key in ["Name", "Description"] {
                let first = (selected[key] as? String).flatMap(PowerSourceCopy.normalizedAdapterName)?.lowercased()
                let second = (other[key] as? String).flatMap(PowerSourceCopy.normalizedAdapterName)?.lowercased()
                if conflicts(first, second) { return nil }
            }
        }
        return (serial, selectedRating)
    }

    private static func conflicts<T: Equatable>(_ first: T?, _ second: T?) -> Bool {
        guard let first, let second else { return false }
        return first != second
    }

    private static func hasSerialField(_ details: [String: Any]) -> Bool {
        details["SerialString"] != nil || details[kIOPSPowerAdapterSerialNumberKey] != nil
    }

    private static func isAppleManufacturer(_ value: Any?) -> Bool {
        switch (value as? String)?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "apple", "apple inc.": true
        default: false
        }
    }

    private static func serial(in details: [String: Any]) -> String? {
        if let value = details["SerialString"] {
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-")
            guard let value = value as? String, (1...64).contains(value.utf8.count),
                  value.unicodeScalars.allSatisfy(allowed.contains),
                  value.contains(where: { $0 != "0" && $0 != "-" }),
                  !["unknown", "none", "unavailable"].contains(value.lowercased()) else { return nil }
            return value
        }
        // IOPSKeys.h documents SerialNumber as the integer adapter serial.
        // Use it only when the same record has no SerialString.
        return positiveInteger(details[kIOPSPowerAdapterSerialNumberKey]).map { String($0) }
    }

    private static func positiveInteger(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let value = UInt64(number.stringValue), value > 0 else { return nil }
        return value
    }

    private static func chargerConnector(in inputs: [SystemChargerInput]) -> ChargerConnector? {
        let winners = inputs.filter(\.hasPowerOption)
        guard winners.count == 1, let input = winners.first,
              input.connectionActive else { return nil }
        // One physical port can publish several source entries. Only coalesce
        // entries that identify the same port and agree about its connection.
        if inputs.count > 1 {
            guard let physicalPortID = input.physicalPortID,
                  inputs.allSatisfy({
                      $0.physicalPortID == physicalPortID && $0.portType == input.portType && $0.connectionActive
                  }) else { return nil }
        }
        switch input.portType {
        case "USB-C": return .usbC
        case "MagSafe", "MagSafe 3": return .magSafe
        default: return nil
        }
    }

    private static func ratedWatts(_ value: Any?) -> Int? {
        guard let watts = wholeNumber(value), (1...PowerSourceCopy.maximumRatedWatts).contains(watts) else { return nil }
        return watts
    }

    private static func adapterName(in details: [String: Any]) -> String? {
        for key in ["Description", "Name"] {
            guard let raw = details[key] as? String else { continue }
            if let name = PowerSourceCopy.normalizedAdapterName(raw) { return name }
        }
        return nil
    }

    /// Time to full while charging, time to empty on battery. -1 is still calculating.
    /// 0 is not "zero minutes", and values above two days are not estimates.
    private static func reportedMinutes(_ battery: [String: Any]?, state: BatteryState) -> Int? {
        let key: String? = switch state {
        case .charging: kIOPSTimeToFullChargeKey
        case .discharging: kIOPSTimeToEmptyKey
        default: nil
        }
        guard let battery, let key, let minutes = wholeNumber(battery[key]),
              (1...PowerSourceCopy.maximumReportedMinutes).contains(minutes) else { return nil }
        return minutes
    }

    private static func wholeNumber(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }

    fileprivate static func bridgedDictionary(_ value: Any?) -> [String: Any]? {
        measurement(value)
    }

    private static func measurement(_ value: Any?) -> [String: Any]? {
        if let value = value as? [String: Any] { return value }
        if let value = value as? NSDictionary {
            return value.reduce(into: [String: Any]()) { result, pair in
                guard let key = pair.key as? String else { return }
                result[key] = pair.value
            }
        }
        return nil
    }

    /// PowerTelemetryData magnitudes are milliwatts. Keep zero as a real reading;
    /// only malformed, non-finite and negative input values are unavailable.
    /// `BatteryPower` is a signed rate and is parsed separately.
    private static func watts(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue / 1_000
        guard value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// `BatteryPower` is milliwatts. Newer Macs report a signed rate, negative
    /// while discharging. IORegistry may surface those same bits as a uint64
    /// (ioreg prints the wrap). Older hardware reports a positive magnitude,
    /// and the battery state supplies the direction.
    private static func batteryWatts(_ value: Any?, state: BatteryState) -> Double? {
        guard state != .noBattery, let milliwatts = batteryMilliwatts(value) else { return nil }
        let watts = milliwatts / 1_000
        guard watts.isFinite else { return nil }
        if milliwatts < 0 {
            // The sample already carries its direction. A busy Mac can drain
            // while plugged in even though the battery state still says
            // charging, so the measured negative rate is reported as it is.
            return watts
        }
        switch state {
        case .discharging: return -watts
        case .charging, .chargingHold, .full: return watts
        case .unknown:
            // Not charging on AC is not a charging hold, but a measured idle
            // flow is still a reading. A positive magnitude without a classified
            // state stays unavailable rather than inventing a sign.
            return watts == 0 ? 0 : nil
        case .noBattery: return nil
        }
    }

    /// Signed milliwatts, including a uint64 whose bits are a negative Int64.
    /// Doubles above 2^53 cannot round-trip that wrap, so unsigned integers are
    /// reinterpreted before any conversion through Double.
    private static func batteryMilliwatts(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let encoding = String(cString: number.objCType)
        if encoding == "d" || encoding == "f" {
            let milliwatts = number.doubleValue
            guard milliwatts.isFinite else { return nil }
            return milliwatts
        }
        let bits = number.uint64Value
        if encoding == "Q" || encoding == "L" || bits > UInt64(Int64.max) {
            if bits > UInt64(Int64.max) {
                return Double(Int64(bitPattern: bits))
            }
            return Double(bits)
        }
        return Double(number.int64Value)
    }

    private static func percentage(_ battery: [String: Any]) -> Int? {
        guard let current = capacity(battery[kIOPSCurrentCapacityKey]),
              let maximum = capacity(battery[kIOPSMaxCapacityKey]), maximum > 0, current <= maximum else { return nil }
        return Int((current / maximum * 100).rounded())
    }
}

@MainActor
final class SystemPowerSourceTelemetryService: TelemetryService {
    typealias Provider = @MainActor (Date) async -> SystemPowerSourceSnapshot?
    private let clock: any WattClock
    private let provider: Provider

    init(clock: (any WattClock)? = nil, provider: Provider? = nil) {
        self.clock = clock ?? SystemWattClock()
        self.provider = provider ?? Self.systemSnapshot
    }

    func sample() async -> ServiceOutcome<PowerReading> {
        guard !Task.isCancelled else { return .failure(.cancelled) }
        let snapshot = await provider(clock.now)
        guard !Task.isCancelled else { return .failure(.cancelled) }
        guard let snapshot else { return .failure(.unknownStatus) }
        do {
            let reading = try SystemPowerSourceParser.parse(snapshot)
            guard clock.now.timeIntervalSince1970.isFinite, reading.timestamp <= clock.now else {
                return .failure(.invalidData)
            }
            return .success(reading)
        } catch { return .failure(.invalidData) }
    }

    private static func systemSnapshot(at timestamp: Date) async -> SystemPowerSourceSnapshot? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        var descriptions: [[String: Any]] = []
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            else { return nil }
            descriptions.append(description)
        }
        let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        let external = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue()
        let sensor = SMCSystemPowerReader.read()
        return SystemPowerSourceSnapshot(
            descriptions: descriptions,
            providingSource: source,
            timestamp: timestamp,
            batteryProperties: Self.smartBatteryProperties(),
            externalAdapter: SystemPowerSourceParser.bridgedDictionary(external),
            draw: .init(systemTotalWatts: sensor.systemTotal, dcInputWatts: sensor.dcInput),
            chargerInputs: source == kIOPSACPowerValue ? chargerInputs() : []
        )
    }

    /// Source entries are often unregistered. Start with the registered Power
    /// In services and inspect their immediate children in the IOService plane.
    private static func chargerInputs() -> [SystemChargerInput] {
        var inputs: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPortFeaturePowerIn"), &inputs)
                == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(inputs) }

        var candidates: [SystemChargerInput] = []
        while case let input = IOIteratorNext(inputs), input != 0 {
            defer { IOObjectRelease(input) }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(input, kIOServicePlane, &children) == KERN_SUCCESS
            else { return [] }
            defer { IOObjectRelease(children) }

            while case let child = IOIteratorNext(children), child != 0 {
                defer { IOObjectRelease(child) }
                guard IOObjectConformsTo(child, "IOPortFeaturePowerSource") != 0 else { continue }
                candidates.append(chargerInput(source: child, powerIn: input))
            }
            guard IOIteratorIsValid(children) != 0 else { return [] }
        }
        return IOIteratorIsValid(inputs) != 0 ? candidates : []
    }

    private static func chargerInput(source: io_registry_entry_t, powerIn: io_registry_entry_t) -> SystemChargerInput {
        var port: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(powerIn, kIOServicePlane, &port) == KERN_SUCCESS else {
            return SystemChargerInput(portType: nil, connectionActive: false, hasPowerOption: false)
        }
        defer { IOObjectRelease(port) }
        let type = property("PortTypeDescription", on: port) as? String
        let active = SystemPowerSourceParser.boolean(property("ConnectionActive", on: port)) == true
        let winningOption = property("WinningPowerSourceOption", on: source) as? NSDictionary
        var registryID: UInt64 = 0
        let physicalPortID = IORegistryEntryGetRegistryEntryID(port, &registryID) == KERN_SUCCESS
            ? registryID : nil
        return SystemChargerInput(portType: type, connectionActive: active,
                                  hasPowerOption: (winningOption?.count ?? 0) > 0,
                                  physicalPortID: physicalPortID)
    }

    private static func property(_ key: String, on entry: io_registry_entry_t) -> CFTypeRef? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func smartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                   IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        // Copy the keys the parser reads. The rest of the AppleSmartBattery
        // entry stays in the registry. A missing key is the same as a dictionary
        // that does not contain it. Voltage and the two current keys are the
        // gas gauge; they are numbers, not a second copy of PowerTelemetryData.
        var properties: [String: Any] = [:]
        for key in ["PowerTelemetryData", "AdapterDetails", "AppleRawAdapterDetails",
                    "Voltage", "InstantAmperage", "Amperage", "CycleCount", "DesignCapacity",
                    "AppleRawMaxCapacity", "FullChargeCapacity", "NominalChargeCapacity", "BatteryData"] {
            guard let value = property(key, on: service) else { continue }
            properties[key] = value
        }
        return properties.isEmpty ? nil : properties
    }
}
