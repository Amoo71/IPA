<p align="center"><img src="docs/banner.svg" alt="SpotiWebLite" width="100%"></p>

<p align="center">
  <img alt="iOS 17+" src="https://img.shields.io/badge/iOS-17%2B-111820?style=flat-square&logo=apple&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-native-66DD9D?style=flat-square&logo=swift&logoColor=white">
  <img alt="Dependencies: none" src="https://img.shields.io/badge/dependencies-none-89C2CF?style=flat-square">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-8E7BFF?style=flat-square">
</p>

**SpotiWebLite** is a tiny, open-source iOS client **based on Spotify Web**. It runs the official web player (`open.spotify.com`) and puts a fast, native, fully customizable interface on top. The whole app is about 1 MB.

> Unofficial project. Not affiliated with, endorsed or sponsored by Spotify. It does not block ads, bypass DRM or unlock paid features: your account and plan work exactly as they do in the browser.

## Features

| | |
|---|---|
| 🫧 **Liquid Glass** | Real Liquid Glass on iOS 26 and later, a matching material on iOS 17–18. Style, tint, edge light and morphing are adjustable. |
| 🎛 **Own player** | Swipe the cover to skip, tap the artist to open their page, sleep timer, AirPlay, Lock Screen controls and background playback. |
| ➕ **Quick add** | Tap the heart to save a song, hold it to drop the song straight into a playlist. |
| 📚 **Native library** | Playlists, songs, albums and artists in a smooth native list. Cached on the device, only changes are loaded. |
| 🌌 **Animated wallpapers** | 115 hand-picked animated `.tendies` wallpapers, more community sources, or import your own. |
| 🧩 **Add-ons** | User styles, userscripts and the content scripts of Chrome extensions. |
| 🎨 **Make it yours** | Floating bar, docked bar, side rail or gestures only. OLED, glass or original look, accent colors, lists, dividers, mini player. |
| 🎧 **Your own files** | Import MP3, M4A, FLAC and more, with playlists. They play offline. |

Interface in English and German.

## Install

SpotiWebLite is an unsigned IPA, so you sideload it. No jailbreak needed.

1. Get the latest `.ipa` from the **Releases** page.
2. Open it in **LiveContainer**, **SideStore**, **AltStore**, **Feather** or a similar app.
3. Launch it and log in with your Spotify account.

Release builds can check for new versions and install them from inside the app. You can turn this off under *Customize → Updates*.

## Connect your library

The native library uses Spotify's official Web API with your own free developer app. You do this once:

1. Open the [Spotify developer dashboard](https://developer.spotify.com/dashboard) and create an app with **Web API** enabled.
2. Add this redirect URI: `spotiweblite://callback`
3. Add your own account under **User Management**.
4. Copy the **Client ID** into SpotiWebLite and tap **Connect**.

You can skip this. The web player works without it.

## Build it yourself

You need a Mac with Xcode 26 and [XcodeGen](https://formulae.brew.sh/formula/xcodegen).

```bash
brew install xcodegen
xcodegen generate
open SpotiWebLite.xcodeproj
```

Pick your own signing team and run. To get an unsigned IPA without a Mac, run the included **Build IPA** workflow from the *Actions* tab and download the artifact.

Your own builds have no update check. To add one, set `SWL_FEED` in `project.yml` to the base64-encoded URL of a JSON release list.

<details>
<summary><b>Project layout</b></summary>

```
SpotiWebLite/
├─ App/        entry point
├─ Core/       web player bridge, library, local files, wallpapers, updates
├─ Views/      SwiftUI interface
└─ Catalogs/   built-in wallpaper picks
project.yml    XcodeGen project
```

</details>

## Privacy

- No analytics, no tracking, no server of its own.
- Your password goes only to Spotify's login page and is never stored.
- Your session, client ID and settings stay on your device.
- Wallpapers and add-ons are downloaded only from the sources you pick in the app.
- Release builds ask in the background whether a new version exists. You can turn this off.

## Credits

Wallpapers belong to their creators and are loaded from community collections: Nugget / Cowabunga, CAPlayground, Placard, Camlo, Squair, Denrindz and others. They are linked, not included.

Spotify is a trademark of Spotify AB.

## License

[MIT](LICENSE): free to use, change and share.
