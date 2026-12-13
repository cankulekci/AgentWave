import CodexWaveCore
import CodexWaveTestSupport
import XCTest
@testable import CodexWaveAdapters

final class LocalEndpointPolicyTests: XCTestCase {
    func testAcceptsLoopbackAndUnixEndpoints() {
        for text in ["http://127.0.0.1:3001/api", "http://localhost:8080", "http://[::1]:3773/ws", "ws://app.localhost/events",
                     "https://LOCALHOST/", "wss://127.0.0.1:1/x", "unix:/tmp/orca.sock"] {
            let url = URL(string: text)!
            XCTAssertTrue(LocalEndpointPolicy.isAllowed(url), text)
            XCTAssertNil(LocalEndpointPolicy.health(for: url), text)
            XCTAssertNoThrow(try LocalEndpointPolicy.validate(url), text)
        }
    }

    func testRejectsEverythingElse() {
        for text in ["http://192.168.1.5:3001", "https://example.com", "http://0.0.0.0:3001", "http://127.0.0.2/", "http://10.0.0.1",
                     "http://localhost.evil.com/", "http://evil-localhost/", "ftp://127.0.0.1/", "file:///etc/passwd", "http://"] {
            let url = URL(string: text)!
            XCTAssertFalse(LocalEndpointPolicy.isAllowed(url), text)
            XCTAssertEqual(LocalEndpointPolicy.health(for: url), .incompatible("remote endpoints are not allowed"), text)
            XCTAssertThrowsError(try LocalEndpointPolicy.validate(url), text) { error in
                XCTAssertEqual(error as? AdapterError, .remoteEndpoint)
            }
        }
    }

    func testHTTPClientRefusesRemoteURLBeforeConnecting() {
        let client = LocalHTTPClient()
        XCTAssertThrowsError(try client.makeRequest("GET", URL(string: "https://example.com/api")!)) { error in
            XCTAssertEqual(error as? AdapterError, .remoteEndpoint)
        }
        XCTAssertThrowsError(try LocalWebSocketClient(url: URL(string: "wss://example.com/ws")!))
    }

    func testTransportsRefuseRemoteBaseURLs() {
        XCTAssertThrowsError(try LocalT3Transport(baseURL: URL(string: "http://192.168.0.2:3773")!))
        XCTAssertThrowsError(try LocalSupersetTransport(endpoint: URL(string: "http://superset.example:4000")!, token: "t"))
    }

    func testSSEParserHandlesMultilineDataCommentsAndIds() {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ": keep-alive"))
        XCTAssertNil(parser.feed(line: ""))
        XCTAssertNil(parser.feed(line: "id: 7"))
        XCTAssertNil(parser.feed(line: "event: session_updated"))
        XCTAssertNil(parser.feed(line: "data: {\"a\":"))
        XCTAssertNil(parser.feed(line: "data:1}"))
        let event = parser.feed(line: "")
        XCTAssertEqual(event, SSEEvent(id: "7", event: "session_updated", data: "{\"a\":\n1}"))
        XCTAssertEqual(parser.lastEventID, "7")
        // A heartbeat without an id inherits none and still dispatches.
        XCTAssertNil(parser.feed(line: "event: heartbeat"))
        XCTAssertNil(parser.feed(line: "data: {}"))
        let heartbeat = parser.feed(line: "")
        XCTAssertEqual(heartbeat?.event, "heartbeat")
        XCTAssertEqual(heartbeat?.jsonObject?.count, 0)
    }

    func testEngineMappingRecognizesProviderNamesAndInstanceIDs() {
        XCTAssertEqual(EngineMapping.integration(for: "claude-code"), .claude)
        XCTAssertEqual(EngineMapping.integration(for: "Codex"), .codex)
        XCTAssertEqual(EngineMapping.integration(for: "codex-work"), .codex)
        XCTAssertEqual(EngineMapping.integration(for: "agy"), .antigravity)
        XCTAssertEqual(EngineMapping.integration(for: "opencode-v2"), .opencode)
        XCTAssertNil(EngineMapping.integration(for: "amp"))
        XCTAssertNil(EngineMapping.integration(for: nil))
    }
}
