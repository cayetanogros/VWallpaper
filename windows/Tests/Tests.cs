using VWallpaper;
using Xunit;

public class Tests
{
    static readonly DateTime Now = new(2026, 1, 1);

    [Fact]
    public void RotationGoesInOrderAndWrapsAround()
    {
        var r = new Rotation("videos", ["a", "b", "c"], false, "b", Now);
        var seen = new List<string> { r.Current };
        for (var i = 0; i < 3; i++) { r.Advance(Now); seen.Add(r.Current); }
        Assert.Equal(["b", "c", "a", "b"], seen);
    }

    [Fact]
    public void RotationKeepsTheVideoOnScreenWhenTheVideosChange()
    {
        var r = new Rotation("videos", ["a", "b", "c"], false, "c", Now);
        r.Update(["a", "c", "d", "e"], true);
        Assert.Equal("c", r.Current);
        r.Update(["a", "b"], false); // no longer there
        Assert.Equal("a", r.Current);
    }

    [Fact]
    public void ShuffleShowsEveryVideoAndNeverRepeatsInARow()
    {
        string[] ids = ["a", "b", "c"];
        var r = new Rotation("videos", ids, true, null, Now);
        for (var round = 0; round < 50; round++)
        {
            var seen = new HashSet<string>();
            for (var i = 0; i < ids.Length; i++)
            {
                seen.Add(r.Current);
                var last = r.Current;
                r.Advance(Now);
                Assert.NotEqual(last, r.Current);
            }
            Assert.Equal(3, seen.Count);
        }
    }

    [Fact]
    public void DesktopWithoutItsOwnWallpaperUsesTheSharedOne()
    {
        var shared = new Wallpaper(Source.Of(["a"]));
        var own = new Wallpaper(Source.Of(["b", "c"]));
        var config = new DisplayConfig { AllDesktops = false, Shared = shared, Desktops = { ["1"] = own } };
        Assert.Equal(own, config.For("1"));
        Assert.Equal(shared, config.For("2"));
        config.AllDesktops = true;
        Assert.Equal(shared, config.For("1"));
    }

    [Fact]
    public void TheOnlyDesktopKeepsItsWallpaperWhenItGetsAnId()
    {
        var own = new Wallpaper(Source.Of(["b"]));
        var config = new DisplayConfig { AllDesktops = false, Shared = new Wallpaper(Source.Of(["a"])), Desktops = { ["default"] = own } };
        Assert.True(config.NameDesktop("default", "1"));
        Assert.Equal(own, config.For("1"));
        Assert.False(config.NameDesktop("default", "2"));
    }

    [Fact]
    public void StateSurvivesARoundTrip()
    {
        var state = new State { Favorites = ["x"], PauseOnBattery = true };
        state.Displays["d"] = new DisplayConfig { Shared = new Wallpaper(Source.Collection("all")) { Fit = FitMode.Center, Minutes = 45, Shuffle = true, Color = "#112233" } };
        var wallpaper = State.Parse(state.Serialize()).Displays["d"].Shared!;
        Assert.Equal((FitMode.Center, 45, true, "#112233"), (wallpaper.Fit, wallpaper.Minutes, wallpaper.Shuffle, wallpaper.Color));
        Assert.Equal(SourceKind.Collection, wallpaper.Source.Kind);
        Assert.Contains("x", State.Parse(state.Serialize()).Favorites);
    }

    [Fact]
    public void CatalogIsReadInBothLanguages()
    {
        const string json = """
            {"version":1,"collections":[{"id":"cine","name":{"es":"Cine","en":"Cinema"},"autoDownload":false,"videos":[
              {"name":"cine-10","file":"cine/cine-10.mp4","thumbnail":"t/10.jpg","size":5,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaa"},
              {"name":"cine-2","file":"https://example.com/A%20B.mp4","thumbnail":"t/2.jpg","size":6,"sha256":"bbbbbbbbbbbbbbbbbbbbbbbb","autoDownload":true}]}]}
            """;
        var cine = Catalog.Parse(json, new Uri("https://host/catalog.json"), "es")[0];
        Assert.Equal(["Cine 2", "Cine 10"], cine.Videos.Select(v => v.Name));
        Assert.Equal("https://example.com/A%20B.mp4", cine.Videos[0].Remote!.Url.AbsoluteUri);
        Assert.True(cine.Videos[0].Remote!.AutoDownload);
        Assert.Equal("https://host/cine/cine-10.mp4", cine.Videos[1].Remote!.Url.AbsoluteUri);
        Assert.EndsWith(Path.Combine("cine", "aaaaaaaaaaaaaaaa.mp4"), cine.Videos[1].Path);
        Assert.Equal("Cinema 2", Catalog.Parse(json, new Uri("https://host/catalog.json"), "en")[0].Videos[0].Name);
    }

    /// <summary>Every text the code asks for has its translation.</summary>
    [Fact]
    public void EveryTextIsTranslated()
    {
        var folder = AppContext.BaseDirectory;
        while (!Directory.Exists(Path.Combine(folder, "VWallpaper", "Assets"))) folder = Path.GetDirectoryName(folder)!;
        var code = string.Join("\n", Directory.GetFiles(Path.Combine(folder, "VWallpaper"), "*.cs").Select(File.ReadAllText));
        var used = System.Text.RegularExpressions.Regex.Matches(code, """L\.T\("((?:[^"\\]|\\.)+)"[,)]""").Select(m => m.Groups[1].Value.Replace("\\\"", "\"")).Distinct();
        Assert.All(used, text => Assert.Contains(text, L.Es.Keys));
    }
}
