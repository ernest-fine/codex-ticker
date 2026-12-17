import Foundation

/// Only the readings needed for display cross the app/extension boundary.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    static let kind = "CodexTicker.Quota"
    static let domain = "local.codex-pace.widget-snapshot"
    static let key = "quota.v1"

    struct Session: Codable, Equatable, Sendable {
        let remaining: Double
        let credit: Double
    }

    let observedAt: Date
    let scheduledReset: Date
    let manualTarget: Date?
    let weeklyUsed: Double
    let planned: Double?
    let projected: Double?
    let session: Session?
    let nextBoundary: Date?

    var deadline: Date { manualTarget ?? scheduledReset }
    var validUntil: Date {
        min(observedAt.addingTimeInterval(45 * 60), scheduledReset, nextBoundary ?? .distantFuture)
    }

    func isCurrent(at date: Date) -> Bool {
        date >= observedAt && date < validUntil
    }

    static func read(from defaults: UserDefaults?) -> Self? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}
