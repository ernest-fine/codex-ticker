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

        func capture(_ data: DashboardData, target: Date?, at date: Date, focus: HeroFocus = .session,
                     display: WeeklyTargetDisplay = .used) -> WidgetSnapshot? {
            WidgetSnapshot.make(from: data, manualTarget: target, now: date, focus: focus, display: display)
        }

        var continuous = WorkSchedule.standard
        continuous.allDay = true
        continuous.budgetPercent = 90
        let allDay = dashboardData(telemetry: reading, history: reading.history, now: now, isRefreshing: false,
                                   isDemo: false, schedule: continuous, resetTarget: manual)
        let allDaySnapshot = capture(allDay, target: target, at: now)!
        precondition(allDaySnapshot.focus == .weekly && allDaySnapshot.session == nil)
        precondition(allDaySnapshot.weekly.target == 0.45 && allDaySnapshot.weekly.used == 0.2)
        precondition(allDaySnapshot.allDay == true && allDaySnapshot.budgetPercent == 90)
        let menu = MenuBarSummary.make(data: allDay, now: now, focus: .session, display: .used)
        precondition(menu.progress == allDaySnapshot.primary && menu.period == "Weekly quota")
        precondition(allDay.guidance == nil && allDay.sessionWarning == nil)
        let data = dashboard(manual)
        let snapshot = capture(data, target: target, at: now)!
        precondition(snapshot.observedAt == now && snapshot.weekly.used == 0.2)
        precondition(snapshot.weekly.target == 0.5 && snapshot.projected == 56)
        precondition(abs(snapshot.session!.carryoverCredit! - 0.4) < 0.001)
        precondition(snapshot.title(at: now) == "Carryover credit")
        precondition(abs(snapshot.primary!.barFraction - 0.4 / 1.4) < 0.001)
        precondition(abs(snapshot.primary!.markerFraction! - 0.9 / 1.4) < 0.001)
        precondition(snapshot.deadline == target)
        let end = now.addingTimeInterval(1800)
        precondition(snapshot.isCurrent(at: now) && !snapshot.isCurrent(at: end))
        precondition(QuotaProvider.transitionDates(after: now, snapshot: snapshot) == [end, target, reset])
        precondition(QuotaProvider.transitionDates(after: reset, snapshot: snapshot).isEmpty)
        precondition(snapshot.reading(at: end) == nil)

        // At 10:15 the session is 25% complete but the weekly plan is 41.67% complete.
        let early = now.addingTimeInterval(-900)
        let sample = QuotaSample(observedAt: early, resetsAt: reset, windowMinutes: 10080, usedPercent: 20)
        let earlyReading = Telemetry(quota: sample, shortQuota: nil, history: [sample], activity: nil,
                                     models: [], source: "Test", error: nil)
        let earlyData = dashboardData(telemetry: earlyReading, history: [], now: early, isRefreshing: false,
                                      isDemo: false, schedule: WorkSchedule(sessions: sessions), resetTarget: manual)
        for focus in [HeroFocus.session, .weekly] {
            for display in WeeklyTargetDisplay.allCases {
                let view = capture(earlyData, target: target, at: early, focus: focus, display: display)!
                let menu = MenuBarSummary.make(data: earlyData, now: early, focus: focus, display: display)
                precondition(view.reading(at: early) == menu.progress && view.primary != nil)
                let used = focus == .session ? -0.4 : 0.2
                let planned = focus == .session ? 0.25 : 1.25 / 3
                let meter = view.primary!
                precondition(abs(meter.displayedAmount - (display == .left ? 1 - used : used)) < 0.001)
                precondition(abs(meter.displayedTarget! - (display == .left ? 1 - planned : planned)) < 0.001)
                let flipped = capture(earlyData, target: target, at: early, focus: focus, display: display.complement)!
                precondition(flipped.needsReload(after: view, at: early))
                let other = capture(earlyData, target: target, at: early,
                                    focus: focus == .session ? .weekly : .session, display: display)!
                precondition(other.needsReload(after: view, at: early))
            }
        }
        let idle = dashboardData(telemetry: reading, history: [], now: now, isRefreshing: false,
                                 isDemo: false, schedule: WorkSchedule(sessions: []), workdays: [])
        let offHours = capture(idle, target: nil, at: now)!
        precondition(offHours.isCurrent(at: now) && offHours.reading(at: now) == nil)
        precondition(offHours.weekly.target == nil && offHours.weekly.used == 0.2)
        let weekly = capture(data, target: target, at: now, focus: .weekly, display: .left)!
        precondition(weekly.title(at: now) == "Weekly left")
        precondition(weekly.reading(at: end)?.displayedAmount == 0.8 && !weekly.isCurrent(at: end))

        let cleared = capture(dashboard(nil), target: nil, at: now)!
        precondition(cleared.deadline == reset && cleared.manualTarget == nil)
        precondition(cleared.title(at: now) == "Session used")
        precondition(cleared.primary!.displayedAmount > 1 && cleared.primary!.barFraction == 1)
        let exhausted = capture(dashboard(nil), target: nil, at: now, display: .left)!
        precondition(exhausted.title(at: now) == "Session left" && exhausted.primary!.displayedAmount == 0)
        precondition(cleared.needsReload(after: snapshot, at: now))
        precondition(!snapshot.needsReload(after: snapshot, at: now))
        let risk = WidgetSnapshot(observedAt: now, scheduledReset: reset, manualTarget: target,
                                  focus: .session, weekly: snapshot.weekly, session: snapshot.session,
                                  projected: 101, nextBoundary: end)
        precondition(risk.needsReload(after: snapshot, at: now))
        let later = reset.addingTimeInterval(3600)
        let saved = ManualResetTarget(targetAt: later, windowResetsAt: reset)
        let suspended = capture(dashboard(saved), target: later, at: now)!
        precondition(suspended.deadline == later && suspended.projected == cleared.projected)
        precondition(QuotaProvider.transitionDates(after: now, snapshot: suspended) == [end, reset])
        precondition(capture(dashboard(nil, demo: true), target: nil, at: now) == nil)
        precondition(capture(dashboard(nil), target: nil, at: reset) == nil)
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
        print("Widget selection, carryover, forecast, rollover, stale data and storage checks passed.")
    }
}
