import Foundation
import Darwin

/// Runs the bundled administrator installer. Ad-hoc releases pin the helper to
/// an exact code hash, which `SMAppService` registration does not write, so the
/// reviewed installer is the supported way to put the helper on a Homebrew Mac.
enum HelperBundleInstall {
    struct Command: Equatable, Sendable {
        var executable: String
        var arguments: [String]
        var privileged: Bool
    }

    static func preflight(installer: URL, source: URL) -> Command {
        Command(executable: installer.path, arguments: ["--preflight", "--source", source.path], privileged: false)
    }

    static func reviewed(installer: URL, source: URL, approval: String, rotate: Bool, allowSameBuild: Bool = false) -> Command {
        let operation: String
        if !rotate {
            operation = "--bootstrap-reviewed"
        } else if allowSameBuild {
            operation = "--replace-reviewed"
        } else {
            operation = "--rotate-reviewed"
        }
        return Command(executable: installer.path, arguments: [
            operation,
            "--source", source.path,
            "--approval", approval
        ], privileged: true)
    }

    /// The installer prints `Approval: <64 lowercase hex>` after a successful preflight.
    static func approvalDigest(in output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("Approval: ") else { continue }
            let digest = String(text.dropFirst("Approval: ".count))
            let hex = Set("0123456789abcdef")
            guard digest.count == 64, digest.allSatisfy({ hex.contains($0) }) else { return nil }
            return digest
        }
        return nil
    }

    @MainActor
    static func install(installer: URL, source: URL, rotate: Bool, allowSameBuild: Bool = false,
                        run: @escaping (Command) async -> Result<String, ServiceFailure> = Self.run) async -> ServiceFailure? {
        let preflight = await run(preflight(installer: installer, source: source))
        let output: String
        switch preflight {
        case .success(let text): output = text
        case .failure(let failure): return failure
        }
        guard let approval = approvalDigest(in: output) else { return .invalidData }
        switch await run(reviewed(installer: installer, source: source, approval: approval,
                                  rotate: rotate, allowSameBuild: allowSameBuild)) {
        case .success: return nil
        case .failure(let failure): return failure
        }
    }

    /// Preflight only copies and hashes the bundle. It does not show the password dialog.
    static let preflightTimeout: TimeInterval = 120

    static func run(_ command: Command) async -> Result<String, ServiceFailure> {
        let wait = HelperInstallWait.forCommand(command)
        return await Task.detached {
            command.privileged
                ? runPrivileged(command, timeout: wait.processTimeout)
                : runDirect(command, timeout: wait.processTimeout ?? preflightTimeout)
        }.value
    }

    enum ProcessRun: Equatable, Sendable {
        case exited(status: Int32, output: String, errors: String)
        case timedOut
        case launchFailed
    }

    /// Runs a tool. A nil timeout waits until the tool exits and does not stop it.
    /// That is the administrator password dialog: macOS holds it until the person
    /// answers. A tool still running after a bounded timeout is stopped.
    static func execute(_ executable: String, _ arguments: [String], timeout: TimeInterval?) -> ProcessRun {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return .launchFailed }
        let timedOut: Bool
        if let timeout {
            timedOut = finished.wait(timeout: .now() + timeout) == .timedOut
        } else {
            finished.wait()
            timedOut = false
        }
        if timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 2)
            }
            return .timedOut
        }
        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let errorText = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return .exited(status: process.terminationStatus, output: text, errors: errorText)
    }

    static func runDirect(_ command: Command, timeout: TimeInterval) -> Result<String, ServiceFailure> {
        switch execute(command.executable, command.arguments, timeout: timeout) {
        case .exited(0, let text, _): return .success(text)
        case .exited(_, _, let errors):
            if let failure = failure(inInstallerText: errors) { return .failure(failure) }
            return .failure(.unknownStatus)
        case .timedOut: return .failure(.timedOut)
        case .launchFailed: return .failure(.unknownStatus)
        }
    }

    /// The installer's first error line, when stderr came from WattHelperInstaller.
    /// Other failures stay with the caller. `refused` here is the installer's
    /// own case name, not the word in the "WattHelperInstaller refused:" prefix.
    static func failure(inInstallerText text: String) -> ServiceFailure? {
        guard let marker = text.range(of: "WattHelperInstaller refused:") else { return nil }
        let rest = text[marker.upperBound...].drop { $0 == " " || $0 == "\t" }
        let token = String(rest.prefix { $0 != " " && $0 != "\n" && $0 != "\r" && $0 != "(" })
        switch token {
        case "invalidCode": return .untrustedIdentity
        case "olderBuild": return .incompatibleVersion
        case "administratorRequired": return .adminRequired
        case "refused", "approvalMismatch", "unsafeFile": return .invalidData
        default: return nil
        }
    }

    /// macOS shows the standard administrator password dialog. The installer still
    /// re-checks the preflight digest against the staged bytes before it writes.
    static func runPrivileged(_ command: Command, timeout: TimeInterval?) -> Result<String, ServiceFailure> {
        let shell = ([command.executable] + command.arguments).map(shellQuote).joined(separator: " ")
        let escaped = shell
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        return privilegedOutcome(execute("/usr/bin/osascript", ["-e", source], timeout: timeout))
    }

    static func privilegedOutcome(_ run: ProcessRun) -> Result<String, ServiceFailure> {
        switch run {
        case .exited(0, let text, _): return .success(text)
        case .exited(_, _, let errorText):
            if errorText.localizedCaseInsensitiveContains("User canceled")
                || errorText.contains("-128") { return .failure(.cancelled) }
            if let failure = failure(inInstallerText: errorText) { return .failure(failure) }
            return .failure(.adminRequired)
        case .timedOut: return .failure(.timedOut)
        case .launchFailed: return .failure(.unknownStatus)
        }
    }

    private static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// How long Watt waits for one helper install step.
/// The administrator password dialog has no app deadline. A step that does not
/// show that dialog still stops after its own limit.
enum HelperInstallWait: Equatable, Sendable {
    case untilThePersonAnswers
    case bounded(TimeInterval)

    /// Nil leaves the process running until it exits.
    var processTimeout: TimeInterval? {
        switch self {
        case .untilThePersonAnswers: return nil
        case .bounded(let seconds): return seconds
        }
    }

    static func forCommand(_ command: HelperBundleInstall.Command) -> Self {
        command.privileged ? .untilThePersonAnswers : .bounded(HelperBundleInstall.preflightTimeout)
    }

    /// The password dialog does not expire when the clock moves.
    /// A bounded step expires once `now` reaches the start plus its limit.
    func expired(startedAt: TimeInterval, now: TimeInterval) -> Bool {
        switch self {
        case .untilThePersonAnswers:
            return false
        case .bounded(let limit):
            return limit >= 0 && now >= startedAt + limit
        }
    }
}

/// Launch helper update, from the password dialog through cancel, a bounded
/// step ending, and a Settings retry. Callers pass `now`; nothing sleeps here.
struct LaunchHelperUpdateSession: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case waiting(HelperInstallWait)
        case succeeded
        case needsRetry(ServiceFailure)
    }

    private(set) var phase: Phase = .idle
    private var startedAt: TimeInterval?

    var canRetry: Bool {
        if case .needsRetry = phase { return true }
        return false
    }

    var isWaitingOnThePerson: Bool {
        if case .waiting(.untilThePersonAnswers) = phase { return true }
        return false
    }

    mutating func begin(_ wait: HelperInstallWait, now: TimeInterval) {
        phase = .waiting(wait)
        startedAt = now
    }

    mutating func advance(to now: TimeInterval) {
        guard case .waiting(let wait) = phase, let started = startedAt else { return }
        guard wait.expired(startedAt: started, now: now) else { return }
        phase = .needsRetry(.timedOut)
        self.startedAt = nil
    }

    mutating func record(_ failure: ServiceFailure) {
        phase = .needsRetry(failure)
        startedAt = nil
    }

    mutating func finish(_ failure: ServiceFailure?) {
        if let failure {
            record(failure)
            return
        }
        guard case .waiting = phase else { return }
        phase = .succeeded
        startedAt = nil
    }

    mutating func retry(now: TimeInterval) {
        guard canRetry else { return }
        begin(.untilThePersonAnswers, now: now)
    }

    mutating func stop() {
        phase = .idle
        startedAt = nil
    }
}
