import Foundation

/// Only the readings needed for display cross the app/extension boundary.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    static let kind = "CodexTicker.Quota"
    static let domain = "local.codex-pace.widget-snapshot"
    static let key = "quota.v2"

    let observedAt: Date
    let scheduledReset: Date
    let manualTarget: Date?
    let focus: HeroFocus
    let weekly: QuotaProgress
    let session: QuotaProgress?
    let projected: Double?
    let nextBoundary: Date?
    var allDay: Bool?
    var budgetPercent: Double?

    var primary: QuotaProgress? { focus == .session ? session : weekly }

    func reading(at date: Date) -> QuotaProgress? {
        guard date < scheduledReset else { return nil }
        return focus == .session && !isCurrent(at: date) ? nil : primary
    }

    func title(at date: Date) -> String {
        if reading(at: date)?.carryoverCredit != nil { return "Carryover credit" }
        let period = focus == .session ? "Session" : "Weekly"
        return "\(period) \(weekly.showsRemaining ? "left" : "used")"
    }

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
