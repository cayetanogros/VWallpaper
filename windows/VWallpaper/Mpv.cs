using System.Runtime.InteropServices;

namespace VWallpaper;

/// <summary>A libmpv player. It never opens the audio track. Events arrive on a thread of its own.</summary>
public sealed class Mpv
{
    const string Dll = "libmpv-2.dll";
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)] static extern nint mpv_create();
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)] static extern int mpv_initialize(nint mpv);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)] static extern void mpv_terminate_destroy(nint mpv);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)] static extern nint mpv_wait_event(nint mpv, double timeout);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)] static extern nint mpv_error_string(int error);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    static extern int mpv_set_option_string(nint mpv, [MarshalAs(UnmanagedType.LPUTF8Str)] string name, [MarshalAs(UnmanagedType.LPUTF8Str)] string value);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    static extern int mpv_set_property_string(nint mpv, [MarshalAs(UnmanagedType.LPUTF8Str)] string name, [MarshalAs(UnmanagedType.LPUTF8Str)] string value);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    static extern int mpv_command_async(nint mpv, ulong id, nint[] args);

    [StructLayout(LayoutKind.Sequential)] struct Event { public int Id, Error; public ulong Reply; public nint Data; }
    [StructLayout(LayoutKind.Sequential)] struct EndFile { public int Reason, Error; }

    readonly Lock gate = new();
    nint mpv;

    /// <summary>The first picture is on screen.</summary>
    public event Action? Started;
    /// <summary>The file ended; the text is the error, if there was one.</summary>
    public event Action<string?>? Ended;
    /// <summary>Everything is released, its window included.</summary>
    public event Action? Closed;

    public Mpv(string file, IEnumerable<(string Name, string Value)> options)
    {
        mpv = mpv_create();
        if (mpv == 0) throw new InvalidOperationException("libmpv could not start");
        foreach (var (name, value) in options.Prepend(("audio", "no")).Prepend(("sub", "no")).Prepend(("config", "no")).Prepend(("ytdl", "no")))
            if (mpv_set_option_string(mpv, name, value) is < 0 and var error) Log.Write($"mpv option {name}={value}: {Text(error)}");
        if (mpv_initialize(mpv) is < 0 and var failed)
        {
            mpv_terminate_destroy(mpv);
            throw new InvalidOperationException(Text(failed));
        }
        new Thread(Loop) { IsBackground = true, Name = "mpv" }.Start();
        Command("loadfile", file);
    }

    public void Set(string name, string value) { lock (gate) if (mpv != 0) mpv_set_property_string(mpv, name, value); }
    void Command(params string[] args)
    {
        // .NET can't pass an array of UTF-8 strings by itself. mpv copies them before it returns.
        nint[] texts = [.. args.Select(Marshal.StringToCoTaskMemUTF8), 0];
        lock (gate) if (mpv != 0) mpv_command_async(mpv, 0, texts);
        foreach (var text in texts) Marshal.FreeCoTaskMem(text);
    }
    /// <summary>Doesn't wait: <see cref="Closed"/> tells when it is done.</summary>
    public void Close() => Command("quit");

    void Loop()
    {
        var handle = mpv;
        while (true)
        {
            var e = Marshal.PtrToStructure<Event>(mpv_wait_event(handle, -1));
            if (e.Id == 1) break; // shutdown
            if (e.Id == 21) Started?.Invoke(); // playback restart
            if (e.Id == 7)
            {
                var end = Marshal.PtrToStructure<EndFile>(e.Data);
                Ended?.Invoke(end.Reason == 4 ? Text(end.Error) : null);
            }
        }
        lock (gate) mpv = 0;
        mpv_terminate_destroy(handle);
        Closed?.Invoke();
    }

    static string Text(int error) => Marshal.PtrToStringUTF8(mpv_error_string(error)) ?? error.ToString();

    /// <summary>Saves a picture of the video, 640 pixels wide.</summary>
    public static async Task Thumbnail(string video, string destination)
    {
        var folder = Directory.CreateTempSubdirectory("vwallpaper").FullName;
        try
        {
            string? failure = null;
            var closed = new TaskCompletionSource();
            var player = new Mpv(video, [("vo", "image"), ("vo-image-format", "jpg"), ("vo-image-outdir", folder), ("frames", "1"), ("start", "10%"), ("vf", "scale=640:-2"), ("hwdec", "no")]);
            player.Ended += error => { failure = error; player.Close(); };
            player.Closed += closed.SetResult;
            if (await Task.WhenAny(closed.Task, Task.Delay(TimeSpan.FromSeconds(30))) != closed.Task) { player.Close(); throw new IOException("Timeout"); }
            var picture = Directory.EnumerateFiles(folder, "*.jpg").FirstOrDefault() ?? throw new IOException(failure ?? "No picture");
            Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
            File.Move(picture, destination, true);
        }
        finally { try { Directory.Delete(folder, true); } catch (IOException) { } }
    }
}
