import Darwin
import Foundation
import IOKit

/// Whole-system watts from the SMC, decoded without opening the driver.
///
/// `PSTR` is system total power in watts. Apple's key list describes it as
/// delayed by about one second. It is a live sensor: menu-bar apps read it on
/// every sample and the value moves with load, unlike `PowerTelemetryData`
/// and the pack current, which are republished only every few tens of seconds.
/// On Apple silicon the value is an `flt` (4-byte float). Older Macs often
/// store the same key as `sp78` (signed 7.8 fixed point, watts).
///
/// `PDTR` is DC input, also watts. It is a system-draw substitute only when
/// the Mac has no battery and `PSTR` is missing or zero. On a laptop it is
/// charger input, which is a different row.
///
/// IOReport "Energy Model" counters are not used for this number. They are
/// package rails (CPU, GPU, ANE, DRAM), not the whole Mac, and on current
/// macOS the CPU, ANE, and DRAM channels publish in batches seconds to
/// minutes apart. The helper's `combined_power` is the package fallback.
enum SMCPowerDecoder {
    static let systemTotalKey = fourCC("PSTR")
    static let dcInputKey = fourCC("PDTR")
    /// A decoding ceiling. A real draw above this falls through to the next source.
    static let maximumWatts = 2_000.0

    static func fourCC(_ text: String) -> UInt32 {
        text.utf8.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    /// `nil` when the bytes are not a usable wattage. Zero is not a reading:
    /// a missing meter often publishes 0. The floor also rejects the denormal
    /// you get from reading a float in the wrong byte order.
    static let minimumWatts = 0.05

    static func watts(dataType: UInt32, bytes: [UInt8]) -> Double? {
        switch dataType {
        case fourCC("flt "):
            guard bytes.count >= 4 else { return nil }
            if let watts = plausible(Double(floatLE(bytes))) { return watts }
            return plausible(Double(floatBE(bytes)))
        case fourCC("sp78"):
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return plausible(Double(raw) / 256)
        default:
            return nil
        }
    }

    static func plausible(_ watts: Double?) -> Double? {
        guard let watts, watts.isFinite, watts >= minimumWatts, watts <= maximumWatts else { return nil }
        return watts
    }

    private static func floatLE(_ bytes: [UInt8]) -> Float {
        let bits = UInt32(bytes[0]) | (UInt32(bytes[1]) << 8) | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 24)
        return Float(bitPattern: bits)
    }

    private static func floatBE(_ bytes: [UInt8]) -> Float {
        let bits = (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16) | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
        return Float(bitPattern: bits)
    }
}

struct SMCSystemPowerSample: Equatable, Sendable {
    var systemTotal: Double?
    var dcInput: Double?
    static let unavailable = SMCSystemPowerSample(systemTotal: nil, dcInput: nil)
}

/// One AppleSMC connection, two key reads. A failed open or a missing key is
/// an absent sample, not an error the menu bar has to surface.
enum SMCSystemPowerReader {
    static var wireBytes: Int { MemoryLayout<SMCParam>.size }
    static var wireStride: Int { MemoryLayout<SMCParam>.stride }
    static var dataSizeOffset: Int {
        let base = MemoryLayout<SMCParam>.offset(of: \.keyInfo) ?? -1
        let field = MemoryLayout<SMCParam.KeyInfo>.offset(of: \.dataSize) ?? -1
        guard base >= 0, field >= 0 else { return -1 }
        return base + field
    }
    static var data8Offset: Int { MemoryLayout<SMCParam>.offset(of: \.data8) ?? -1 }
    static var bytesOffset: Int { MemoryLayout<SMCParam>.offset(of: \.bytes) ?? -1 }

    static func read() -> SMCSystemPowerSample {
        guard wireBytes == 80, wireStride == 80 else { return .unavailable }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return .unavailable }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else {
            return .unavailable
        }
        defer { IOServiceClose(connection) }
        return SMCSystemPowerSample(
            systemTotal: readKey(SMCPowerDecoder.systemTotalKey, connection),
            dcInput: readKey(SMCPowerDecoder.dcInputKey, connection))
    }

    private static func readKey(_ key: UInt32, _ connection: io_connect_t) -> Double? {
        var info = SMCParam()
        info.key = key
        info.data8 = SMCParam.getKeyInfo
        guard let described = call(connection, info) else { return nil }
        let size = described.keyInfo.dataSize
        guard size > 0, size <= 32 else { return nil }
        var read = SMCParam()
        read.key = key
        read.keyInfo.dataSize = size
        read.data8 = SMCParam.readKey
        guard let output = call(connection, read) else { return nil }
        return SMCPowerDecoder.watts(dataType: described.keyInfo.dataType, bytes: output.payload(count: Int(size)))
    }

    private static func call(_ connection: io_connect_t, _ input: SMCParam) -> SMCParam? {
        var input = input
        var output = SMCParam()
        var outputSize = MemoryLayout<SMCParam>.stride
        let result = IOConnectCallStructMethod(
            connection, SMCParam.eventSelector, &input, MemoryLayout<SMCParam>.stride, &output, &outputSize)
        guard result == kIOReturnSuccess, output.result == SMCParam.success else { return nil }
        return output
    }
}

/// AppleSMC user-client parameter block. The driver requires 80 bytes.
/// `padding` is the 16-bit hole that keeps `data32` on the offset the kext uses.
struct SMCParam {
    struct Version {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }
    struct Limit {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }
    struct KeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
    }

    static let eventSelector: UInt32 = 2
    static let readKey: UInt8 = 5
    static let getKeyInfo: UInt8 = 9
    static let success: UInt8 = 0

    var key: UInt32 = 0
    var version = Version()
    var limit = Limit()
    var keyInfo = KeyInfo()
    var padding: UInt16 = 0
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    ) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

    func payload(count: Int) -> [UInt8] {
        let all = withUnsafeBytes(of: bytes) { Array($0) }
        return Array(all.prefix(max(0, count)))
    }
}
