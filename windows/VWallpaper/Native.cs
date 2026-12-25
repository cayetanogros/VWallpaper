using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;

namespace VWallpaper;

public static class Native
{
    [StructLayout(LayoutKind.Sequential)]
    public record struct RECT(int Left, int Top, int Right, int Bottom)
    {
        public readonly int Width => Right - Left;
        public readonly int Height => Bottom - Top;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct MONITORINFOEX
    {
        public int Size; public RECT Monitor, Work; public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DISPLAY_DEVICE
    {
        public int Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct POWER { public byte Line, Battery, Percent, Saver; public int Life, FullLife; }

    delegate bool MonitorProc(nint monitor, nint dc, nint rect, nint data);
    public delegate bool WindowProc(nint window, nint data);

    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(nint dc, nint clip, MonitorProc proc, nint data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfoW(nint monitor, ref MONITORINFOEX info);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevicesW(string device, uint index, ref DISPLAY_DEVICE info, uint flags);
    [DllImport("user32.dll")] public static extern bool EnumWindows(WindowProc proc, nint data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern nint FindWindowW(string? cls, string? title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern nint FindWindowExW(nint parent, nint after, string? cls, string? title);
    [DllImport("user32.dll")] public static extern nint SendMessageTimeoutW(nint window, uint message, nint w, nint l, uint flags, uint timeout, out nint result);
    [DllImport("user32.dll")] public static extern nint GetWindowLongPtrW(nint window, int index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern nint CreateWindowExW(uint ex, string cls, string? title, uint style, int x, int y, int w, int h, nint parent, nint menu, nint instance, nint param);
    [DllImport("user32.dll")] public static extern bool DestroyWindow(nint window);
    [DllImport("user32.dll")] public static extern bool IsWindow(nint window);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(nint window, nint after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(nint window, uint key, byte alpha, uint flags);
    [DllImport("user32.dll")] static extern bool GetLayeredWindowAttributes(nint window, out uint key, out byte alpha, out uint flags);
    [DllImport("user32.dll")] public static extern int MapWindowPoints(nint from, nint to, ref RECT points, int count);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(nint window);
    [DllImport("user32.dll")] static extern bool IsIconic(nint window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(nint window, StringBuilder name, int max);
    [DllImport("user32.dll")] public static extern nint RegisterPowerSettingNotification(nint window, ref Guid setting, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool SystemParametersInfoW(uint action, uint param, string? value, uint flags);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(nint window, int attribute, out RECT value, int size);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(nint window, int attribute, out int value, int size);
    [DllImport("gdi32.dll")] static extern nint CreateRectRgn(int l, int t, int r, int b);
    [DllImport("gdi32.dll")] static extern int CombineRgn(nint target, nint a, nint b, int mode);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(nint item);
    [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out POWER power);

    public static List<Display> Displays()
    {
        var found = new List<(string Id, RECT Bounds, RECT Work, bool Primary)>();
        EnumDisplayMonitors(0, 0, (monitor, _, _, _) =>
        {
            var info = new MONITORINFOEX { Size = Marshal.SizeOf<MONITORINFOEX>() };
            if (!GetMonitorInfoW(monitor, ref info)) return true;
            // The monitor's device path stays the same across restarts, unlike \\.\DISPLAY1.
            var device = new DISPLAY_DEVICE { Size = Marshal.SizeOf<DISPLAY_DEVICE>() };
            var id = EnumDisplayDevicesW(info.Device, 0, ref device, 1) && device.Id.Length > 0 ? device.Id : info.Device;
            if (found.Any(d => d.Id == id)) id += info.Device;
            found.Add((id, info.Monitor, info.Work, (info.Flags & 1) != 0));
            return true;
        }, 0);
        return [.. found.OrderByDescending(d => d.Primary).ThenBy(d => d.Bounds.Left)
            .Select((d, i) => new Display(d.Id, $"{L.T("Display")} {i + 1} ({d.Bounds.Width} × {d.Bounds.Height})", d.Bounds, d.Work))];
    }

    public static (bool Battery, bool Saver) Power() => GetSystemPowerStatus(out var p) ? (p.Line == 0, p.Saver == 1) : (false, false);

    /// <summary>What the desktop is called until Explorer gives it an id, which may not happen until there is a second one.</summary>
    public const string OnlyDesktop = "default";

    /// <summary>The id of the virtual desktop in use. Explorer keeps it in the registry; there is no API for it.</summary>
    public static string CurrentDesktop() => VirtualDesktop("CurrentVirtualDesktop") ?? OnlyDesktop;

    public static string? FirstDesktop() => VirtualDesktop("VirtualDesktopIDs");

    static string? VirtualDesktop(string value)
    {
        const string explorer = @"Software\Microsoft\Windows\CurrentVersion\Explorer\";
        foreach (var path in new[] { explorer + "VirtualDesktops", explorer + $@"SessionInfo\{System.Diagnostics.Process.GetCurrentProcess().SessionId}\VirtualDesktops" })
        {
            using var key = Registry.CurrentUser.OpenSubKey(path);
            if (key?.GetValue(value) is byte[] { Length: >= 16 } ids) return new Guid(ids.AsSpan(0, 16)).ToString();
        }
        return null;
    }

    /// <summary>Makes Explorer paint the user's own wallpaper again.</summary>
    public static void RepaintDesktop() => SystemParametersInfoW(0x14, 0, null, 0);

    static readonly HashSet<string> Shell = ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "Windows.UI.Core.CoreWindow", "XamlExplorerHostIslandWindow"];

    /// <summary>The displays whose desktop can't be seen at all because of the windows on top.</summary>
    public static HashSet<string> Covered(IReadOnlyList<Display> displays)
    {
        // The margin ignores the slivers left by invisible window borders.
        var free = displays.ToDictionary(d => d.Id, d => CreateRectRgn(d.WorkArea.Left + 8, d.WorkArea.Top + 8, d.WorkArea.Right - 8, d.WorkArea.Bottom - 8));
        var covered = new HashSet<string>();
        var name = new StringBuilder(64);
        EnumWindows((window, _) =>
        {
            if (!IsWindowVisible(window) || IsIconic(window)) return true;
            // Cloaked: on another virtual desktop, or a suspended store app.
            if (DwmGetWindowAttribute(window, 14, out int cloaked, 4) == 0 && cloaked != 0) return true;
            var style = GetWindowLongPtrW(window, -20);
            if ((style & 0x20) != 0) return true; // clicks go through it: an overlay
            if ((style & 0x80000) != 0 && (!GetLayeredWindowAttributes(window, out uint key, out var alpha, out var flags) || ((flags & 2) != 0 && alpha < 255) || (flags & 1) != 0)) return true;
            if (DwmGetWindowAttribute(window, 9, out RECT r, 16) != 0 || r.Width < 100 || r.Height < 100) return true;
            GetClassNameW(window, name, name.Capacity);
            if (Shell.Contains(name.ToString())) return true;
            var region = CreateRectRgn(r.Left - 2, r.Top - 2, r.Right + 2, r.Bottom + 2);
            foreach (var (id, rest) in free)
                if (!covered.Contains(id) && CombineRgn(rest, rest, region, 4) == 1) covered.Add(id);
            DeleteObject(region);
            return covered.Count < free.Count;
        }, 0);
        foreach (var region in free.Values) DeleteObject(region);
        return covered;
    }
}
