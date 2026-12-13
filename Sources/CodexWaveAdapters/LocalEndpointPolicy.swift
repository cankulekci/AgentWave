import Foundation

/// CodexWave only ever talks to software on this Mac. Anything that is not a
/// loopback address or a Unix socket is refused before a connection is opened.
public enum LocalEndpointPolicy {
    public static let rejectionMessage = "remote endpoints are not allowed"
    public static let rejection = AdapterHealth.incompatible(rejectionMessage)

    private static let allowedSchemes: Set<String> = ["http", "https", "ws", "wss"]
    private static let allowedHosts: Set<String> = ["127.0.0.1", "::1", "localhost"]

    public static func isLoopbackHost(_ host: String) -> Bool {
        var name = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.hasPrefix("["), name.hasSuffix("]") {
            name = String(name.dropFirst().dropLast())
        }
        if name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty else { return false }
        if allowedHosts.contains(name) { return true }
        return name.hasSuffix(".localhost")
    }

    public static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "unix" || scheme == "http+unix" { return true }
        guard allowedSchemes.contains(scheme) else { return false }
        guard let host = url.host, !host.isEmpty else { return false }
        return isLoopbackHost(host)
    }

    /// Returns the URL unchanged when local; throws `AdapterError.remoteEndpoint` otherwise.
    @discardableResult
    public static func validate(_ url: URL) throws -> URL {
        guard isAllowed(url) else { throw AdapterError.remoteEndpoint }
        return url
    }

    /// Health for an endpoint discovered in a manifest: `nil` when it may be used.
    public static func health(for url: URL) -> AdapterHealth? {
        isAllowed(url) ? nil : rejection
    }
}
