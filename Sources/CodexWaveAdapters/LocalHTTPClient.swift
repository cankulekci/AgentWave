import Foundation

/// One server-sent event.
public struct SSEEvent: Equatable, Sendable {
    public var id: String?
    public var event: String?
    public var data: String

    public init(id: String? = nil, event: String? = nil, data: String) {
        self.id = id
        self.event = event
        self.data = data
    }

    public var jsonObject: [String: Any]? {
        guard let bytes = data.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { return nil }
        return object
    }
}

/// Incremental text/event-stream parser. Feed it one line at a time (without
/// the terminator); a blank line dispatches the pending event.
public struct SSEParser: Sendable {
    private var id: String?
    private var event: String?
    private var dataLines: [String] = []
    private var sawField = false
    /// The last `id:` seen, for `Last-Event-ID` on reconnect.
    public private(set) var lastEventID: String?

    public init() {}

    public mutating func feed(line: String) -> SSEEvent? {
        if line.isEmpty {
            defer { id = nil; event = nil; dataLines = []; sawField = false }
            guard sawField else { return nil }
            return SSEEvent(id: id ?? lastEventID, event: event, data: dataLines.joined(separator: "\n"))
        }
        if line.hasPrefix(":") { return nil }
        let field: String
        let value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[line.startIndex..<colon])
            var rest = line[line.index(after: colon)...]
            if rest.hasPrefix(" ") { rest = rest.dropFirst() }
            value = String(rest)
        } else {
            field = line
            value = ""
        }
        switch field {
        case "id":
            guard !value.contains("\u{0}") else { return nil }
            id = value
            lastEventID = value
            sawField = true
        case "event":
            event = value
            sawField = true
        case "data":
            dataLines.append(value)
            sawField = true
        case "retry":
            break
        default:
            break
        }
        return nil
    }
}

public enum LocalHTTPError: Error, Equatable, Sendable, LocalizedError {
    case remoteEndpoint
    case notHTTP
    case status(Int)
    case invalidJSON
    case streamClosed

    public var errorDescription: String? {
        switch self {
        case .remoteEndpoint: return LocalEndpointPolicy.rejectionMessage
        case .notHTTP: return "the endpoint did not answer with HTTP"
        case .status(let code): return "the endpoint answered with HTTP \(code)"
        case .invalidJSON: return "the endpoint returned invalid JSON"
        case .streamClosed: return "the event stream closed"
        }
    }
}

/// `URLSession` for loopback services: ephemeral, no cookies, no credential
/// persistence, no cache. Every URL passes `LocalEndpointPolicy` first.
public final class LocalHTTPClient: @unchecked Sendable {
    public let session: URLSession

    public init(session: URLSession = LocalHTTPClient.makeSession()) {
        self.session = session
    }

    public static func makeSession(requestTimeout: TimeInterval = 10) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.waitsForConnectivity = false
        configuration.allowsCellularAccess = false
        configuration.allowsExpensiveNetworkAccess = false
        configuration.allowsConstrainedNetworkAccess = false
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = 60 * 60 * 24 * 7
        configuration.httpAdditionalHeaders = ["User-Agent": "CodexWave"]
        return URLSession(configuration: configuration)
    }

    public func makeRequest(_ method: String, _ url: URL, headers: [String: String] = [:],
                            body: Data? = nil, contentType: String? = nil) throws -> URLRequest {
        var request = URLRequest(url: try LocalEndpointPolicy.validate(url))
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body {
            request.httpBody = body
            request.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LocalHTTPError.notHTTP }
        return (data, http)
    }

    public func json(_ method: String, _ url: URL, headers: [String: String] = [:],
                     body: Data? = nil, contentType: String? = nil) async throws -> Any {
        let request = try makeRequest(method, url, headers: headers, body: body, contentType: contentType)
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else { throw LocalHTTPError.status(response.statusCode) }
        guard !data.isEmpty else { return [String: Any]() }
        guard let object = try? JSONSerialization.jsonObject(with: data) else { throw LocalHTTPError.invalidJSON }
        return object
    }

    public func getJSON(_ url: URL, headers: [String: String] = [:]) async throws -> Any {
        try await json("GET", url, headers: headers)
    }

    public func postJSON(_ url: URL, body: Any, headers: [String: String] = [:]) async throws -> Any {
        let data = try JSONSerialization.data(withJSONObject: body)
        return try await json("POST", url, headers: headers, body: data, contentType: "application/json")
    }

    public func postForm(_ url: URL, fields: [String: String], headers: [String: String] = [:]) async throws -> Any {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = fields.keys.sorted().compactMap { key -> String? in
            guard let name = key.addingPercentEncoding(withAllowedCharacters: allowed),
                  let value = fields[key]?.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            return "\(name)=\(value)"
        }.joined(separator: "&")
        return try await json("POST", url, headers: headers, body: Data(encoded.utf8),
                              contentType: "application/x-www-form-urlencoded")
    }

    /// Opens a text/event-stream and yields frames until the server closes the
    /// connection or the consumer cancels.
    public func events(_ url: URL, headers: [String: String] = [:], lastEventID: String? = nil) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = try self.makeRequest("GET", url, headers: headers)
                    request.timeoutInterval = 60 * 60 * 24 * 7
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                    if let lastEventID { request.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID") }
                    let (bytes, response) = try await self.session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw LocalHTTPError.notHTTP }
                    guard (200..<300).contains(http.statusCode) else { throw LocalHTTPError.status(http.statusCode) }
                    var parser = SSEParser()
                    var line: [UInt8] = []
                    for try await byte in bytes {
                        if byte == 0x0A {
                            if line.last == 0x0D { line.removeLast() }
                            if let event = parser.feed(line: String(decoding: line, as: UTF8.self)) {
                                continuation.yield(event)
                            }
                            line.removeAll(keepingCapacity: true)
                        } else {
                            line.append(byte)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Thin wrapper over `URLSessionWebSocketTask` with JSON helpers. Only loopback URLs.
public final class LocalWebSocketClient: @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(url: URL, session: URLSession = LocalHTTPClient.makeSession(), headers: [String: String] = [:]) throws {
        var request = URLRequest(url: try LocalEndpointPolicy.validate(url))
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 60 * 60 * 24 * 7
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        task = session.webSocketTask(with: request)
    }

    public func connect() { task.resume() }

    public func sendText(_ text: String) async throws {
        try await task.send(.string(text))
    }

    public func sendJSON(_ object: Any) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        try await sendText(String(decoding: data, as: UTF8.self))
    }

    public func receiveText() async throws -> String {
        switch try await task.receive() {
        case .string(let text): return text
        case .data(let data): return String(decoding: data, as: UTF8.self)
        @unknown default: throw LocalHTTPError.invalidJSON
        }
    }

    public func receiveJSON() async throws -> Any {
        let text = try await receiveText()
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { throw LocalHTTPError.invalidJSON }
        return object
    }

    /// Text frames until the socket closes. Cancelling the consumer closes the socket.
    public func messages() -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let pump = Task {
                do {
                    while !Task.isCancelled {
                        continuation.yield(try await self.receiveText())
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                pump.cancel()
                self.close()
            }
        }
    }

    public func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}

/// Decodes a JSON text frame to a dictionary; anything else is `nil`.
func jsonDictionary(_ text: String) -> [String: Any]? {
    guard let data = text.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return object
}
