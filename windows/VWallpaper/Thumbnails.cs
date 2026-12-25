using System.Windows.Media.Imaging;

namespace VWallpaper;

/// <summary>Thumbnails on disk, and in memory at the size they are shown.</summary>
public static class Thumbnails
{
    static readonly Dictionary<string, Task<BitmapSource?>> Loaded = [];

    public static string PathOf(string id) =>
        Path.Combine(Folders.Thumbnails, string.Concat(id.Select(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '.' ? c : '_')) + ".jpg");

    /// <summary>Null if there is no way to get it. Failures are tried again next time.</summary>
    public static async Task<BitmapSource?> Get(Video video)
    {
        if (!Loaded.TryGetValue(video.Id, out var task)) Loaded[video.Id] = task = Load(video);
        var image = await task;
        if (image == null) Loaded.Remove(video.Id);
        return image;
    }

    static async Task<BitmapSource?> Load(Video video)
    {
        // Replaced catalog videos keep their name, so the checksum is part of the file's.
        var file = PathOf(video.Remote is { } r ? $"{video.Id}-{r.Sha256[..8]}" : video.Id);
        try
        {
            if (!File.Exists(file))
            {
                Directory.CreateDirectory(Folders.Thumbnails);
                if (video.Remote is { } remote)
                {
                    await Catalog.Fetch(remote.Thumbnail, file + ".part");
                    File.Move(file + ".part", file, true);
                }
                else await Mpv.Thumbnail(video.Path, file);
            }
            return await Task.Run(() =>
            {
                var image = new BitmapImage();
                image.BeginInit();
                image.CacheOption = BitmapCacheOption.OnLoad;
                image.DecodePixelWidth = 560;
                // WPF gets stuck converting the HDTV profile that many of the thumbnails carry.
                image.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
                image.UriSource = new Uri(file);
                image.EndInit();
                image.Freeze();
                return (BitmapSource?)image;
            });
        }
        catch (Exception e) when (e is IOException or HttpRequestException or OperationCanceledException or NotSupportedException or UnauthorizedAccessException or InvalidOperationException)
        {
            Log.Write($"Thumbnail of {video.Id}: {e.Message}");
            return null;
        }
    }
}
