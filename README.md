# VWallpaper

<p align="center">
  <a href="https://cdn.jsdelivr.net/gh/cayetanogros/VWallpaper@main/docs/vwallpaper-en.mp4"><img src="docs/img/video-en.jpg" width="820" alt="Watch the VWallpaper video, 44 seconds"></a><br>
  <sub>The Mac version (44 s, with sound). <a href="https://github.com/cayetanogros/VWallpaper/releases/latest/download/VWallpaper.dmg">Download it</a>. <a href="https://cdn.jsdelivr.net/gh/cayetanogros/VWallpaper@main/docs/vwallpaper-es.mp4">Ver en español</a>.</sub>
</p>

<p align="center">
  <a href="https://cdn.jsdelivr.net/gh/cayetanogros/VWallpaper@main/docs/vwallpaper-windows-en.mp4"><img src="docs/img/video-windows-en.jpg" width="820" alt="Watch the VWallpaper for Windows video, 44 seconds"></a><br>
  <sub>The Windows version (44 s, with sound). <a href="https://github.com/cayetanogros/VWallpaper/releases/latest/download/VWallpaper-Setup.exe">Download it</a>. <a href="https://cdn.jsdelivr.net/gh/cayetanogros/VWallpaper@main/docs/vwallpaper-windows-es.mp4">Ver en español</a>.</sub>
</p>

Video wallpapers for macOS 26 Tahoe and for [Windows 10 and 11](#windows). Videos play muted and in a loop behind the desktop icons, with no playback controls: they look like a normal wallpaper that moves. On the Mac, the lock screen shows the same video.

The interface follows the system language (English or Spanish).

## Mac

**[Download VWallpaper.dmg](https://github.com/cayetanogros/VWallpaper/releases/latest/download/VWallpaper.dmg)**, open it and drag VWallpaper to Applications. It needs macOS 26 Tahoe or later.

The app is signed ad hoc, not notarized by Apple, so macOS blocks a downloaded copy the first time. Before opening it, paste this line in Terminal and press Return. It only affects VWallpaper:

```sh
xattr -dr com.apple.quarantine /Applications/VWallpaper.app
```

Without Terminal: try to open it, close the warning and choose Open Anyway in System Settings > Privacy & Security.

## Windows

**[Download VWallpaper-Setup.exe](https://github.com/cayetanogros/VWallpaper/releases/latest/download/VWallpaper-Setup.exe)** and open it. It needs 64-bit Windows 10 (version 1809 or later) or Windows 11, and no administrator permissions.

The installer is not signed, so Windows may show "Windows protected your PC": choose More info, then Run anyway.

It has only been tested automatically so far, not on a real PC. If something fails, open an [issue](https://github.com/cayetanogros/VWallpaper/issues) and attach `%LOCALAPPDATA%\VWallpaper\log.txt`.

**En español:**

- Al abrir el instalador, Windows puede mostrar "Windows protegió su PC", porque la app no está firmada. Pulsa **Más información** y luego **Ejecutar de todas formas**.
- Necesitas Windows 10 (versión 1809 o posterior) o Windows 11, de 64 bits.
- Aún no se ha probado en un PC real, solo con pruebas automáticas. Si algo falla, abre una [incidencia](https://github.com/cayetanogros/VWallpaper/issues) y adjunta el archivo `%LOCALAPPDATA%\VWallpaper\log.txt`.

It has the same catalog, collections, rotation, favorites and search as the Mac app, with a different wallpaper for each display and each virtual desktop. It pauses when windows cover the desktop, and optionally on battery. Next Wallpaper and Pause are in its icon next to the clock, which Windows may hide behind the arrow.

Unlike the Mac app, it doesn't change the lock screen, because Windows has no official way to show a video there, and thumbnails have no live preview.

The code is in [`windows/`](windows). To build it, run `.\windows\build.ps1` on Windows with the .NET 10 SDK, 7-Zip and Inno Setup 6. Videos play with [libmpv](https://mpv.io), under the LGPL; see [`windows/THIRD-PARTY.txt`](windows/THIRD-PARTY.txt).

Settings, downloads and imported videos are in `%LOCALAPPDATA%\VWallpaper`, and stay there if you uninstall the app.

The rest of this page is about the Mac app.

## Features

- Pick a different video for each display, or for each Space, the same way System Settings > Wallpaper works ("Show on all Spaces").
- Collections: the catalog's plus your own. Add your videos (MOV, MP4, M4V) by dragging them in or with Add Videos. They are copied into the app without sound, so you can move or delete the originals.
- Rotate a collection, or several videos you pick from any of them: change video every 1 to 90 minutes, in alphabetical order or shuffled, with a soft 2-second cross-fade.
- Click a thumbnail to select or deselect it. Hover over it for a live preview. Favorites and search work across every collection.
- Next Wallpaper and Pause in the menu bar, the Dock menu and the Wallpaper menu (Option-Command-N and Option-Command-P).
- Optional pause on battery or in Low Power Mode, in Settings.
- Remove Video Wallpaper gives macOS back the wallpaper you had.
- Fill Screen, Fit to Screen, Stretch to Fill Screen or Center, with a fill color.
- The video freezes on its current frame while the desktop is hidden (full-screen apps, windows covering it, display asleep), so it costs no CPU when nobody can see it.
- Starts at login, in the background.

## Requirements

- macOS 26 Tahoe or later.
- To build: the Xcode Command Line Tools (`xcode-select --install`). Xcode itself is not needed.

## Build and install

```sh
./build.sh            # builds build/VWallpaper.app
./build.sh --install  # also copies it to /Applications and opens it
```

`scripts/make-dmg.sh` builds the installer of the releases, for Apple silicon and Intel.

## Video catalog

The app doesn't bundle any videos. It downloads them from a public catalog, set in `VWCatalogURL` in `Info.plist`:

| Collection | Videos | Download | Author |
| --- | --- | --- | --- |
| Espacio / Space | 6 | automatic, at first launch (1 to 5) | VWallpaper |
| Paisaje / Landscape | 6 | automatic (1 to 4) | VWallpaper |
| Neón / Neon | 5 | automatic (1 to 3) | VWallpaper |
| Macro | 3 | automatic (1 and 2) | VWallpaper |

The other videos are larger or optional: they play from the network as soon as you choose them, while a copy downloads for the next loops, offline use and the lock screen.

Downloads are checked against a SHA-256 checksum and kept in `~/Library/Application Support/VWallpaper/Catalog/`, so they keep working offline.

### Publishing the catalog

1. Put the videos in `Catalog/<folder>/` and list the collections in `Catalog/collections.json`. Each collection takes the files of its `folder` that start with its `prefix`, in alphabetical order. To add a video that is already published, list it in the collection's `videos` with its full URL, size and checksum; `"autoDownload": false` keeps it from downloading at launch.
2. Run `swift scripts/make-catalog.swift`. It writes `Catalog/catalog.json` with sizes and checksums, and the thumbnails.
3. Create a Cloudflare R2 bucket and turn on its public access (the r2.dev URL or a custom domain).
4. Run `npx wrangler login`, then `scripts/upload-catalog.sh <bucket>`.
5. Put `https://<public-url>/catalog.json` in `VWCatalogURL` and rebuild.

To test another catalog without rebuilding: `defaults write com.vwallpaper.VWallpaper catalogURL <url>`.

The videos and `catalog.json` are in `.gitignore`: they live in R2, not in the repository.

## How the lock screen works

macOS has no public API for video on the lock screen. VWallpaper registers the video on screen as a custom "aerial" wallpaper (the type Apple uses for its animated wallpapers) and selects it in the system wallpaper settings. Everything is in your user Library, so no administrator password is needed:

- `~/Library/Application Support/com.apple.wallpaper/aerials/videos/` and `thumbnails/`: a copy of the current video of each display.
- `~/Library/Application Support/com.apple.wallpaper/aerials/manifest/entries.json`: the aerial catalog, with a "VWallpaper" category added.
- `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`: the system wallpaper selection.

After each change, VWallpaper restarts `WallpaperAgent` so the system picks it up. This relies on undocumented internals and may stop working after a macOS update. It also replaces the wallpaper you had selected in System Settings.

Before the first change, the original files are copied to `~/Library/Application Support/VWallpaper/Backup/`. To go back to your previous wallpaper, choose Remove Video Wallpaper in the menu next to the wallpaper's name, or pick another one in System Settings > Wallpaper.

If you already deleted the app, run:

```sh
cp ~/Library/Application\ Support/VWallpaper/Backup/Index.plist ~/Library/Application\ Support/com.apple.wallpaper/Store/Index.plist
killall WallpaperAgent
```

## Private APIs

To find out which Space is active on each display, the app calls the private SkyLight functions `CGSMainConnectionID` and `CGSCopyManagedDisplaySpaces`. If they are missing, it treats every display as having a single Space.

## Data

- `~/Library/Application Support/VWallpaper/state.json`: collections and settings.
- `~/Library/Application Support/VWallpaper/Catalog/`: downloaded catalog videos.
- `~/Library/Application Support/VWallpaper/Videos/`: your imported videos.
- `~/Library/Application Support/VWallpaper/Thumbnails/`: thumbnail cache.

## License

MIT
