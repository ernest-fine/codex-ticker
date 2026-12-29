import AppKit
import SwiftUI

@MainActor
final class TrackerStore: ObservableObject {
    @Published private(set) var data: DashboardData
    @Published var heroFocus: HeroFocus {
        didSet {
            defaults.set(heroFocus.rawValue, forKey: "heroFocus")
            publishSelection()
        }
    }
    @Published var targetDisplay: WeeklyTargetDisplay {
        didSet {
            defaults.set(targetDisplay.rawValue, forKey: "weeklyTargetDisplay")
            publishSelection()
        }
    }
    @Published private(set) var notificationTestStatus: String?
    @Published private(set) var workdays: Set<Workday> = Workday.standard
    @Published private(set) var schedule: WorkSchedule
    @Published var lastScheduleTab: ScheduleDraft.Tab? {
        didSet {
            if demo == nil { defaults.set(lastScheduleTab?.rawValue, forKey: "lastScheduleTab") }
        }
    }
    @Published var sessionTemplates: [SavedSessionTemplate] = [] {
        didSet {
            if demo == nil, let encoded = try? JSONEncoder().encode(sessionTemplates) {
                defaults.set(encoded, forKey: "sessionTemplates")
            }
        }
    }

    private let defaults = UserDefaults.standard
    private let notifications = BudgetNotifications()
    private let demo: String?
    private var timer: Timer?
    private var refreshing = false
    private var lastRefresh = Date.distantPast
    private var telemetry: Telemetry?
    private var latestObservedQuota: QuotaSample?
    private var history: [QuotaSample] = []
    private var resetTarget: ManualResetTarget?
    private var widgetPublisher = WidgetPublisher()

    var manualResetTargetDate: Date? {
        guard let resetTarget, let quota = data.quota,
              !resetTarget.hasExpired(for: quota, now: currentTime) else {
            return nil
        }
        return resetTarget.targetAt
    }

    init() {
        heroFocus = defaults.string(forKey: "heroFocus").flatMap(HeroFocus.init(rawValue:)) ?? .session
        targetDisplay = defaults.string(forKey: "weeklyTargetDisplay").flatMap(WeeklyTargetDisplay.init(rawValue:)) ?? .left
        demo = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--demo") }
        if demo == nil {
            lastScheduleTab = defaults.string(forKey: "lastScheduleTab").flatMap(ScheduleDraft.Tab.init(storedValue:))
        }
        let savedSchedule = defaults.data(forKey: "workSchedule").flatMap {
            try? JSONDecoder().decode(WorkSchedule.self, from: $0)
        }
        let initialSchedule = savedSchedule.flatMap { $0.isValid ? $0 : nil } ?? .standard
        schedule = initialSchedule
        if demo == nil, let stored = defaults.data(forKey: "sessionTemplates"),
           let templates = try? JSONDecoder().decode([SavedSessionTemplate].self, from: stored) {
            sessionTemplates = templates.filter(\.isValid)
        }
        if demo == nil, let stored = defaults.data(forKey: "quotaHistory") {
            history = (try? JSONDecoder().decode([QuotaSample].self, from: stored)) ?? []
        }
        if demo == nil, let stored = defaults.data(forKey: "manualResetTarget") {
            resetTarget = try? JSONDecoder().decode(ManualResetTarget.self, from: stored)
        }
        if demo == nil, let stored = defaults.data(forKey: "workdays"),
           let days = try? JSONDecoder().decode([Workday].self, from: stored) {
            workdays = Set(days)
        }
        data = dashboardData(telemetry: nil, history: [],
                             now: Date(), isRefreshing: false, isDemo: demo != nil, schedule: initialSchedule)
    }

    func start() {
        guard timer == nil else { return }
        if demo == nil { notifications.start() }
        loadTelemetry(force: false)
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshOnSchedule() }
        }
    }

    private func refreshOnSchedule() {
        let now = Date()
        let active = demo == nil && (schedule.allDay || data.pace?.sessions.contains {
            $0.start <= now && now < $0.end
        } == true)
        if active || now.timeIntervalSince(lastRefresh) >= 120 {
            loadTelemetry(force: false)
        }
    }

    func refresh() {
        loadTelemetry(force: true)
    }

    func changeSchedule(_ updated: WorkSchedule, workdays days: Set<Workday>) {
        guard updated.isValid, updated != schedule || days != workdays else { return }
        schedule = updated
        workdays = days
        if demo == nil {
            let encoder = JSONEncoder()
            defaults.set(try? encoder.encode(updated), forKey: "workSchedule")
            defaults.set(try? encoder.encode(Workday.allCases.filter(days.contains)), forKey: "workdays")
        }
        let now = currentTime
        updateDashboard(now: now, reloadWidget: true)
        updateBudgetWarning(now: now)
    }

    func changeResetTarget(_ date: Date?) -> Bool {
        let now = currentTime
        if let date {
            guard let quota = telemetry?.quota else { return false }
            let target = ManualResetTarget(targetAt: date, windowResetsAt: quota.resetsAt)
            guard target.activeDeadline(for: quota, now: now) != nil else { return false }
            saveResetTarget(target)
        } else {
            saveResetTarget(nil)
        }
        updateDashboard(now: now)
        updateBudgetWarning(now: now)
        return true
    }

    func sendTestNotification() {
        let example = Self.example(healthy: false)
        let preview = dashboardData(
            telemetry: example.telemetry, history: example.telemetry.history,
            now: example.now, isRefreshing: false, isDemo: true
        )
        guard let pace = preview.pace, let quota = preview.quota,
              let warning = budgetNotification(for: pace, quota: quota, now: example.now) else { return }
        notificationTestStatus = "Sending test notification…"
        Task {
            do {
                let delivered = try await notifications.sendTest(warning)
                notificationTestStatus = delivered
                    ? "Test delivered to Notification Center"
                    : "Test submitted to macOS"
            } catch {
                notificationTestStatus = nil
                let alert = NSAlert()
                alert.messageText = "Couldn’t send the test notification"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func loadTelemetry(force: Bool) {
        guard !refreshing else { return }
        lastRefresh = Date()
        if let demo {
            let example = Self.example(healthy: demo == "--demo=healthy")
            telemetry = example.telemetry
            history = example.telemetry.history
            updateDashboard(now: example.now)
            return
        }
        refreshing = true
        updateDashboard()
        Task {
            let result = await Task.detached(priority: .utility) {
                readTelemetry(now: Date(), force: force)
            }.value
            let now = Date()
            latestObservedQuota = result.source == "Codex account" ? result.quota : nil
            if let target = resetTarget, let observed = result.quota,
               target.hasExpired(for: observed, now: now) {
                saveResetTarget(nil)
            }
            let savedQuota = history.filter { $0.observedAt <= now }.max {
                $0.observedAt < $1.observedAt
            }
            let quota = result.quota ?? savedQuota
            telemetry = Telemetry(
                quota: quota, shortQuota: result.shortQuota, history: result.history,
                activity: result.activity, models: result.models,
                source: result.quota == nil && savedQuota != nil ? "Last saved account reading" : result.source,
                error: result.error, bankedResets: result.bankedResets
            )
            if let quota {
                let candidates = history + result.history + [quota]
                var byTime: [Date: QuotaSample] = [:]
                for sample in candidates where sample.resetsAt == quota.resetsAt &&
                    sample.windowMinutes == quota.windowMinutes &&
                    sample.observedAt <= now && (0...100).contains(sample.usedPercent) {
                    byTime[sample.observedAt] = sample
                }
                let ordered = byTime.values.sorted { $0.observedAt < $1.observedAt }
                history = Array(ordered.suffix(2400))
                if let encoded = try? JSONEncoder().encode(history) {
                    defaults.set(encoded, forKey: "quotaHistory")
                }
            }
            refreshing = false
            updateDashboard(now: now, reloadWidget: force)
            updateBudgetWarning(now: now)
        }
    }

    private var currentTime: Date {
        demo.map { Self.example(healthy: $0 == "--demo=healthy").now } ?? Date()
    }

    private func saveResetTarget(_ target: ManualResetTarget?) {
        resetTarget = target
        guard demo == nil else { return }
        if let target, let encoded = try? JSONEncoder().encode(target) {
            defaults.set(encoded, forKey: "manualResetTarget")
        } else {
            defaults.removeObject(forKey: "manualResetTarget")
        }
    }

    private func updateBudgetWarning(now: Date) {
        guard demo == nil else { return }
        let warning = latestObservedQuota.flatMap { quota -> BudgetWarning? in
            guard quota == data.quota, let pace = data.pace else { return nil }
            return budgetNotification(for: pace, quota: quota, now: now)
        }
        notifications.update(warning)
    }

    private func updateDashboard(now: Date? = nil, reloadWidget: Bool = false) {
        let time = now ?? currentTime
        data = dashboardData(telemetry: telemetry, history: history,
                             now: time, isRefreshing: refreshing, isDemo: demo != nil,
                             schedule: schedule, resetTarget: resetTarget, workdays: workdays)
        if !data.isDemo && !data.isRefreshing {
            let snapshot = widgetSnapshot(at: time)
            widgetPublisher.publish(snapshot, now: time, forceReload: reloadWidget)
        }
    }

    func widgetSnapshot(at date: Date) -> WidgetSnapshot? {
        WidgetSnapshot.make(from: data, manualTarget: manualResetTargetDate, now: date,
                            focus: heroFocus, display: targetDisplay)
    }

    private func publishSelection() {
        // During a refresh the last reading is still usable with a new display choice.
        let now = currentTime
        guard let snapshot = widgetSnapshot(at: now) else { return }
        widgetPublisher.publish(snapshot, now: now, forceReload: true)
    }

    private static func example(healthy: Bool) -> (telemetry: Telemetry, now: Date) {
        let calendar = WorkClock.calendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 15))!
        let reset = calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 21, minute: 15))!
        let amounts: [Double] = healthy ? [35, 36, 38, 38, 39] : [49, 53, 57, 57, 60]
        let offsets: [TimeInterval] = [4.5, 3.5, 2.5, 0.25, 0]
        let samples = zip(amounts, offsets).map { used, hours in
            QuotaSample(observedAt: now.addingTimeInterval(-hours * 3600),
                        resetsAt: reset, windowMinutes: 10080, usedPercent: used)
        }
        let models = [
            ModelOption(id: "gpt-6.1-sol", name: "GPT-6.1 Sol",
                        efforts: ["low", "medium", "high", "xhigh", "max", "ultra"],
                        defaultEffort: "medium", isDefault: true, supportsFastMode: true),
            ModelOption(id: "gpt-6-luna", name: "GPT-6 Luna",
                        efforts: ["low", "medium", "high", "max"],
                        defaultEffort: "high", isDefault: false, supportsFastMode: true),
        ]
        let activity = Activity(observedAt: now, model: "gpt-6.1-sol", effort: "high",
                                turns: healthy ? 2 : 4, tokens: healthy ? 55_000 : 180_000)
        return (Telemetry(quota: samples.last, shortQuota: nil, history: samples, activity: activity,
                          models: models, source: "Example data", error: nil), now)
    }
}

@main
struct CodexTickerApp: App {
    @StateObject private var store = TrackerStore()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        let menuBarSummary = MenuBarSummary.make(
            data: store.data, now: Date(), focus: store.heroFocus, display: store.targetDisplay
        )
        Window("Codex Ticker", id: "dashboard") {
            Dashboard(
                data: store.data, schedule: store.schedule, lastScheduleTab: $store.lastScheduleTab,
                sessionTemplates: $store.sessionTemplates,
                workdays: store.workdays, changeSchedule: store.changeSchedule,
                manualResetTarget: store.manualResetTargetDate, changeResetTarget: store.changeResetTarget,
                refresh: store.refresh, targetDisplay: $store.targetDisplay,
                heroFocus: store.schedule.allDay ? .constant(.weekly) : $store.heroFocus
            )
                .task { store.start() }
        }
        .defaultSize(width: 1020, height: 830)
        .commands {
            CommandMenu("Notifications") {
                Button("Send Test Notification", action: store.sendTestNotification)
                if let status = store.notificationTestStatus {
                    Text(status)
                }
            }
        }

        Window("Small quota window", id: "quota-small") {
            quotaWindow(medium: false)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        Window("Medium quota window", id: "quota-medium") {
            quotaWindow(medium: true)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            Text(menuBarSummary.title)
            Divider()
            Text(store.data.status)
            Text(store.data.recommendation)
            Divider()
            Button("Open dashboard") {
                openWindow(id: "dashboard")
                NSApp.activate()
                store.start()
            }
            Button("Open small quota window") {
                openWindow(id: "quota-small")
                NSApp.activate()
            }
            Button("Open medium quota window") {
                openWindow(id: "quota-medium")
                NSApp.activate()
            }
            Button("Refresh usage", action: store.refresh)
                .disabled(store.data.isRefreshing)
            Divider()
            Button("Quit Codex Ticker") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            MenuBarStatusLabel(summary: menuBarSummary)
        }
    }

    private func quotaWindow(medium: Bool) -> some View {
        let now = Date()
        let snapshot = store.widgetSnapshot(at: now)
        return QuotaWidgetView(snapshot: snapshot, date: now, medium: medium)
            .padding(16)
            .frame(width: medium ? 352 : 180, height: 166)
            .task { store.start() }
    }
}
