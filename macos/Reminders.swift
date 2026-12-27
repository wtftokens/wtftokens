import SwiftUI

struct Reminders {
    let source: Provider
    let files: ClaudeQuota

    static func local(_ source: Provider) -> Self {
        let live = ClaudeQuota.live
        let path = source.folder.deletingLastPathComponent()
            .appendingPathComponent(source == .codex ? "hooks.json" : "settings.json")
        return Self(source: source, files: ClaudeQuota(settings: path, folder: live.folder, executable: live.executable))
    }

    private var queue: URL {
        files.folder.appendingPathComponent(source == .codex ? "codex-reminders.json" : "claude-reminders.json")
    }
    private let events = ["PostToolUse", "UserPromptSubmit"]
    private var hooks: [String: Any] {
        let path = files.executable.replacingOccurrences(of: "'", with: "'\\''")
        let command = "'\(path)' --budget-reminder " + (source == .codex ? "codex" : "claude")
        let handler: [String: Any] = ["type": "command", "command": command, "timeout": 5]
        return Dictionary(uniqueKeysWithValues: events.map { ($0, [["hooks": [handler]]]) })
    }

    var enabled: Bool { FileManager.default.fileExists(atPath: queue.path) }

    func set(_ on: Bool) throws {
        try files.locked {
            let fm = FileManager.default
            if !on && enabled {
                guard try files.regular(queue, limit: 16384) != nil, unlink(queue.path) == 0 else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            let directory = files.settings.deletingLastPathComponent()
            if on {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw CocoaError(.fileWriteUnknown)
            }
            var (original, obj) = try files.config()
            let ours = (obj["hooks"] as? NSDictionary)?.isEqual(to: hooks) == true
            guard ours || obj["hooks"] == nil else { throw CocoaError(.fileWriteUnknown) }
            if on != ours {
                obj["hooks"] = on ? hooks : nil
                let bytes = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                guard try files.config().0 == original else { throw CocoaError(.fileWriteUnknown) }
                try bytes.write(to: files.settings, options: original == nil ? .withoutOverwriting : .atomic)
            }
            if on && !enabled { try Data("[]".utf8).write(to: queue, options: .withoutOverwriting) }
        }
    }

    private struct Entry: Codable, Equatable {
        let id: UUID
        let start, limit, reset: Int
        let rapid: Bool?
    }

    // Claim a pending reminder under the same lock used by settings changes.
    private func update(_ change: ([Entry]) -> [Entry]) throws {
        guard enabled else { return }
        try files.locked {
            guard let handle = try files.regular(queue, limit: 16384),
                  let data = try handle.read(upToCount: 16385), data.count <= 16384 else { return }
            let rows = try JSONDecoder().decode([Entry].self, from: data)
            guard rows.count <= 32 else { return }
            let next = change(rows)
            if next != rows { try JSONEncoder().encode(next).write(to: queue, options: .atomic) }
        }
    }

    func sync(_ plans: [ChatBudget], reached: ChatBudget? = nil, rapid: Bool = false) throws {
        try update { rows in
            plans.compactMap { plan -> Entry? in
                guard let id = UUID(uuidString: plan.id) else { return nil }
                if plan == reached {
                    return Entry(id: id, start: plan.start, limit: plan.limit, reset: plan.reset, rapid: rapid)
                }
                return rows.first { $0.id == id && $0.start == plan.start &&
                    $0.limit == plan.limit && $0.reset == plan.reset }
            }
        }
    }

    func respond(_ data: Data, now: Int) throws -> Data? {
        guard enabled, data.count <= 1048576,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], obj["agent_id"] == nil,
              let raw = obj["session_id"] as? String, let id = UUID(uuidString: raw),
              let event = obj["hook_event_name"] as? String, events.contains(event),
              (try files.config().1["hooks"] as? NSDictionary)?.isEqual(to: hooks) == true else { return nil }
        var hit: Entry?
        try update { rows in
            let matches = rows.filter { $0.id == id && $0.start > 0 && $0.start / 1000 <= now &&
                $0.reset > now && $0.reset - $0.start / 1000 <= 604860 && (1...100).contains($0.limit) }
            if matches.count == 1 { hit = matches[0] }
            return rows.filter { $0 != hit && $0.reset > now }
        }
        guard let hit else { return nil }
        let advice = hit.rapid == true
            ? "At least half this budget went in five minutes. Finish the required changes and regression tests first. Skip optional exploration and keep the summary short."
            : "Please keep the remaining work concise and avoid unnecessary retries."
        let text = "wtftokens estimates this chat reached its \(hit.limit)% weekly budget. \(advice)"
        return try JSONSerialization.data(withJSONObject: ["hookSpecificOutput": [
            "hookEventName": event, "additionalContext": text]])
    }
}

struct BudgetModes: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Session budgets").font(.headline)
            Text("Shadow only alerts you. Autonomous also adds one reminder to the AI’s next supported tool result or prompt. Nothing pauses.")
            Text("Enabling adds local hooks for that provider. Restart it and review any permission request. Existing custom hooks stay untouched.")
            ForEach(Provider.allCases, id: \.self) { source in
                ReminderChoice(source: source)
            }
            if model.reminderError { Text("Couldn’t update a reminder. Check your budget and provider settings.") }
        }.font(.callout).fixedSize(horizontal: false, vertical: true).insetSurface()
    }
}

private struct ReminderChoice: View {
    let source: Provider
    @State private var enabled = false
    @State private var message = ""
    var body: some View {
        HStack {
            Text(source.rawValue).bold()
            Spacer()
            Button(enabled ? "Switch to Shadow" : "Enable Autonomous") {
                let service = Reminders.local(source)
                do {
                    try service.set(!enabled)
                    message = service.enabled ? "Restart " + source.rawValue + " to load reminders." : "Shadow mode is on."
                } catch { message = "Check provider settings. Existing custom hooks can’t be replaced." }
                enabled = service.enabled
            }
        }.onAppear { enabled = Reminders.local(source).enabled }
        if !message.isEmpty { Text(message).font(.caption).foregroundStyle(Ink.muted) }
    }
}
