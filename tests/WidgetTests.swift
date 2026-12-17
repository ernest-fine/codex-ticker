import Foundation

@main
struct WidgetTests {
    static func main() throws {
        let now = WorkClock.calendar.date(from: DateComponents(year: 2026, month: 11, day: 16,
                                                              hour: 10, minute: 30))!
        let reset = now.addingTimeInterval(7 * 86400 - 90 * 60)
        let target = now.addingTimeInterval(90 * 60)
        let manual = ManualResetTarget(targetAt: target, windowResetsAt: reset)
        let sessions = (9..<13).map { hour in
            SessionTemplate(id: UUID(), name: "Session", startMinute: hour * 60, endMinute: (hour + 1) * 60)
        }
        let latest = QuotaSample(observedAt: now, resetsAt: reset, windowMinutes: 10080, usedPercent: 20)
        let earlier = QuotaSample(observedAt: now.addingTimeInterval(-1800), resetsAt: reset,
                                  windowMinutes: 10080, usedPercent: 8)
        let reading = Telemetry(quota: latest, shortQuota: nil, history: [earlier, latest], activity: nil,
                                models: [], source: "Test", error: nil)
        func dashboard(_ manual: ManualResetTarget?, demo: Bool = false) -> DashboardData {
            dashboardData(telemetry: reading, history: reading.history, now: now, isRefreshing: false,
                          isDemo: demo, schedule: WorkSchedule(sessions: sessions), resetTarget: manual)
        }

        let snapshot = WidgetSnapshot.make(from: dashboard(manual), manualTarget: target, now: now)!
        precondition(snapshot.observedAt == now && snapshot.weeklyUsed == 20)
        precondition(snapshot.planned == 50 && snapshot.projected == 56)
        precondition(abs(snapshot.session!.credit - 40) < 0.001)
        precondition(abs(snapshot.session!.remaining - 140) < 0.001)
        precondition(snapshot.deadline == target)
        let end = now.addingTimeInterval(1800)
        precondition(snapshot.isCurrent(at: now) && !snapshot.isCurrent(at: end))
        precondition(QuotaProvider.transitionDates(after: now, snapshot: snapshot) == [end, target, reset])
        precondition(QuotaProvider.transitionDates(after: reset, snapshot: snapshot).isEmpty)

        let cleared = WidgetSnapshot.make(from: dashboard(nil), manualTarget: nil, now: now)!
        precondition(cleared.deadline == reset && cleared.manualTarget == nil)
        precondition(cleared.needsReload(after: snapshot, at: now))
        precondition(!snapshot.needsReload(after: snapshot, at: now))
        let risk = WidgetSnapshot(observedAt: now, scheduledReset: reset, manualTarget: target,
                                  weeklyUsed: 20, planned: 50, projected: 101, session: snapshot.session, nextBoundary: end)
        precondition(risk.needsReload(after: snapshot, at: now))
        let later = reset.addingTimeInterval(3600)
        let saved = ManualResetTarget(targetAt: later, windowResetsAt: reset)
        let suspended = WidgetSnapshot.make(from: dashboard(saved), manualTarget: later, now: now)!
        precondition(suspended.deadline == later && suspended.projected == cleared.projected)
        precondition(QuotaProvider.transitionDates(after: now, snapshot: suspended) == [end, reset])
        precondition(WidgetSnapshot.make(from: dashboard(nil, demo: true), manualTarget: nil, now: now) == nil)
        precondition(WidgetSnapshot.make(from: dashboard(nil), manualTarget: nil, now: reset) == nil)
        let example = QuotaEntry.sample(at: now).snapshot!
        precondition(!example.isCurrent(at: now.addingTimeInterval(45 * 60)))
        precondition(!example.isCurrent(at: now.addingTimeInterval(-1)))

        let suite = "local.codex-ticker.test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(snapshot), forKey: WidgetSnapshot.key)
        precondition(WidgetSnapshot.read(from: defaults) == snapshot)
        defaults.set(Data("invalid".utf8), forKey: WidgetSnapshot.key)
        precondition(WidgetSnapshot.read(from: defaults) == nil)
        print("Widget snapshot, forecast, rollover, stale data and storage checks passed.")
    }
}
