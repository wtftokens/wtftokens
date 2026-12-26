#if PREVIEW
import SwiftUI

@main @MainActor struct Preview {
    static func main() throws {
        _ = NSApplication.shared
        let model = Model()
        let t = Date().timeIntervalSince1970
        model.reviewing = CommandLine.arguments.contains("--review")
        model.snapshot = Snapshot(forecast: .init(daily_budget: 19.7, daily_rate: 24, runs_out: t+262800), windows: [.init(reading: .init(minutes: 10080, used: 27, reset: t+320000, at: t-48), expired: false)],
            chats: [.init(project: "Garden planner", started: t-3770, work: 73000, reused: 740000, helpers: 21500, active: true, retries: 1, peak: 65000, peak_at: t-124, helper_peak: false),
                    .init(project: "Summer trip", started: t-9100, work: 27000, reused: 100000, helpers: 0, active: false, retries: 0, peak: 10000, peak_at: t-8100, helper_peak: false)],
            alerts: [], active: 1, partial: true)
        let view = NSHostingView(rootView: Panel(model: model))
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: model.reviewing ? "target/review.png" : "target/menu-preview.png"))
    }
}
#endif
