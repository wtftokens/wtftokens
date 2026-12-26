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
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "beta"
                let text = "wtftokens " + version + " · " + model.provider.rawValue + "\nClarity: " + (ease == "Choose" ? "Skipped" : ease) + "\n" + comment
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Text(copied ? "Copied" : "Copy feedback").fontWeight(.semibold)
                    .frame(maxWidth: .infinity).padding(10).foregroundStyle(Ink.inverse)
                    .background(Ink.text.gradient, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).disabled(ease == "Choose" && comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Text(copied ? "Review your text before posting. GitHub issues are public." : "Copy your feedback before closing this menu.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if copied {
                Link("Open GitHub feedback form ↗", destination: URL(string: "https://github.com/wtftokens/wtftokens/issues/new")!)
                    .font(.callout.weight(.medium))
            }
            Spacer()
        }.padding(.horizontal,18)
            .onChange(of: comment) { _, _ in copied = false }
            .onChange(of: ease) { _, _ in copied = false }
    }
}
