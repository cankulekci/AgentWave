import Foundation

public enum PiHookInstallStatus: Equatable, Sendable {
    case notInstalled
    case installed
    case needsUpdate
    case conflict
}

public enum PiHookEditError: LocalizedError, Equatable, Sendable {
    case existingFileNotManaged

    public var errorDescription: String? {
        switch self {
        case .existingFileNotManaged:
            return "The Pi extension file already exists and is not managed by CodexWave. It was left unchanged."
        }
    }
}

public enum PiLifecycleHook {
    public static let fileName = "codexwave.ts"
    private static let marker = "// CodexWave Pi lifecycle bridge — managed file, version 1"

    public static var defaultExtensionURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".pi", isDirectory: true)
            .appendingPathComponent("agent", isDirectory: true)
            .appendingPathComponent("extensions", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    public static func source(hookPath: String) -> String {
        let pathLiteral = javascriptStringLiteral(hookPath)
        return """
        \(marker)
        import { execFile } from "node:child_process";
        import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

        const codexWaveHook = \(pathLiteral);
        type CodexWaveEvent =
            | "codexwave-agent-start"
            | "codexwave-agent-settled"
            | "codexwave-session-shutdown";

        function signal(type: CodexWaveEvent, ctx: ExtensionContext): Promise<void> {
            const payload = JSON.stringify({
                type,
                agent: "pi",
                pid: process.pid,
                cwd: ctx.cwd,
            });

            return new Promise((resolve) => {
                execFile(codexWaveHook, [payload], { timeout: 2000 }, () => resolve());
            });
        }

        export default function (pi: ExtensionAPI) {
            let active = false;

            pi.on("agent_start", async (_event, ctx) => {
                if (active) return;
                active = true;
                await signal("codexwave-agent-start", ctx);
            });

            pi.on("agent_settled", async (_event, ctx) => {
                if (!active) return;
                active = false;
                await signal("codexwave-agent-settled", ctx);
            });

            pi.on("session_shutdown", async (_event, ctx) => {
                if (!active) return;
                active = false;
                await signal("codexwave-session-shutdown", ctx);
            });
        }

        """
    }

    public static func status(contents: String?, hookPath: String) -> PiHookInstallStatus {
        guard let contents else { return .notInstalled }
        guard contents.contains(marker) else { return .conflict }
        return contents == source(hookPath: hookPath) ? .installed : .needsUpdate
    }

    @discardableResult
    public static func install(
        at url: URL = defaultExtensionURL,
        hookPath: String,
        fileManager: FileManager = .default
    ) throws -> Bool {
        let existing = fileManager.fileExists(atPath: url.path)
            ? try String(contentsOf: url, encoding: .utf8)
            : nil
        switch status(contents: existing, hookPath: hookPath) {
        case .installed:
            return false
        case .conflict:
            throw PiHookEditError.existingFileNotManaged
        case .notInstalled, .needsUpdate:
            break
        }

        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try source(hookPath: hookPath).write(to: url, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }

    @discardableResult
    public static func remove(
        at url: URL = defaultExtensionURL,
        fileManager: FileManager = .default
    ) throws -> Bool {
        guard fileManager.fileExists(atPath: url.path) else { return false }
        let existing = try String(contentsOf: url, encoding: .utf8)
        guard existing.contains(marker) else {
            throw PiHookEditError.existingFileNotManaged
        }
        try fileManager.removeItem(at: url)
        return true
    }

    private static func javascriptStringLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let literal = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return literal
    }
}
