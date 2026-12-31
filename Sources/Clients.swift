import Darwin
import Foundation

enum Clients {
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let bin = [
        home.path + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
        "/usr/bin", "/bin", "/usr/sbin", "/sbin"
    ]

    private static func executable(_ provider: Provider) throws -> URL {
        let apps = ["/Applications", home.path + "/Applications"]
        let bundled = apps.flatMap { [
            $0 + "/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            $0 + "/Codex.app/Contents/Resources/codex"
        ] }
        let name = provider.rawValue.lowercased()
        let options = (provider == .codex ? bundled : []) + bin.map { $0 + "/" + name }
        guard let found = options.first(where: FileManager.default.isExecutableFile) else {
            throw UsageError.missing
        }
        return URL(fileURLWithPath: found)
    }

    static func read(_ provider: Provider) -> Result<Reading, UsageError> {
        do {
            let file = try executable(provider)
            switch provider {
            case .codex:
                let data = try request(file, arguments: ["app-server", "--stdio"], provider: provider)
                return .success(try Quotas.codex(data, now: Date()))
            case .claude:
                let data = try request(file, arguments: [
                    "--safe-mode", "--strict-mcp-config", "--no-session-persistence", "--tools", "",
                    "-p", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json"
                ], provider: provider)
                let state = try? Data(contentsOf: home.appendingPathComponent(".claude.json"))
                return .success(try Quotas.claude(data, now: Date(), state: state))
            }
        } catch let error as UsageError {
            return .failure(error)
        } catch is DecodingError {
            return .failure(.invalid)
        } catch {
            return .failure(.unavailable)
        }
    }

    // Each refresh owns its pipes and short-lived subprocess. No shell, prompts or API keys.
    static func request(_ executable: URL, arguments: [String], provider: Provider,
                        timeout: TimeInterval = 20) throws -> Data {
        let child = Process()
        child.executableURL = executable
        child.arguments = arguments
        child.currentDirectoryURL = home
        child.environment = [
            "HOME": home.path, "USER": NSUserName(), "PATH": bin.joined(separator: ":"),
            "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory(), "DISABLE_AUTOUPDATER": "1"
        ]
        let input = Pipe(), output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        let writer = input.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        let reader = output.fileHandleForReading
        defer {
            try? writer.close()
            try? reader.close()
            // Closing stdin normally stops the server. Bound cleanup for unresponsive CLIs.
            for _ in 0..<20 where child.isRunning { usleep(10_000) }
            if child.isRunning {
                child.terminate()
                for _ in 0..<20 where child.isRunning { usleep(10_000) }
                if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            }
        }
        func send(_ line: String) throws {
            try writer.write(contentsOf: Data((line + "\n").utf8))
        }
        switch provider {
        case .codex:
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
            try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"quotabar","title":"QuotaBar","version":"\#(version)"}}}"#)
        case .claude:
            try send(#"{"type":"control_request","request_id":"init","request":{"subtype":"initialize"}}"#)
            try send(#"{"type":"control_request","request_id":"quota","request":{"subtype":"get_usage","skip_behaviors":true}}"#)
            try writer.close()
        }

        var buffer = Data()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while ProcessInfo.processInfo.systemUptime < deadline {
            let ready = poll(&descriptor, 1, 150)
            if ready < 0 && errno != EINTR { throw UsageError.unavailable }
            guard ready > 0 else { continue }
            let chunk = reader.availableData
            guard !chunk.isEmpty else { throw UsageError.unavailable }
            buffer.append(chunk)
            guard buffer.count < 4 * 1024 * 1024 else { throw UsageError.invalid }
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                guard let msg = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                let response: Any?
                switch provider {
                case .codex:
                    guard let id = msg["id"] as? Int else { continue }
                    guard msg["error"] == nil else { throw UsageError.unavailable }
                    if id == 1 {
                        try send(#"{"method":"initialized"}"#)
                        try send(#"{"id":2,"method":"account/rateLimits/read"}"#)
                        continue
                    }
                    guard id == 2 else { continue }
                    response = msg["result"]
                case .claude:
                    guard msg["type"] as? String == "control_response",
                          let reply = msg["response"] as? [String: Any],
                          reply["request_id"] as? String == "quota" else { continue }
                    guard reply["subtype"] as? String == "success" else { throw UsageError.unavailable }
                    response = reply["response"]
                }
                guard let payload = response as? [String: Any] else { throw UsageError.invalid }
                return try JSONSerialization.data(withJSONObject: payload)
            }
        }
        throw UsageError.timeout
    }
}
