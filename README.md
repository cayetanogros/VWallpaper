# VWallpaper

Video wallpapers for macOS 26 Tahoe. Videos play muted and in a loop behind the desktop icons, with no playback controls: they look like a normal wallpaper that moves. The lock screen shows the same video.

The interface follows the system language (English or Spanish).

## Features

- Pick a different video for each display, or for each Space, the same way System Settings > Wallpaper works ("Show on all Spaces").
- Collections: the catalog's plus your own. Add your videos (MOV, MP4, M4V) by dragging them in or with Add Videos. They are copied into the app without sound, so you can move or delete the originals.
- Rotate a collection: change video every 1 to 90 minutes, in alphabetical order or shuffled, with a soft 2-second cross-fade.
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

The app is signed ad hoc, not notarized. If you download a build instead of compiling it, macOS will block the first launch: right-click the app, choose Open, then confirm.

## Video catalog

The app doesn't bundle any videos. It downloads them from a public catalog, set in `VWCatalogURL` in `Info.plist`:

| Collection | Videos | Download | Author |
| --- | --- | --- | --- |
| Espacio / Space | 5 | automatic, at first launch | VWallpaper |
| Paisaje / Landscape | 4 | automatic | VWallpaper |
| Neón / Neon | 3 | automatic | VWallpaper |
| Macro | 2 | automatic | VWallpaper |
| Cine / Cinema | 11 | optional: when chosen, or with Download All | [@doganuraldesign](https://www.instagram.com/doganuraldesign/), published with permission |

Downloads are checked against a SHA-256 checksum and kept in `~/Library/Application Support/VWallpaper/Catalog/`, so they keep working offline.

### Publishing the catalog

1. Put the videos in `Catalog/<folder>/` and list the collections in `Catalog/collections.json`. Each collection takes the files of its `folder` that start with its `prefix`, in alphabetical order.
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

Before the first change, the original files are copied to `~/Library/Application Support/VWallpaper/Backup/`. To go back to your previous wallpaper, quit VWallpaper and run:

```sh
cp ~/Library/Application\ Support/VWallpaper/Backup/Index.plist ~/Library/Application\ Support/com.apple.wallpaper/Store/Index.plist
killall WallpaperAgent
```

Or just choose another wallpaper in System Settings > Wallpaper.

## Private APIs

To find out which Space is active on each display, the app calls the private SkyLight functions `CGSMainConnectionID` and `CGSCopyManagedDisplaySpaces`. If they are missing, it treats every display as having a single Space.

## Data

- `~/Library/Application Support/VWallpaper/state.json`: collections and settings.
- `~/Library/Application Support/VWallpaper/Catalog/`: downloaded catalog videos.
- `~/Library/Application Support/VWallpaper/Videos/`: your imported videos.
- `~/Library/Application Support/VWallpaper/Thumbnails/`: thumbnail cache.

## License

MIT
