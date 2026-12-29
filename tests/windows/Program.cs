using System.Text.Json;
using CodexTicker;

internal static class ScheduleChecks
{
    private static readonly DateOnly Monday = new(2026, 11, 16);
    private static readonly DateTimeOffset WindowStart = WorkClock.At(Monday, 10 * 60);
    private static readonly DateTimeOffset Reset = WorkClock.At(Monday.AddDays(7), 10 * 60);

    private static int Main()
    {
        (string Name, Action Check)[] checks =
        [
            ("The schedule draft commits all tabs together and preserves unrelated preferences", SavesScheduleTabs),
            ("All-day mode preserves the saved schedule and hidden edits stay in the draft", IgnoresHiddenEdits),
            ("A day off only excludes its date and preserves elapsed quota history", ExcludesOneDate),
            ("All-day pacing keeps a reserve without attributing usage to sessions", PlansAllDay),
            ("Session shares respect the weekly usage target", PlansReserve),
            ("Legacy schedules retain their hours on every day", ReadsLegacySchedule),
            ("Named shared sessions remain the default for every day", ReadsNamedSchedule),
            ("Per-day and empty overrides survive local JSON storage", RoundTripsDayOverrides),
            ("Applying one shared schedule replaces day overrides", AppliesEntireWeek),
            ("Day and week drafts stay separate while switching scope", KeepsScopeDrafts),
            ("Saved session templates are reusable snapshots of a single session layout", AppliesSessionTemplates),
            ("Quota targets use enabled days and each day's durations", PlansPerDayDurations),
            ("Quota windows clip sessions before calculating shares", ClipsQuotaWindow),
            ("Weekly tray readings follow quota orientation and plan targets", TrayReadingChecks.WeeklyOrientations),
            ("Session tray readings use the current session allowance", TrayReadingChecks.SessionOrientations),
            ("Stale weekly tray readings retain values with an unknown tone", TrayReadingChecks.StaleReadings),
            ("Off-hours and unavailable session tray readings omit numbers", TrayReadingChecks.UnavailableSessions),
            ("Missing tray targets remain absent", TrayReadingChecks.MissingTargets),
            ("Tray display geometry clamps while values retain overspend", TrayReadingChecks.ClampedGeometry),
            ("Tray colors compare used quota independently of orientation", TrayReadingChecks.PaceTones),
            ("Session change uses the latest distinct in-session reading", SessionDeltaChecks.UsesLatestDistinctReading),
            ("Session remaining change stops at zero", SessionDeltaChecks.CapsRemainingChangeAtZero),
            ("Session change rejects stale, missing and reset comparisons", SessionDeltaChecks.RejectsUnavailableComparisons),
            ("The normal planner provides the Session change", SessionDeltaChecks.PlannerExposesTheChange),
            ("Fast support requires explicit model capabilities", RecommendationChecks.ReadsExplicitModelCapabilities),
            ("Refresh and restart preserve a future manual reset target", RetainsManualResetTargetAcrossRefresh),
            ("The weekly display prioritizes saved targets independently of pacing", DisplaysSavedResetTarget),
            ("Banked reset summaries are separate from local quota history", BankedResetChecks.ReadsLiveSummary),
            ("Passed reset targets retire with their quota window", RetiresPassedManualResetTarget),
            ("Over-pace advice calls for fewer turns", RecommendationChecks.SlowsDownWithPacingAdvice),
            ("Weekly advice leaves a healthy session on track", RecommendationChecks.KeepsWeeklyRiskSeparate),
            ("Weekly forecasts skip breaks and days off", RecommendationChecks.ForecastsAcrossWorkdays),
            ("Session and weekly warnings can coexist", RecommendationChecks.KeepsBothWarnings),
            ("Pacing advice is independent of model and effort", RecommendationChecks.PacingAdviceIsIndependentOfTheModel),
            ("A used session budget prompts a pause", RecommendationChecks.PausesWhenTheSessionBudgetIsUsed),
            ("On-pace advice keeps the current pace", RecommendationChecks.KeepsPaceWhenOnTrack),
            ("Stale or exhausted quota gives the appropriate pacing advice", RecommendationChecks.SkipsUnavailableOrExhaustedQuota),
            ("Session advice explains whether the budget will last", RecommendationChecks.ShowsSessionBudgetOutlook),
            ("Session targets match the selected weekly meter", RecommendationChecks.ComparesSessionTargetOnTheWeeklyMeter),
            ("Planned and stale readings identify the right time", RecommendationChecks.LabelsPlannedAndStaleReadings),
        ];

        foreach (var (name, check) in checks)
        {
            try
            {
                check();
                Console.WriteLine($"PASS {name}");
            }
            catch (Exception error)
            {
                Console.Error.WriteLine($"FAIL {name}\n{error}");
                return 1;
            }
        }

        Console.WriteLine($"{checks.Length} Windows schedule checks passed.");
        return 0;
    }

    private static void RetainsManualResetTargetAcrossRefresh()
    {
        var now = Reset.AddDays(-2);
        var target = new ManualResetTarget(now.AddHours(12), Reset);
        var preferences = new Preferences { ResetTarget = target };
        Equal(target, preferences.AfterQuotaRefresh(null, now).ResetTarget, "missing quota preserves the target");
        foreach (var reset in new[] { Reset.AddSeconds(6), now.AddDays(7), target.TargetAt, now.AddHours(1), Reset })
        {
            var reading = new QuotaSample(now, reset, 10080, 28);
            preferences = JsonSerializer.Deserialize<Preferences>(
                JsonSerializer.Serialize(preferences.AfterQuotaRefresh(reading, now)))!;
            Equal(target, preferences.ResetTarget, "saved target after refresh and restart");
            Equal(target.TargetAt < reset, target.ActiveDeadline(now, reset).HasValue, "target is active only before reset");
            var telemetry = new Telemetry(reading, null, [], null, [], "Test", null);
            var pace = Planner.Calculate(telemetry, [], preferences, now).Pace;
            Equal(target.TargetAt < reset ? target.TargetAt : reset, pace?.PlanEndsAt, "planning deadline");
        }
    }

    private static void DisplaysSavedResetTarget()
    {
        var now = Reset.AddDays(-2);
        var target = new ManualResetTarget(now.AddHours(12), Reset);
        var scheduled = QuotaDisplay.WeeklyReset(null, Reset, now);
        Equal("Scheduled reset", scheduled.Label, "default label");
        Equal(Reset, scheduled.Date, "default date");
        Assert(scheduled.Note is null, "no target status without a target");

        foreach (var reset in new[] { Reset, target.TargetAt, now.AddHours(1) })
        {
            var display = QuotaDisplay.WeeklyReset(target, reset, now);
            Equal("Manual reset target", display.Label, "saved target label");
            Equal(target.TargetAt, display.Date, "saved target date");
            Equal(target.TargetAt < reset ? "Pacing uses this target." : "Target saved. Pacing uses the scheduled account reset.",
                display.Note, "target status");
        }
        Equal("Target passed. Pacing uses the scheduled account reset.",
            QuotaDisplay.WeeklyReset(target, Reset, target.TargetAt).Note, "passed target status");
    }

    private static void RetiresPassedManualResetTarget()
    {
        var target = new ManualResetTarget(Reset.AddDays(-2), Reset);
        var preferences = new Preferences { ResetTarget = target };
        var now = target.TargetAt.AddHours(1);
        var reading = new QuotaSample(now, Reset.AddSeconds(6), 10080, 28);
        Equal(target, preferences.AfterQuotaRefresh(reading, now).ResetTarget, "passed target in the current window");
        var telemetry = new Telemetry(reading, null, [], null, [], "Test", null);
        Equal(reading.ResetsAt, Planner.Calculate(telemetry, [], preferences, now).Pace?.PlanEndsAt, "passed target is inactive");
        Assert(preferences.AfterQuotaRefresh(reading, Reset).ResetTarget is null, "original window ended");
        var rolledOver = reading with { ResetsAt = now.AddDays(7) };
        Assert(preferences.AfterQuotaRefresh(rolledOver, now).ResetTarget is null, "target predates the new window");
        Assert(new Preferences().AfterQuotaRefresh(reading, now).ResetTarget is null, "refresh preserves an explicit clear");
    }

    private static void ReadsLegacySchedule()
    {
        const string json = """
            {"MorningStart":540,"MorningEnd":720,"AfternoonStart":780,"AfternoonEnd":1020}
            """;
        var schedule = Deserialize(json);
        Assert(schedule.IsValid, "Legacy schedule should remain valid.");
        foreach (var day in Enum.GetValues<DayOfWeek>())
        {
            var entries = schedule.EntriesOn(day);
            Equal(2, entries.Count, $"{day} entry count");
            Equal(540, entries[0].StartMinute, $"{day} morning start");
            Equal(720, entries[0].EndMinute, $"{day} morning end");
            Equal(WorkSchedule.MorningId, entries[0].Id, $"{day} stable morning ID");
            Equal(780, entries[1].StartMinute, $"{day} afternoon start");
            Equal(1020, entries[1].EndMinute, $"{day} afternoon end");
        }
    }

    private static void ReadsNamedSchedule()
    {
        const string json = """
            {
              "MorningStart":570,"MorningEnd":750,"AfternoonStart":840,"AfternoonEnd":1095,
              "Sessions":[
                {"Id":"00000000-0000-4000-8000-000000000003","Name":"Custom work","StartMinute":660,"EndMinute":810}
              ]
            }
            """;
        var schedule = Deserialize(json);
        Assert(schedule.IsValid, "Named schedule should remain valid.");
        foreach (var day in Enum.GetValues<DayOfWeek>())
        {
            var entry = schedule.EntriesOn(day).Single();
            Equal("Custom work", entry.Name, $"{day} custom name");
            Equal(660, entry.StartMinute, $"{day} custom start");
            Equal(810, entry.EndMinute, $"{day} custom end");
        }
    }

    private static void RoundTripsDayOverrides()
    {
        var shared = Session(1, "Shared", 540, 660);
        var tuesday = Session(2, "Tuesday shift", 780, 990);
        var original = WorkSchedule.FromSessions([shared]);
        var updated = original.WithDaySessions(DayOfWeek.Tuesday, [tuesday])
            .WithDaySessions(DayOfWeek.Friday, []);
        var restored = Deserialize(JsonSerializer.Serialize(updated));

        Assert(restored.IsValid, "Day overrides should round-trip as a valid schedule.");
        Equal(shared, restored.EntriesOn(DayOfWeek.Monday).Single(), "Unedited day retains shared hours");
        Equal(tuesday, restored.EntriesOn(DayOfWeek.Tuesday).Single(), "Tuesday keeps its hours");
        Equal(0, restored.EntriesOn(DayOfWeek.Friday).Count, "An empty day stays empty");
        Equal(shared, restored.EntriesOn(DayOfWeek.Saturday).Single(), "Weekend still inherits shared hours");
        Equal(shared, original.EntriesOn(DayOfWeek.Tuesday).Single(), "Editing creates an independent schedule");

        var invalid = restored.WithDaySessions(DayOfWeek.Sunday,
            [Session(3, "First", 540, 660), Session(4, "Overlap", 600, 720)]);
        Assert(!invalid.IsValid, "An invalid override should make the schedule invalid.");
        var otherDay = restored.WithDaySessions(DayOfWeek.Wednesday, [shared]);
        Assert(otherDay.IsValid, "The same stable template ID can appear on different days.");
    }

    private static void AppliesEntireWeek()
    {
        var selected = Session(2, "Late shift", 660, 900);
        var perDay = WorkSchedule.Standard.WithDaySessions(DayOfWeek.Tuesday, [selected])
            .WithDaySessions(DayOfWeek.Sunday, []);
        var shared = Deserialize(JsonSerializer.Serialize(
            WorkSchedule.FromSessions(perDay.EntriesOn(DayOfWeek.Tuesday))));
        foreach (var day in Enum.GetValues<DayOfWeek>())
            Equal(selected, shared.EntriesOn(day).Single(), $"{day} uses the shared selection");

        var emptyWeek = Deserialize(JsonSerializer.Serialize(
            WorkSchedule.FromSessions(perDay.EntriesOn(DayOfWeek.Sunday))));
        Assert(emptyWeek.IsValid, "An empty entire week is valid.");
        foreach (var day in Enum.GetValues<DayOfWeek>())
            Equal(0, emptyWeek.EntriesOn(day).Count, $"{day} is cleared");
    }

    private static void PlansPerDayDurations()
    {
        var monday = Session(1, "Monday work", 540, 660);
        var tuesday = Session(2, "Tuesday work", 600, 780);
        var disabled = Session(3, "Disabled day", 540, 720);
        var schedule = WorkSchedule.FromSessions([])
            .WithDaySessions(DayOfWeek.Monday, [monday])
            .WithDaySessions(DayOfWeek.Tuesday, [tuesday])
            .WithDaySessions(DayOfWeek.Wednesday, [])
            .WithDaySessions(DayOfWeek.Thursday, [disabled]);
        var pace = Plan(schedule, [DayOfWeek.Monday, DayOfWeek.Tuesday, DayOfWeek.Wednesday], WindowStart.AddMinutes(30));

        // The window opens halfway through Monday's two-hour template.
        Equal(3, pace.Sessions.Count, "First Monday, Tuesday and next Monday are planned");
        Equal(monday, pace.Sessions[0].Template, "First day's selected template");
        Equal(tuesday, pace.Sessions[1].Template, "Tuesday's selected template");
        Equal(monday, pace.Sessions[2].Template, "Next Monday inherits its weekday override");
        Near(20, pace.Sessions[0].TargetPercent, "One clipped hour out of five");
        Near(60, pace.Sessions[1].TargetPercent, "Three Tuesday hours out of five");
        Near(20, pace.Sessions[2].TargetPercent, "One next-Monday hour out of five");
        Near(20, pace.Sessions[0].CumulativeTargetPercent, "First session target");
        Near(80, pace.Sessions[1].CumulativeTargetPercent, "Tuesday session target");
        Near(100, pace.Sessions[2].CumulativeTargetPercent, "Final session target");
        Near(10, pace.TargetPercent, "Elapsed scheduled half hour");
        Near(4.5, pace.RemainingWorkHours, "Future work uses per-day durations");
        Assert(pace.Sessions.All(session => WorkClock.Day(session.Start).DayOfWeek is DayOfWeek.Monday or DayOfWeek.Tuesday),
            "The enabled empty day and disabled non-empty day must not add hours.");
    }

    private static void KeepsScopeDrafts()
    {
        var original = WorkSchedule.FromSessions([Session(1, "Original", 540, 660)]);
        var draft = new ScheduleDraft(new Preferences
        {
            Schedule = original, Workdays = [DayOfWeek.Monday, DayOfWeek.Tuesday]
        }, WindowStart);
        Assert(draft.Scope == ScheduleScope.EntireWeek, "New drafts open in entire week mode");
        draft.SelectScope(ScheduleScope.EditedDays);
        draft.SelectDay(DayOfWeek.Tuesday);
        var tuesdayList = draft.ActiveList;
        var id = draft.Sessions.Single().Id;
        draft.UpdateSession(id, session => session with { Name = "Tuesday draft" }, tuesdayList);

        draft.SelectScope(ScheduleScope.EntireWeek);
        Equal("Tuesday draft", draft.Sessions.Single().Name, "Whole-week draft starts from selected day");
        var weekList = draft.ActiveList;
        draft.UpdateSession(id, session => session with { Name = "Weekly draft" }, weekList);
        draft.SelectScope(ScheduleScope.EditedDays);
        Equal("Tuesday draft", draft.Sessions.Single().Name, "Day draft survives switching to weekly mode");
        draft.SelectDay(DayOfWeek.Monday);
        Equal("Original", draft.Sessions.Single().Name, "Other day's draft remains independent");

        // Native time controls can finish editing after their day or scope is hidden.
        draft.UpdateSession(id, session => session with { StartMinute = 570 }, tuesdayList);
        Equal(540, draft.Sessions.Single().StartMinute, "Late Tuesday update must not change Monday");
        draft.SelectScope(ScheduleScope.EntireWeek);
        Equal("Weekly draft", draft.Sessions.Single().Name, "Weekly edits survive returning from day mode");
        Equal(540, draft.Sessions.Single().StartMinute, "Late day edit must not change weekly draft");
        var weekly = draft.ScheduleToSave;
        Assert(Enum.GetValues<DayOfWeek>().All(day => weekly.EntriesOn(day).Single().Name == "Weekly draft"),
            "Whole-week save should apply the shared draft to every day.");

        draft.SelectScope(ScheduleScope.EditedDays);
        var individual = draft.ScheduleToSave;
        Equal(570, individual.EntriesOn(DayOfWeek.Tuesday).Single().StartMinute, "Late field update keeps its original day");
        Equal("Tuesday draft", individual.EntriesOn(DayOfWeek.Tuesday).Single().Name, "Tuesday name remains");
        var reopened = new ScheduleDraft(new Preferences { Schedule = individual, Workdays = [DayOfWeek.Tuesday] }, WindowStart);
        Equal("Tuesday draft", reopened.Sessions.Single().Name, "Weekly preview starts with the selected day");
        Equal("Original", reopened.ScheduleToSave.EntriesOn(DayOfWeek.Monday).Single().Name, "Preview preserves overrides");
        reopened.UpdateSession(id, session => session with { Name = "Shared" }, reopened.ActiveList);
        Assert(Enum.GetValues<DayOfWeek>().All(day => reopened.ScheduleToSave.EntriesOn(day).Single().Name == "Shared"),
            "Editing the default scope changes every day");
        Equal("Original", original.EntriesOn(DayOfWeek.Tuesday).Single().Name, "Draft edits do not mutate saved schedule");
    }

    private static void AppliesSessionTemplates()
    {
        var original = JsonSerializer.Deserialize<Preferences>("{}")!;
        Equal(0, original.SessionTemplates.Length, "Existing preferences start with an empty template library");
        var session = Session(3, "Focus", 660, 780);
        var template = SavedSessionTemplate.Create("  Late shift  ", [session])!;
        var split = SavedSessionTemplate.Create("Split", [
            Session(2, "Afternoon", 840, 1095), Session(1, "Morning", 570, 735)])!;
        Equal("09:30–12:15, 14:00–18:15", split.Hours(), "Picker shows hours in chronological order");
        Equal("Afternoon", split.Sessions[0].Name, "Preview leaves the stored order intact");
        Assert(SavedSessionTemplate.Create(" ", [session]) is null, "Blank template names are rejected");
        Assert(SavedSessionTemplate.Create("Empty", []) is null, "Empty layouts are rejected");
        Assert(SavedSessionTemplate.Create("Overlap", [session, Session(4, "Overlap", 700, 800)]) is null,
            "Invalid layouts are rejected");
        var other = template with { Name = "Early" };
        Assert(!SavedSessionTemplate.NameExists("late SHIFT", [template, other], template.Name), "Can keep own name");
        Assert(SavedSessionTemplate.NameExists(" EARLY ", [template, other], template.Name), "Cannot overwrite another template");
        Assert(SavedSessionTemplate.NameExists("late shift", [template]), "New names must be unique");
        var saved = original with { SessionTemplates = [template] };
        var restored = JsonSerializer.Deserialize<Preferences>(JsonSerializer.Serialize(saved))!.SessionTemplates.Single();
        Equal("Late shift", restored.Name, "Template name survives storage");
        Equal(session, restored.Sessions.Single(), "Session details survive storage");

        var draft = new ScheduleDraft(original with { Workdays = [DayOfWeek.Tuesday] }, WindowStart);
        draft.SelectScope(ScheduleScope.EditedDays);
        draft.ApplyTemplate(restored);
        Equal(session, draft.ScheduleToSave.EntriesOn(DayOfWeek.Tuesday).Single(), "Template replaces the selected day");
        Assert(draft.ScheduleToSave.EntriesOn(DayOfWeek.Monday).SequenceEqual(original.Schedule.EntriesOn(DayOfWeek.Monday)),
            "Another day's schedule remains unchanged");
        draft.UpdateSession(session.Id, entry => entry with { Name = "Edited" }, draft.ActiveList);
        draft.SelectScope(ScheduleScope.EntireWeek);
        draft.ApplyTemplate(restored);
        Assert(Enum.GetValues<DayOfWeek>().All(day => draft.ScheduleToSave.EntriesOn(day).Single() == session),
            "Whole-week mode uses the stored sessions on every day");
        draft.SelectScope(ScheduleScope.EditedDays);
        Equal("Edited", draft.Sessions.Single().Name, "Weekly apply leaves the day draft alone");
        var edit = new ScheduleDraft(original with { Schedule = WorkSchedule.FromSessions(restored.Sessions) }, WindowStart);
        edit.UpdateSession(session.Id, entry => entry with { EndMinute = 840 }, edit.ActiveList);
        var updated = SavedSessionTemplate.Create(" Later ", edit.Sessions)!;
        var reopened = JsonSerializer.Deserialize<SavedSessionTemplate>(JsonSerializer.Serialize(updated))!;
        Equal("Later", reopened.Name, "Edited template name survives storage");
        Equal("Edited", draft.Sessions.Single().Name, "Template edits preserve the day draft");
        Equal(session, restored.Sessions.Single(), "Editing the draft leaves the saved template alone");
        draft.ApplyTemplate(reopened);
        var library = new List<SavedSessionTemplate> { other, reopened };
        library.Remove(reopened);
        var remaining = JsonSerializer.Deserialize<Preferences>(JsonSerializer.Serialize(
            saved with { SessionTemplates = library.ToArray() }))!;
        Equal(other.Name, remaining.SessionTemplates.Single().Name, "Only the selected template is removed");
        library.Remove(other);
        var empty = JsonSerializer.Deserialize<Preferences>(JsonSerializer.Serialize(
            saved with { SessionTemplates = library.ToArray() }))!;
        Equal(0, empty.SessionTemplates.Length, "Deleting the last template survives restart");
        Equal(840, draft.Sessions.Single().EndMinute, "Deleting templates preserves applied hours");
    }

    private static void SavesScheduleTabs()
    {
        var original = JsonSerializer.Deserialize<Preferences>("{}")!;
        Assert(original.DaysOff.Length == 0, "Older profiles start without exceptions.");
        var draft = new ScheduleDraft(original, WindowStart);
        Equal(ScheduleEditorTab.Schedule, draft.OpeningTab, "Default schedule tab");
        foreach (int oldTab in new[] { 0, 1 })
        {
            var legacy = original with { AllDay = true, LastScheduleTab = (ScheduleEditorTab)oldTab };
            Equal(ScheduleEditorTab.Schedule, new ScheduleDraft(legacy, WindowStart).OpeningTab,
                "Workdays and Sessions both reopen on Schedule");
        }
        var allDay = original with { AllDay = true, LastScheduleTab = (ScheduleEditorTab)99 };
        Equal(ScheduleEditorTab.Budget, new ScheduleDraft(allDay, WindowStart).OpeningTab,
            "Unknown tab falls back to Budget in all-day mode");
        draft.Workdays.Remove(DayOfWeek.Monday);
        draft.DaysOff.Add(Monday.AddDays(2));
        draft.SelectScope(ScheduleScope.EditedDays);
        draft.SelectDay(DayOfWeek.Tuesday);
        var list = draft.ActiveList;
        var session = draft.Sessions[0];
        draft.UpdateSession(session.Id, item => item with { Name = "  " }, list);
        draft.SelectDay(DayOfWeek.Friday);
        draft.BudgetPercent = 95;
        Assert(!draft.CanSave, "An invalid session blocks Save even on another day or tab.");
        draft.UpdateSession(session.Id, item => item with { Name = " Focus " }, list);
        Assert(draft.CanSave, "The corrected draft is valid.");
        Assert(original.Workdays.Contains(DayOfWeek.Monday) && original.DaysOff.Length == 0 &&
            original.Schedule.EntriesOn(DayOfWeek.Tuesday)[0] == session && original.BudgetPercent == 100,
            "Discarding the draft leaves the stored preferences untouched.");

        draft.LastTab = ScheduleEditorTab.Schedule;
        var cancelled = draft.ApplyTo(original, saveSchedule: false);
        Equal(original with { LastScheduleTab = ScheduleEditorTab.Schedule }, cancelled, "Cancel keeps only the selected tab");
        Equal(ScheduleEditorTab.Schedule, new ScheduleDraft(cancelled, WindowStart).OpeningTab, "Reopen after Cancel");
        Equal(ScheduleEditorTab.Schedule, new ScheduleDraft(cancelled with { AllDay = true }, WindowStart).OpeningTab,
            "All-day mode respects the selected tab");

        draft.LastTab = ScheduleEditorTab.Budget;
        var latest = original with { ShowUsed = true, ResetTarget = new ManualResetTarget(Reset.AddHours(-1), Reset) };
        var saved = JsonSerializer.Deserialize<Preferences>(JsonSerializer.Serialize(draft.ApplyTo(latest)))!;
        Equal(ScheduleEditorTab.Budget, new ScheduleDraft(saved, WindowStart).OpeningTab, "Selected tab survives restart");
        Assert(!saved.Workdays.Contains(DayOfWeek.Monday), "Workday selection survives saving.");
        Equal(Monday.AddDays(2), saved.DaysOff.Single(), "Date exception survives saving");
        Equal("Focus", saved.Schedule.EntriesOn(DayOfWeek.Tuesday)[0].Name, "Session edit survives saving");
        Equal(95, saved.BudgetPercent, "Weekly target survives saving");
        Assert(saved.ShowUsed && saved.ResetTarget == latest.ResetTarget, "Refresh changes survive Save.");
    }

    private static void IgnoresHiddenEdits()
    {
        var original = new Preferences { Workdays = [DayOfWeek.Monday], DaysOff = [Monday] };
        var draft = new ScheduleDraft(original, WindowStart);
        draft.SelectScope(ScheduleScope.EntireWeek);
        draft.Workdays.Clear();
        draft.DaysOff.Clear();
        draft.UpdateSession(draft.Sessions[0].Id, entry => entry with { Name = "" }, draft.ActiveList);
        draft.AllDay = true;
        draft.BudgetPercent = 90;
        Assert(draft.CanSave, "Hidden invalid hours do not block all-day pacing.");
        var saved = draft.ApplyTo(original);
        Equal(original with { AllDay = true, BudgetPercent = 90 }, saved, "All-day edits preserve the saved schedule");
        draft.AllDay = false;
        Assert(!draft.CanSave && draft.Workdays.Count == 0 && draft.DaysOff.Count == 0,
            "Switching back restores the pending draft and validation.");
    }

    private static void ExcludesOneDate()
    {
        var now = WindowStart.AddMinutes(30);
        var quota = new QuotaSample(now, Reset, 10080, 10);
        var telemetry = new Telemetry(quota, null, [], null, [], "Test", null);
        var original = new Preferences
        {
            Schedule = WorkSchedule.FromSessions([Session(1, "Shift", 540, 660)]),
            Workdays = [DayOfWeek.Monday], BudgetPercent = 90
        };
        Pace Plan(Preferences prefs) => Planner.Calculate(telemetry, [], prefs, now).Pace!;
        var draft = new ScheduleDraft(original, now);
        var nextMonday = Monday.AddDays(7);
        draft.DaysOff.Add(nextMonday);
        draft.DaysOff.Add(nextMonday);
        var saved = draft.ApplyTo(original);
        Equal(1, saved.DaysOff.Length, "Only one exception for a repeated date");
        var holiday = Plan(saved);
        Equal(Monday, WorkClock.Day(holiday.Sessions.Single().Start), "The first Monday is still scheduled");
        Near(90, holiday.CurrentSession?.TargetPercent, "The holiday share goes to the remaining session");
        Near(0.5, holiday.RemainingWorkHours, "Time left excludes the holiday");
        draft.DaysOff.Remove(nextMonday);
        Equal(2, Plan(draft.ApplyTo(original)).Sessions.Count, "Removing a day off restores both Mondays");
        var past = new ScheduleDraft(original with { DaysOff = [Monday] }, now.AddDays(1));
        Equal(nextMonday, WorkClock.Day(Plan(past.ApplyTo(original)).Sessions.Single().Start),
            "Saving later in the window still excludes a past day off");
        Near(167.5, Plan(saved with { AllDay = true }).RemainingWorkHours, "Continuous pacing ignores days off");
    }

    private static void PlansAllDay()
    {
        var legacy = JsonSerializer.Deserialize<Preferences>("{}")!;
        Assert(!legacy.AllDay && legacy.BudgetPercent == 100, "Existing profiles keep their defaults.");
        var now = WindowStart.AddHours(1);
        var target = new ManualResetTarget(now.AddHours(1), Reset);
        var original = legacy with { AllDay = true, BudgetPercent = 90, Workdays = [], ResetTarget = target };
        var saved = JsonSerializer.Deserialize<Preferences>(JsonSerializer.Serialize(original))!;
        var quota = new QuotaSample(now, Reset, 10080, 88);
        var earlier = quota with { ObservedAt = now.AddMinutes(-30), UsedPercent = 86 };
        var telemetry = new Telemetry(quota, null, [earlier], null, [], "Test", null);
        var data = Planner.Calculate(telemetry, [earlier], saved, now);
        var pace = data.Pace!;
        Assert(pace.AllDay && pace.Sessions.Count == 0 && pace.CurrentSession is null &&
            data.Guidance is null && data.SessionDelta is null && data.SessionWarning is null, "No sessions in all-day mode.");
        Near(45, pace.WeeklyTarget, "Halfway to an earlier manual reset");
        Near(1, pace.RemainingWorkHours, "Continuous remaining time");
        Near(92, pace.ProjectedPercent, "Forecast includes time outside sessions");
        Assert(data.WeeklyWarning?.Recommendation.Contains("50%") == true, "Cut applies to future usage.");
        var tray = TrayQuotaReading.Make(data, now, false, false);
        Near(0.55, tray.Marker, "Weekly target remaining");
        Near(0.12, tray.Amount, "Actual weekly quota remaining");
        var notice = Planner.ImmediateWarnings(quota, pace, now).Single();
        Assert(notice.Detail.Contains("90% weekly target"), "Weekly target notice");
        foreach (int percent in new[] { 90, 100 })
        {
            var reached = telemetry with { Quota = quota with { UsedPercent = percent } };
            var result = Planner.Calculate(reached, [], saved, now);
            var alert = Planner.ImmediateWarnings(reached.Quota, result.Pace, now).Single();
            Equal(percent == 90, alert.Key == notice.Key, "Account limit alerts remain independent");
            Equal(percent == 100 ? "Weekly limit reached" : "Weekly target reached", result.Status, "Personal and account limits");
        }
    }

    private static void PlansReserve()
    {
        var now = WindowStart.AddMinutes(30);
        var quota = new QuotaSample(now, Reset, 10080, 10);
        var telemetry = new Telemetry(quota, null, [], null, [], "Test", null);
        var preferences = new Preferences
        {
            Schedule = WorkSchedule.FromSessions([Session(1, "Shift", 540, 660)]),
            Workdays = [DayOfWeek.Monday], BudgetPercent = 95
        };
        var pace = Planner.Calculate(telemetry, [], preferences, now).Pace!;
        Near(47.5, pace.Sessions.First().TargetPercent, "Clipped session share");
        Near(95, pace.Sessions.Last().CumulativeTargetPercent, "Last session target");
        Near(23.75, pace.WeeklyTarget, "Target by now");
        Near(37.5, pace.SessionRoomToTarget, "Session room");
    }

    private static void ClipsQuotaWindow()
    {
        var quotaWindow = Session(1, "Monday shift", 540, 660);
        var schedule = WorkSchedule.FromSessions([])
            .WithDaySessions(DayOfWeek.Monday, [quotaWindow]);
        var pace = Plan(schedule, [DayOfWeek.Monday], WindowStart.AddMinutes(30));
        Equal(2, pace.Sessions.Count, "Two clipped Monday intervals");
        Equal(WindowStart, pace.Sessions[0].Start, "Opening clipped to the quota window");
        Equal(WorkClock.At(Monday, 660), pace.Sessions[0].End, "First Monday end");
        Equal(WorkClock.At(Monday.AddDays(7), 540), pace.Sessions[1].Start, "Final Monday start");
        Equal(Reset, pace.Sessions[1].End, "Closing clipped to the quota reset");
        Near(50, pace.Sessions[0].TargetPercent, "First clipped hour share");
        Near(50, pace.Sessions[1].TargetPercent, "Final clipped hour share");
        Near(25, pace.TargetPercent, "Elapsed half-hour share");
        Near(1.5, pace.RemainingWorkHours, "Remaining clipped hours");
        Near(100, pace.Sessions.Sum(session => session.TargetPercent), "All clipped slices sum to one quota");
    }

    private static Pace Plan(WorkSchedule schedule, DayOfWeek[] workdays, DateTimeOffset now)
    {
        Equal(WindowStart, Reset.AddMinutes(-10_080), "Fixture has an exact weekly quota window");
        var quota = new QuotaSample(now, Reset, 10_080, 10);
        var telemetry = new Telemetry(quota, null, [quota], null, [], "Codex account", null);
        var preferences = new Preferences { Schedule = schedule, Workdays = workdays };
        return Planner.Calculate(telemetry, [quota], preferences, now).Pace
            ?? throw new InvalidOperationException("The current weekly reading should create a plan.");
    }

    private static WorkSchedule Deserialize(string json) =>
        JsonSerializer.Deserialize<WorkSchedule>(json)
        ?? throw new InvalidOperationException("Schedule JSON returned null.");

    private static SessionTemplate Session(int suffix, string name, int start, int end) =>
        new(new Guid($"00000000-0000-4000-8000-{suffix:D12}"), name, start, end);

    private static void Assert(bool condition, string detail)
    {
        if (!condition) throw new InvalidOperationException(detail);
    }

    private static void Equal<T>(T expected, T actual, string detail)
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
            throw new InvalidOperationException($"{detail}. Expected {expected}, got {actual}.");
    }

    private static void Near(double expected, double? actual, string detail)
    {
        if (actual is not double value || !double.IsFinite(value) || Math.Abs(value - expected) > 0.000_001)
            throw new InvalidOperationException($"{detail}. Expected {expected}, got {actual}.");
    }
}
