import Foundation

/// Explicit release endpoints and trust are supplied by validated release configuration.
@MainActor
final class ProductionUpdateSource: UpdateSource {
    static let manifestLimit = 1024 * 1024
    static let archiveLimit = 256 * 1024 * 1024
    private let manifestURL: URL
    private let artifactURL: URL
    private let trust: UpdateTrust
    private let configuration: URLSessionConfiguration
    private let deadline: TimeInterval

    private let timing: any UpdateTransferTiming

    init(manifestURL: URL, artifactURL: URL, trust: UpdateTrust,
         configuration: URLSessionConfiguration = .ephemeral, deadline: TimeInterval = 60,
         timing: any UpdateTransferTiming = DispatchUpdateTransferTiming()) throws {
        guard Self.validURL(manifestURL), Self.validURL(artifactURL), deadline.isFinite, deadline > 0, deadline <= 300 else {
            throw ServiceFailure.invalidData
        }
        self.manifestURL = manifestURL; self.artifactURL = artifactURL; self.trust = trust
        self.configuration = configuration; self.deadline = deadline; self.timing = timing
    }
    fileprivate static func validURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil, url.query == nil,
              url.port == nil || url.port == 443 else { return false }
        return true
    }
    func check() async throws -> SignedUpdate? {
        let result = try await fetch(manifestURL, limit: Self.manifestLimit, allowNoContent: true, progress: nil)
        guard let bytes = result else { return nil }
        do {
            let release = try JSONDecoder().decode(SignedUpdate.self, from: bytes)
            _ = try trust.authenticate(release)
            return release
        } catch {
            let reason = error as? ServiceFailure ?? .invalidData
            UpdateDiagnostics.record(error, as: reason, during: "manifest")
            throw reason
        }
    }
    func download(_ release: SignedUpdate) async throws -> Data {
        try await download(release, progress: { _ in /* This convenience overload does not require progress reporting. */ })
    }
    func download(_ release: SignedUpdate, progress: @escaping @MainActor (UpdateDownloadProgress) -> Void) async throws -> Data {
        let manifest = try trust.authenticate(release)
        try trust.requireCompatible(manifest)
        guard let bytes = try await fetch(artifactURL, limit: Self.archiveLimit, allowNoContent: false, progress: progress) else {
            throw ServiceFailure.invalidData
        }
        try trust.authenticate(bytes, manifest: manifest)
        return bytes
    }
    private var activeTransfer: BoundedUpdateTransfer?

    private func fetch(_ url: URL, limit: Int, allowNoContent: Bool,
                       progress: (@MainActor (UpdateDownloadProgress) -> Void)?) async throws -> Data? {
        try Task.checkCancellation()
        let relay = UpdateProgressRelay(callback: progress)
        let transfer = BoundedUpdateTransfer(url: url, limit: limit, allowNoContent: allowNoContent,
                                             configuration: configuration, deadline: deadline, timing: timing,
                                             progress: { relay.report($0) })
        activeTransfer = transfer
        defer { activeTransfer = nil }
        do {
            let result = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in transfer.start(continuation) }
            } onCancel: { transfer.cancel() }
            relay.finish(bytes: result?.count)
            return result
        } catch { relay.finish(bytes: nil); throw error }
    }
}

@MainActor
private final class UpdateProgressRelay {
    private let callback: (@MainActor (UpdateDownloadProgress) -> Void)?
    private var finished = false
    private var received: Int64 = -1
    init(callback: (@MainActor (UpdateDownloadProgress) -> Void)?) { self.callback = callback }
    func report(_ value: UpdateDownloadProgress) {
        guard !finished, value.isValid, value.received > received else { return }
        received = value.received; callback?(value)
    }
    func finish(bytes: Int?) {
        finished = true
        if let bytes, bytes > 0 { callback?(UpdateDownloadProgress(received: Int64(bytes), total: Int64(bytes))) }
    }
}

/// Resume the caller before invalidating the session, and invalidate off the caller.
/// `invalidateAndCancel` waits for the delegate queue. Calling it on that queue
/// before resume never returns, so a finished manifest leaves the check in `.checking`.
enum UpdateTransferCompletion {
    static func deliver(resume: () -> Void, invalidate: @escaping @Sendable () -> Void) {
        resume()
        DispatchQueue.global(qos: .utility).async(execute: invalidate)
    }
}

/// Deadline for one manifest or archive transfer. Tests advance a fake clock.
/// Production uses the process clock.
protocol UpdateTransferTiming: AnyObject, Sendable {
    func schedule(after delay: TimeInterval, execute: @escaping @Sendable () -> Void) -> UUID
    func cancel(_ id: UUID)
}

final class DispatchUpdateTransferTiming: UpdateTransferTiming, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: DispatchWorkItem] = [:]

    func schedule(after delay: TimeInterval, execute: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        let item = DispatchWorkItem { [weak self] in
            self?.take(id)
            execute()
        }
        lock.lock()
        items[id] = item
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: item)
        return id
    }

    func cancel(_ id: UUID) {
        take(id)?.cancel()
    }

    private func take(_ id: UUID) -> DispatchWorkItem? {
        lock.lock()
        let item = items.removeValue(forKey: id)
        lock.unlock()
        return item
    }
}

/// All mutable state is protected by lock, including cancellation before start and final delivery.
private final class BoundedUpdateTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let url: URL
    private let limit: Int
    private let allowNoContent: Bool
    private let configuration: URLSessionConfiguration
    private let deadline: TimeInterval
    private let timing: any UpdateTransferTiming
    private let progress: (@MainActor (UpdateDownloadProgress) -> Void)?
    private var session: URLSession?
    private var continuation: CheckedContinuation<Data?, Error>?
    private var timer: UUID?
    private var done = false
    private var cancelled = false
    private var responseAccepted = false
    private var noContent = false
    private var expected: Int64 = -1
    private var redirects = 0
    private var bytes = Data()

    init(url: URL, limit: Int, allowNoContent: Bool, configuration: URLSessionConfiguration, deadline: TimeInterval,
         timing: any UpdateTransferTiming, progress: (@MainActor (UpdateDownloadProgress) -> Void)?) {
        self.url = url; self.limit = limit; self.allowNoContent = allowNoContent
        self.configuration = configuration.copy() as! URLSessionConfiguration
        self.deadline = deadline; self.timing = timing; self.progress = progress
    }
    func start(_ continuation: CheckedContinuation<Data?, Error>) {
        lock.lock()
        if cancelled { lock.unlock(); continuation.resume(throwing: ServiceFailure.cancelled); return }
        self.continuation = continuation
        configuration.timeoutIntervalForRequest = deadline; configuration.timeoutIntervalForResource = deadline
        configuration.urlCache = nil; configuration.httpCookieStorage = nil; configuration.urlCredentialStorage = nil
        // One callback at a time. The lock covers the bytes and the continuation.
        // A wider queue would let didReceive and didComplete overlap that snapshot.
        // Resume happens off this queue, after the lock is released, so
        // invalidateAndCancel cannot wait for the callback that is trying to resume.
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: deadline)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        timer = timing.schedule(after: deadline) { [weak self] in
            UpdateDiagnostics.timedOut("request")
            self?.finish(.failure(ServiceFailure.timedOut))
        }
        let task = session.dataTask(with: request)
        lock.unlock()
        task.resume()
        UpdateDiagnostics.requestStarted(host: url.host ?? "unknown")
    }
    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        finish(.failure(ServiceFailure.cancelled))
    }
    private func finish(_ result: Result<Data?, Error>) {
        lock.lock()
        guard !done, let continuation else { lock.unlock(); return }
        done = true; self.continuation = nil
        let session = self.session; self.session = nil
        if let timer { timing.cancel(timer) }
        self.timer = nil
        lock.unlock()
        let label: String
        switch result {
        case .success(let data): label = data == nil ? "empty" : "bytes"
        case .failure(let error): label = (error as? ServiceFailure)?.rawValue ?? "error"
        }
        UpdateDiagnostics.finished(label)
        // Resume on the main queue, then tear the session down off this queue.
        // invalidateAndCancel waits for the delegate queue, so calling it here
        // never returns and the check stays in .checking. Resuming on the
        // delegate thread can also drop the main-actor continuation.
        let resumed = Self.sendableResult(result)
        UpdateTransferCompletion.deliver {
            if Thread.isMainThread {
                switch resumed {
                case .success(let data): continuation.resume(returning: data)
                case .failure(let failure): continuation.resume(throwing: failure)
                }
            } else {
                DispatchQueue.main.async {
                    switch resumed {
                    case .success(let data): continuation.resume(returning: data)
                    case .failure(let failure): continuation.resume(throwing: failure)
                    }
                }
            }
        } invalidate: {
            session?.invalidateAndCancel()
        }
    }

    private static func sendableResult(_ result: Result<Data?, Error>) -> Result<Data?, ServiceFailure> {
        switch result {
        case .success(let data): return .success(data)
        case .failure(let error):
            if let failure = error as? ServiceFailure { return .failure(failure) }
            if error is CancellationError { return .failure(.cancelled) }
            return .failure(UpdateFailureClassification.transport(error))
        }
    }
    func urlSession(_ _: URLSession, task _: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        lock.lock()
        redirects += 1
        let candidate = request.url
        let allowed = !done && redirects <= 3 && candidate?.scheme == "https" && candidate?.host?.lowercased() == url.host?.lowercased()
            && (candidate?.port ?? 443) == (url.port ?? 443) && candidate?.user == nil && candidate?.password == nil
            && candidate?.query == nil && candidate?.fragment == nil
        lock.unlock()
        completionHandler(allowed ? request : nil)
        if !allowed {
            UpdateDiagnostics.record(UpdateResponseRejection(status: response.statusCode), as: .invalidData, during: "redirect")
            finish(.failure(ServiceFailure.invalidData))
        }
    }
    func urlSession(_ _: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        guard !done, let http = response as? HTTPURLResponse, let finalURL = http.url,
              finalURL.scheme == "https", finalURL.host?.lowercased() == url.host?.lowercased(),
              (finalURL.port ?? 443) == (url.port ?? 443),
              http.statusCode == 200 || (allowNoContent && http.statusCode == 204),
              http.value(forHTTPHeaderField: "Content-Encoding").map({ $0.lowercased() == "identity" }) ?? true,
              response.expectedContentLength <= Int64(limit) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            lock.unlock(); completionHandler(.cancel)
            UpdateDiagnostics.response(status: status)
            UpdateDiagnostics.record(UpdateResponseRejection(status: status), as: .invalidData, during: "response")
            finish(.failure(ServiceFailure.invalidData)); return
        }
        let status = http.statusCode
        expected = response.expectedContentLength; noContent = http.statusCode == 204; responseAccepted = true
        lock.unlock(); completionHandler(.allow)
        UpdateDiagnostics.response(status: status)
    }
    func urlSession(_ _: URLSession, dataTask _: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        guard responseAccepted, !noContent, data.count <= limit - bytes.count else {
            lock.unlock(); finish(.failure(ServiceFailure.invalidData)); return
        }
        bytes.append(data)
        let received = Int64(bytes.count)
        let total = expected > 0 ? expected : Int64(limit)
        guard received <= total else { lock.unlock(); finish(.failure(ServiceFailure.invalidData)); return }
        let progress = self.progress
        lock.unlock()
        if let progress { Task { @MainActor in progress(UpdateDownloadProgress(received: received, total: total)) } }
    }
    func urlSession(_ _: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let accepted = responseAccepted
        let noContent = self.noContent
        let bytes = self.bytes
        let expected = self.expected
        let alreadyDone = done
        lock.unlock()
        if alreadyDone { return }
        if let error {
            let reason = UpdateFailureClassification.transport(error)
            UpdateDiagnostics.record(error, as: reason, during: "transfer")
            finish(.failure(reason))
        } else if !accepted || (expected >= 0 && !noContent && expected != bytes.count) {
            finish(.failure(ServiceFailure.invalidData))
        } else { finish(.success(noContent ? nil : bytes)) }
    }
}
