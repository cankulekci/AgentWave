import Foundation
import Network

/// A tiny HTTP/1.1 server on 127.0.0.1 with scripted responses and
/// controllable server-sent-event streams.
public final class LocalTestServer: @unchecked Sendable {
    public struct Request: Sendable {
        public var method: String
        public var path: String
        public var query: [String: String]
        /// Header names lowercased.
        public var headers: [String: String]
        public var body: Data

        public var pathOnly: String { path.components(separatedBy: "?").first ?? path }
    }

    public enum Response {
        case json(status: Int, Any)
        case text(status: Int, String, contentType: String)
        case sse(SSEChannel)

        public static func json(_ object: Any) -> Response { .json(status: 200, object) }
        public static func status(_ code: Int) -> Response { .text(status: code, "", contentType: "text/plain") }
    }

    /// One open text/event-stream response.
    public final class SSEChannel: @unchecked Sendable {
        private let lock = NSLock()
        private var connection: NWConnection?
        private var pending = Data()
        public private(set) var isOpen = false
        public private(set) var request: Request?

        public init() {}

        fileprivate func attach(_ connection: NWConnection, request: Request) {
            lock.lock()
            self.connection = connection
            self.request = request
            isOpen = true
            let buffered = pending
            pending = Data()
            lock.unlock()
            if !buffered.isEmpty { connection.send(content: buffered, completion: .contentProcessed { _ in }) }
        }

        private func write(_ text: String) {
            lock.lock()
            guard let connection, isOpen else {
                pending.append(Data(text.utf8))
                lock.unlock()
                return
            }
            lock.unlock()
            connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
        }

        public func push(id: String? = nil, event: String? = nil, data: String) {
            var frame = ""
            if let id { frame += "id: \(id)\n" }
            if let event { frame += "event: \(event)\n" }
            for line in data.components(separatedBy: "\n") { frame += "data: \(line)\n" }
            write(frame + "\n")
        }

        public func comment(_ text: String) { write(": \(text)\n\n") }

        /// Closes the TCP connection as if the server died.
        public func drop() {
            lock.lock()
            let connection = self.connection
            isOpen = false
            self.connection = nil
            lock.unlock()
            connection?.cancel()
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "codexwave.test.server")
    private let lock = NSLock()
    private var recorded: [Request] = []
    private var connections: [NWConnection] = []
    public private(set) var port: UInt16 = 0
    public var handler: @Sendable (Request) -> Response = { _ in .status(404) }

    public var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    public var requests: [Request] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    public init() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        var failed = false
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed, .cancelled: failed = true; ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, !failed, let port = listener.port?.rawValue else {
            throw TestSupportError.listenerFailed
        }
        self.port = port
    }

    public func stop() {
        listener.cancel()
        lock.lock()
        let open = connections
        connections = []
        lock.unlock()
        open.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if error != nil || (isComplete && buffer.isEmpty) {
                connection.cancel()
                return
            }
            if let (request, consumed) = Self.parse(buffer) {
                let rest = buffer.subdata(in: consumed..<buffer.count)
                self.lock.lock()
                self.recorded.append(request)
                let handler = self.handler
                self.lock.unlock()
                switch handler(request) {
                case .sse(let channel):
                    let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-cache\r\nConnection: keep-alive\r\n\r\n"
                    connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in
                        channel.attach(connection, request: request)
                    })
                case .json(let status, let object):
                    let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
                    self.respond(connection, status: status, body: body, contentType: "application/json") {
                        self.read(connection, buffer: rest)
                    }
                case .text(let status, let text, let contentType):
                    self.respond(connection, status: status, body: Data(text.utf8), contentType: contentType) {
                        self.read(connection, buffer: rest)
                    }
                }
            } else if isComplete {
                connection.cancel()
            } else {
                self.read(connection, buffer: buffer)
            }
        }
    }

    private func respond(_ connection: NWConnection, status: Int, body: Data, contentType: String, then: @escaping () -> Void) {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        head += "Content-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: keep-alive\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in then() })
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 500: return "Internal Server Error"
        default: return "Status"
        }
    }

    /// Returns the request and how many bytes it consumed, or nil when incomplete.
    static func parse(_ buffer: Data) -> (Request, Int)? {
        guard let separator = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headText = String(decoding: buffer.subdata(in: 0..<separator.lowerBound), as: UTF8.self)
        var lines = headText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().components(separatedBy: " ")
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = separator.upperBound
        guard buffer.count >= bodyStart + length else { return nil }
        let body = buffer.subdata(in: bodyStart..<(bodyStart + length))
        let target = requestLine[1]
        var query: [String: String] = [:]
        if let components = URLComponents(string: target) {
            for item in components.queryItems ?? [] { query[item.name] = item.value ?? "" }
        }
        let request = Request(method: requestLine[0], path: target, query: query, headers: headers, body: body)
        return (request, bodyStart + length)
    }
}
