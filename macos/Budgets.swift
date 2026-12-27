import SwiftUI

struct ChatBudget: Encodable, Identifiable, Hashable {
    let id: String
    let start, limit, reset: Int
    let started: TimeInterval
    enum CodingKeys: String, CodingKey { case id, start, limit, reset }
}

struct BudgetReading: Decodable {
    let used, shared: Double
    let crossed: Int?
    let partial, ended: Bool
    let updated: Int?
    var rapid: Bool? = nil
}

struct BudgetGate {
    private var finished = Set<ChatBudget>()

    // Keep the saved format separate from the private engine request.
    private struct Saved: Codable {
        let id: String
        let start, limit, reset: Int
        let started: TimeInterval
        let handled: Bool
    }

    static func key(_ source: Provider) -> String {
        source == .codex ? "weeklyBudgets.v1.codex" : "weeklyBudgets.v1.claude"
    }

    func save(_ plans: [ChatBudget], for source: Provider, in defaults: UserDefaults) {
        let key = Self.key(source)
        guard !plans.isEmpty else { defaults.removeObject(forKey: key); return }
        let rows = plans.map {
            Saved(id: $0.id, start: $0.start, limit: $0.limit, reset: $0.reset,
                  started: $0.started, handled: finished.contains($0))
        }
        if let data = try? JSONEncoder().encode(rows) { defaults.set(data, forKey: key) }
    }

    mutating func restore(_ source: Provider, from defaults: UserDefaults, now: Int) -> [ChatBudget] {
        finished.removeAll()
        let key = Self.key(source)
        guard let data = defaults.data(forKey: key) else { return [] }
        guard data.count <= 16384, let rows = try? JSONDecoder().decode([Saved].self, from: data),
              rows.count <= 32 else { defaults.removeObject(forKey: key); return [] }
        var seen = Set<UUID>()
        var plans = [ChatBudget]()
        for row in rows {
            guard let id = UUID(uuidString: row.id), id.uuidString == row.id.uppercased(),
                  id.uuidString != "00000000-0000-0000-0000-000000000000",
                  row.start > 0, row.start / 1000 <= now, row.reset > now,
                  row.reset - row.start / 1000 <= 604860, (1...100).contains(row.limit),
                  row.started >= 0, row.started <= Double(now), seen.insert(id).inserted else { continue }
            let plan = ChatBudget(id: row.id, start: row.start, limit: row.limit,
                                  reset: row.reset, started: row.started)
            plans.append(plan)
            if row.handled { finished.insert(plan) }
        }
        if plans.count != rows.count { save(plans, for: source, in: defaults) }
        return plans
    }

    func pending(_ plan: ChatBudget) -> Bool {
        plan.reset > Int(Date().timeIntervalSince1970) && !finished.contains(plan)
    }

    mutating func remove(_ plan: ChatBudget) { finished.remove(plan) }

    mutating func accept(_ plan: ChatBudget, _ reading: BudgetReading?, provider: Provider,
                         title: String?, options: AlertOptions, names: Bool) -> BarNotice? {
        guard pending(plan), let reading else { return nil }
        guard !reading.ended else { return nil }
        guard let crossed = reading.crossed, crossed >= plan.start, crossed / 1000 < plan.reset,
              reading.updated != nil, reading.used >= Double(plan.limit),
              UUID(uuidString: plan.id) != nil else { return nil }
        finished.insert(plan)
        guard options.bursts, provider == .codex || options.claude else { return nil }
        let warning = "\(plan.limit)% budget reached"
        return BarNotice(provider: provider, title: (names ? title : nil) ?? "Chat budget",
                         detail: warning + " · Estimate only · No pause",
                         destination: plan.id, warning: warning, budget: true)
    }
}

struct BudgetControl: View {
    @ObservedObject var model: Model
    let chat: Snapshot.Chat
    let id: String

    var body: some View {
        if !model.plans.contains(where: { $0.id == id }) {
            Menu("Set a weekly budget for this chat") {
                ForEach([5, 10, 20, 30, 50], id: \.self) { limit in
                    Button("\(limit)% of my weekly limit") {
                        model.setBudget(chat, limit: limit)
                    }
                }
            }.disabled(model.plans.count >= 32 || model.weeklyReset == nil)
            Text(model.weeklyReset == nil
                 ? (model.provider == .claude ? "Connect Claude Code in Settings and wait for a weekly update." : "Use Codex and wait for a weekly update.")
                 : model.plans.count >= 32 ? "Remove a budget to add another." :
                 "From now until reset. Includes helpers. Enable chat alerts for a chime and banner. Nothing pauses.")
                .font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        } else {
            Button("Remove session budget") { model.removeBudget(id) }
        }
    }
}

struct BudgetSummary: View {
    @ObservedObject var model: Model
    let data: Snapshot

    var body: some View {
        if !model.plans.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Session budgets · Preview").font(.headline)
                Text("Estimates based on your account while this chat works. Chats keep running. Budgets stay on this device until your weekly reset.")
                    .font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(model.plans) { plan in
                    let chat = data.chats.first { $0.destination == plan.id }
                    let start = Date(timeIntervalSince1970: Double(plan.start) / 1000)
                    Divider()
                    HStack {
                        Text(chat?.title ?? chat?.project ?? "Chat started " + Date(timeIntervalSince1970: plan.started).formatted(date: .abbreviated, time: .shortened))
                            .fontWeight(.medium).lineLimit(2)
                        Spacer()
                        Button("Remove") { model.removeBudget(plan.id) }.font(.caption)
                    }
                    if let reading = model.readings[plan.id] {
                        if reading.ended {
                            Text("Waiting for a matching weekly reading.").font(.callout)
                        } else if reading.updated == nil {
                            Text("\(plan.limit)% of your week · Waiting for a weekly update").font(.callout)
                        } else {
                            BudgetMeter(plan: plan, reading: reading)
                        }
                    } else {
                        Text(model.busy ? "Checking…" : "No reliable reading yet.").font(.caption)
                    }
                    Text("Since \(start.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(Ink.muted)
                }
            }.insetSurface()
        }
    }
}

private struct BudgetMeter: View {
    let plan: ChatBudget
    let reading: BudgetReading

    var body: some View {
        GeometryReader { bounds in
            Capsule().fill(Ink.text.opacity(0.08)).overlay(alignment: .leading) {
                Capsule().fill(Ink.text.gradient)
                    .frame(width: bounds.size.width * min(CGFloat(reading.used) / CGFloat(plan.limit), 1))
            }
        }.frame(height: 5)
        Text("About \(reading.used.formatted())% of your week · \(plan.limit)% budget").font(.callout.bold())
        if reading.shared > 0 {
            Text("Another \(reading.shared.formatted())% overlapped with other chats and is excluded.").font(.caption)
        }
        if let ms = reading.crossed {
            let crossed = Date(timeIntervalSince1970: Double(ms) / 1000)
            Text("Estimated budget reached \(crossed.formatted(date: .abbreviated, time: .shortened))").font(.caption.bold())
        }
        if reading.partial { Text("Some usage could not be verified.").font(.caption) }
        if let at = reading.updated, Date().timeIntervalSince1970 - Double(at) > 120 {
            Text("Last update \(Date(timeIntervalSince1970: Double(at)).formatted(date: .abbreviated, time: .shortened))").font(.caption)
        }
    }
}
