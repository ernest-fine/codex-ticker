using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace CodexTicker;

internal sealed class SessionTemplateControls
{
    public DropDownButton TemplatesButton { get; } = new();
    private readonly Button saveAs = new();
    private readonly StackPanel rows = new();
    private readonly Flyout flyout = new();
    private readonly Style subtle = (Style)Application.Current.Resources["SubtleButtonStyle"];
    public event Action<SavedSessionTemplate>? TemplateSelected;
    public event Action<SavedSessionTemplate>? EditRequested;
    private readonly List<SavedSessionTemplate> saved;
    private readonly Action<SavedSessionTemplate[]> saveTemplates;
    private readonly Func<IReadOnlyList<SessionTemplate>> currentSessions;

    public SessionTemplateControls(IEnumerable<SavedSessionTemplate> templates,
        Func<IReadOnlyList<SessionTemplate>> currentSessions, Action<SavedSessionTemplate[]> saveTemplates)
    {
        this.currentSessions = currentSessions;
        this.saveTemplates = saveTemplates;
        saved = templates.ToList();

        var name = new TextBox { PlaceholderText = "Template name" };
        AutomationProperties.SetName(name, "Template name");
        var error = new TextBlock { MinHeight = 40, TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetLiveSetting(error, AutomationLiveSetting.Polite);
        var save = new Button { Content = "Save template" };
        var cancel = new Button { Content = "Cancel" };
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        actions.Children.Add(cancel);
        actions.Children.Add(save);
        var form = new StackPanel { Spacing = 8, Width = 240 };
        form.Children.Add(name);
        form.Children.Add(error);
        form.Children.Add(actions);
        var resources = Application.Current.Resources;
        var picker = new StackPanel { Width = 272, Spacing = 8 };
        picker.Children.Add(new TextBlock
        {
            Text = "Apply template", FontWeight = FontWeights.SemiBold, Margin = new Thickness(10, 0, 0, 0),
            Foreground = (Brush)resources["TextFillColorSecondaryBrush"]
        });
        picker.Children.Add(new ScrollViewer
        {
            Content = rows, MaxHeight = 270, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            HorizontalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        });
        picker.Children.Add(new Border { Height = 1, Background = (Brush)resources["DividerStrokeColorDefaultBrush"] });
        saveAs.Style = subtle;
        saveAs.HorizontalAlignment = HorizontalAlignment.Stretch;
        saveAs.HorizontalContentAlignment = HorizontalAlignment.Left;
        saveAs.Foreground = (Brush)resources["AccentTextFillColorPrimaryBrush"];
        saveAs.Content = new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 8,
            Children = { new SymbolIcon(Symbol.Add), new TextBlock { Text = "Save as template…" } }
        };
        AutomationProperties.SetName(saveAs, "Save as template…");
        picker.Children.Add(saveAs);
        flyout.Content = new Grid { Children = { picker, form } };
        TemplatesButton.Flyout = flyout;

        void ShowForm(bool naming)
        {
            picker.Visibility = naming ? Visibility.Collapsed : Visibility.Visible;
            form.Visibility = naming ? Visibility.Visible : Visibility.Collapsed;
        }

        bool NameExists() => SavedSessionTemplate.NameExists(name.Text, saved);

        void ValidateName()
        {
            bool duplicate = NameExists();
            error.Text = duplicate ? "A template with this name already exists." : string.Empty;
            save.IsEnabled = !duplicate && !string.IsNullOrWhiteSpace(name.Text);
        }

        void SaveTemplate()
        {
            if (NameExists() || SavedSessionTemplate.Create(name.Text, currentSessions()) is not { } template)
                return;
            saved.Add(template);
            SaveChanges();
            flyout.Hide();
        }

        flyout.Opening += (_, _) =>
        {
            name.Text = "";
            ValidateName();
            ShowForm(saved.Count == 0);
        };
        flyout.Opened += (_, _) =>
        {
            if (saved.Count == 0) name.Focus(FocusState.Programmatic);
        };
        saveAs.Click += (_, _) =>
        {
            ShowForm(true);
            name.Focus(FocusState.Programmatic);
        };
        name.TextChanged += (_, _) => ValidateName();
        name.KeyDown += (_, args) =>
        {
            if (args.Key != Windows.System.VirtualKey.Enter) return;
            args.Handled = true;
            SaveTemplate();
        };
        save.Click += (_, _) => SaveTemplate();
        cancel.Click += (_, _) => flyout.Hide();
        RefreshPicker();
    }

    public bool NameExists(string name, SavedSessionTemplate original) =>
        SavedSessionTemplate.NameExists(name, saved, original.Name);

    public void Replace(SavedSessionTemplate original, SavedSessionTemplate replacement)
    {
        saved[saved.IndexOf(original)] = replacement;
        SaveChanges();
    }

    public void Delete(SavedSessionTemplate original)
    {
        if (saved.Remove(original)) SaveChanges();
    }

    private void SaveChanges()
    {
        saveTemplates(saved.ToArray());
        RefreshPicker();
    }

    private void RefreshPicker()
    {
        TemplatesButton.Content = saved.Count == 0 ? "Save as template…" : "Templates";
        rows.Children.Clear();
        foreach (var template in saved)
        {
            var hours = template.Hours();
            var details = new StackPanel { Spacing = 4 };
            details.Children.Add(new TextBlock
            {
                Text = template.Name, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis
            });
            details.Children.Add(new TextBlock
            {
                Text = hours, FontSize = 12, TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
            });
            var apply = new Button
            {
                Content = details, Style = subtle, Padding = new Thickness(10, 7, 10, 7),
                HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch
            };
            AutomationProperties.SetName(apply, $"Apply {template.Name}, {hours}");
            ToolTipService.SetToolTip(apply, $"Apply {template.Name}");
            apply.Click += (_, _) =>
            {
                flyout.Hide();
                TemplateSelected?.Invoke(template);
            };
            var edit = new Button
            {
                Content = new SymbolIcon(Symbol.Edit), Style = subtle, VerticalAlignment = VerticalAlignment.Center,
                Foreground = (Brush)Application.Current.Resources["AccentTextFillColorPrimaryBrush"]
            };
            AutomationProperties.SetName(edit, $"Edit {template.Name}");
            ToolTipService.SetToolTip(edit, $"Edit {template.Name}");
            edit.Click += (_, _) =>
            {
                flyout.Hide();
                EditRequested?.Invoke(template);
            };
            var row = new Grid { ColumnSpacing = 4 };
            row.ColumnDefinitions.Add(new ColumnDefinition());
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(edit, 1);
            row.Children.Add(apply);
            row.Children.Add(edit);
            rows.Children.Add(row);
        }
        UpdateAvailability();
    }

    public void UpdateAvailability()
    {
        saveAs.IsEnabled = SavedSessionTemplate.CanSave(currentSessions());
        TemplatesButton.IsEnabled = saved.Count > 0 || saveAs.IsEnabled;
    }
}
