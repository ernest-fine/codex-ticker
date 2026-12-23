import Foundation
import WidgetKit

extension WidgetSnapshot {
    func needsReload(after previous: Self, at date: Date) -> Bool {
        focus != previous.focus || weekly.showsRemaining != previous.weekly.showsRemaining
            || manualTarget != previous.manualTarget || scheduledReset != previous.scheduledReset
            || nextBoundary != previous.nextBoundary || isCurrent(at: date) != previous.isCurrent(at: date)
            || (weekly.used >= 1) != (previous.weekly.used >= 1)
            || ((session?.used ?? 0) >= 1) != ((previous.session?.used ?? 0) >= 1)
            || (session?.unusedCredit != nil) != (previous.session?.unusedCredit != nil)
            || allDay != previous.allDay || budgetPercent != previous.budgetPercent
            || ((projected ?? 0) >= (budgetPercent ?? 100)) != ((previous.projected ?? 0) >= (previous.budgetPercent ?? 100))
    }

    static func make(from data: DashboardData, manualTarget: Date?, now: Date,
                     focus: HeroFocus, display: WeeklyTargetDisplay) -> Self? {
        guard !data.isDemo, let quota = data.quota, quota.observedAt <= now,
              (0...100).contains(quota.usedPercent), quota.resetsAt > now else { return nil }

        let pace = data.pace
        guard let weekly = MenuBarSummary.make(data: data, now: now, focus: .weekly, display: display).progress else { return nil }
        let session = pace?.allDay == true ? nil
            : MenuBarSummary.make(data: data, now: now, focus: .session, display: display).progress
        let boundary = pace?.currentSession?.end ?? pace?.sessions.first { $0.start > now }?.start ?? pace?.planEndsAt
        return Self(
            observedAt: quota.observedAt, scheduledReset: quota.resetsAt, manualTarget: manualTarget,
            focus: pace?.allDay == true ? .weekly : focus, weekly: weekly, session: session,
            projected: pace?.projectedPercent, nextBoundary: boundary,
            allDay: pace?.allDay, budgetPercent: pace?.budgetPercent
        )
    }
}

/// Keep the latest sample available on every refresh. Ask WidgetKit for an
/// early reload on plan changes, rather than every time the app polls Codex.
struct WidgetPublisher {
    private let defaults = UserDefaults(suiteName: WidgetSnapshot.domain)
    private var lastReload: Date?

    mutating func publish(_ next: WidgetSnapshot?, now: Date, forceReload: Bool) {
        guard Bundle.main.bundleIdentifier == "local.codex-pace", let defaults else { return }
        let previous = WidgetSnapshot.read(from: defaults)
        guard forceReload || next != previous else { return }
        if let next {
            guard let encoded = try? JSONEncoder().encode(next) else { return }
            defaults.set(encoded, forKey: WidgetSnapshot.key)
        } else {
            defaults.removeObject(forKey: WidgetSnapshot.key)
        }

        let changed = previous.flatMap { next?.needsReload(after: $0, at: now) } ?? true
        if forceReload || changed || now.timeIntervalSince(lastReload ?? .distantPast) >= 15 * 60 {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind)
            lastReload = now
        }
    }
}
