import Foundation
import Security

/// The complete local contract between the host and widget. No hardware identifiers
/// or historical/process data are needed in the shared container.
struct WidgetPowerSnapshot: Codable, Equatable, Sendable {
    static let group = "GUT4TJFVQ2.io.github.ben-ranford.watt.widget"
    static let kind = "WattPowerWidget"
    static let maximumAge: TimeInterval = 30 * 60
    // WidgetKit may defer requested reloads according to its system-managed budget.
    static let reloadInterval: TimeInterval = 5 * 60

    let version: Int
    let timestamp: Date
    let title: String
    let value: String?
    let showsWatts: Bool
    let batteryPercentage: Int?
    let batteryStatus: String?

    init(timestamp: Date, title: String, value: String?, showsWatts: Bool = true, batteryPercentage: Int?, batteryStatus: String?) {
        version = 1
        self.timestamp = timestamp
        self.title = title
        self.value = value
        self.showsWatts = showsWatts
        self.batteryPercentage = batteryPercentage
        self.batteryStatus = batteryStatus
    }

    func isFresh(at now: Date) -> Bool {
        version == 1 && timestamp <= now && now.timeIntervalSince(timestamp) < Self.maximumAge
            && (batteryPercentage.map { (0...100).contains($0) } ?? true)
            && !title.isEmpty
    }

    static func read(from url: URL, at now: Date) -> Self? {
        guard let data = try? Data(contentsOf: url), data.count <= 4096,
              let snapshot = try? JSONDecoder().decode(Self.self, from: data),
              snapshot.isFresh(at: now) else { return nil }
        return snapshot
    }

    func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// Only our correctly signed group members may resolve this path. Ad-hoc
    /// builds and tests do not attempt group-container access.
    static func productionURL() -> URL? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let signing = information as? [String: Any],
              signing[kSecCodeInfoTeamIdentifier as String] as? String == "GUT4TJFVQ2",
              let entitlements = signing[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              (entitlements["com.apple.security.application-groups"] as? [String])?.contains(group) == true else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("power-snapshot-v1.json", isDirectory: false)
    }
}
