import SwiftUI
import WidgetKit

struct QuotaEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?

    static func sample(at date: Date) -> Self {
        Self(date: date, snapshot: WidgetSnapshot(
            observedAt: date, scheduledReset: date.addingTimeInterval(4 * 86400),
            manualTarget: date.addingTimeInterval(32 * 3600), focus: .session,
            weekly: .init(used: 0.45, target: 0.521, showsRemaining: true),
            session: .init(used: -0.489, target: 0.235, showsRemaining: true, allowsNegativeUsed: true),
            projected: 108.4,
            nextBoundary: date.addingTimeInterval(7200)
        ))
    }
}

struct QuotaProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuotaEntry { .sample(at: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (QuotaEntry) -> Void) {
        completion(context.isPreview ? .sample(at: Date()) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuotaEntry>) -> Void) {
        let entry = current()
        let dates = Self.transitionDates(after: entry.date, snapshot: entry.snapshot)
        let transitions = dates.map { QuotaEntry(date: $0, snapshot: entry.snapshot) }
        let nextRead = min(dates.first ?? .distantFuture, entry.date.addingTimeInterval(15 * 60))
        completion(Timeline(entries: [entry] + transitions, policy: .after(nextRead)))
    }

    // WidgetKit may defer a reload. Retire old readings and timers even then.
    static func transitionDates(after date: Date, snapshot: WidgetSnapshot?) -> [Date] {
        guard let snapshot else { return [] }
        return Set([snapshot.validUntil, snapshot.deadline, snapshot.scheduledReset])
            .filter { $0 > date && $0 <= snapshot.scheduledReset }.sorted()
    }

    private func current() -> QuotaEntry {
        QuotaEntry(date: Date(), snapshot: .read(from: UserDefaults(suiteName: WidgetSnapshot.domain)))
    }
}

#if !WIDGET_TESTS
private struct WidgetContent: View {
    let entry: QuotaEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        QuotaWidgetView(snapshot: entry.snapshot, date: entry.date, medium: family == .systemMedium)
            .containerBackground(.background, for: .widget)
    }
}

@main
struct CodexTickerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: QuotaProvider()) { entry in
            WidgetContent(entry: entry)
        }
        .configurationDisplayName("Codex Ticker")
        .description("Follow the session or weekly view selected in Ticker. The medium widget adds your weekly forecast and reset timer.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
#endif
