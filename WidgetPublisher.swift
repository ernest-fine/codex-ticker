import Foundation
import WidgetKit

extension WidgetSnapshot {
    func needsReload(after previous: Self, at date: Date) -> Bool {
        manualTarget != previous.manualTarget || scheduledReset != previous.scheduledReset
            || nextBoundary != previous.nextBoundary || isCurrent(at: date) != previous.isCurrent(at: date)
            || (weeklyUsed >= 100) != (previous.weeklyUsed >= 100)
            || (session?.remaining == 0) != (previous.session?.remaining == 0)
            || ((projected ?? 0) >= 100) != ((previous.projected ?? 0) >= 100)
    }

    static func make(from data: DashboardData, manualTarget: Date?, now: Date) -> Self? {
        guard !data.isDemo, let quota = data.quota, quota.observedAt <= now,
              (0...100).contains(quota.usedPercent), quota.resetsAt > now else { return nil }

        let pace = data.pace
        let session = pace?.sessionProgress(showsRemaining: false).map {
            Session(remaining: max(0, 1 - $0.used) * 100, credit: ($0.carryoverCredit ?? 0) * 100)
        }
        let boundary = pace?.currentSession?.end ?? pace?.sessions.first { $0.start > now }?.start ?? pace?.planEndsAt
        return Self(
            observedAt: quota.observedAt, scheduledReset: quota.resetsAt, manualTarget: manualTarget,
            weeklyUsed: quota.usedPercent, planned: DashboardFormat.weeklyTarget(for: pace),
            projected: pace?.projectedPercent, session: session, nextBoundary: boundary
        )
    }
}

/// Keep the latest sample available on every refresh. Ask WidgetKit for an
/// early reload on plan changes, rather than every time the app polls Codex.
struct WidgetPublisher {
    private let defaults = UserDefaults(suiteName: WidgetSnapshot.domain)
    private var lastReload: Date?

    mutating func publish(_ data: DashboardData, manualTarget: Date?, now: Date, forceReload: Bool) {
        guard Bundle.main.bundleIdentifier == "local.codex-pace",
              !data.isDemo, !data.isRefreshing, let defaults else { return }
        let next = WidgetSnapshot.make(from: data, manualTarget: manualTarget, now: now)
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
