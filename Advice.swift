import Foundation

func effortName(_ effort: String, model: String?) -> String {
    if effort == "low", model?.hasSuffix("-astra") == true { return "Light" }
    if effort == "xhigh" { return "Extra high" }
    return effort.capitalized
}

private func modelName(_ id: String, in models: [ModelOption]) -> String {
    models.first { $0.id == id }?.name ?? id
}

private func sessionUsageDetail(_ pace: Pace) -> String? {
    guard let used = pace.sessionUsedFraction, let target = pace.sessionTargetFraction else { return nil }
    if let credit = DashboardFormat.carryoverDescription(pace.sessionProgress(showsRemaining: false)) {
        return credit
    }
    return "\(DashboardFormat.percent(used * 100)) of your session budget used. " +
        "Planned usage by now is \(DashboardFormat.percent(target * 100))."
}

private func sessionAdvice(for pace: Pace, quota: QuotaSample, action: PaceAction?) -> BudgetWarning? {
    guard let session = pace.currentSession, quota.usedPercent < pace.budgetPercent else { return nil }
    if action == .pause {
        return BudgetWarning(scope: .session(session), reset: quota.resetsAt,
                             recommendation: "Pause non-urgent turns until your next session",
                             detail: "You’ve reached your session target.")
    }
    guard action == .slowDown else { return nil }
    let forecast = (pace.sessionProjectedRoomToTarget ?? 0) < -0.75
        ? "At this pace, you could reach your session target before the session ends." : nil
    let detail = [sessionUsageDetail(pace), forecast].compactMap { $0 }.joined(separator: " ")
    return BudgetWarning(scope: .session(session), reset: quota.resetsAt,
                         recommendation: "Run fewer turns", detail: detail)
}

private func weeklyAdvice(for pace: Pace, quota: QuotaSample, now: Date) -> BudgetWarning? {
    guard PaceAction.weekly(pace: pace, quota: quota, now: now) == .slowDown else { return nil }
    let recommendation = pace.weeklyUsageReductionPercent.map {
        "Reduce your weekly usage rate by about \(DashboardFormat.percent(Double($0)))."
    } ?? "Reduce your weekly usage rate."
    let deadline = pace.planEndsAt < quota.resetsAt ? "your reset target" : "the scheduled reset"
    let forecast: String
    if pace.budgetPercent < 100 {
        forecast = "At this pace, you could reach your \(DashboardFormat.percent(pace.budgetPercent)) weekly target before \(deadline)."
    } else if let date = pace.exhaustionDate, let day = Workday(rawValue: WorkClock.calendar.component(.weekday, from: date)) {
        forecast = "At this pace, your weekly quota may run out \(day.title) at \(DashboardFormat.time(date))."
    } else {
        forecast = "At this pace, your weekly quota may run out by \(deadline)."
    }
    return BudgetWarning(scope: .weekly(Int(pace.budgetPercent)), reset: quota.resetsAt,
                         recommendation: recommendation, detail: forecast, deadline: pace.planEndsAt)
}

func dashboardData(
    telemetry: Telemetry?,
    history: [QuotaSample],
    now: Date,
    isRefreshing: Bool,
    isDemo: Bool,
    schedule: WorkSchedule = .standard,
    resetTarget: ManualResetTarget? = nil,
    workdays: Set<Workday> = Workday.standard
) -> DashboardData {
    let models = telemetry?.models ?? []
    let activity = telemetry?.activity
    let recent = activity.flatMap { item in
        (0...3600).contains(now.timeIntervalSince(item.observedAt)) ? item : nil
    }
    let activityText: String
    if let recent {
        let current = recent.model.map { modelName($0, in: models) } ?? "Model unavailable"
        let effort = recent.effort.map { " · \(effortName($0, model: recent.model))" } ?? ""
        let turns = recent.turns == 1 ? "1 turn" : "\(recent.turns) turns"
        activityText = "\(current)\(effort) · \(turns) in the last hour"
    } else {
        activityText = "No recent local Codex activity"
    }

    let quota = telemetry?.quota
    let pace = quota.flatMap {
        $0.resetsAt > now
            ? calculatePace(
                quota: $0, history: history, now: now, schedule: schedule, resetTarget: resetTarget, workdays: workdays
            )
            : nil
    }
    let manualDeadline = quota.flatMap { resetTarget?.activeDeadline(for: $0, now: now) }
    let hasManualDeadline = manualDeadline != nil
    let quotaAge = quota.map { now.timeIntervalSince($0.observedAt) }
    let isStale = quotaAge.map { !(0...45 * 60).contains($0) } ?? false
    let guidance = pace.flatMap { sessionGuidance(for: $0, quota: quota, now: now) }
    let shortQuota = telemetry?.shortQuota.flatMap { $0.resetsAt > now ? $0 : nil }
    let status: String
    let recommendation: String
    let detail: String
    let tone: RecommendationTone
    let sessionWarning: BudgetWarning?
    let weeklyWarning: BudgetWarning?
    if let quota, let pace {
        sessionWarning = sessionAdvice(for: pace, quota: quota, action: guidance?.action)
        weeklyWarning = weeklyAdvice(for: pace, quota: quota, now: now)
    } else {
        sessionWarning = nil
        weeklyWarning = nil
    }

    if let quota, quota.resetsAt <= now {
        (status, recommendation, detail, tone) = (
            "Waiting for reset data",
            "Refresh after the reset",
            "The last confirmed weekly reading belongs to the previous window.",
            .neutral
        )
    } else if quota == nil || isStale {
        (status, recommendation, detail, tone) = (
            quota == nil ? "Waiting for quota" : "Quota reading is stale",
            quota == nil ? "Waiting for Codex usage" : "Refresh to check your pace",
            quota == nil
                ? "Once Codex reports your weekly allowance, your schedule and pace will appear here."
                : "Open or continue a Codex task as usual if a live account reading is unavailable.",
            .neutral
        )
    } else if let quota, quota.usedPercent >= 100 {
        (status, recommendation, detail, tone) = (
            "Weekly limit reached",
            manualDeadline.map { "Manual reset target · \(DashboardFormat.dateTime($0))" }
                ?? "Weekly quota resets \(DashboardFormat.dateTime(quota.resetsAt))",
            "The latest account reading shows the weekly allowance at 100%.",
            .critical
        )
    } else if let quota, let pace, quota.usedPercent >= pace.budgetPercent {
        (status, recommendation, detail, tone) = (
            "Weekly target reached",
            "Pause to keep your reserve",
            "You’ve reached your \(DashboardFormat.percent(pace.budgetPercent)) weekly target.",
            .critical
        )
    } else if let quota, let pace, let weeklyWarning, guidance?.action != .pause {
        let withinSession = pace.exhaustionDate.map { date in
            pace.currentSession.map { date <= $0.end } ?? false
        } ?? false
        (status, recommendation, detail, tone) = (
            "Slow down this week", weeklyWarning.recommendation, weeklyWarning.detail,
            withinSession || quota.usedPercent >= 90 ? .critical : .caution
        )
    } else if let sessionWarning {
        let paused = guidance?.action == .pause
        (status, recommendation, detail, tone) = (
            paused ? "Session budget used" : "Slow down this session",
            sessionWarning.recommendation, sessionWarning.detail, paused ? .critical : .caution
        )
    } else if let pace, pace.remainingWorkHours == 0 {
        (status, recommendation, detail, tone) = (
            "Workweek complete",
            hasManualDeadline ? "No more work scheduled before your target" : "No scheduled work before reset",
            "Any extra Codex activity will use the allowance shown above.",
            .neutral
        )
    } else if let pace, pace.recentRate != nil || guidance?.action == .keepPace || guidance?.action == .roomToSpeedUp {
        let ahead = (quota?.usedPercent ?? 0) > pace.targetPercent + 2
        (status, recommendation, detail, tone) = (
            ahead ? "Pace is sustainable" : "On pace",
            "Keep this pace",
            ahead
                ? "Usage is above the schedule target, and your recent pace fits the remaining allowance."
                : "Usage fits your current pacing target.",
            .healthy
        )
    } else {
        (status, recommendation, detail, tone) = (
            "Learning your pace",
            "Waiting for more usage readings",
            "The schedule target updates throughout the day. Forecasts need at least 30 minutes of observed work time.",
            .neutral
        )
    }

    return DashboardData(
        quota: quota, pace: pace, usesManualResetTarget: hasManualDeadline,
        guidance: guidance,
        shortQuota: shortQuota, status: status,
        recommendation: recommendation,
        recommendationDetail: detail, recommendationTone: tone,
        recentActivity: activityText,
        source: telemetry?.source ?? "Connecting to Codex",
        isRefreshing: isRefreshing, isDemo: isDemo, error: telemetry?.error,
        sessionWarning: sessionWarning, weeklyWarning: weeklyWarning,
        bankedResets: telemetry?.bankedResets
    )
}
