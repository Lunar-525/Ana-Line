using System.Windows;

namespace AnaLine.Radio;

internal static class App
{
    [STAThread]
    private static void Main(string[] args)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        app.Resources.MergedDictionaries.Add(new ResourceDictionary
        {
            Source = new Uri("/AnaLine.Radio.Wpf;component/Theme.xaml", UriKind.Relative)
        });
        bool multiplayerCheck = args.Length is 3 or 4 && args[0] == "--verify-multiplayer";
        string? report = args.Length >= 3 && args[1] == "--verify" ? args[2] : null;
        int seconds = args.Length >= 4 && int.TryParse(args[3], out int requested) ? Math.Clamp(requested, 10, 600) : 30;
        string? verificationWav = report != null && args.Length >= 5 ? args[4] : null;
        var desk = new RadioDesk(multiplayerCheck ? null : args.FirstOrDefault(), report, seconds, verificationWav);
        if (multiplayerCheck) desk.Loaded += async (_, _) => await desk.VerifyMultiplayerAsync(args[1], args[2], args.ElementAtOrDefault(3));
        app.Run(desk);
    }
}
