using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace CodexTicker;

internal static class SettingsDialogs
{
    private static readonly DayOfWeek[] Days =
    [
        DayOfWeek.Monday, DayOfWeek.Tuesday, DayOfWeek.Wednesday, DayOfWeek.Thursday,
        DayOfWeek.Friday, DayOfWeek.Saturday, DayOfWeek.Sunday
    ];

    public static async Task<(bool AllDay, int BudgetPercent)?> EditPacingAsync(XamlRoot root, Preferences preferences)
    {
        var allDay = new ToggleSwitch { Header = "I work all day", IsOn = preferences.AllDay };
        var target = new Slider
        {
            Header = "Weekly usage target", Minimum = 1, Maximum = 100,
            StepFrequency = 1, Value = preferences.BudgetPercent
        };
        var explanation = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var reserve = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(allDay);
        body.Children.Add(explanation);
        body.Children.Add(target);
        body.Children.Add(reserve);

        void Update()
        {
            explanation.Text = allDay.IsOn
                ? "Ticker tracks weekly usage around the clock. Turn this off to use your saved schedule again."
                : "Weekly pacing follows your saved workdays and sessions.";
            int percent = (int)Math.Round(target.Value);
            string end = allDay.IsOn ? "reset" : "the end of the last session";
            reserve.Text = $"Plan to use {percent}% by {end} and leave {100 - percent}% in reserve.";
        }
        allDay.Toggled += (_, _) => Update();
        target.ValueChanged += (_, _) => Update();
        Update();
        var dialog = Create(root, "Weekly pacing", "Save", body);
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return null;
        return (allDay.IsOn, (int)Math.Round(target.Value));
    }

    public static async Task<WorkSchedule?> EditSessionsAsync(
        XamlRoot root, Preferences preferences, DateTimeOffset now, Action<SavedSessionTemplate[]> saveTemplates)
    {
        var workdays = preferences.Workdays;
        var draft = new ScheduleDraft(preferences.Schedule, workdays, now);
        var body = new StackPanel { Spacing = 12 };
        var editedDays = new ToggleButton { Content = "Edited days", IsChecked = true };
        var entireWeek = new ToggleButton { Content = "Entire week" };
        var scope = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        scope.Children.Add(new TextBlock { Text = "Apply to", VerticalAlignment = VerticalAlignment.Center });
        scope.Children.Add(editedDays);
        scope.Children.Add(entireWeek);
        AutomationProperties.SetName(scope, "Apply to");
        var dayBar = new Grid { ColumnSpacing = 4, RowSpacing = 4 };
        AutomationProperties.SetName(dayBar, "Day");
        var offDay = Message();
        var fields = new ScrollViewer
        {
            MaxHeight = 300,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            HorizontalScrollMode = ScrollMode.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        var add = new Button { Content = "Add session" };
        var templates = new SessionTemplateControls(preferences.SessionTemplates, () => draft.Sessions, saveTemplates);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        actions.Children.Add(add);
        actions.Children.Add(templates.SaveButton);
        actions.Children.Add(templates.ApplyButton);
        var weekNote = Message();
        var error = Message(reserveSpace: true);
        body.Children.Add(scope);
        body.Children.Add(dayBar);
        body.Children.Add(offDay);
        body.Children.Add(fields);
        body.Children.Add(actions);
        body.Children.Add(weekNote);
        body.Children.Add(error);
        var dialog = Create(root, "Edit sessions", "Save schedule", body);
        var dayButtons = new Dictionary<DayOfWeek, ToggleButton>();
        Action<double>? layoutFields = null;
        body.SizeChanged += (_, args) =>
        {
            double width = args.NewSize.Width;
            scope.Orientation = width < 288 ? Orientation.Vertical : Orientation.Horizontal;
            actions.Orientation = width < 400 ? Orientation.Vertical : Orientation.Horizontal;
            layoutFields?.Invoke(width);
        };

        string DayName(DayOfWeek day) => CultureInfo.CurrentCulture.DateTimeFormat.GetDayName(day);

        bool Validate()
        {
            var proposed = draft.ScheduleToSave;
            bool valid = proposed.IsValid;
            dialog.IsPrimaryButtonEnabled = valid;
            add.IsEnabled = draft.CanAddSession;
            templates.UpdateAvailability();
            string? validation = valid ? null : "Give each session a name and valid hours that don’t overlap.";
            if (!valid && draft.Scope == ScheduleScope.EditedDays)
            {
                var invalid = Days.Where(day => !WorkSchedule.FromSessions(proposed.EntriesOn(day)).IsValid);
                validation = $"Check {string.Join(", ", invalid.Select(DayName))}. {validation}";
            }
            error.Text = validation ?? string.Empty;
            return valid;
        }

        void Update(Guid id, Func<SessionTemplate, SessionTemplate> update, ScheduleList list)
        {
            draft.UpdateSession(id, update, list);
            Validate();
        }

        void Render(Guid? focusSession = null)
        {
            bool wholeWeek = draft.Scope == ScheduleScope.EntireWeek;
            editedDays.IsChecked = !wholeWeek;
            entireWeek.IsChecked = wholeWeek;
            dayBar.Visibility = wholeWeek ? Visibility.Collapsed : Visibility.Visible;
            foreach (var (day, button) in dayButtons) button.IsChecked = day == draft.Day;
            SetMessage(offDay, !wholeWeek && !workdays.Contains(draft.Day)
                ? $"{DayName(draft.Day)} is excluded from your quota plan." : null);
            SetMessage(weekNote, wholeWeek
                ? draft.Sessions.Count == 0 ? "Clears sessions for all days." : "Replaces schedules for all days."
                : null);
            dialog.PrimaryButtonText = wholeWeek ? "Apply to entire week" : "Save schedule";
            var list = draft.ActiveList;
            var sessions = draft.SessionsIn(list);
            if (sessions.Count == 0)
            {
                layoutFields = null;
                fields.Content = new TextBlock { Text = "No sessions" };
                Validate();
                return;
            }

            var grid = new Grid { ColumnSpacing = 8 };
            var headings = new[] { "Session name", "Start", "End" }.Select(text => new TextBlock { Text = text }).ToArray();
            for (int i = 0; i < headings.Length; i++) Place(grid, headings[i], 0, i);
            var rows = new List<(TextBox Name, TimePicker Start, TimePicker End, Button Remove)>();

            TextBox? focus = null;
            for (int index = 0; index < sessions.Count; index++)
            {
                var session = sessions[index];
                int row = index + 1;
                var name = new TextBox
                {
                    Text = session.Name, PlaceholderText = "Session name", MinWidth = 0
                };
                AutomationProperties.SetName(name, $"Session {row} name");
                var start = HourPicker($"Session {row} start", session.StartMinute);
                var end = HourPicker($"Session {row} end", session.EndMinute);
                var remove = new Button
                {
                    Content = new SymbolIcon(Symbol.Delete),
                    VerticalAlignment = VerticalAlignment.Center
                };
                AutomationProperties.SetName(remove, $"Remove session {row}");
                ToolTipService.SetToolTip(remove, "Remove session");
                name.TextChanged += (_, _) => Update(session.Id, value => value with { Name = name.Text }, list);
                start.TimeChanged += (_, _) => Update(session.Id, value => value with { StartMinute = Minutes(start) }, list);
                end.TimeChanged += (_, _) => Update(session.Id, value => value with { EndMinute = Minutes(end) }, list);
                remove.Click += (_, _) =>
                {
                    int removed = draft.SessionsIn(list).ToList().FindIndex(entry => entry.Id == session.Id);
                    if (removed < 0) return;
                    draft.RemoveSession(session.Id, list);
                    var remaining = draft.Sessions;
                    Render(remaining.Count == 0 ? null : remaining[Math.Min(removed, remaining.Count - 1)].Id);
                    if (remaining.Count == 0) add.Focus(FocusState.Programmatic);
                };
                rows.Add((name, start, end, remove));
                grid.Children.Add(name);
                grid.Children.Add(start);
                grid.Children.Add(end);
                grid.Children.Add(remove);
                if (session.Id == focusSession) focus = name;
            }
            // Reposition the existing controls on resize so in-progress edits and focus survive.
            void Layout(double width)
            {
                var (columns, rowsPerSession) = width switch
                {
                    <= 0 or >= 384 => (4, 1),
                    >= 280 => (3, 2),
                    _ => (2, 3)
                };
                if (grid.ColumnDefinitions.Count == columns) return;
                bool compact = columns < 4;
                bool stacked = columns == 2;
                grid.ColumnDefinitions.Clear();
                grid.ColumnDefinitions.Add(new ColumnDefinition());
                if (columns == 3) grid.ColumnDefinitions.Add(new ColumnDefinition());
                if (!compact)
                {
                    grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(106) });
                    grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(106) });
                }
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                grid.RowDefinitions.Clear();
                grid.RowSpacing = compact ? 4 : 8;
                foreach (var heading in headings) heading.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
                if (!compact) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                foreach (var (name, start, end, remove) in rows)
                {
                    int row = grid.RowDefinitions.Count;
                    for (int i = 0; i < rowsPerSession; i++)
                        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                    Grid.SetRow(name, row);
                    Grid.SetColumnSpan(name, compact ? columns - 1 : 1);
                    Grid.SetRow(remove, row);
                    Grid.SetColumn(remove, columns - 1);
                    Grid.SetRow(start, compact ? row + 1 : row);
                    Grid.SetColumn(start, compact ? 0 : 1);
                    Grid.SetRow(end, row + rowsPerSession - 1);
                    Grid.SetColumn(end, columns - 2);
                    Grid.SetColumnSpan(start, stacked ? 2 : 1);
                    Grid.SetColumnSpan(end, stacked ? 2 : 1);
                    start.Header = compact ? "Start" : null;
                    end.Header = compact ? "End" : null;
                }
            }
            layoutFields = Layout;
            Layout(body.ActualWidth);
            if (focus is not null)
            {
                focus.Loaded += (_, _) =>
                {
                    focus.Focus(FocusState.Programmatic);
                    focus.SelectAll();
                    focus.StartBringIntoView();
                };
            }
            fields.Content = grid;
            Validate();
        }

        for (int index = 0; index < Days.Length; index++)
        {
            var day = Days[index];
            var name = DayName(day);
            var button = new ToggleButton
            {
                Content = CultureInfo.CurrentCulture.DateTimeFormat.GetAbbreviatedDayName(day),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                MinWidth = 0,
                Padding = new Thickness(5, 8, 5, 8)
            };
            AutomationProperties.SetName(button, workdays.Contains(day) ? name : $"{name}, excluded from your quota plan");
            ToolTipService.SetToolTip(button, workdays.Contains(day) ? name : $"{name} is excluded from your quota plan.");
            button.Click += (_, _) =>
            {
                draft.SelectDay(day);
                Render();
            };
            dayButtons.Add(day, button);
            dayBar.Children.Add(button);
        }
        ArrangeDays(dayBar, 7, 4, 320);
        editedDays.Click += (_, _) =>
        {
            draft.SelectScope(ScheduleScope.EditedDays);
            Render();
        };
        entireWeek.Click += (_, _) =>
        {
            draft.SelectScope(ScheduleScope.EntireWeek);
            Render();
        };
        add.Click += (_, _) =>
        {
            if (draft.AddSession() is { } id) Render(id);
        };
        templates.TemplateSelected += template =>
        {
            draft.ApplyTemplate(template);
            Render();
        };
        dialog.PrimaryButtonClick += (_, args) => args.Cancel = !Validate();
        Render();
        return await dialog.ShowAsync() == ContentDialogResult.Primary ? draft.ScheduleToSave : null;
    }

    public static async Task<DayOfWeek[]?> EditWorkdaysAsync(XamlRoot root, IReadOnlyList<DayOfWeek> workdays)
    {
        var grid = new Grid { ColumnSpacing = 8, RowSpacing = 8 };
        var options = Days.Select(day =>
        {
            var name = CultureInfo.CurrentCulture.DateTimeFormat.GetDayName(day);
            var label = new TextBlock { Text = name, FontSize = 15, TextWrapping = TextWrapping.Wrap };
            var check = new TextBlock { Text = "✓", FontSize = 16, HorizontalAlignment = HorizontalAlignment.Right };
            AutomationProperties.SetAccessibilityView(check, AccessibilityView.Raw);
            var content = new Grid { ColumnSpacing = 6 };
            content.ColumnDefinitions.Add(new ColumnDefinition());
            content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Place(content, label, 0, 0);
            Place(content, check, 0, 1);

            var tile = new ToggleButton
            {
                Content = content,
                IsChecked = workdays.Contains(day),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Stretch,
                MinHeight = 40,
                Padding = new Thickness(9, 6, 9, 6),
            };
            AutomationProperties.SetName(tile, name);
            tile.Checked += (_, _) => RenderSelection();
            tile.Unchecked += (_, _) => RenderSelection();
            RenderSelection();
            grid.Children.Add(tile);
            return tile;

            void RenderSelection()
            {
                check.Visibility = tile.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
                label.FontWeight = tile.IsChecked == true ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
            }
        }).ToArray();
        ArrangeDays(grid, 2, 1, 304);

        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(new TextBlock { Text = "Choose which days count toward your quota plan.", FontSize = 15, TextWrapping = TextWrapping.Wrap });
        body.Children.Add(grid);

        var dialog = Create(root, "Work days", "Save work days", body);
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return null;
        return Days.Where((_, index) => options[index].IsChecked == true).ToArray();
    }

    public static async Task<(bool Applied, DateTimeOffset? Target)> EditResetTargetAsync(
        XamlRoot root, Func<DateTimeOffset?> currentReset, DateTimeOffset? existingTarget, Func<DateTimeOffset> now)
    {
        var next = NextMinute(now());
        var scheduledReset = currentReset();
        if (existingTarget is null && (scheduledReset is null || next >= scheduledReset)) return (false, null);
        var initial = WorkClock.Local(existingTarget ?? (next.AddMinutes(30) < scheduledReset ? next.AddMinutes(30) : next));
        var body = new StackPanel { Spacing = 10 };
        var date = new CalendarDatePicker { Header = "Date", Date = initial };
        var time = HourPicker("Time", (int)initial.TimeOfDay.TotalMinutes);
        time.Header = "Time";
        var error = Message(reserveSpace: true);
        var scheduled = new TextBlock { TextWrapping = TextWrapping.Wrap };
        body.Children.Add(scheduled);
        body.Children.Add(date);
        body.Children.Add(time);
        body.Children.Add(error);

        var dialog = Create(root, "Manual reset target", "Save target", body);
        if (existingTarget is not null) dialog.SecondaryButtonText = "Clear target";

        DateTimeOffset? Proposed() => date.Date is { } selected
            ? WorkClock.FromLocal(selected.Date + time.Time)
            : null;

        bool Validate()
        {
            var proposed = Proposed();
            var reset = currentReset();
            bool future = proposed > now();
            scheduled.Text = reset is { } dateTime
                ? $"Scheduled account reset · {WorkClock.Local(dateTime).ToString("ddd, d MMM HH:mm", CultureInfo.CurrentCulture)}"
                : "Scheduled account reset unavailable";
            string? message = !future
                ? "Choose a date and time in the future."
                : reset is null || proposed >= reset ? "Choose a time before the scheduled account reset." : null;
            // A refresh can move the reset while the dialog is open. Recheck it on Save.
            dialog.IsPrimaryButtonEnabled = future;
            error.Text = message ?? string.Empty;
            return message is null;
        }

        date.DateChanged += (_, _) => Validate();
        time.TimeChanged += (_, _) => Validate();
        dialog.PrimaryButtonClick += (_, args) => args.Cancel = !Validate();
        Validate();
        return (await dialog.ShowAsync()) switch
        {
            ContentDialogResult.Primary => (true, Proposed()),
            ContentDialogResult.Secondary => (true, null),
            _ => (false, null)
        };
    }

    private static ContentDialog Create(XamlRoot root, string title, string action, FrameworkElement body) => new()
    {
        XamlRoot = root,
        Title = title,
        Content = body,
        PrimaryButtonText = action,
        CloseButtonText = "Cancel",
        DefaultButton = ContentDialogButton.Primary
    };

    private static TimePicker HourPicker(string name, int minutes)
    {
        var picker = new TimePicker
        {
            ClockIdentifier = "24HourClock",
            Time = TimeSpan.FromMinutes(Math.Clamp(minutes, 0, 1439)),
            MinWidth = 0,
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        AutomationProperties.SetName(picker, name);
        return picker;
    }

    private static int Minutes(TimePicker picker) => (int)picker.Time.TotalMinutes;

    private static void ArrangeDays(Grid grid, int wide, int narrow, double breakpoint)
    {
        grid.SizeChanged += (_, args) => Layout(args.NewSize.Width < breakpoint ? narrow : wide);
        Layout(wide);

        void Layout(int columns)
        {
            if (grid.ColumnDefinitions.Count == columns) return;
            grid.ColumnDefinitions.Clear();
            grid.RowDefinitions.Clear();
            for (int i = 0; i < columns; i++) grid.ColumnDefinitions.Add(new ColumnDefinition());
            for (int i = 0; i < grid.Children.Count; i++)
            {
                if (i % columns == 0) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                var button = (ToggleButton)grid.Children[i];
                Grid.SetRow(button, i / columns);
                Grid.SetColumn(button, i % columns);
            }
        }
    }

    private static TextBlock Message(bool reserveSpace = false)
    {
        var message = new TextBlock
        {
            TextWrapping = TextWrapping.Wrap,
            MinHeight = reserveSpace ? 40 : 0,
            Visibility = reserveSpace ? Visibility.Visible : Visibility.Collapsed
        };
        AutomationProperties.SetLiveSetting(message, AutomationLiveSetting.Polite);
        return message;
    }

    private static void SetMessage(TextBlock element, string? text)
    {
        element.Text = text ?? string.Empty;
        element.Visibility = text is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private static void Place(Grid grid, FrameworkElement element, int row, int column)
    {
        Grid.SetRow(element, row);
        Grid.SetColumn(element, column);
        grid.Children.Add(element);
    }

    private static DateTimeOffset NextMinute(DateTimeOffset instant)
    {
        long ticks = instant.UtcTicks;
        return new DateTimeOffset(ticks - ticks % TimeSpan.TicksPerMinute, TimeSpan.Zero).AddMinutes(1);
    }
}
