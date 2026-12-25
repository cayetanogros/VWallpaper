using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace VWallpaper;

/// <summary>A video in the grid.</summary>
public sealed class Tile(Video video) : INotifyPropertyChanged
{
    public Video Video { get; set; } = video;
    public bool IsSelected, IsOnScreen, IsMissing, IsDownloading;
    public bool Favorite { get; set; }
    public double Width { get; set; } = 240;
    public double Height => Math.Round(Width * 9 / 16);
    public ImageSource? Image { get; private set; }
    bool loading;

    public string Name => Video.Name;
    public string Status => IsSelected ? L.T("Selected") : "";
    public FontWeight Weight => IsOnScreen ? FontWeights.SemiBold : FontWeights.Normal;
    public Visibility SelectedMark => IsSelected ? Visibility.Visible : Visibility.Collapsed;
    public Visibility CloudMark => IsMissing ? Visibility.Visible : Visibility.Collapsed;
    public string CloudGlyph => IsDownloading ? "\uE895" : "\uE896";
    public string CloudTip => L.T(IsDownloading ? "Downloading videos…" : "Downloads when you choose it");
    public string HeartGlyph => Favorite ? "\uEB52" : "\uEB51";
    public Brush HeartColor => Favorite ? Brushes.DeepPink : Brushes.White;
    public string HeartTip => L.T(Favorite ? "Remove from Favorites" : "Add to Favorites");

    public event PropertyChangedEventHandler? PropertyChanged;
    public void Update() => PropertyChanged?.Invoke(this, new(null));

    public async void LoadImage()
    {
        if (Image != null || loading) return;
        loading = true;
        Image = await Thumbnails.Get(Video);
        loading = false;
        PropertyChanged?.Invoke(this, new(nameof(Image)));
    }
}

public partial class MainWindow : Window
{
    static readonly (FitMode Mode, string Name)[] Fits =
        [(FitMode.Fill, "Fill Screen"), (FitMode.Fit, "Fit to Screen"), (FitMode.Stretch, "Stretch to Fill Screen"), (FitMode.Center, "Center")];

    readonly AppModel model;
    readonly DesktopController desktop;
    readonly ObservableCollection<Tile> tiles = [];
    readonly DispatcherTimer minutesDelay = new() { Interval = TimeSpan.FromMilliseconds(400) };
    string selected = AppModel.All;
    string sideKey = "";
    bool rendering, queued;

    public MainWindow(AppModel model, DesktopController desktop)
    {
        this.model = model;
        this.desktop = desktop;
        rendering = true;
        InitializeComponent();
        Label(SettingsButton, "\uE713", L.T("Settings"));
        Label(NewButton, "\uE710", L.T("New Collection"));
        Label(AddButton, "\uE710", L.T("Add Videos"));
        SearchHint.Text = L.T("Search videos");
        AutomationProperties.SetName(Search, L.T("Search videos"));
        AutomationProperties.SetName(Minutes, L.T("Change every"));
        AutomationProperties.SetName(FitBox, L.T("Fit"));
        AutomationProperties.SetName(DisplayBox, L.T("Display"));
        Name(NextButton, "Next Wallpaper");
        Name(MoreButton, "More Options");
        Name(ColorButton, "Fill color");
        AllDesktops.Content = L.T("Show on all virtual desktops");
        DesktopHint.Text = L.T("Changes apply to the current desktop only.");
        ChooseHint.Text = L.T("Click a video below to use it as your wallpaper.");
        ResumeButton.Content = L.T("Resume Wallpaper");
        FitLabel.Text = L.T("Fit");
        EveryLabel.Text = L.T("Change every");
        Shuffle.Content = L.T("Shuffle");
        Tip.Text = L.T("Select several videos to rotate them.");
        foreach (var (_, name) in Fits) FitBox.Items.Add(L.T(name));
        Tiles.ItemsSource = tiles;
        rendering = false;
        // The rotation would restart its count with every step of the slider.
        minutesDelay.Tick += (_, _) => { minutesDelay.Stop(); model.Edit(w => w with { Minutes = (int)Minutes.Value }); };
        model.Changed += Queue;
        IsVisibleChanged += (_, _) => Queue();
        DragOver += (_, e) => { e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None; e.Handled = true; };
        Drop += (_, e) => { if (e.Data.GetData(DataFormats.FileDrop) is string[] files) Import(files); };
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.F && Keyboard.Modifiers == ModifierKeys.Control) { Search.Focus(); Search.SelectAll(); e.Handled = true; }
            if (e.Key == Key.Escape && Search.Text.Length > 0) { Search.Clear(); e.Handled = true; }
        };
        Render();

        static void Name(Button button, string text) { button.ToolTip = L.T(text); AutomationProperties.SetName(button, L.T(text)); }
    }

    static void Label(Button button, string glyph, string text)
    {
        button.Content = Labeled(glyph, text);
        AutomationProperties.SetName(button, text);
    }

    static StackPanel Labeled(string glyph, string text) => new()
    {
        Orientation = Orientation.Horizontal,
        Children =
        {
            new TextBlock { Text = glyph, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"), FontSize = 14, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 9, 0) },
            new TextBlock { Text = text, VerticalAlignment = VerticalAlignment.Center },
        },
    };

    // Drawing

    /// <summary>Several changes in a row are drawn once.</summary>
    void Queue()
    {
        if (queued || !IsVisible) return;
        queued = true;
        Dispatcher.BeginInvoke(DispatcherPriority.Background, () => { queued = false; Render(); });
    }

    void Render()
    {
        rendering = true;
        try { RenderSide(); RenderPanel(); RenderGrid(); }
        finally { rendering = false; }
    }

    void RenderSide()
    {
        if (model.Find(selected) == null) selected = AppModel.All;
        var groups = new[] { AppModel.All, AppModel.Selected, AppModel.Favorites }.Select(id => model.Find(id)!).Concat(model.Collections).ToList();
        var key = string.Join("|", groups.Select(c => $"{c.Id}:{c.Name}:{c.Videos.Count}")) + selected;
        if (key == sideKey) return;
        sideKey = key;
        Side.Items.Clear();
        foreach (var group in groups)
        {
            if (group == groups[3]) Side.Items.Add(new ListBoxItem { Content = new TextBlock { Text = L.T("Collections"), FontSize = 12, Opacity = 0.65 }, IsEnabled = false, Focusable = false });
            var glyph = group.Id switch { AppModel.All => "\uE80A", AppModel.Selected => "\uE73A", AppModel.Favorites => "\uEB51", _ => group.IsBuiltIn ? "\uE8B2" : "\uE8B7" };
            var row = new DockPanel();
            var count = new TextBlock { Text = group.Videos.Count.ToString(), Opacity = 0.6, VerticalAlignment = VerticalAlignment.Center };
            DockPanel.SetDock(count, Dock.Right);
            row.Children.Add(count);
            row.Children.Add(Labeled(glyph, group.Name));
            var item = new ListBoxItem { Content = row, Tag = group.Id, IsSelected = group.Id == selected, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetName(item, group.Name);
            if (!group.IsBuiltIn)
            {
                item.ContextMenu = Menu(
                    (L.T("Rename…"), () => { if (Ask(L.T("Rename Collection"), group.Name) is { } name) model.RenameCollection(group.Id, name); }),
                    (L.T("Delete Collection…"), () => { if (group.Videos.Count == 0 || Confirm(L.T("Delete the collection \"{0}\" and its videos?", group.Name))) model.DeleteCollection(group.Id); }));
            }
            Side.Items.Add(item);
        }
    }

    async void RenderPanel()
    {
        var display = model.ActiveDisplay;
        var wallpaper = model.ActiveWallpaper;
        var rotates = wallpaper?.Source.Rotates == true;
        Show(DisplayBox, model.Displays.Count > 1);
        DisplayBox.ItemsSource = model.Displays;
        DisplayBox.SelectedItem = display;
        Heading.Text = wallpaper?.Source switch
        {
            null => L.T("No video wallpaper"),
            { Kind: SourceKind.Video } s => model.Video(s.Ids[0])?.Name ?? L.T("Missing video"),
            { Kind: SourceKind.Videos } s => L.T("Rotating {0} videos", model.VideosOf(s).Count),
            var s => L.T("Rotating {0}", model.Find(s.Ids[0])?.Name ?? "-"),
        };
        var reason = model.Pause switch
        {
            PauseReason.User => "Paused", PauseReason.Battery => "Paused while on battery", PauseReason.Saver => "Paused in energy saver", _ => null,
        };
        Show(PausePanel, reason != null);
        PauseText.Text = reason == null ? "" : L.T(reason);
        Show(ResumeButton, model.PausedByUser);
        Show(MoreButton, wallpaper != null);
        AllDesktops.IsChecked = display == null || model.Config(display.Id).AllDesktops;
        Show(DesktopHint, AllDesktops.IsChecked == false);
        Show(ChooseHint, wallpaper == null);
        Show(LookPanel, wallpaper != null);
        Show(RotationPanel, rotates);
        Show(NextButton, rotates);
        if (wallpaper != null)
        {
            FitBox.SelectedIndex = Array.FindIndex(Fits, f => f.Mode == wallpaper.Fit);
            Show(ColorButton, wallpaper.Fit is FitMode.Fit or FitMode.Center);
            Swatch.Background = new SolidColorBrush((Color)ColorConverter.ConvertFromString(wallpaper.Color));
            if (!minutesDelay.IsEnabled) Minutes.Value = wallpaper.Minutes;
            MinutesText.Text = $"{(int)Minutes.Value} min";
            Shuffle.IsChecked = wallpaper.Shuffle;
        }
        Busy.Text = model.Importing > 0 ? L.T("Importing videos…") : model.Downloading.Count > 0 ? L.T("Downloading videos…") : "";

        var now = display != null && model.NowShowing.TryGetValue(display.Id, out var id) ? model.Video(id) : null;
        NowName.Text = now?.Name ?? "";
        var image = now == null ? null : await Thumbnails.Get(now);
        // Another change may have come in while it loaded.
        if (NowName.Text == (now?.Name ?? "")) Preview.ImageSource = image;
    }

    void RenderGrid()
    {
        var search = Search.Text.Trim();
        // A search covers the whole library, whatever is selected on the left.
        var group = model.Find(search.Length > 0 ? AppModel.All : selected)!;
        var videos = search.Length == 0 ? group.Videos : [.. group.Videos.Where(v => System.Globalization.CultureInfo.CurrentCulture.CompareInfo
            .IndexOf(v.Name, search, System.Globalization.CompareOptions.IgnoreCase | System.Globalization.CompareOptions.IgnoreNonSpace) >= 0)];
        var source = model.ActiveWallpaper?.Source;
        CollectionName.Text = search.Length > 0 ? L.T("Results") : group.Name;
        CollectionCount.Text = videos.Count == 1 ? L.T("1 video") : L.T("{0} videos", videos.Count);
        Show(Credit, search.Length == 0 && group.Author != null);
        if (group.Author is { } author) { CreditText.Text = L.T("Videos by {0}", author.Name); CreditLink.Tag = author.Url; }
        Show(Tip, videos.Count > 0 && source?.Rotates != true);

        Actions.Children.Clear();
        if (search.Length == 0)
        {
            var missing = model.Missing(group);
            if (missing.Count > 0 && !missing.Any(v => model.Downloading.Contains(v.Id)))
                Action("\uE896", L.T("Download All ({0} MB)", missing.Sum(v => v.Remote!.Size) / 1_000_000), () => _ = model.Download(missing, true));
            if (group.Videos.Count > 1 && group.Id != AppModel.Selected)
            {
                if (source is { Kind: SourceKind.Collection } s && s.Ids[0] == group.Id)
                    Action("\uE73E", L.T("Keep Only the Current One"), () => { if (model.NowShowing.TryGetValue(model.ActiveDisplay!.Id, out var id)) model.Assign(Source.Of([id])); });
                else Action("\uE895", L.T("Rotate All"), () => model.Assign(Source.Collection(group.Id)));
            }
        }

        Show(Empty, videos.Count == 0);
        var waiting = group.Id == AppModel.All && !model.CatalogFailed;
        EmptyText.Text = videos.Count > 0 ? "" : L.T(search.Length > 0 ? "No videos match your search."
            : group.Id == AppModel.Favorites ? "Click the heart on a video to find it here."
            : group.Id == AppModel.Selected ? "Click a video in any collection to use it as your wallpaper."
            : !group.IsBuiltIn ? "Drop videos here. They are copied into VWallpaper and always play without sound."
            : waiting ? "Loading the catalog…" : "The catalog could not be loaded. Check your internet connection. You can add your own videos meanwhile.");
        Show(EmptyButton, search.Length == 0 && (!group.IsBuiltIn || (group.Id == AppModel.All && model.CatalogFailed)));
        EmptyButton.Content = L.T(group.IsBuiltIn ? "Try Again" : "Add Videos");

        if (!tiles.Select(t => t.Video.Id).SequenceEqual(videos.Select(v => v.Id)))
        {
            var old = tiles.ToDictionary(t => t.Video.Id);
            tiles.Clear();
            foreach (var video in videos) tiles.Add(old.GetValueOrDefault(video.Id) ?? new Tile(video));
        }
        var chosen = source == null ? [] : model.VideosOf(source).Select(v => v.Id).ToHashSet();
        var onScreen = model.ActiveDisplay is { } display ? model.NowShowing.GetValueOrDefault(display.Id) : null;
        var width = TileWidth();
        foreach (var (tile, video) in tiles.Zip(videos))
        {
            tile.Video = video;
            tile.Width = width;
            tile.IsSelected = chosen.Contains(video.Id);
            tile.IsOnScreen = video.Id == onScreen;
            tile.IsMissing = !model.IsAvailable(video);
            tile.IsDownloading = model.Downloading.Contains(video.Id);
            tile.Favorite = model.State.Favorites.Contains(video.Id);
            tile.Update();
            tile.LoadImage();
        }

        void Action(string glyph, string text, Action run)
        {
            var button = new Button { Margin = new Thickness(8, 0, 0, 0) };
            Label(button, glyph, text);
            button.Click += (_, _) => run();
            Actions.Children.Add(button);
        }
    }

    /// <summary>As many columns of at least 190 as fit, filling the width.</summary>
    double TileWidth()
    {
        var room = Math.Max(200, Scroller.ViewportWidth - 28);
        var columns = Math.Max(1, (int)((room - 1) / 206));
        return Math.Floor((room - 1) / columns) - 16;
    }

    static void Show(UIElement element, bool visible) => element.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;

    void Scroller_SizeChanged(object sender, SizeChangedEventArgs e) { if (e.WidthChanged) Queue(); }

    // Actions

    void Side_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (rendering || (Side.SelectedItem as ListBoxItem)?.Tag is not string id) return;
        selected = id;
        Search.Clear();
        Scroller.ScrollToTop();
        Queue();
    }

    void Search_Changed(object sender, TextChangedEventArgs e) { Show(SearchHint, Search.Text.Length == 0); Queue(); }
    static Tile TileOf(object sender) => (Tile)((FrameworkElement)sender).DataContext;
    void Tile_Click(object sender, RoutedEventArgs e) => model.Toggle(TileOf(sender).Video);
    void Heart_Click(object sender, RoutedEventArgs e) => model.ToggleFavorite(TileOf(sender).Video);
    void Next_Click(object sender, RoutedEventArgs e) => desktop.Next(model.ActiveDisplay?.Id);
    void Resume_Click(object sender, RoutedEventArgs e) => model.SetPaused(false);
    // Not Click: screen readers toggle check boxes without clicking.
    void AllDesktops_Changed(object sender, RoutedEventArgs e) => model.SetAllDesktops(AllDesktops.IsChecked == true);
    void Shuffle_Changed(object sender, RoutedEventArgs e)
    {
        var on = Shuffle.IsChecked == true;
        if (model.ActiveWallpaper is { } w && w.Shuffle != on) model.Edit(w => w with { Shuffle = on });
    }

    void Credit_Click(object sender, RoutedEventArgs e) { if (CreditLink.Tag is string url && url.StartsWith("https://")) Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }

    void Display_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (rendering || DisplayBox.SelectedItem is not Display display) return;
        model.SelectedDisplay = display.Id;
        Queue();
    }

    void Fit_Changed(object sender, SelectionChangedEventArgs e) { if (!rendering && FitBox.SelectedIndex >= 0) model.Edit(w => w with { Fit = Fits[FitBox.SelectedIndex].Mode }); }

    void Minutes_Changed(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (rendering) return;
        MinutesText.Text = $"{(int)Minutes.Value} min";
        minutesDelay.Stop();
        minutesDelay.Start();
    }

    void Color_Click(object sender, RoutedEventArgs e)
    {
        if (model.ActiveWallpaper is not { } wallpaper) return;
        using var dialog = new System.Windows.Forms.ColorDialog { Color = System.Drawing.ColorTranslator.FromHtml(wallpaper.Color), FullOpen = true };
        if (dialog.ShowDialog() == System.Windows.Forms.DialogResult.OK) model.Edit(w => w with { Color = $"#{dialog.Color.R:X2}{dialog.Color.G:X2}{dialog.Color.B:X2}" });
    }

    void More_Click(object sender, RoutedEventArgs e)
    {
        var items = new List<(string, Action)>();
        if (model.Displays.Count > 1) items.Add((L.T("Use on All Displays"), model.UseOnAllDisplays));
        items.Add((L.T(model.PausedByUser ? "Resume Wallpaper" : "Pause Wallpaper"), () => model.SetPaused(!model.PausedByUser)));
        items.Add((L.T("Remove Video Wallpaper"), model.RemoveWallpaper));
        Open(Menu([.. items]), MoreButton);
    }

    void Tile_Menu(object sender, ContextMenuEventArgs e)
    {
        e.Handled = true;
        var video = TileOf(sender).Video;
        var menu = Menu((L.T("Show Only This Video"), () => model.Assign(Source.Of([video.Id]))),
            (L.T(model.State.Favorites.Contains(video.Id) ? "Remove from Favorites" : "Add to Favorites"), () => model.ToggleFavorite(video)));
        if (!video.IsBuiltIn)
        {
            menu.Items.Add(new Separator());
            Add(menu.Items, L.T("Rename…"), () => { if (Ask(L.T("Rename Video"), video.Name) is { } name) model.RenameVideo(video.Id, name); });
            var others = model.UserCollections.Where(c => c.Videos.All(v => v.Id != video.Id)).ToList();
            if (others.Count > 0)
            {
                var move = new MenuItem { Header = L.T("Move to") };
                foreach (var target in others) Add(move.Items, target.Name, () => model.MoveVideo(video.Id, target.Id));
                menu.Items.Add(move);
            }
            menu.Items.Add(new Separator());
            Add(menu.Items, L.T("Delete…"), () => { if (Confirm(L.T("Delete \"{0}\"?", video.Name))) model.DeleteVideo(video.Id); });
        }
        Open(menu, (UIElement)sender, true);
    }

    static ContextMenu Menu(params (string Text, Action Run)[] items)
    {
        var menu = new ContextMenu();
        foreach (var (text, run) in items) Add(menu.Items, text, run);
        return menu;
    }

    static void Add(ItemCollection items, string text, Action run)
    {
        var item = new MenuItem { Header = new TextBlock { Text = text } };
        AutomationProperties.SetName(item, text);
        item.Click += (_, _) => run();
        items.Add(item);
    }

    static void Open(ContextMenu menu, UIElement target, bool atMouse = false)
    {
        menu.PlacementTarget = target;
        menu.Placement = atMouse ? System.Windows.Controls.Primitives.PlacementMode.MousePoint : System.Windows.Controls.Primitives.PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    void Add_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new Microsoft.Win32.OpenFileDialog { Multiselect = true, Filter = $"{L.T("{0} videos", "").Trim()}|{string.Join(";", AppModel.Extensions.Select(x => "*" + x))}" };
        if (dialog.ShowDialog(this) == true) Import(dialog.FileNames);
    }

    void Empty_Click(object sender, RoutedEventArgs e)
    {
        if (model.Find(selected) is { IsBuiltIn: false }) Add_Click(sender, e);
        else _ = model.LoadCatalog();
    }

    /// <summary>Into the collection on screen, or the first of the user's own.</summary>
    void Import(string[] files)
    {
        var target = model.UserCollections.FirstOrDefault(c => c.Id == selected) ?? model.UserCollections.First();
        selected = target.Id;
        Search.Clear();
        _ = model.Import(files, target.Id);
        Queue();
    }

    void New_Click(object sender, RoutedEventArgs e)
    {
        if (Ask(L.T("New Collection"), L.T("New Collection")) is not { } name) return;
        selected = model.CreateCollection(name);
        Search.Clear();
        Queue();
    }

    bool Confirm(string question) => MessageBox.Show(this, question + "\n\n" + L.T("The copy stored by VWallpaper goes to the Recycle Bin. Your original file is not affected."),
        "VWallpaper", MessageBoxButton.OKCancel, MessageBoxImage.None, MessageBoxResult.Cancel) == MessageBoxResult.OK;

    Window Dialog(string title, UIElement content) => new()
    {
        Title = title, Owner = this, Content = content, SizeToContent = SizeToContent.WidthAndHeight, ResizeMode = ResizeMode.NoResize,
        WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false,
    };

    string? Ask(string title, string value)
    {
        var box = new TextBox { Text = value, Width = 320 };
        AutomationProperties.SetName(box, title);
        var save = new Button { Content = L.T("Save"), IsDefault = true, MinWidth = 90 };
        var cancel = new Button { Content = L.T("Cancel"), IsCancel = true, MinWidth = 90, Margin = new Thickness(8, 0, 0, 0) };
        var dialog = Dialog(title, new StackPanel
        {
            Margin = new Thickness(20),
            Children = { box, new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 16, 0, 0), Children = { save, cancel } } },
        });
        save.Click += (_, _) => dialog.DialogResult = true;
        dialog.Loaded += (_, _) => { box.Focus(); box.SelectAll(); };
        return dialog.ShowDialog() == true && box.Text.Trim() is { Length: > 0 } text ? text : null;
    }

    void Settings_Click(object sender, RoutedEventArgs e)
    {
        var state = model.State;
        var unused = new TextBlock { VerticalAlignment = VerticalAlignment.Center };
        var remove = new Button { Content = L.T("Remove"), Margin = new Thickness(12, 0, 0, 0) };
        void Measure() { unused.Text = L.T("Downloads you are not using: {0} MB", model.UnusedBytes / 1_000_000); remove.IsEnabled = model.UnusedBytes > 0; }
        remove.Click += (_, _) => { model.RemoveUnusedDownloads(); Measure(); };
        Measure();
        Dialog(L.T("Settings"), new StackPanel
        {
            Margin = new Thickness(24), Width = 420,
            Children =
            {
                Check("Start with Windows", App.StartsWithWindows, on => App.StartsWithWindows = on),
                Check("Pause on battery", state.PauseOnBattery, on => { state.PauseOnBattery = on; model.Save(); }),
                Check("Pause in energy saver", state.PauseInSaver, on => { state.PauseInSaver = on; model.Save(); }),
                new TextBlock { Text = L.T("The wallpaper always pauses when windows cover the desktop or the display is off."), TextWrapping = TextWrapping.Wrap, Opacity = 0.7, Margin = new Thickness(0, 8, 0, 20) },
                new StackPanel { Orientation = Orientation.Horizontal, Children = { unused, remove } },
            },
        }).ShowDialog();

        static CheckBox Check(string text, bool value, Action<bool> set)
        {
            var box = new CheckBox { Content = L.T(text), IsChecked = value };
            box.Checked += (_, _) => set(true);
            box.Unchecked += (_, _) => set(false);
            return box;
        }
    }
}
