using System.Text.Json;
using CodexTicker;

internal static class RecommendationChecks
{
    private static readonly DateOnly Monday = new(2026, 11, 16);
    private static readonly DateTimeOffset Now = WorkClock.At(Monday, 10 * 60 + 30);
    private static readonly DateTimeOffset Reset = WorkClock.At(Monday.AddDays(7), 0);
    private static readonly ModelOption Astra = new("gpt-6.2-astra", "Astra",
        ["low", "medium", "high", "max", "ultra"], "low", false, true);
    private static readonly ModelOption Luna = new("gpt-6-luna", "Luna",
        ["low", "medium", "high"], "medium", false, true);

    public static void ReadsExplicitModelCapabilities()
    {
        foreach (string json in new[]
                 {
                     """{"service_tiers":[{"id":"priority","name":"Fast"}]}""",
                     """{"serviceTiers":[{"id":"fast"}]}""",
                     """{"additional_speed_tiers":["fast"]}""",
                     """{"service_tiers":[],"additional_speed_tiers":["fast"]}"""
                 })
        {
            using var document = JsonDocument.Parse(json);
            Equal<bool?>(true, ModelSpeedCapabilities.Read(document.RootElement));
        }
        using var unsupported = JsonDocument.Parse("""{"service_tiers":[]}""");
        Equal<bool?>(false, ModelSpeedCapabilities.Read(unsupported.RootElement));
        using var absent = JsonDocument.Parse("""{"name":"Fast sounding model"}""");
        Equal<bool?>(null, ModelSpeedCapabilities.Read(absent.RootElement));

        var cache = Model(supportsFast: true);
        var unknown = Model(supportsFast: null);
        var denied = Model(supportsFast: false);
        Equal<bool?>(true, ModelSpeedCapabilities.Merge([unknown], [cache]).Single().SupportsFastMode);
        Equal<bool?>(false, ModelSpeedCapabilities.Merge([denied], [cache]).Single().SupportsFastMode);
        Equal<bool?>(null, ModelSpeedCapabilities.Merge([unknown], [cache with { Id = "another-model" }]).Single().SupportsFastMode);
    }

    public static void SlowsDownWithPacingAdvice()
    {
        var result = Calculate(used: 34, deadlineHour: 14, previousUsed: 25);
        Equal<SessionAction?>(SessionAction.SlowDown, result.Guidance?.Action);
        Equal<bool?>(false, result.Guidance?.WeeklyRisk);
        Equal<BudgetWarning?>(null, result.WeeklyWarning);
        Equal("Run fewer turns", result.Recommendation);
        Equal(true, result.ShowsRecommendation);
        Equal(result.Recommendation, result.Warning?.Recommendation);
        Equal(true, result.RecommendationDetail.Contains($"Planned usage by now is {QuotaDisplay.Percent(50)}."));
    }

    public static void KeepsWeeklyRiskSeparate()
    {
        // 28.4 points/hour for 3.5 scheduled hours would use 99.4 points, with 85.8 still available.
        var result = Calculate(used: 14.2, deadlineHour: 14, previousUsed: 0);
        var session = result.Guidance!;
        Equal(SessionAction.KeepPace, session.Action);
        Equal("On track this session", Planner.ActionLabel(session.Action, session.WeeklyRisk));
        Equal("At this pace, your budget should last through this session.", session.BudgetOutlook);
        Equal<BudgetWarning?>(null, result.SessionWarning);
        Equal<BudgetWarning?>(null, result.AdviceWarning(showWeekly: true));
        Equal(result.WeeklyWarning, result.AdviceWarning(showWeekly: false));
        Equal("Reduce your weekly usage rate by about 14%.", result.WeeklyWarning?.Recommendation);
        var end = WorkClock.Local(WorkClock.At(Monday, 13 * 60 + 31));
        Equal($"At this pace, your weekly quota may run out {end:dddd} at {end:HH:mm}.", result.RecommendationDetail);
        var atLimit = Calculate(used: 12.5, deadlineHour: 14, previousUsed: 0);
        Equal("Reduce your weekly usage rate by about 1%.", atLimit.WeeklyWarning?.Recommendation);
    }

    public static void ForecastsAcrossWorkdays()
    {
        var result = Calculate(used: 6, previousUsed: 0, workdays: [DayOfWeek.Monday, DayOfWeek.Friday]);
        var end = WorkClock.Local(WorkClock.At(Monday.AddDays(4), 13 * 60 + 20));
        Equal($"At this pace, your weekly quota may run out {end:dddd} at {end:HH:mm}.", result.RecommendationDetail);
        Equal("Reduce your weekly usage rate by about 8%.", result.Recommendation);
    }

    public static void KeepsBothWarnings()
    {
        var result = Calculate(used: 34, deadlineHour: 14, previousUsed: 20);
        Equal<SessionAction?>(SessionAction.SlowDown, result.Guidance?.Action);
        Equal<bool?>(true, result.Guidance?.WeeklyRisk);
        Equal("Slow down this session", Planner.ActionLabel(result.Guidance!.Action, result.Guidance.WeeklyRisk));
        Equal("Run fewer turns", result.SessionWarning?.Recommendation);
        Equal("Reduce your weekly usage rate by about 33%.", result.WeeklyWarning?.Recommendation);
        Equal(false, result.RecommendationDetail.Contains("session", StringComparison.OrdinalIgnoreCase));

        var paused = Calculate(used: 51.7, deadlineHour: 13, previousUsed: 25);
        Equal<SessionAction?>(SessionAction.Pause, paused.Guidance?.Action);
        Equal("Pause non-urgent turns until your next session", paused.SessionWarning?.Recommendation);
        Equal(paused.SessionWarning?.Recommendation, paused.Recommendation);
        Equal(paused.SessionWarning, paused.AdviceWarning(showWeekly: true));
        Equal(paused.WeeklyWarning, paused.AdviceWarning(showWeekly: false));
        Equal(true, paused.WeeklyWarning is not null);
    }

    public static void PacingAdviceIsIndependentOfTheModel()
    {
        var sol = new Activity(Now, "gpt-6.2-sol", "low", 1, 3_000);
        var routine = Calculate(used: 34, deadlineHour: 14, previousUsed: 25, activity: sol);
        var noCatalog = Calculate(used: 34, deadlineHour: 14, previousUsed: 25, available: []);
        Equal(routine.Recommendation, noCatalog.Recommendation);
        Equal(true, routine.RecentActivity.Contains("Sol · Low"));

        var luna = new Activity(Now, Luna.Id, "low", 1, 3_000);
        Equal("Reduce your weekly usage rate by about 33%.", Calculate(used: 34, deadlineHour: 14, previousUsed: 20, activity: luna).Recommendation);
    }

    public static void PausesWhenTheSessionBudgetIsUsed()
    {
        var manual = Calculate(used: 51.7, deadlineHour: 13, previousUsed: 49);
        Equal<SessionAction?>(SessionAction.Pause, manual.Guidance?.Action);
        Equal("Pause non-urgent turns until your next session", manual.Recommendation);
        Equal(true, manual.ShowsRecommendation);
        Equal<bool?>(true, manual.Warning?.Key.StartsWith("session.", StringComparison.Ordinal));
    }

    public static void KeepsPaceWhenOnTrack()
    {
        var result = Calculate(used: 29, deadlineHour: 14, previousUsed: 25);
        Equal(true, result.Guidance?.Action is SessionAction.KeepPace or SessionAction.RoomToSpeedUp);
        Equal("Keep this pace", result.Recommendation);
        Equal(true, result.ShowsRecommendation);
    }

    public static void SkipsUnavailableOrExhaustedQuota()
    {
        var stale = Calculate(used: 25, deadlineHour: 13, observedAt: Now.AddMinutes(-46));
        Equal(false, stale.ShowsRecommendation);
        Equal("Refresh to check your pace", stale.Recommendation);
        var spent = Calculate(used: 100, deadlineHour: 13);
        Equal(true, spent.ShowsRecommendation);
        var target = WorkClock.Local(WorkClock.At(Monday, 13 * 60));
        Equal($"Manual reset target · {target:ddd, d MMM HH:mm}", spent.Recommendation);
        var scheduled = $"Weekly quota resets {WorkClock.Local(Reset):ddd, d MMM HH:mm}";
        Equal(scheduled, Calculate(used: 100).Recommendation);
        Equal(scheduled, Calculate(used: 100, deadlineHour: 10).Recommendation);
        Equal(false, Calculate(used: 25, deadlineHour: 13, workdays: []).ShowsRecommendation);
    }

    public static void ShowsSessionBudgetOutlook()
    {
        var onTrack = Calculate(used: 29, deadlineHour: 14, previousUsed: 25);
        Equal("At this pace, your budget should last through this session.", onTrack.Guidance?.BudgetOutlook);
        var overspending = Calculate(used: 34, deadlineHour: 14, previousUsed: 25);
        Equal("Session budget may run out early.", overspending.Guidance?.BudgetOutlook);
        var close = Calculate(used: 33, deadlineHour: 14, previousUsed: 25.5);
        Equal("At this pace, you’ll be close to your session target.", close.Guidance?.BudgetOutlook);

        var learning = Calculate(used: 29, deadlineHour: 14);
        Equal("More usage readings will help estimate whether your budget will last.", learning.Guidance?.BudgetOutlook);
        var stale = Calculate(used: 29, deadlineHour: 14, observedAt: Now.AddMinutes(-46));
        Equal<string?>(null, stale.Guidance?.BudgetOutlook);
        var usedUp = Calculate(used: 41, deadlineHour: 14);
        Equal<string?>(null, usedUp.Guidance?.BudgetOutlook);
    }

    public static void ComparesSessionTargetOnTheWeeklyMeter()
    {
        Equal($"Weekly usage {QuotaDisplay.Percent(45)} · Target by session end {QuotaDisplay.Percent(59.7)}",
            QuotaDisplay.SessionComparison(45, 59.7, showUsed: true, isStale: false));
        Equal($"Weekly quota left {QuotaDisplay.Percent(96)} · Target by session end {QuotaDisplay.Percent(72.9)}",
            QuotaDisplay.SessionComparison(4, 27.1, showUsed: false, isStale: false));
        Equal($"Weekly usage at last reading {QuotaDisplay.Percent(30)} · Target by session end {QuotaDisplay.Percent(27.1)}",
            QuotaDisplay.SessionComparison(30, 27.1, showUsed: true, isStale: true));
    }

    public static void LabelsPlannedAndStaleReadings()
    {
        Equal("Planned usage by now", QuotaDisplay.PlannedByNow(true));
        Equal("Planned quota left by now", QuotaDisplay.PlannedByNow(false));
        var reading = WorkClock.Local(WorkClock.At(Monday, 9 * 60));
        Equal($"Current session · Last reading at {reading:HH:mm}", QuotaDisplay.CurrentSessionReading(reading, Now));
        Equal($"Current session · Last reading {reading:ddd, d MMM} at {reading:HH:mm}",
            QuotaDisplay.CurrentSessionReading(reading, Now.AddDays(1)));
    }

    private static DashboardData Calculate(double used, int? deadlineHour = null, double? previousUsed = null,
        DateTimeOffset? observedAt = null, Activity? activity = null, IReadOnlyList<ModelOption>? available = null,
        DayOfWeek[]? workdays = null)
    {
        var quota = new QuotaSample(observedAt ?? Now, Reset, 10080, used);
        QuotaSample[] history = previousUsed is { } before
            ? [new QuotaSample(WorkClock.At(Monday, 10 * 60), Reset, 10080, before), quota]
            : [quota];
        var telemetry = new Telemetry(quota, null, history, activity, available ?? [Astra, Model(true), Luna],
            "Codex account", null);
        var preferences = new Preferences
        {
            Schedule = WorkSchedule.FromSessions(Enumerable.Range(9, 5).Select(hour =>
                new SessionTemplate(Guid.NewGuid(), $"Work {hour}", hour * 60, (hour + 1) * 60))),
            Workdays = workdays ?? [.. Preferences.StandardWorkdays],
            ResetTarget = deadlineHour is { } resetHour ? new(WorkClock.At(Monday, resetHour * 60), Reset) : null
        };
        return Planner.Calculate(telemetry, history, preferences, Now);
    }

    private static ModelOption Model(bool? supportsFast) =>
        new("gpt-6.2-sol", "Sol", ["low", "medium", "high", "max"], "medium", true, supportsFast);

    private static void Equal<T>(T expected, T actual)
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
            throw new InvalidOperationException($"Expected '{expected}', got '{actual}'.");
    }
}
