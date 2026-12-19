import Foundation
import Darwin

/// Only provider control requests. No chat messages, shell evaluation or account files.
enum QuotaCLI {
    static let customCommandKey = "customProviderCommand"

    static func executable(_ name: String) -> URL? {
        guard !name.isEmpty else { return nil }
        let fm = FileManager.default
        if name.hasPrefix("/") || name.hasPrefix("~") {
            let expanded = (name as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            var directory: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &directory)
                && !directory.boolValue && fm.isExecutableFile(atPath: url.path) ? url : nil
        }
        let home = fm.homeDirectoryForCurrentUser.path
        var paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }.map(String.init)
        paths += [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
                  home + "/.bun/bin", home + "/.volta/bin", "/Applications/Codex.app/Contents/Resources"]
        let nvm = home + "/.nvm/versions/node"
        let versions = (try? fm.contentsOfDirectory(atPath: nvm)) ?? []
        paths += versions.sorted { $0.localizedStandardCompare($1) == .orderedDescending }.map { nvm + "/" + $0 + "/bin" }
        return paths.lazy.map { URL(fileURLWithPath: $0).appending(path: name) }
            .first {
                var directory: ObjCBool = false
                return fm.fileExists(atPath: $0.path, isDirectory: &directory)
                    && !directory.boolValue && fm.isExecutableFile(atPath: $0.path)
            }
    }

    static func read(_ model: Provider) -> Quota {
        read(model, customCommand: UserDefaults.standard.string(forKey: customCommandKey))
    }

    static func read(_ model: Provider, customCommand: String?) -> Quota {
        guard !Task.isCancelled else { return Quota() }
        if model == .custom {
            let raw = (customCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return Quota(issue: "Set command in Settings") }
            guard let url = executable(raw) else { return Quota(issue: "Custom CLI missing") }
            do { return try request(model, url: url) }
            catch QuotaError.unavailable { return Quota(issue: "No quota reported") }
            catch QuotaError.timeout { return Quota(issue: "Request timed out") }
            catch { return Quota(issue: "Invalid JSON output") }
        }
        let name = model.quotaExecutable
        guard let url = executable(name) else { return Quota(issue: "\(name) CLI missing") }
        do { return try request(model, url: url) }
        catch QuotaError.unavailable { return Quota(issue: "No quota reported") }
        catch QuotaError.timeout { return Quota(issue: "Request timed out") }
        catch { return Quota(issue: "Check \(name) sign-in or version") }
    }

    private static func isOneShotJSON(_ model: Provider) -> Bool {
        switch model {
        case .codex, .claude: false
        case .antigravity, .copilot, .gemini, .opencode, .amp, .custom: true
        }
    }

    static func request(_ model: Provider, url: URL, timeout: TimeInterval = 18) throws -> Quota {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = url
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = url.deletingLastPathComponent().path + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        switch model {
        case .codex: process.arguments = ["app-server", "--listen", "stdio://"]
        case .claude:
            process.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                                 "--verbose", "--no-session-persistence", "--settings", #"{"disableAllHooks":true}"#,
                                 "--strict-mcp-config", "--tools", ""]
            env["ENABLE_CLAUDEAI_MCP_SERVERS"] = "false"
            env["CLAUDE_CODE_AUTO_CONNECT_IDE"] = "0"
            env["CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL"] = "1"
        case .antigravity: process.arguments = ["usage", "--json"]
        case .copilot: process.arguments = ["api", "/copilot_internal/user"]
        case .gemini: process.arguments = ["usage", "--json"]
        case .opencode: process.arguments = ["stats", "--days", "7", "--json"]
        case .amp: process.arguments = ["usage", "--json"]
        case .custom: process.arguments = []
        }
        process.environment = env
        try Task.checkCancellation()
        try process.run()
        let writer = input.fileHandleForWriting
        let fd = output.fileHandleForReading.fileDescriptor
        defer {
            try? writer.close()
            if process.isRunning { process.terminate() }
            // Some CLI releases handle SIGTERM by waiting for a control message.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        func send(_ line: String) throws { try writer.write(contentsOf: Data((line + "\n").utf8)) }
        if model == .codex {
            try send(#"{"method":"initialize","id":1,"params":{"clientInfo":{"name":"token_sidebar","title":"Token Sidebar","version":"1.0"}}}"#)
        } else if model == .claude {
            try send(#"{"type":"control_request","request_id":"1","request":{"subtype":"initialize"}}"#)
        } else { try writer.close() }

        // Bound both wait time and memory, even when a CLI emits unrelated events.
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var bytes = [UInt8](repeating: 0, count: 16384)
        var pending = Data()
        var initialized = false
        var pollFD = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            let status = poll(&pollFD, 1, 200)
            if status < 0 && errno != EINTR { throw QuotaError.malformed }
            if status <= 0 { continue }
            let count = Darwin.read(fd, &bytes, bytes.count)
            guard count >= 0 else { throw QuotaError.malformed }
            pending.append(contentsOf: bytes.prefix(count))
            guard pending.count < 4_194_304 else { throw QuotaError.malformed }
            if isOneShotJSON(model) {
                if count > 0 { continue }
                guard let obj = try JSONSerialization.jsonObject(with: pending) as? QuotaParser.JSON else { throw QuotaError.malformed }
                return try QuotaParser.parse(model, obj)
            }
            if count == 0 { pending.append(10) }
            while let end = pending.firstIndex(of: 10) {
                let line = pending[..<end]
                pending.removeSubrange(...end)
                guard let obj = try? JSONSerialization.jsonObject(with: line) as? QuotaParser.JSON else { continue }
                if model == .codex, let id = obj["id"] as? Int {
                    guard let result = obj["result"] as? QuotaParser.JSON else { throw QuotaError.unavailable }
                    if id == 1, !initialized {
                        initialized = true
                        try send(#"{"method":"initialized"}"#)
                        try send(#"{"method":"account/rateLimits/read","id":2,"params":null}"#)
                    } else if id == 2, initialized { return try QuotaParser.parse(model, result) }
                } else if model == .claude, obj["type"] as? String == "control_response",
                          let response = obj["response"] as? QuotaParser.JSON {
                    guard response["subtype"] as? String == "success" else { throw QuotaError.unavailable }
                    if response["request_id"] as? String == "1", !initialized {
                        initialized = true
                        try send(#"{"type":"control_request","request_id":"2","request":{"subtype":"get_usage"}}"#)
                    } else if response["request_id"] as? String == "2", initialized,
                              let result = response["response"] as? QuotaParser.JSON {
                        return try QuotaParser.parse(model, result)
                    }
                }
            }
            if count == 0 { throw QuotaError.malformed }
        }
        throw QuotaError.timeout
    }
}
