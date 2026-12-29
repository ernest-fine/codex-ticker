using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace CodexTicker;

internal static class SettingsDialogs
{
    public static async Task<bool> EditScheduleAsync(XamlRoot root, ScheduleDraft draft, Func<DateTimeOffset> now,
        SavedSessionTemplate[] templates, Action<SavedSessionTemplate[]> saveTemplates)
    {
        var allDay = new ToggleSwitch
        {
            IsOn = draft.AllDay, OnContent = "I work all day", OffContent = "I work all day"
        };
        AutomationProperties.SetName(allDay, "I work all day");
        var tabs = new TabView
        {
            IsAddTabButtonVisible = false, CanDragTabs = false, CanReorderTabs = false,
            Height = Math.Clamp(root.Size.Height - 300, 220, 480)
        };
        AutomationProperties.SetName(tabs, "Schedule settings");
        var notice = Message();
        var body = new StackPanel { Spacing = 8, Width = Math.Clamp(root.Size.Width - 100, 240, 480) };
        body.Children.Add(allDay);
        body.Children.Add(tabs);
        body.Children.Add(notice);
        var dialog = Create(root, "Edit schedule", "Save", body);

        var budget = ScheduleTab("Budget", BudgetFields(draft, allDay));

        void Validate()
        {
            bool valid = draft.CanSave;
            dialog.IsPrimaryButtonEnabled = valid;
            string? message = null;
            if (!valid)
            {
                var schedule = draft.ScheduleToSave;
                var days = ScheduleDraft.Days.Where(day => !WorkSchedule.FromSessions(schedule.EntriesOn(day)).IsValid);
                string section = draft.Scope == ScheduleScope.EntireWeek ? "your sessions"
                    : $"sessions for {string.Join(", ", days.Select(DayName))}";
                message = $"Check {section} in Schedule. Give each session a name and valid hours that don’t overlap.";
            }
            else if (draft.AllDay && !Equals(tabs.SelectedItem, budget))
                message = "Turn off “I work all day” to edit your schedule.";
            else if (!draft.AllDay && draft.ReplacesWeek)
                message = draft.Sessions.Count == 0 ? "Saving clears sessions for all days." : "Saving replaces sessions for all days.";
            SetMessage(notice, message);
        }

        void SetTemplateMode(bool editing)
        {
            allDay.IsEnabled = !editing;
            foreach (TabViewItem tab in tabs.TabItems)
                if (!Equals(tab, tabs.SelectedItem)) tab.IsEnabled = !editing;
            dialog.Title = editing ? "Edit template" : "Edit schedule";
            dialog.PrimaryButtonText = editing ? "Save template" : "Save";
        }

        var fields = new ContentControl
        {
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = ScheduleFields(draft, now, templates, saveTemplates, Validate, dialog, notice, SetTemplateMode)
        };
        var scheduleTab = ScheduleTab("Schedule", fields);
        tabs.TabItems.Add(scheduleTab);
        tabs.TabItems.Add(budget);
        tabs.SelectedItem = draft.OpeningTab == ScheduleEditorTab.Budget ? budget : scheduleTab;

        void UpdateMode()
        {
            draft.AllDay = allDay.IsOn;
            fields.IsEnabled = !draft.AllDay;
            Validate();
        }
        allDay.Toggled += (_, _) => UpdateMode();
        tabs.SelectionChanged += (_, _) =>
        {
            if (tabs.SelectedItem is TabViewItem selected)
                draft.LastTab = Equals(selected, budget) ? ScheduleEditorTab.Budget : ScheduleEditorTab.Schedule;
            Validate();
        };
        UpdateMode();
        return await dialog.ShowAsync() == ContentDialogResult.Primary;
    }

    private static TabViewItem ScheduleTab(string name, FrameworkElement fields)
    {
        var page = new ScrollViewer
        {
            Content = fields, Padding = new Thickness(4, 12, 4, 4),
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            HorizontalScrollMode = ScrollMode.Disabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        var tab = new TabViewItem { Header = name, IsClosable = false, Content = page };
        AutomationProperties.SetName(tab, name);
        return tab;
    }

    private static StackPanel BudgetFields(ScheduleDraft draft, ToggleSwitch allDay)
    {
        var target = new Slider
        {
            Minimum = 1, Maximum = 100, StepFrequency = 1, Value = draft.BudgetPercent
        };
        var percent = new NumberBox
        {
            Minimum = 1, Maximum = 100, SmallChange = 1, Value = draft.BudgetPercent,
            SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline,
            HorizontalAlignment = HorizontalAlignment.Left
        };
        AutomationProperties.SetName(target, "Weekly usage target");
        AutomationProperties.SetName(percent, "Weekly usage target in percent");
        var explanation = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var reserve = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(new TextBlock { Text = "Weekly usage target", FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        body.Children.Add(explanation);
        body.Children.Add(target);
        var amountRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        amountRow.Children.Add(percent);
        amountRow.Children.Add(new TextBlock { Text = "%", VerticalAlignment = VerticalAlignment.Center });
        body.Children.Add(amountRow);
        body.Children.Add(reserve);

        void Update(double value)
        {
            int amount = double.IsFinite(value) ? (int)Math.Clamp(Math.Round(value), 1, 100) : draft.BudgetPercent;
            draft.BudgetPercent = amount;
            if (target.Value != amount) target.Value = amount;
            if (percent.Value != amount) percent.Value = amount;
            string end = allDay.IsOn ? "reset" : "the end of the last session";
            explanation.Text = $"How much of your weekly quota do you plan to use by {end}?";
            reserve.Text = amount == 100 ? "Your plan uses the full weekly quota."
                : $"Your plan leaves {100 - amount}% in reserve.";
        }
        allDay.Toggled += (_, _) => Update(draft.BudgetPercent);
        target.ValueChanged += (_, args) => Update(args.NewValue);
        percent.ValueChanged += (_, args) => Update(args.NewValue);
        Update(draft.BudgetPercent);
        return body;
    }

    private static string DayName(DayOfWeek day) => CultureInfo.CurrentCulture.DateTimeFormat.GetDayName(day);

    private static StackPanel ScheduleFields(ScheduleDraft draft, Func<DateTimeOffset> now, SavedSessionTemplate[] savedTemplates,
        Action<SavedSessionTemplate[]> saveTemplates, Action validate, ContentDialog dialog, TextBlock notice,
        Action<bool> setTemplateMode)
    {
        var scheduleDraft = draft;
        SavedSessionTemplate? editing = null;
        var templateName = new TextBox { Header = "Template name", Visibility = Visibility.Collapsed };
        var body = new StackPanel { Spacing = 10 };
        var editedDays = new ToggleButton { Content = "Edited days" };
        var entireWeek = new ToggleButton { Content = "Entire week" };
        var scope = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        scope.Children.Add(new TextBlock { Text = "Apply to", VerticalAlignment = VerticalAlignment.Center });
        scope.Children.Add(editedDays);
        scope.Children.Add(entireWeek);
        AutomationProperties.SetName(scope, "Apply to");
        var dayBar = new Grid { ColumnSpacing = 4, RowSpacing = 4 };
        AutomationProperties.SetName(dayBar, "Day");
        var offDay = Message();
        var fields = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
        var add = new Button { Content = "Add session" };
        var templates = new SessionTemplateControls(savedTemplates, () => draft.Sessions, saveTemplates);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var delete = new Button { Content = "Delete template…" };
        var prompt = new TextBlock { TextWrapping = TextWrapping.Wrap, MaxWidth = 280 };
        var confirm = new Button { Content = "Delete template" };
        var cancelDelete = new Button { Content = "Cancel" };
        var confirmation = new StackPanel { Spacing = 8 };
        confirmation.Children.Add(prompt);
        confirmation.Children.Add(new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 8, Children = { cancelDelete, confirm }
        });
        var flyout = new Flyout { Content = confirmation };
        delete.Flyout = flyout;
        cancelDelete.Click += (_, _) => flyout.Hide();
        actions.Children.Add(add);
        actions.Children.Add(delete);
        actions.Children.Add(templates.TemplatesButton);
        var dayButtons = new Dictionary<DayOfWeek, ToggleButton>();
        var workdays = WorkdayFields(draft, UpdateDays);
        var sessionsHeading = new TextBlock { Text = "Work sessions", FontWeight = Microsoft.UI.Text.FontWeights.SemiBold };
        var daysOff = DaysOffFields(draft, now);
        body.Children.Add(workdays);
        body.Children.Add(sessionsHeading);
        body.Children.Add(templateName);
        body.Children.Add(scope);
        body.Children.Add(dayBar);
        body.Children.Add(offDay);
        body.Children.Add(fields);
        body.Children.Add(actions);
        body.Children.Add(daysOff);
        Action<double>? layoutFields = null;
        body.SizeChanged += (_, args) =>
        {
            double width = args.NewSize.Width;
            scope.Orientation = width < 288 ? Orientation.Vertical : Orientation.Horizontal;
            actions.Orientation = width < 288 ? Orientation.Vertical : Orientation.Horizontal;
            layoutFields?.Invoke(width);
        };

        void UpdateDays()
        {
            foreach (var (day, button) in dayButtons)
            {
                string name = DayName(day);
                string label = draft.Workdays.Contains(day) ? name : $"{name}, excluded from your quota plan";
                AutomationProperties.SetName(button, label);
                ToolTipService.SetToolTip(button, label);
            }
            SetMessage(offDay, draft.Scope == ScheduleScope.EditedDays && !draft.Workdays.Contains(draft.Day)
                ? $"{DayName(draft.Day)} is excluded from your quota plan." : null);
        }

        void Validate()
        {
            add.IsEnabled = draft.CanAddSession;
            if (editing is not null)
            {
                var message = templates.NameExists(templateName.Text, editing) ? "A template with this name already exists."
                    : string.IsNullOrWhiteSpace(templateName.Text) ? "Enter a template name."
                    : draft.Sessions.Count == 0 ? "Add at least one session."
                    : !SavedSessionTemplate.CanSave(draft.Sessions) ? "Give each session a name and valid hours that don’t overlap."
                    : null;
                SetMessage(notice, message);
                dialog.IsPrimaryButtonEnabled = message is null;
                return;
            }
            templates.UpdateAvailability();
            validate();
        }

        void Update(Guid id, Func<SessionTemplate, SessionTemplate> update, ScheduleList list)
        {
            draft.UpdateSession(id, update, list);
            Validate();
        }

        void Render(Guid? focusSession = null)
        {
            bool isTemplate = editing is not null;
            delete.Visibility = templateName.Visibility = isTemplate ? Visibility.Visible : Visibility.Collapsed;
            scope.Visibility = templates.TemplatesButton.Visibility = isTemplate ? Visibility.Collapsed : Visibility.Visible;
            workdays.Visibility = sessionsHeading.Visibility = daysOff.Visibility = scope.Visibility;
            bool wholeWeek = draft.Scope == ScheduleScope.EntireWeek;
            editedDays.IsChecked = !wholeWeek;
            entireWeek.IsChecked = wholeWeek;
            dayBar.Visibility = wholeWeek ? Visibility.Collapsed : Visibility.Visible;
            foreach (var (day, button) in dayButtons) button.IsChecked = day == draft.Day;
            UpdateDays();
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

        foreach (var day in ScheduleDraft.Days)
        {
            var button = new ToggleButton
            {
                Content = CultureInfo.CurrentCulture.DateTimeFormat.GetAbbreviatedDayName(day),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                MinWidth = 0,
                Padding = new Thickness(5, 8, 5, 8)
            };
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
        templates.EditRequested += template =>
        {
            editing = template;
            draft = new ScheduleDraft(new Preferences { Schedule = WorkSchedule.FromSessions(template.Sessions) }, DateTimeOffset.Now);
            setTemplateMode(true);
            prompt.Text = $"Delete “{template.Name}”? Your schedule will stay the same.";
            templateName.Text = template.Name;
            Render();
            templateName.Focus(FocusState.Programmatic);
        };
        templateName.TextChanged += (_, _) => Validate();

        void ReturnToSchedule()
        {
            editing = null;
            draft = scheduleDraft;
            setTemplateMode(false);
            Render();
            (templates.TemplatesButton.IsEnabled ? templates.TemplatesButton : add).Focus(FocusState.Programmatic);
        }

        confirm.Click += (_, _) =>
        {
            if (editing is not { } original) return;
            flyout.Hide();
            templates.Delete(original);
            ReturnToSchedule();
        };
        dialog.PrimaryButtonClick += (_, args) =>
        {
            Validate();
            args.Cancel = !dialog.IsPrimaryButtonEnabled || editing is not null;
            if (editing is { } original && dialog.IsPrimaryButtonEnabled &&
                SavedSessionTemplate.Create(templateName.Text, draft.Sessions) is { } replacement)
            {
                templates.Replace(original, replacement);
                ReturnToSchedule();
            }
        };
        dialog.CloseButtonClick += (_, args) =>
        {
            if (editing is null) return;
            args.Cancel = true;
            ReturnToSchedule();
        };
        Render();
        return body;
    }

    private static StackPanel WorkdayFields(ScheduleDraft draft, Action updateDays)
    {
        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(new TextBlock { Text = "Regular workdays", FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        var grid = new Grid { ColumnSpacing = 4, RowSpacing = 4 };
        foreach (var day in ScheduleDraft.Days)
        {
            var option = new CheckBox
            {
                Content = CultureInfo.CurrentCulture.DateTimeFormat.GetAbbreviatedDayName(day),
                IsChecked = draft.Workdays.Contains(day), MinWidth = 0,
                HorizontalAlignment = HorizontalAlignment.Stretch
            };
            AutomationProperties.SetName(option, DayName(day));
            option.Checked += (_, _) => { draft.Workdays.Add(day); updateDays(); };
            option.Unchecked += (_, _) => { draft.Workdays.Remove(day); updateDays(); };
            grid.Children.Add(option);
        }
        ArrangeDays(grid, 4, 2, 320);
        body.Children.Add(grid);
        return body;
    }

    private static StackPanel DaysOffFields(ScheduleDraft draft, Func<DateTimeOffset> now)
    {
        var body = new StackPanel { Spacing = 12 };
        var picker = new CalendarDatePicker
        {
            Header = "Days off", PlaceholderText = "Add day off…",
            MinDate = WorkClock.At(WorkClock.Day(now()), 0), MinWidth = 0
        };
        var feedback = Message();
        var upcoming = new StackPanel { Spacing = 4 };
        body.Children.Add(picker);
        body.Children.Add(feedback);
        body.Children.Add(upcoming);

        void RenderDaysOff()
        {
            upcoming.Children.Clear();
            // Past dates still affect the elapsed share of the current quota window.
            var today = WorkClock.Day(now());
            foreach (var day in draft.DaysOff.Where(day => day >= today).Order())
            {
                var row = new Grid { ColumnSpacing = 8 };
                row.ColumnDefinitions.Add(new ColumnDefinition());
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                string date = day.ToString("D", CultureInfo.CurrentCulture);
                Place(row, new TextBlock { Text = date, TextWrapping = TextWrapping.Wrap,
                    VerticalAlignment = VerticalAlignment.Center }, 0, 0);
                var remove = new Button { Content = new SymbolIcon(Symbol.Delete) };
                AutomationProperties.SetName(remove, $"Remove day off on {date}");
                ToolTipService.SetToolTip(remove, "Remove day off");
                remove.Click += (_, _) =>
                {
                    draft.DaysOff.Remove(day);
                    SetMessage(feedback, null);
                    RenderDaysOff();
                };
                Place(row, remove, 0, 1);
                upcoming.Children.Add(row);
            }
        }

        picker.DateChanged += (_, _) =>
        {
            if (picker.Date is not { } selected) return;
            var day = DateOnly.FromDateTime(selected.Date);
            picker.Date = null;
            if (day < WorkClock.Day(now())) SetMessage(feedback, "Choose today or a future date.");
            else if (!draft.DaysOff.Add(day)) SetMessage(feedback, "This date is already a day off.");
            else
            {
                SetMessage(feedback, null);
                RenderDaysOff();
            }
        };
        RenderDaysOff();
        return body;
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
                var button = (FrameworkElement)grid.Children[i];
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
