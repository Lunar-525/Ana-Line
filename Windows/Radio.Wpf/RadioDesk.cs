using System.Globalization;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk : Window
{
    private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;
    private static readonly Brush Ink = TransmitSpectrum.Frozen(219, 231, 240);
    private static readonly Brush Muted = TransmitSpectrum.Frozen(151, 175, 193);
    private static readonly Brush Teal = TransmitSpectrum.Frozen(83, 221, 191);
    private static readonly Brush Amber = TransmitSpectrum.Frozen(252, 178, 94);
    private static readonly Brush Backdrop = TransmitSpectrum.Frozen(10, 18, 28);
    private static readonly Brush Panel = TransmitSpectrum.Frozen(17, 28, 41);
    private static readonly Brush Edge = TransmitSpectrum.Frozen(45, 70, 90);
    private readonly DockPanel root = new() { Margin = new Thickness(10) };
    private readonly TextBlock title = Text("Radio", 22);
    private readonly TextBlock status = Text("Starting the local Radio engine…", 12, Muted);
    private readonly Button play = new() { Content = "Play", MinWidth = 68, IsEnabled = false };
    private readonly ContentControl mixer = new();
    private readonly ContentControl mixerHeader = new();
    private readonly ContentControl monitorBar = new();
    private readonly ContentControl environment = Stretch();
    private readonly ContentControl receivers = Stretch();
    private readonly ContentControl panorama = Stretch();
    private readonly Grid work = new() { Margin = new Thickness(0, 5, 0, 5) };
    private WaterfallHost? wideband;
    private readonly WaterfallHost?[] rxPlots = new WaterfallHost?[4];
    private PropagationMap map = new() { Height = 178 };
    private readonly DispatcherTimer refresh = new(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(58) };
    private readonly DispatcherTimer editTimer = new() { Interval = TimeSpan.FromMilliseconds(70) };
    private readonly TransmitSpectrum?[] txSpectra = new TransmitSpectrum?[16];
    private readonly TextBlock?[] sourceLabels = new TextBlock?[16];
    private readonly TextBox?[] rxFrequencies = new TextBox?[4];
    private readonly FrameworkElement?[] txCards = new FrameworkElement?[16];
    private int selectedTX;
    private int observedRX;
    private readonly string? initialSession;
    private readonly string? verificationReport;

    public RadioDesk(string? initialSession, string? verificationReport, int verificationSeconds, string? verificationWav)
    {
        this.initialSession = initialSession;
        this.verificationReport = verificationReport;
        Title = "AnaLine · Radio WPF";
        Width = 1400;
        Height = 850;
        MinWidth = 1100;
        MinHeight = 660;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = Backdrop;
        Foreground = Ink;
        FontFamily = new FontFamily("Segoe UI");
        FontSize = 12;
        UseLayoutRounding = true;
        SnapsToDevicePixels = true;
        Content = root;

        root.Margin = new Thickness(6);
        var titleBar = new DockPanel { Margin = new Thickness(0, 0, 0, 4), Height = 36 };
        var transport = Horizontal();
        play.Click += async (_, _) => await RunAsync(TogglePlaybackAsync);
        transport.Children.Add(play);
        transport.Children.Add(Button("Reset", ResetTimeAsync));
        transport.Children.Add(Button("Undo", () => StepHistoryAsync(false)));
        transport.Children.Add(Button("Redo", () => StepHistoryAsync(true)));
        transport.Children.Add(DemoMenu());
        transport.Children.Add(SessionMenu());
        transport.Children.Add(monitorBar);
        transport.Children.Add(recordButton);
        recordButton.Click += async (_, _) => await RunAsync(ToggleRecordingAsync);
        transport.Children.Add(outputButton);
        outputButton.Click += (_, _) => ShowAudioDevices();
        transport.Children.Add(Button("Multiplayer", () => { MultiplayerPanel(); return Task.CompletedTask; }));
        titleBar.Children.Add(Docked(transport, Dock.Left));
        titleBar.Children.Add(Docked(Button("Channel & Weather", () => { ShowWeather(); return Task.CompletedTask; }), Dock.Right));
        title.Margin = new Thickness(8, 0, 8, 0);
        title.FontSize = 12;
        titleBar.Children.Add(title);
        root.Children.Add(Docked(titleBar, Dock.Top));
        root.Children.Add(Docked(Frame(status, new Thickness(5, 0, 5, 0)), Dock.Bottom));
        root.Children.Add(Docked(mixerHeader, Dock.Top));
        root.Children.Add(Docked(mixer, Dock.Top));

        for (int i = 0; i < 3; i++) work.ColumnDefinitions.Add(new ColumnDefinition());
        receivers.Margin = new Thickness(5, 0, 5, 0);
        Grid.SetColumn(receivers, 1);
        Grid.SetColumn(panorama, 2);
        work.Children.Add(environment);
        work.Children.Add(receivers);
        work.Children.Add(panorama);
        root.Children.Add(work);

        refresh.Tick += (_, _) => Refresh();
        editTimer.Tick += async (_, _) =>
        {
            editTimer.Stop();
            await RunAsync(ApplyEditsAsync, exclusive: false);
        };
        Loaded += async (_, _) =>
        {
            if (worker == null) await RunAsync(InitializeAsync);
            if (verificationReport != null) await VerifyPlaybackAsync(verificationReport, verificationSeconds, verificationWav);
        };
        Closing += HandleClosing;
        Closed += HandleClosed;
    }

    private void BuildScene()
    {
        var current = session!;
        scenePanel?.Close();
        UpdateMixer();
        BuildLower(current);
        UpdateTitle();
    }

    private UIElement BuildInspector(RadioSession current)
    {
        var tx = current.Transmitters[selectedTX]!.AsObject();
        string id = Id(tx);
        var bar = new DockPanel();
        var controls = Horizontal();
        controls.Children.Add(Button("Import…", () => ImportAsync(id, tx)));
        controls.Children.Add(Button("Clear media", () => ClearSourceAsync(id)));
        if (room != null && AudioMode(Mp.Str(tx, "mode")))
            controls.Children.Add(Button("Live audio…", () => { ShowLivePanel(id); return Task.CompletedTask; }));
        controls.Children.Add(Button("Parameters…", () => { EditModeParameters(tx, $"CH {selectedTX + 1:00}"); return Task.CompletedTask; }));
        AddField("X km", "positionKm", -10, 10, 1);
        AddField("Y km", "positionYKm", -10, 10, 1);
        AddField("Height m", "heightM", 2, 300, 0);
        switch (tx["mode"]?.GetValue<string>())
        {
            case "CW":
                AddText("Morse", "morseText", 140);
                AddField("WPM", "wordsPerMinute", 5, 60, 0);
                break;
            case "RTTY":
                AddText("RTTY text", "rttyText", 200);
                break;
            default:
                AddField("Test tone Hz", "toneHz", 100, 5000, 0);
                break;
        }
        bar.Children.Add(Docked(controls, Dock.Right));
        var heading = Text($"TX {selectedTX + 1:00}   {OwnerLabel(id)}   ·   {SourceTitle(id)}", 12, Teal);
        bar.Children.Add(heading);
        var body = new StackPanel();
        body.Children.Add(bar);
        if (references.TryGetValue(id, out var reference) && reference.Kind == "audio")
            body.Children.Add(ClipNavigator(id));
        return Frame(body, new Thickness(7, 3, 4, 3));

        void AddField(string label, string key, double min, double max, int precision)
        {
            var caption = Text(label, 11, Muted);
            caption.Margin = new Thickness(8, 0, 3, 0);
            controls.Children.Add(caption);
            var field = Number(tx, key, min, max, 1, precision, label);
            field.Width = 44;
            controls.Children.Add(field);
        }

        void AddText(string label, string key, int limit)
        {
            var caption = Text(label, 11, Muted);
            caption.Margin = new Thickness(8, 0, 3, 0);
            controls.Children.Add(caption);
            var field = new TextBox
            {
                Text = tx[key]?.GetValue<string>() ?? "", MaxLength = limit, Width = 160,
                HorizontalContentAlignment = HorizontalAlignment.Left
            };
            AutomationProperties.SetName(field, label);
            void Commit()
            {
                if (tx[key]?.GetValue<string>() == field.Text) return;
                tx[key] = field.Text;
                Changed();
            }
            field.LostKeyboardFocus += (_, _) => Commit();
            field.PreviewKeyDown += (_, args) =>
            {
                if (args.Key == Key.Enter) { Commit(); args.Handled = true; }
            };
            controls.Children.Add(field);
        }
    }

    private ToggleButton Power(JsonObject station, string label)
    {
        bool enabled = station["enabled"]!.GetValue<bool>();
        var toggle = new ToggleButton { Content = enabled ? "On" : "Off", IsChecked = enabled };
        AutomationProperties.SetName(toggle, label);
        toggle.Click += (_, _) =>
        {
            station["enabled"] = toggle.IsChecked == true;
            toggle.Content = toggle.IsChecked == true ? "On" : "Off";
            Changed();
        };
        return toggle;
    }

    private Button Mode(JsonObject station, Action? refreshInspector = null) => Choice(modes, station["mode"]!.GetValue<string>(), mode =>
    {
        station["mode"] = mode;
        refreshInspector?.Invoke();
        Changed();
    });

    private static Button Choice(IEnumerable<string> choices, string initial, Action<string> select)
    {
        var button = new Button { Content = Text(initial, 11), Padding = new Thickness(3, 0, 3, 0) };
        var menu = new ContextMenu { Placement = PlacementMode.Bottom, PlacementTarget = button };
        foreach (string choice in choices)
        {
            var item = new MenuItem { Header = choice, Foreground = Ink };
            item.Click += (_, _) => { button.Content = Text(choice, 11); select(choice); };
            menu.Items.Add(item);
        }
        button.ContextMenu = menu;
        button.Click += (_, _) => menu.IsOpen = true;
        return button;
    }

    private TextBox Number(JsonObject data, string key, double min, double max, double divisor, int precision, string label)
    {
        string Formatted() => ((data[key]?.GetValue<double>() ?? min * divisor) / divisor).ToString($"F{precision}", Invariant);
        var box = new TextBox { Text = Formatted(), FontFamily = new FontFamily("Consolas"), ToolTip = label };
        AutomationProperties.SetName(box, label);
        void Commit()
        {
            if (double.TryParse(box.Text, NumberStyles.Float, Invariant, out double value) && double.IsFinite(value))
            {
                double bounded = Math.Clamp(value, min, max) * divisor;
                if (data[key]?.GetValue<double>() != bounded)
                {
                    data[key] = bounded;
                    Changed();
                }
            }
            box.Text = Formatted();
        }
        box.LostKeyboardFocus += (_, _) => Commit();
        box.PreviewKeyDown += (_, args) =>
        {
            if (args.Key == Key.Enter) { Commit(); args.Handled = true; }
            if (args.Key == Key.Escape) { box.Text = Formatted(); args.Handled = true; }
        };
        return box;
    }

    private Button Button(string text, Func<Task> action)
    {
        var button = new Button { Content = text, Padding = new Thickness(7, 2, 7, 2) };
        button.Click += async (_, _) => await RunAsync(action);
        return button;
    }

    private static string FormatFrequency(JsonObject station, string key) =>
        (station[key]!.GetValue<double>() / 1e6).ToString("F4", Invariant);
    private static string Id(JsonNode node) => node["id"]!.GetValue<string>();
    private static bool Same(string first, string? other) => first.Equals(other, StringComparison.OrdinalIgnoreCase);
    private static TextBlock Text(string text, double size, Brush? foreground = null)
        => new() { Text = text, FontSize = size, Foreground = foreground ?? Ink, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
    private static StackPanel Horizontal() => new() { Orientation = Orientation.Horizontal };
    private static Border Frame(UIElement content, Thickness padding)
        => new() { Child = content, Background = Panel, BorderBrush = Edge, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(3), Padding = padding };
    private static UIElement Docked(UIElement content, Dock dock) { DockPanel.SetDock(content, dock); return content; }
    private static ContentControl Stretch() => new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
}
