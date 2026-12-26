import SwiftUI

enum Provider: String, CaseIterable {
    case codex = "Codex", claude = "Claude Code"

    var folder: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let env = ProcessInfo.processInfo.environment
        let base = env[self == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(self == .claude ? ".claude" : ".codex")
        return base.appendingPathComponent(self == .claude ? "projects" : "sessions")
    }
    var available: Bool {
        let path = folder
        return (try? path.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && FileManager.default.isReadableFile(atPath: path.path)
    }
    static var detected: [Provider] { allCases.filter { $0.available } }
    static var initial: Provider {
        let previous = UserDefaults.standard.string(forKey: "selectedProvider")
        return Provider(rawValue: previous ?? "") ?? detected.first ?? .codex
    }
}

struct ClaudeSummary: View {
    let data: Snapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CLAUDE CODE").font(.system(size: 10, weight: .semibold)).tracking(1.3)
            Text(data.chats.isEmpty ? "No chats in this period" :
                    "\(data.chats.count) " + (data.chats.count == 1 ? "chat" : "chats"))
                .font(.system(size: 27, weight: .bold, design: .rounded))
            Text("Usage comes from Claude Code on this Mac. Your plan balance and chats on claude.ai aren’t included.")
                .font(.callout).foregroundStyle(.white.opacity(0.86)).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(17)
            .foregroundStyle(.white).background(AllowanceSurface())
    }
}

struct Feedback: View {
    @ObservedObject var model: Model
    @State private var ease = "Choose"
    @State private var comment = ""
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { model.feedback = false } label: { Label("Back", systemImage: "chevron.left") }
                .buttonStyle(.plain)
            Text("How did it go?").font(.title.bold())
            Text("Was it easy to see where your tokens went?").fixedSize(horizontal: false, vertical: true)
            ChoiceBar(options: ["Easy", "Okay", "Confusing"], selection: $ease) { $0 }
            Text("What helped or got in your way?").font(.headline)
            TextEditor(text: $comment).font(.body).scrollContentBackground(.hidden)
                .frame(height: 96).insetSurface().accessibilityLabel("Your comments")
            Text("Leave out private details. Only your answer, comments, selected app and beta version are copied. Nothing is sent automatically.")
                .font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            Button {
                let text = "wtftokens beta 1 · " + model.provider.rawValue + "\nClarity: " + (ease == "Choose" ? "Skipped" : ease) + "\n" + comment
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Text(copied ? "Copied" : "Copy feedback").fontWeight(.semibold)
                    .frame(maxWidth: .infinity).padding(10).foregroundStyle(Ink.inverse)
                    .background(Ink.text.gradient, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).disabled(ease == "Choose" && comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Text(copied ? "Paste it into a message to the person who invited you." : "Copy your feedback before closing this menu.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }.padding(.horizontal,18)
            .onChange(of: comment) { _, _ in copied = false }
            .onChange(of: ease) { _, _ in copied = false }
    }
}
