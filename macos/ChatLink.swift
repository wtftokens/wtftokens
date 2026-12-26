import AppKit

struct ChatBurst: Decodable {
    let tokens: UInt64
    let id, title: String?
    let helper: Bool
    var reason: String? = nil

    // Provider data may only select a UUID, never an executable, URL or command.
    var destination: String? {
        guard let id, let parsed = UUID(uuidString: id), parsed.uuidString.lowercased() == id.lowercased() else { return nil }
        return parsed.uuidString.lowercased()
    }
}

enum ChatLink {
    static func codex(_ id: String) -> URL? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        return URL(string: "codex://threads/" + uuid.uuidString.lowercased())
    }

    static func claudeBinary() -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var bins = [home.appendingPathComponent(".local/bin"), URL(fileURLWithPath: "/opt/homebrew/bin"),
                    URL(fileURLWithPath: "/usr/local/bin")]
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let versions = (try? fm.contentsOfDirectory(at: nvm, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        bins += versions.filter { $0.lastPathComponent.first == "v" }
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
            .map { $0.appendingPathComponent("bin") }
        return bins.map { $0.appendingPathComponent("claude") }.first { fm.isExecutableFile(atPath: $0.path) }
    }

    @MainActor static func open(_ provider: Provider, id: String) async -> Bool {
        guard UUID(uuidString: id) != nil else { return false }
        let workspace = NSWorkspace.shared
        switch provider {
        case .codex:
            guard let url = codex(id),
                  let app = workspace.urlForApplication(withBundleIdentifier: "com.openai.codex") else { return false }
            do {
                _ = try await workspace.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                return true
            } catch { return false }
        case .claude:
            guard workspace.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil else { return false }
            return await Task.detached(priority: .userInitiated) {
                guard let binary = claudeBinary() else { return false }
                let process = Process()
                process.executableURL = binary
                process.arguments = ["--desktop", "--resume", id]
                process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = binary.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                process.environment = env
                do { try process.run() } catch { return false }
                for _ in 0..<120 {
                    if !process.isRunning { return process.terminationStatus == 0 }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if process.isRunning { process.terminate() }
                return false
            }.value
        }
    }
}
