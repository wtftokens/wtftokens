#if PREVIEW
import SwiftUI

@main @MainActor struct Preview {
    static func main() throws {
        _ = NSApplication.shared
        let model = Model()
        let t = Date().timeIntervalSince1970
        model.snapshot = Snapshot(windows: [.init(reading: .init(minutes: 10080, used: 27, reset: t+320000, at: t-48), expired: false)],
            chats: [.init(project: "Garden planner", started: t-3770, work: 73000, reused: 740000, helpers: 21500, active: true),
                    .init(project: "Summer trip", started: t-9100, work: 27000, reused: 100000, helpers: 0, active: false)],
            alerts: [], active: 1, partial: true)
        let view = NSHostingView(rootView: Panel(model: model))
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "target/menu-preview.png"))
    }
}
#endif
