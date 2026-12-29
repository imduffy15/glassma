import Foundation

public enum WebSocketMessage: Equatable, Sendable {
    case text(String)
    case binary(Data)
}

public protocol WebSocketConnection: Sendable {
    func send(_ message: WebSocketMessage) async throws
    func receive() async throws -> WebSocketMessage
    func close(reason: String) async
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

#if canImport(Darwin)
public final class URLSessionWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(task: URLSessionWebSocketTask) {
        self.task = task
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
