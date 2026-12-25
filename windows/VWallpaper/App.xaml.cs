using System.ComponentModel;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace VWallpaper;

/// <summary>Lives next to the clock. The window is only there to change things.
/// Arguments: --background starts without it, --quit closes the instance that is running.</summary>
public partial class App : Application
{
    const string Name = "VWallpaper", RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    Mutex? instance;
    EventWaitHandle? show, quit;
    AppModel model = null!;
    DesktopController desktop = null!;
    Forms.NotifyIcon tray = null!;
    MainWindow? window;
    HwndSource? listener;
    bool ending;

    public App()
    {
        // To see the app in another language than Windows: VWALLPAPER_LANG=es
        if (Environment.GetEnvironmentVariable("VWALLPAPER_LANG") is { Length: 2 } language)
            CultureInfo.CurrentUICulture = CultureInfo.DefaultThreadCurrentUICulture = new CultureInfo(language);
    }

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\VWallpaper.Show");
        quit = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\VWallpaper.Quit");
        instance = new Mutex(true, @"Local\VWallpaper", out var first);
        if (!first)
        {
            if (e.Args.Contains("--quit"))
            {
                quit.Set();
                // The installer waits for this process before it replaces the files.
                try { instance.WaitOne(TimeSpan.FromSeconds(8)); } catch (AbandonedMutexException) { }
            }
            else show.Set();
            Environment.Exit(0);
        }
        if (e.Args.Contains("--quit")) Environment.Exit(0);

        Log.Start();
        Log.Write($"VWallpaper {GetType().Assembly.GetName().Version?.ToString(2)} on {Environment.OSVersion.Version}");
        DispatcherUnhandledException += (_, a) => { Log.Write(a.Exception.ToString()); a.Handled = true; };
        TaskScheduler.UnobservedTaskException += (_, a) => Log.Write(a.Exception.ToString());
        Listen(show, Open);
        Listen(quit, Quit);

        var firstRun = !File.Exists(Folders.State);
        model = new AppModel();
        if (firstRun) { StartsWithWindows = true; model.Save(); }
        model.Message += text => MessageBox.Show(window is { IsVisible: true } ? window : new Window(), text, Name);
        desktop = new DesktopController(model);
        ListenToSystem();
        CreateTray();
        _ = model.LoadCatalog();
        if (!e.Args.Contains("--background")) Open();
    }

    void Listen(EventWaitHandle handle, Action action) =>
        ThreadPool.RegisterWaitForSingleObject(handle, (_, _) => Dispatcher.BeginInvoke(action), null, -1, false);

    /// <summary>Windows only tells windows when the display goes off.</summary>
    void ListenToSystem()
    {
        var locked = false;
        var off = false;
        void Update() { desktop.Unseen = locked || off; desktop.Refresh(); }
        SystemEvents.SessionSwitch += (_, a) => Dispatcher.BeginInvoke(() =>
        {
            if (a.Reason == SessionSwitchReason.SessionLock) locked = true;
            else if (a.Reason == SessionSwitchReason.SessionUnlock) locked = false;
            else return;
            Update();
        });
        listener = new HwndSource(new HwndSourceParameters("VWallpaper events", 0, 0) { WindowStyle = 0 });
        var display = new Guid("6fe69556-704a-47a0-8f24-c28d936fda47");
        Native.RegisterPowerSettingNotification(listener.Handle, ref display, 0);
        listener.AddHook((nint _, int message, nint w, nint l, ref bool _) =>
        {
            if (message == 0x218 && w == 0x8013) { off = Marshal.ReadByte(l, 20) == 0; Dispatcher.BeginInvoke(Update); }
            return 0;
        });
    }

    void CreateTray()
    {
        using var icon = GetResourceStream(new Uri("Assets/VWallpaper.ico", UriKind.Relative)).Stream;
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add(L.T("Open VWallpaper"), null, (_, _) => Open()).Font = new System.Drawing.Font(menu.Font, System.Drawing.FontStyle.Bold);
        menu.Items.Add(new Forms.ToolStripSeparator());
        var next = menu.Items.Add(L.T("Next Wallpaper"), null, (_, _) => desktop.Next(null));
        var pause = menu.Items.Add("", null, (_, _) => model.SetPaused(!model.PausedByUser));
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add(L.T("Quit VWallpaper"), null, (_, _) => Quit());
        menu.Opening += (_, _) =>
        {
            next.Enabled = model.State.Displays.Values.Any(d => d.For(model.Desktop)?.Source.Rotates == true);
            pause.Text = L.T(model.PausedByUser ? "Resume Wallpaper" : "Pause Wallpaper");
        };
        tray = new Forms.NotifyIcon { Text = Name, Icon = new System.Drawing.Icon(icon, Forms.SystemInformation.SmallIconSize), ContextMenuStrip = menu, Visible = true };
        tray.MouseClick += (_, a) => { if (a.Button == Forms.MouseButtons.Left) Open(); };
    }

    void Open()
    {
        if (window == null)
        {
            window = new MainWindow(model, desktop);
            window.Closing += Hide;
        }
        window.Show();
        if (window.WindowState == WindowState.Minimized) window.WindowState = WindowState.Normal;
        window.Activate();
    }

    void Hide(object? sender, CancelEventArgs e)
    {
        if (ending) return;
        e.Cancel = true;
        window!.Hide();
        if (model.State.TrayExplained) return;
        model.State.TrayExplained = true;
        model.Save();
        tray.ShowBalloonTip(5000, L.T("VWallpaper is still running"), L.T("Open it or quit from its icon next to the clock."), Forms.ToolTipIcon.None);
    }

    void Quit()
    {
        if (ending) return;
        ending = true;
        tray.Visible = false;
        window?.Hide();
        desktop.Stop();
        // The players close on their own threads and need this one to let go of their windows.
        var wait = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        wait.Tick += (_, _) => Shutdown();
        wait.Start();
    }

    protected override void OnSessionEnding(SessionEndingCancelEventArgs e) { ending = true; base.OnSessionEnding(e); }

    public static bool StartsWithWindows
    {
        get { using var key = Registry.CurrentUser.OpenSubKey(RunKey); return key?.GetValue(Name) != null; }
        set
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) key.SetValue(Name, $"\"{Environment.ProcessPath}\" --background"); else key.DeleteValue(Name, false);
        }
    }
}
