import Foundation

@main
@MainActor
struct WorkScheduleTests {
    static func main() throws {
        try migratesSharedSessions()
        sharesOneDraftAcrossScheduleTabs()
        try pacesContinuouslyWithoutSessions()
        checksBudgetWarnings()
        laysOutCalendarMonths()
        try skipsOnlyTheSelectedFriday()
        try keepsDayEditsIndependent()
        try keepsDayAndWeekDraftsSeparate()
        try restoresAndAppliesSessionTemplateSnapshots()
        usesDayHoursForQuotaTargets()
        carriesOverOverspendWithJustTheCurrentReading()
        carriesOverUnderspendAndStopsAtTheEndTarget()
        showsSignedSessionUsageWithoutAnOpeningReading()
        drawsCarryoverBeforeTheScheduledQuota()
        usesTheScheduleForTheTargetAndChecksStaleReadings()
        roundsWeeklySlowdownWithoutOverstatingWholePercents()
        warnsWhenAPaceCanReachTheTargetSoon()
        warnsAtTheLimitAndSkipsStaleReadings()
        sessionChangeUsesTheLatestReadingWithinTheSession()
        sessionChangeSkipsMissingStaleAndResetReadings()
        try retainsManualResetTargetAcrossRefresh()
        print("21 pacing and schedule tests passed")
    }

    static func retainsManualResetTargetAcrossRefresh() throws {
        let now = Date(timeIntervalSince1970: 1_795_002_000)
        let reset = now.addingTimeInterval(2 * 86_400)
        let target = ManualResetTarget(targetAt: now.addingTimeInterval(3600), windowResetsAt: reset)
        let restored = try JSONDecoder().decode(ManualResetTarget.self, from: JSONEncoder().encode(target))

        for shift: TimeInterval in [-86_400, -1, 0, 1, 5, 6, 5 * 86_400] {
            let reading = QuotaSample(observedAt: now, resetsAt: reset.addingTimeInterval(shift),
                                      windowMinutes: 10080, usedPercent: 28)
            let pace = calculatePace(quota: reading, history: [], now: now, resetTarget: restored)
            precondition(pace.planEndsAt == target.targetAt, "Lost the chosen target after a \(shift)s reset timestamp shift")
        }

        let earlier = QuotaSample(observedAt: now, resetsAt: target.targetAt.addingTimeInterval(-60),
                                  windowMinutes: 10080, usedPercent: 28)
        precondition(!restored.hasExpired(for: earlier, now: now))
        precondition(restored.activeDeadline(for: earlier, now: now) == nil)

        let original = QuotaSample(observedAt: now, resetsAt: reset, windowMinutes: 10080, usedPercent: 28)
        precondition(restored.activeDeadline(for: original, now: target.targetAt) == nil)
        precondition(!restored.hasExpired(for: original, now: target.targetAt), "Show the passed target in its window")
        precondition(restored.hasExpired(for: original, now: reset))

        let nextStart = target.targetAt.addingTimeInterval(60)
        let next = QuotaSample(observedAt: nextStart, resetsAt: nextStart.addingTimeInterval(7 * 86_400),
                               windowMinutes: 10080, usedPercent: 0)
        precondition(restored.hasExpired(for: next, now: nextStart))
    }

    static func laysOutCalendarMonths() {
        var calendar = WorkClock.calendar
        func month(_ year: Int, _ month: Int) -> ScheduleMonth {
            let date = calendar.date(from: DateComponents(year: year, month: month, day: 15))!
            return ScheduleMonth(containing: date, calendar: calendar)
        }

        calendar.firstWeekday = 1
        let december = month(2026, 12)
        precondition(december.weekdays.first == calendar.shortStandaloneWeekdaySymbols[0])
        precondition(december.cells[26].map(WorkClock.localDay) == DateComponents(year: 2026, month: 12, day: 25))
        let january = calendar.date(byAdding: .month, value: 1, to: december.start)
        precondition(january == month(2027, 1).start)

        calendar.firstWeekday = 2
        precondition(month(2026, 12).cells[25] == december.cells[26])
        precondition(month(2028, 2).cells.compactMap { $0 }.count == 29)
        precondition(month(2027, 2).cells.compactMap { $0 }.count == 28)
        let august = month(2026, 8)
        precondition(august.cells[35].map(WorkClock.localDay) == DateComponents(year: 2026, month: 8, day: 31))
    }

    static func skipsOnlyTheSelectedFriday() throws {
        let calendar = WorkClock.calendar
        func friday(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
        }
        let now = friday(18, 15)
        let quota = QuotaSample(observedAt: now, resetsAt: friday(25, 12), windowMinutes: 10080, usedPercent: 20)
        func plan(_ schedule: WorkSchedule) -> [WorkSession] {
            calculatePace(quota: quota, history: [], now: now, schedule: schedule, workdays: [.friday]).sessions
        }
        let original = WorkSchedule(sessions: [session("Day", 540, 900)])
        precondition(plan(original).map(\.targetPercent) == [50, 50])
        let draft = ScheduleDraft()
        draft.begin(original, workdays: [.friday])
        let holiday = WorkClock.localDay(friday(25, 17))
        draft.daysOff.insert(holiday)
        draft.workdays.insert(.monday)
        draft.selectScope(.entireWeek)
        let restored = try JSONDecoder().decode(WorkSchedule.self, from: JSONEncoder().encode(draft.scheduleToSave))
        precondition(restored.daysOff == [holiday])
        precondition(plan(restored).map(\.start) == [friday(18, 12)])
        precondition(plan(restored).first?.targetPercent == 100)
        draft.begin(original, workdays: [.friday])
        precondition(draft.daysOff.isEmpty && draft.workdays == [.friday])
        draft.begin(restored, workdays: [.friday])
        draft.daysOff.remove(holiday)
        precondition(plan(draft.scheduleToSave).count == 2)
    }

    static func migratesSharedSessions() throws {
        let legacy = Data("""
            {"morningStart":540,"morningEnd":720,"afternoonStart":780,"afternoonEnd":1020}
            """.utf8)
        let schedule = try JSONDecoder().decode(WorkSchedule.self, from: legacy)
        precondition(!schedule.allDay && schedule.budgetPercent == 100)
        precondition(schedule.sessions(on: .monday).map(\.startMinute) == [540, 780])
        precondition(schedule.sessions(on: .tuesday) == schedule.sessions(on: .monday))

        let templates = WorkSchedule.standard.sessions(on: .monday)
        let encodedTemplates = try JSONEncoder().encode(templates)
        let shared = try JSONSerialization.data(withJSONObject: [
            "sessions": JSONSerialization.jsonObject(with: encodedTemplates),
        ])
        let restored = try JSONDecoder().decode(WorkSchedule.self, from: shared)
        precondition(restored.sessions(on: .friday) == WorkSchedule.standard.sessions(on: .friday))
    }

    static func sharesOneDraftAcrossScheduleTabs() {
        let draft = ScheduleDraft()
        let original = WorkSchedule.standard
        let holiday = DateComponents(year: 2027, month: 1, day: 1)
        draft.begin(original, workdays: [.monday])
        precondition(draft.tab == .schedule)
        for name in ["workdays", "sessions", "schedule"] {
            precondition(ScheduleDraft.Tab(storedValue: name) == .schedule)
        }
        precondition(ScheduleDraft.Tab(storedValue: "budget") == .budget)
        precondition(ScheduleDraft.Tab(storedValue: "unknown") == nil)
        draft.workdays.insert(.friday)
        draft.daysOff.insert(holiday)
        draft.selectScope(.editedDays)
        draft.day = .friday
        let id = draft.sessions[0].id
        draft.setSessionField(\.name, to: "", id: id, in: draft.sessionList)
        draft.tab = .budget
        draft.budgetPercent = 95
        precondition(!draft.scheduleToSave.isValid, "Hidden invalid sessions still block Save")
        draft.tab = .schedule
        precondition(draft.day == .friday && draft.sessions[0].name.isEmpty)
        draft.setSessionField(\.name, to: "Focus", id: id, in: draft.sessionList)
        let saved = draft.scheduleToSave
        precondition(saved.isValid && saved.sessions(on: .friday)[0].name == "Focus")
        precondition(draft.workdays == [.monday, .friday] && saved.daysOff == [holiday])
        precondition(saved.budgetPercent == 95)

        // Reopening after Cancel starts from the stored schedule.
        draft.begin(original, workdays: [.monday], lastTab: draft.tab)
        precondition(draft.tab == .schedule)
        precondition(draft.scheduleToSave == original && draft.workdays == [.monday])
        draft.allDay = true
        draft.begin(draft.scheduleToSave, workdays: [.monday])
        precondition(draft.tab == .budget && draft.allDay)
        draft.begin(draft.scheduleToSave, workdays: [.monday], lastTab: .schedule)
        precondition(draft.tab == .schedule && draft.allDay)
    }

    static func keepsDayEditsIndependent() throws {
        var schedule = WorkSchedule.standard
        let inherited = schedule.sessions(on: .tuesday)
        schedule.setSessions([session("Late start", 660, 720)], on: .monday)
        schedule.setSessions([], on: .friday)
        let restored = try JSONDecoder().decode(WorkSchedule.self, from: JSONEncoder().encode(schedule))
        precondition(restored.sessions(on: .monday).map(\.name) == ["Late start"])
        precondition(restored.sessions(on: .tuesday) == inherited)
        precondition(restored.sessions(on: .friday).isEmpty)
        precondition(restored.isValid)

        schedule.setSessions([session("First", 540, 660), session("Overlap", 600, 720)], on: .sunday)
        precondition(schedule.invalidDays == [.sunday])
        precondition(!schedule.isValid)
    }

    static func keepsDayAndWeekDraftsSeparate() throws {
        var schedule = WorkSchedule.standard
        let chosen = [session("Late shift", 660, 720)]
        schedule.setSessions(chosen, on: .tuesday)
        let draft = ScheduleDraft()
        draft.begin(schedule, workdays: [.tuesday, .friday])
        precondition(draft.applyScope == .entireWeek && draft.sessions == schedule.sessions(on: draft.day))
        draft.daysOff.insert(WorkClock.localDay(.now))
        precondition(draft.scheduleToSave.sessions(on: .tuesday) == chosen)
        precondition(draft.scheduleToSave.sessions(on: .friday) == schedule.sessions(on: .friday))
        draft.selectScope(.editedDays)
        draft.day = .tuesday
        draft.setSessionField(\.endMinute, to: 780, id: chosen[0].id, in: .day(.tuesday))
        draft.selectScope(.entireWeek)
        precondition(draft.sessions.first?.endMinute == 780)
        draft.setSessionField(\.name, to: "Weekly shift", id: chosen[0].id, in: .week)
        draft.selectScope(.editedDays)
        precondition(draft.sessions.first?.name == "Late shift")
        precondition(draft.scheduleToSave.sessions(on: .friday) == schedule.sessions(on: .friday))
        draft.day = .friday
        draft.selectScope(.entireWeek)
        let restored = try JSONDecoder().decode(WorkSchedule.self, from: JSONEncoder().encode(draft.scheduleToSave))
        precondition(Workday.allCases.allSatisfy { restored.sessions(on: $0).map(\.name) == ["Weekly shift"] })

        draft.removeSession(chosen[0].id, from: .week)
        let cleared = draft.scheduleToSave
        precondition(cleared.isValid)
        precondition(Workday.allCases.allSatisfy { cleared.sessions(on: $0).isEmpty })
        draft.begin(schedule, workdays: [.tuesday])
        precondition(draft.applyScope == .entireWeek)
        precondition(draft.sessions == chosen)
        draft.setSessionField(\.endMinute, to: 750, id: chosen[0].id, in: draft.sessionList)
        precondition(Workday.allCases.allSatisfy { draft.scheduleToSave.sessions(on: $0).first?.endMinute == 750 })
    }

    static func usesDayHoursForQuotaTargets() {
        let calendar = WorkClock.calendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 10))!
        let reset = calendar.date(from: DateComponents(year: 2026, month: 11, day: 23))!
        let quota = QuotaSample(observedAt: now, resetsAt: reset, windowMinutes: 10080, usedPercent: 10)
        var schedule = WorkSchedule.standard
        schedule.setSessions([session("Monday work", 540, 660)], on: .monday)
        schedule.setSessions([session("Tuesday work", 600, 780)], on: .tuesday)
        schedule.setSessions([], on: .wednesday)
        schedule.setSessions([session("Day off", 540, 720)], on: .thursday)

        let pace = calculatePace(quota: quota, history: [], now: now, schedule: schedule,
                                 workdays: [.monday, .tuesday, .wednesday])
        precondition(pace.sessions.map(\.template.name) == ["Monday work", "Tuesday work"])
        precondition(pace.sessions.map(\.cumulativeTargetPercent) == [40, 100])
        precondition(pace.currentSession?.template.name == "Monday work")
        precondition(pace.targetPercent == 20)
        precondition(pace.remainingWorkHours == 4)

        schedule.budgetPercent = 95
        let reserved = calculatePace(quota: quota, history: [], now: now, schedule: schedule,
                                     workdays: [.monday, .tuesday, .wednesday])
        precondition(reserved.sessions.map(\.targetPercent) == [38, 57])
        precondition(reserved.sessions.map(\.cumulativeTargetPercent) == [38, 95])
        precondition(reserved.targetPercent == 19 && reserved.sessionRoomToTarget == 28)
    }

    static func pacesContinuouslyWithoutSessions() throws {
        let now = WorkClock.calendar.date(from: DateComponents(year: 2026, month: 11, day: 22, minute: 15))!
        let reset = now.addingTimeInterval(166 * 3600)
        let target = ManualResetTarget(targetAt: now.addingTimeInterval(7200), windowResetsAt: reset)
        let quota = QuotaSample(observedAt: now, resetsAt: reset, windowMinutes: 10080, usedPercent: 40)
        let earlier = QuotaSample(observedAt: now.addingTimeInterval(-1800), resetsAt: reset,
                                  windowMinutes: 10080, usedPercent: 39)
        var saved = WorkSchedule.standard
        saved.daysOff = [WorkClock.localDay(now)]
        saved.setSessions([session("Late", 960, 1060)], on: .friday)
        let draft = ScheduleDraft()
        draft.begin(saved, workdays: [])
        draft.selectScope(.entireWeek)
        draft.daysOff.removeAll()
        draft.allDay = true
        draft.budgetPercent = 90
        let restored = try JSONDecoder().decode(WorkSchedule.self, from: JSONEncoder().encode(draft.scheduleToSave))
        let pace = calculatePace(quota: quota, history: [earlier], now: now, schedule: restored,
                                 resetTarget: target, workdays: [])
        precondition(pace.sessions.isEmpty && pace.currentSession == nil && pace.sessionUsageChange == nil)
        precondition(sessionGuidance(for: pace, quota: quota, now: now) == nil)
        precondition(pace.targetPercent == 45 && pace.remainingWorkHours == 2)
        precondition(pace.recentRate == 2 && pace.projectedPercent == 44)
        draft.begin(restored, workdays: [])
        precondition(draft.allDay && draft.budgetPercent == 90)
        draft.allDay = false
        saved.budgetPercent = 90
        precondition(draft.scheduleToSave == saved)
        draft.selectScope(.entireWeek)
        precondition(draft.scheduleToSave.budgetPercent == 90)
    }

    static func checksBudgetWarnings() {
        var schedule = WorkSchedule.standard
        schedule.allDay = true
        schedule.budgetPercent = 90
        let now = Date()
        let reset = now.addingTimeInterval(3600)
        func reading(_ used: Double, offset: Double = 0) -> QuotaSample {
            QuotaSample(observedAt: now.addingTimeInterval(offset), resetsAt: reset, windowMinutes: 10080, usedPercent: used)
        }
        let quota = reading(88)
        let pace = calculatePace(quota: quota, history: [reading(86, offset: -1800)], now: now, schedule: schedule)
        precondition(pace.projectedPercent == 92 && pace.weeklyUsageReductionPercent == 50)
        precondition(PaceAction.weekly(pace: pace, quota: quota, now: now) == .slowDown)
        let notice = budgetNotification(for: pace, quota: quota, now: now)
        precondition(notice?.isWeekly == true && notice?.detail.contains("90% weekly target") == true)
        for used in [90.0, 100.0] {
            let latest = reading(used)
            let reached = calculatePace(quota: latest, history: [], now: now, schedule: schedule)
            precondition(PaceAction.weekly(pace: reached, quota: latest, now: now) == .pause)
            let warning = budgetNotification(for: reached, quota: latest, now: now)
            precondition((warning?.identifier == notice?.identifier) == (used == 90))
            precondition(warning?.title == (used == 100 ? "Codex weekly limit reached" : "Codex 90% weekly target reached"))
        }
    }

    static func restoresAndAppliesSessionTemplateSnapshots() throws {
        let template = SavedSessionTemplate(name: "  Late shift  ", sessions: [session("Focus", 660, 780)])!
        let restored = try JSONDecoder().decode(SavedSessionTemplate.self, from: JSONEncoder().encode(template))
        precondition(restored == template && restored.name == "Late shift")
        let split = SavedSessionTemplate(name: "Split", sessions: [
            session("Afternoon", 840, 1095), session("Morning", 570, 735)
        ])!
        precondition(DashboardFormat.templateHours(split) == "09:30–12:15, 14:00–18:15")
        let other = SavedSessionTemplate(name: "Early", sessions: restored.sessions)!
        var library = [restored, other]
        precondition(!SavedSessionTemplate.nameExists("late SHIFT", in: library, excluding: restored.name))
        precondition(SavedSessionTemplate.nameExists(" EARLY ", in: library, excluding: restored.name))
        precondition(SavedSessionTemplate.nameExists("late shift", in: library))
        precondition(SavedSessionTemplate(name: " ", sessions: template.sessions) == nil)
        precondition(SavedSessionTemplate(name: "Empty", sessions: []) == nil)
        precondition(SavedSessionTemplate(
            name: "Overlap", sessions: template.sessions + [session("Overlap", 700, 800)]
        ) == nil)

        let draft = ScheduleDraft()
        let original = WorkSchedule.standard
        draft.begin(original, workdays: [.tuesday])
        draft.selectScope(.editedDays)
        draft.applyTemplate(restored)
        precondition(draft.scheduleToSave.sessions(on: .tuesday) == restored.sessions)
        precondition(draft.scheduleToSave.sessions(on: .monday) == original.sessions(on: .monday))

        draft.setSessionField(\.name, to: "Edited", id: restored.sessions[0].id, in: draft.sessionList)
        draft.selectScope(.entireWeek)
        draft.applyTemplate(restored)
        precondition(Workday.allCases.allSatisfy { draft.scheduleToSave.sessions(on: $0) == restored.sessions })
        draft.selectScope(.editedDays)
        precondition(draft.sessions.map(\.name) == ["Edited"])
        let edit = ScheduleDraft()
        edit.applyTemplate(restored)
        edit.setSessionField(\.endMinute, to: 840, id: restored.sessions[0].id, in: edit.sessionList)
        let updated = SavedSessionTemplate(name: " Later ", sessions: edit.sessions)!
        let reopened = try JSONDecoder().decode(SavedSessionTemplate.self, from: JSONEncoder().encode(updated))
        precondition(reopened.name == "Later" && reopened.sessions[0].endMinute == 840)
        precondition(restored.sessions[0].endMinute == 780 && draft.sessions[0].name == "Edited")
        draft.applyTemplate(reopened)
        library[0] = reopened
        library.remove(at: library.firstIndex { $0.name == reopened.name }!)
        let remaining = try JSONDecoder().decode([SavedSessionTemplate].self, from: JSONEncoder().encode(library))
        precondition(remaining == [other] && !SavedSessionTemplate.nameExists(reopened.name, in: remaining))
        library.remove(at: 0)
        let empty = try JSONDecoder().decode([SavedSessionTemplate].self, from: JSONEncoder().encode(library))
        precondition(empty.isEmpty && draft.sessions == reopened.sessions)
        precondition(restored.sessions.map(\.name) == ["Focus"])
        draft.begin(original, workdays: [.tuesday])
        precondition(draft.sessions == original.sessions(on: .tuesday))
    }

    static func session(_ name: String, _ start: Int, _ end: Int) -> SessionTemplate {
        SessionTemplate(id: UUID(), name: name, startMinute: start, endMinute: end)
    }

    static func carriesOverOverspendWithJustTheCurrentReading() {
        let quota = sample(hour: 10, used: 25)
        let pace = carryoverPace(quota)
        precondition(pace.currentSession?.targetPercent == 20)
        precondition(pace.sessionRoomToTarget == 15)
        precondition(pace.sessionUsedFraction == 0.25)
        precondition(pace.sessionTargetFraction == 0)
        precondition(pace.sessionStatus == .overPace)

        let withHistory = carryoverPace(quota, history: [sample(hour: 9, minute: 58, used: 24)])
        precondition(withHistory.sessionUsedFraction == pace.sessionUsedFraction)
        precondition(withHistory.sessionTargetFraction == pace.sessionTargetFraction)
    }

    static func carriesOverUnderspendAndStopsAtTheEndTarget() {
        let under = carryoverPace(sample(hour: 10, used: 15))
        precondition(under.sessionRoomToTarget == 25)
        precondition(under.sessionUsedFraction == -0.25)

        let quota = sample(hour: 10, minute: 30, used: 45)
        let over = carryoverPace(quota)
        precondition(over.sessionRoomToTarget == -5)
        precondition(over.sessionUsedFraction == 1.25)
        precondition(sessionGuidance(for: over, quota: quota, now: quota.observedAt)?.action == .pause)
    }

    static func showsSignedSessionUsageWithoutAnOpeningReading() {
        let earlier = sample(hour: 10, minute: 10, used: 15)
        let latest = sample(hour: 10, minute: 30, used: 18)
        let running = carryoverPace(latest, history: [earlier])
        let used = running.sessionProgress(showsRemaining: false)!
        let left = running.sessionProgress(showsRemaining: true)!
        precondition(abs(used.displayedAmount + 0.1) < 1e-9, "Unused quota should display as a negative Used balance")
        precondition(abs(left.displayedAmount - 1.1) < 1e-9)
        precondition(used.displayedTarget == 0.5 && left.displayedTarget == 0.5)
        precondition(left.barFraction == 1 && left.markerFraction == 0.5)

        let previousUsed = used.used - running.sessionUsageChange! / 100
        precondition(used.displayedFraction(forUsed: previousUsed) == -0.25)
        precondition(left.displayedFraction(forUsed: previousUsed) == 1.25)
        precondition(carryoverPace(latest).sessionProgress(showsRemaining: false)?.displayedAmount == used.displayedAmount)

        let overspent = carryoverPace(sample(hour: 10, minute: 30, used: 45))
        precondition(overspent.sessionProgress(showsRemaining: false)?.displayedAmount == 1.25)
        precondition(overspent.sessionProgress(showsRemaining: true)?.displayedAmount == 0)
    }

    static func drawsCarryoverBeforeTheScheduledQuota() {
        let credit = carryoverPace(sample(hour: 10, minute: 30, used: 15))
            .sessionProgress(showsRemaining: false)!
        precondition(credit.barFraction == 0.2, "A 25% credit should fill one fifth of the combined allowance")
        precondition(credit.markerFraction == 0.6)

        let spent = carryoverPace(sample(hour: 10, minute: 30, used: 18))
            .sessionProgress(showsRemaining: false)!
        precondition(abs(spent.barFraction - 0.1 / 1.1) < 1e-9)
        precondition(abs(spent.markerFraction! - 0.6 / 1.1) < 1e-9)

        let exhausted = carryoverPace(sample(hour: 10, minute: 30, used: 20))
            .sessionProgress(showsRemaining: false)!
        precondition(exhausted.barFraction == 0 && exhausted.markerFraction == 0.5)
        let active = carryoverPace(sample(hour: 10, minute: 30, used: 25))
            .sessionProgress(showsRemaining: false)!
        precondition(active.barFraction == 0.25 && active.markerFraction == 0.5)

        let large = carryoverPace(sample(hour: 13, minute: 30, used: 20))
            .sessionProgress(showsRemaining: false)!
        precondition(large.barFraction == 0.75 && large.markerFraction == 0.875)
        let nearZero = QuotaProgress(used: -0.00049, target: 0.5, showsRemaining: false, allowsNegativeUsed: true)
        precondition(nearZero.barFraction == 0 && nearZero.markerFraction == 0.5)
    }

    static func usesTheScheduleForTheTargetAndChecksStaleReadings() {
        let now = sample(hour: 10, minute: 30, used: 30).observedAt
        let fresh = sample(hour: 10, minute: 30, used: 30)
        let freshPace = carryoverPace(fresh, now: now)
        precondition(freshPace.sessionUsedFraction == 0.5)
        precondition(freshPace.sessionTargetFraction == 0.5)
        precondition(sessionGuidance(for: freshPace, quota: fresh, now: now)?.action == .keepPace)

        let stale = sample(hour: 9, minute: 30, used: 30)
        let stalePace = carryoverPace(stale, now: now)
        precondition(stalePace.sessionUsedFraction == freshPace.sessionUsedFraction)
        precondition(sessionGuidance(for: stalePace, quota: stale, now: now)?.action == .checkUsage)
    }

    static func warnsWhenAPaceCanReachTheTargetSoon() {
        let quota = sample(hour: 10, minute: 30, used: 37)
        let history = [sample(hour: 10, used: 34)]
        let pace = carryoverPace(quota, history: history)
        let warning = budgetNotification(for: pace, quota: quota, now: quota.observedAt)
        precondition(warning?.identifier.hasPrefix("session.") == true)
        precondition(warning?.detail.contains("30 min") == true)

        let noTrend = carryoverPace(quota)
        precondition(budgetNotification(for: noTrend, quota: quota, now: quota.observedAt) == nil)

        let slower = carryoverPace(quota, history: [sample(hour: 10, used: 36)])
        precondition(budgetNotification(for: slower, quota: quota, now: quota.observedAt) == nil)

        let late = sample(hour: 10, minute: 50, used: 38)
        let nearingEnd = carryoverPace(late, history: [sample(hour: 10, minute: 20, used: 35)])
        precondition(budgetNotification(for: nearingEnd, quota: late, now: late.observedAt) == nil)
    }

    static func roundsWeeklySlowdownWithoutOverstatingWholePercents() {
        // With half an hour left, another half hour at this rate repeats the last interval's spend.
        func reduction(_ used: Double, from previous: Double) -> Int? {
            let quota = sample(hour: 13, minute: 30, used: used)
            let pace = carryoverPace(quota, history: [sample(hour: 13, used: previous)])
            return pace.weeklyUsageReductionPercent
        }
        precondition(reduction(85, from: 75) == nil)
        precondition(reduction(85, from: 70) == 1, "Avoid a zero-percent recommendation at the warning threshold")
        precondition(reduction(80.2, from: 60.2) == 1)
        precondition(reduction(85, from: 65) == 25)
        precondition(reduction(85, from: 64) == 29)
        precondition(reduction(100, from: 85) == nil)
        precondition(carryoverPace(sample(hour: 13, used: 85)).weeklyUsageReductionPercent == nil)
    }

    static func warnsAtTheLimitAndSkipsStaleReadings() {
        let reached = sample(hour: 10, minute: 30, used: 40)
        let pace = carryoverPace(reached)
        precondition(budgetNotification(for: pace, quota: reached, now: reached.observedAt)?.title == "Codex session target reached")
        let stale = reached.observedAt.addingTimeInterval(301)
        precondition(budgetNotification(for: pace, quota: reached, now: stale) == nil)

        let nearWeekly = sample(hour: 13, minute: 30, used: 95)
        let nearWeeklyPace = carryoverPace(nearWeekly, history: [sample(hour: 13, used: 85)])
        let warning = budgetNotification(for: nearWeeklyPace, quota: nearWeekly, now: nearWeekly.observedAt)
        precondition(warning?.identifier.hasPrefix("weekly.") == true)
        precondition(warning?.detail.contains("15 min") == true)
    }

    static func carryoverPace(_ quota: QuotaSample, history: [QuotaSample] = [], now: Date? = nil) -> Pace {
        let sessions = (9..<14).map { hour in
            session("Session \(hour - 8)", hour * 60, (hour + 1) * 60)
        }
        return calculatePace(quota: quota, history: history, now: now ?? quota.observedAt,
                             schedule: WorkSchedule(sessions: sessions), workdays: [.monday])
    }

    static func sessionChangeUsesTheLatestReadingWithinTheSession() {
        let opening = sample(hour: 10, used: 25)
        let previous = sample(hour: 10, minute: 10, used: 26)
        let latest = sample(hour: 10, minute: 30, used: 28)
        let pace = carryoverPace(latest, history: [opening, previous, latest])
        precondition(pace.sessionUsageChange == 10)

        let exactStart = carryoverPace(latest, history: [opening])
        precondition(exactStart.sessionUsageChange == 15)
        let unchanged = sample(hour: 10, minute: 35, used: 28)
        precondition(carryoverPace(unchanged, history: [latest]).sessionUsageChange == 0)
    }

    static func sessionChangeSkipsMissingStaleAndResetReadings() {
        let latest = sample(hour: 10, minute: 30, used: 28)
        precondition(carryoverPace(latest).sessionUsageChange == nil)
        precondition(carryoverPace(latest, history: [latest]).sessionUsageChange == nil)
        precondition(carryoverPace(latest, history: [sample(hour: 9, minute: 59, used: 25)]).sessionUsageChange == nil)

        let oldWindow = QuotaSample(observedAt: sample(hour: 10, used: 25).observedAt,
                                    resetsAt: latest.resetsAt.addingTimeInterval(-7 * 24 * 3600),
                                    windowMinutes: latest.windowMinutes, usedPercent: 25)
        precondition(carryoverPace(latest, history: [oldWindow]).sessionUsageChange == nil)
        precondition(carryoverPace(latest, history: [sample(hour: 10, used: 35)]).sessionUsageChange == nil)

        let staleNow = sample(hour: 10, minute: 55, used: 28).observedAt
        let staleQuota = sample(hour: 10, minute: 5, used: 28)
        precondition(carryoverPace(staleQuota, history: [sample(hour: 10, used: 25)], now: staleNow).sessionUsageChange == nil)
        let freshQuota = sample(hour: 10, minute: 55, used: 28)
        precondition(carryoverPace(freshQuota, history: [sample(hour: 10, used: 25)]).sessionUsageChange == nil)
    }

    static func sample(hour: Int, minute: Int = 0, used: Double) -> QuotaSample {
        let calendar = WorkClock.calendar
        let observed = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: hour, minute: minute))!
        let reset = calendar.date(from: DateComponents(year: 2026, month: 11, day: 23))!
        return QuotaSample(observedAt: observed, resetsAt: reset, windowMinutes: 10080, usedPercent: used)
    }
}
