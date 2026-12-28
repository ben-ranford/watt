import Darwin
import Foundation
import Security
#if SWIFT_PACKAGE
import WattHelperShared
#endif

public enum MaintenanceProcessWitness {
    /// Conservative fixed-helper inventory. Inspection failure is never absence proof.
    public static func helperProcessesAbsent() -> Bool {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0, estimate < 32_640 else { return false }
        let capacity = Int(estimate) + 128
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0, count < capacity else { return false }
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var buffer = [CChar](repeating: 0, count: 4096)
            errno = 0
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            if length <= 0 {
                // ESRCH is a pid that is already gone. ENOENT is that same race on
                // macOS 27. A deleted executable can also fail the path lookup while
                // the kernel name remains, so a failed path still checks the name.
                if errno == ESRCH { continue }
                let pathErrno = errno
                let n = proc_name(pid, &buffer, UInt32(buffer.count))
                if n <= 0 {
                    if errno == ESRCH || errno == ENOENT || pathErrno == ENOENT { continue }
                    return false
                }
                guard let end = buffer.firstIndex(of: 0), end > 0,
                      let name = String(bytes: buffer[..<end].map({ UInt8(bitPattern: $0) }), encoding: .utf8),
                      name != "WattHelper", name != "powermetrics", name != HelperIdentity.helperIdentifier else { return false }
                continue
            }
            guard let end = buffer.firstIndex(of: 0), end > 0,
                  let path = String(bytes: buffer[..<end].map({ UInt8(bitPattern: $0) }), encoding: .utf8) else { return false }
            if path == ProtectedHelperRecord.helperURL.path || path == SystemFilePaths.powerMetrics
                || URL(fileURLWithPath: path).lastPathComponent == "WattHelper" { return false }
        }
        return mutationProcessesAbsent(helperPath: ProtectedHelperRecord.helperURL.path)
    }

    /// The helper spawns the writer directly as its own user. Only a stable,
    /// different parent proves that a matching writer belongs to another job.
    /// A reparented writer has lost that evidence, even after launchd stops Watt.
    public static func mutationProcessesAbsent(helperPath: String, owner: uid_t = 0,
                                              executable: String = SystemFilePaths.powerManagement) -> Bool {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0, estimate < 32_640 else { return false }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 128)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0, count < pids.count else { return false }
        return mutationProcessesAbsent(helperPath: helperPath, owner: owner, executable: executable,
                                       pids: pids.prefix(Int(count)))
    }

    static func mutationProcessesAbsent(helperPath: String, owner: uid_t, executable: String,
                                        pids: some Sequence<pid_t>,
                                        pathForPID: (pid_t) -> String? = executablePath,
                                        nameForPID: (pid_t) -> String? = executableName) -> Bool {
        let writerName = URL(fileURLWithPath: executable).lastPathComponent
        let helperName = URL(fileURLWithPath: helperPath).lastPathComponent

        for pid in pids where pid > 0 {
            if let path = pathForPID(pid) {
                guard path == executable else { continue }
            } else {
                // A live process can lose its executable vnode and report ESRCH.
                if let name = nameForPID(pid) {
                    guard writerName.hasPrefix(name) else { continue }
                } else {
                    // A path/name failure alone cannot dismiss a live writer. BSD
                    // info can prove exit or a process outside the writer's UID.
                    guard let info = processInfo(pid) else {
                        if processGone { continue }
                        return false
                    }
                    if info.pbi_status == SZOMB || info.pbi_flags & UInt32(PROC_FLAG_SYSTEM) != 0
                        || !canOwnWriter(info, owner: owner) { continue }
                    return false
                }
            }

            guard let info = processInfo(pid) else {
                if processGone { continue }
                return false
            }
            guard canOwnWriter(info, owner: owner), info.pbi_status != SZOMB else { continue }
            let child = ProcessLineage(info)
            guard child.parent > 1,
                  let parent = processLineage(child.parent), parent.started <= child.started,
                  let parentPath = pathForPID(child.parent),
                  parentPath != helperPath,
                  URL(fileURLWithPath: parentPath).lastPathComponent != helperName,
                  processLineage(child.parent) == parent,
                  processLineage(pid) == child else { return false }
        }
        return true
    }

    private struct ProcessLineage: Equatable {
        let parent: pid_t
        let started: UInt64
        let owner: uid_t
        let realOwner: uid_t
        let savedOwner: uid_t

        init(_ info: proc_bsdinfo) {
            parent = pid_t(info.pbi_ppid)
            started = info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
            owner = info.pbi_uid
            realOwner = info.pbi_ruid
            savedOwner = info.pbi_svuid
        }
    }

    private static var processGone: Bool { errno == ESRCH }

    private static func canOwnWriter(_ info: proc_bsdinfo, owner: uid_t) -> Bool {
        info.pbi_uid == owner || info.pbi_ruid == owner || info.pbi_svuid == owner
    }

    private static func processInfo(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        errno = 0
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_start_tvsec > 0 else { return nil }
        return info
    }

    private static func processLineage(_ pid: pid_t) -> ProcessLineage? {
        processInfo(pid).map(ProcessLineage.init)
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return processString(buffer)
    }

    private static func executableName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return processString(buffer)
    }

    private static func processString(_ bytes: [CChar]) -> String? {
        guard let end = bytes.firstIndex(of: 0), end > 0 else { return nil }
        return String(bytes: bytes[..<end].map { UInt8(bitPattern: $0) }, encoding: .utf8)
    }

    /// Kernel process start time defeats PID reuse; Security obtains the actual dynamic code.
    public static func observe(pid: Int32) throws -> MaintenanceProcessIdentity {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout.size(ofValue: info))) == MemoryLayout.size(ofValue: info) else {
            throw MaintenanceProtocolError.invalidRequest
        }
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecCodeCheckValidity(code, [], nil) == errSecSuccess else {
            throw MaintenanceProtocolError.invalidRequest
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            throw MaintenanceProtocolError.invalidRequest
        }
        var signing: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let hash = (signing as? [String: Any])?[kSecCodeInfoUnique as String] as? Data, hash.count == 20 else {
            throw MaintenanceProtocolError.invalidRequest
        }
        let value = MaintenanceProcessIdentity(pid: pid, uid: info.pbi_uid,
            startedAtMicroseconds: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec,
            codeDirectoryHash: hash)
        guard value.isValid else { throw MaintenanceProtocolError.invalidRequest }
        return value
    }

    public static func matches(_ expected: MaintenanceProcessIdentity) throws -> Bool {
        try observe(pid: expected.pid) == expected
    }

    public struct LiveObservation: Sendable {
        public let identity: MaintenanceProcessIdentity
        fileprivate init(identity: MaintenanceProcessIdentity) { self.identity = identity }
        public func hasExited() throws -> Bool { try MaintenanceProcessWitness.hasExited(identity) }
        public func waitForExit(timeout: TimeInterval) async throws -> Bool {
            try await MaintenanceProcessWitness.waitForExit(
                timeout: timeout, hasExited: { try hasExited() },
                now: { .now },
                pause: { wake, tolerance in
                    try await ContinuousClock().sleep(until: wake, tolerance: tolerance)
                })
        }
    }

    static let exitPollInterval: Duration = .milliseconds(250)
    static let exitPollTolerance: Duration = .milliseconds(25)

    static func waitForExit(
        timeout: TimeInterval,
        hasExited: () throws -> Bool,
        now: () -> ContinuousClock.Instant,
        pause: (ContinuousClock.Instant, Duration) async throws -> Void
    ) async throws -> Bool {
        guard timeout > 0, timeout <= 60 else { throw MaintenanceProtocolError.invalidRequest }
        let deadline = now().advanced(by: .milliseconds(Int64(timeout * 1000)))
        while now() < deadline {
            try Task.checkCancellation()
            if try hasExited() { return true }
            let wake = min(now().advanced(by: exitPollInterval), deadline)
            let tolerance = min(exitPollTolerance, wake.duration(to: deadline))
            try await pause(wake, tolerance)
        }
        try Task.checkCancellation()
        return try hasExited()
    }

    public static func observeLive(pid: Int32) throws -> LiveObservation {
        LiveObservation(identity: try observe(pid: pid))
    }

    /// A negative signal probe alone is insufficient: EPERM and inspection errors are unknown.
    private static func hasExited(_ expected: MaintenanceProcessIdentity) throws -> Bool {
        guard expected.isValid else { throw MaintenanceProtocolError.invalidRequest }
        if kill(expected.pid, 0) != 0 {
            guard errno == ESRCH else { throw MaintenanceProtocolError.invalidRequest }
            return true
        }
        var info = proc_bsdinfo()
        guard proc_pidinfo(expected.pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout.size(ofValue: info))) == MemoryLayout.size(ofValue: info) else {
            throw MaintenanceProtocolError.invalidRequest
        }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec != expected.startedAtMicroseconds
    }
}
