import Foundation

public enum WebSocketMessage: Equatable, Sendable {
    case text(String)
    case binary(Data)
}

public protocol WebSocketConnection: Sendable {
    func send(_ message: WebSocketMessage) async throws
    func receive() async throws -> WebSocketMessage
    func close(reason: String) async
    /// Round-trips a protocol-level ping; throws when the peer is gone.
    func ping() async throws
}

public extension WebSocketConnection {
    func ping() async throws {}
}

public protocol WebSocketFactory: Sendable {
    func connect(to url: URL) async throws -> any WebSocketConnection
}

public enum TransportError: Error, LocalizedError, Sendable {
    case invalidURL(String)
    case unsupportedPlatform
    case closed(String)
    case timeout(String)
    case httpError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let s): "Invalid URL: \(s)"
        case .unsupportedPlatform: "URLSession WebSocket transport requires Apple platform"
        case .closed(let r): "Connection closed: \(r)"
        case .timeout(let op): "Timed out waiting for \(op)"
        case .httpError(let code, let body): "HTTP \(code): \(body)"
        }
    }
}

/// Exponential backoff between reconnect attempts, in seconds.
public struct ReconnectPolicy: Sendable {
    public let baseDelay: Double
    public let maxDelay: Double

    public init(baseDelay: Double = 1, maxDelay: Double = 30) {
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
    }

    func sleep(attempt: Int) async throws {
        let delay = min(maxDelay, baseDelay * pow(2, Double(min(attempt, 10))))
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }
}

extension WebSocketConnection {
    /// Runs `work`, closing the socket if it takes too long. Closing makes a blocked `receive()` throw.
    func withDeadline<T>(
        _ seconds: Double,
        waitingFor what: String,
        isolation: isolated (any Actor)? = #isolation,
        _ work: () async throws -> T
    ) async throws -> T {
        let expired = Flag()
        let watchdog = Task { [self] in
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            expired.set()
            await close(reason: "timeout")
        }
        defer { watchdog.cancel() }
        do {
            return try await work()
        } catch {
            throw expired.isSet ? TransportError.timeout(what) : error
        }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// Turns low-level socket errors into text a listener can act on.
public enum ConnectionErrorText {
    /// The server spoke TLS but couldn't prove who it is, so retrying without encryption isn't safe.
    public static func isUntrustedCertificate(_ error: Error) -> Bool {
        #if canImport(Darwin)
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && [
            NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
            NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
        ].contains(ns.code)
        #else
        return false
        #endif
    }

    public static func describe(_ error: Error) -> String {
        if case TransportError.timeout = error { return "The server didn't respond" }
        if case TransportError.closed = error { return "Connection lost" }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain { return "Connection lost" }
        #if canImport(Darwin)
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet: return "You're offline"
            case NSURLErrorNetworkConnectionLost: return "Connection lost"
            case NSURLErrorTimedOut: return "The server didn't respond"
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "Server address not found"
            case NSURLErrorCannotConnectToHost: return "Can't reach the server"
            case NSURLErrorBadServerResponse: return "No Music Assistant server at this address"
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid:
                return "The server's certificate isn't trusted"
            default: break
            }
        }
        #endif
        return error.localizedDescription
    }
}

#if canImport(Darwin)
public final class URLSessionWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(task: URLSessionWebSocketTask) {
        self.task = task
        // The 1 MiB default is too small for a large library or player list.
        task.maximumMessageSize = 64 * 1024 * 1024
        self.task.resume()
    }

    public func send(_ message: WebSocketMessage) async throws {
        switch message {
        case .text(let s):
            try await task.send(.string(s))
        case .binary(let d):
            try await task.send(.data(d))
        }
    }

    public func receive() async throws -> WebSocketMessage {
        let msg = try await task.receive()
        switch msg {
        case .string(let s): return .text(s)
        case .data(let d): return .binary(d)
        @unknown default:
            throw TransportError.closed("Unknown WebSocket frame")
        }
    }

    public func close(reason: String) async {
        task.cancel(with: .normalClosure, reason: reason.data(using: .utf8))
    }

    public func ping() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            // URLSession may call the handler twice when the task dies mid-ping.
            let once = ResumeOnce(cont)
            task.sendPing { error in once.resume(error) }
        }
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }

    func resume(_ error: Error?) {
        let pending = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        if let error { pending?.resume(throwing: error) } else { pending?.resume() }
    }
}

public final class URLSessionWebSocketFactory: WebSocketFactory, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func connect(to url: URL) async throws -> any WebSocketConnection {
        let task = session.webSocketTask(with: url)
        return URLSessionWebSocketConnection(task: task)
    }
}
#endif
