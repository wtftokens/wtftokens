import SwiftUI

struct ClaudeQuota {
    let settings: URL
    let folder: URL
    let executable: String
    static var live: Self {
        Self(settings: Provider.claude.folder.deletingLastPathComponent().appendingPathComponent("settings.json"),
             folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/wtftokens/Claude"),
             executable: Bundle.main.executableURL!.path)
    }
    var history: URL { folder.appendingPathComponent("usage.json") }
    private var line: [String: String] {
        let escaped = executable.replacingOccurrences(of: "'", with: "'\\''")
        return ["type": "command", "command": "'\(escaped)' --claude-line"]
    }
    enum State { case off, connected, custom, unavailable }

    // Refuse symlinks, FIFOs and devices before reading. Bound reads even
    // when another process appends after the descriptor was opened.
    func regular(_ url: URL, limit: Int) throws -> FileHandle? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= limit else { throw CocoaError(.fileReadCorruptFile) }
        return file
    }

    func config() throws -> (Data?, [String: Any]) {
        let limit = 1_048_576
        guard let file = try regular(settings, limit: limit) else { return (nil, [:]) }
        guard let bytes = try file.read(upToCount: limit + 1), bytes.count <= limit else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return (bytes, object)
    }

    private func state(_ object: [String: Any]) -> State {
        guard let entry = object["statusLine"] else { return .off }
        return entry as? [String: String] == line ? .connected : .custom
    }
    var state: State {
        guard let (_, object) = try? config() else { return .unavailable }
        return state(object)
    }

    func locked<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return try body()
    }

    func setConnected(_ on: Bool) throws {
        try locked {
            var (original, object) = try config()
            guard state(object) == (on ? .off : .connected) else { throw CocoaError(.fileWriteUnknown) }
            object["statusLine"] = on ? line : nil
            let bytes = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            guard try config().0 == original else { throw CocoaError(.fileWriteUnknown) }
            if try regular(history, limit: 131072) != nil && unlink(history.path) != 0 {
                throw CocoaError(.fileWriteUnknown)
            }
            try bytes.write(to: settings, options: original == nil ? .withoutOverwriting : .atomic)
        }
    }

    func input() -> FileHandle? {
        guard state == .connected else { return nil }
        return try? regular(history, limit: 131072)
    }

    private struct Payload: Decodable {
        struct Limit: Decodable { let used_percentage: Double; let resets_at: Int64 }
        struct Limits: Decodable {
            let five_hour, seven_day: Limit?
            enum CodingKeys: CodingKey { case five_hour, seven_day }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                five_hour = try? c.decode(Limit.self, forKey: .five_hour)
                seven_day = try? c.decode(Limit.self, forKey: .seven_day)
            }
        }
        let rate_limits: Limits
    }
    private struct Sample: Codable {
        let minutes, at, reset: Int64
        let used: Double
        func valid(_ now: Int64) -> Bool {
            (minutes == 300 || minutes == 10080) && (now-604800...now).contains(at)
                && (0...100).contains(used) && reset > now && reset <= at + minutes*60
        }
    }

    func latestReadings() -> [Snapshot.Window.Reading] {
        guard let file = input(), let bytes = try? file.read(upToCount: 131072),
              let rows = try? JSONDecoder().decode([Snapshot.Window.Reading].self, from: bytes) else { return [] }
        return [300, 10080].compactMap { minutes in rows.last { $0.minutes == minutes } }
    }

    func capture(_ data: Data, now: Int64) throws -> String {
        let decoder = JSONDecoder()
        let limits = try decoder.decode(Payload.self, from: data).rate_limits
        let windows: [(Int64, Payload.Limit?)] = [(300, limits.five_hour), (10080, limits.seven_day)]
        let fresh = windows.compactMap { minutes, value -> Sample? in
            guard let value else { return nil }
            let sample = Sample(minutes: minutes, at: now, reset: value.resets_at, used: value.used_percentage)
            return sample.valid(now) ? sample : nil
        }
        guard !fresh.isEmpty else { return "" }
        try locked {
            guard state == .connected else { return }
            var rows = [Sample]()
            if let file = try regular(history, limit: 131072),
               let bytes = try file.read(upToCount: 131072) {
                rows = (try? decoder.decode([Sample].self, from: bytes)) ?? []
            }
            // Keep both sides of a weekly rise, including within one forecast bucket.
            let weekly = rows.filter { $0.minutes == 10080 && $0.at / 900 == now / 900 && $0.at < now }.suffix(2)
            rows.removeAll { old in
                !old.valid(now) || fresh.contains { new in
                    guard new.minutes == old.minutes else { return false }
                    if old.at == now || abs(old.reset - new.reset) > 60 { return true }
                    if old.minutes == 300 { return old.at / 900 == now / 900 }
                    return weekly.count == 2 && weekly.last?.at == old.at && weekly.first?.used == old.used && old.used == new.used
                }
            }
            rows.append(contentsOf: fresh)
            try JSONEncoder().encode(rows.suffix(700)).write(to: history, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: history.path)
        }
        return fresh.map {
            let left = (100 - $0.used).formatted(.number.precision(.fractionLength(0...1)))
            return ($0.minutes == 300 ? "5h " : "Week ") + left + "% left"
        }.joined(separator: " · ")
    }

    static func inputData() -> Data? {
        var data = Data()
        let stdin = FileHandle.standardInput
        while data.count <= 1048576, let chunk = try? stdin.read(upToCount: 16384), !chunk.isEmpty {
            data.append(chunk)
        }
        return data.count <= 1048576 ? data : nil
    }

    func run() {
        guard let data = Self.inputData(),
              let text = try? capture(data, now: Int64(Date().timeIntervalSince1970)), !text.isEmpty else { return }
        print(text)
    }
}

struct ClaudeConnection: View {
    @ObservedObject var model: Model
    var settings = false
    @State private var state = ClaudeQuota.live.state
    @State private var failed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Claude Code allowance").font(.headline)
            switch state {
            case .custom:
                Text("You already have a custom Claude Code status line. We’ve kept it in place. Chat totals still work.")
            case .unavailable:
                Text("Can’t read Claude Code settings. Chat totals still work independently.")
            case .connected:
                Text(settings ? "Connected. Disconnect to remove the status line and clear saved readings." :
                    "Waiting for Claude Code. Restart it and send a message. Only supported plans report limits.")
                if settings { Button("Disconnect") { update(false) } }
            case .off:
                Text("See what’s left, when it resets and how long it may last. Connect adds a usage line to Claude Code. Only percentages and times are saved on this Mac.")
                Button("Connect") { update(true) }.disabled(!Provider.claude.available)
            }
            if failed { Text("Couldn’t update Claude Code settings. Check file permissions and try again.").bold() }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func update(_ on: Bool) {
        do {
            try ClaudeQuota.live.setConnected(on)
            failed = false
            model.snapshot = nil
            model.refresh()
        } catch { failed = true }
        state = ClaudeQuota.live.state
    }
}
