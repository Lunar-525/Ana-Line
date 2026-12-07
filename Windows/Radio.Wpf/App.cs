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
        string? report = args.Length == 3 && args[1] == "--verify" ? args[2] : null;
        app.Run(new RadioDesk(args.FirstOrDefault(), report));
    }
}
