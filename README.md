# BrowserA

A fast, private and fully customizable browser for iPhone and iPad. WebKit inside, everything around it is its own.

## Features

- **Looks** – animated backgrounds, wallpaper sources, accent colours, Liquid Glass, floating or docked address bar with your own buttons, start page you put together yourself
- **Dark mode for every site** – Dark Reader's engine with its per-site corrections, plus a setting per site
- **Desktop modes** – Mac, Windows, Linux, iPad, Android, ultra wide or your own, general or per site
- **Video** – finds the video in a page, glass player with gestures, floating mini player, picture in picture, AirPlay
- **Games** – detects WebGL, WebGPU and three.js; true full screen up to every edge, detail limit, frame counter, on-screen gamepad
- **Downloads** – several connections per file, resumable, sorted into folders; torrents and magnet links with libtorrent; file manager and ZIP
- **Passwords & passkeys** – saved and filled in automatically; AES-256-GCM, key locked to the Secure Enclave with P-256 and, on iOS 26, ML-KEM-768; encrypted backups, CSV import, one-time codes
- **Add-ons** – browser extensions (iOS 18.4+), userscripts, user styles
- **Cleaner & Nuke** – frees storage; one tap wipes all browsing data and keeps your passwords and bookmarks

## Build

macOS with Xcode 26:

```bash
brew install xcodegen ninja
scripts/build-torrent.sh     # libtorrent, once
xcodegen generate
open BrowserA.xcodeproj
```

Runs on iOS 17 and later. Liquid Glass and post-quantum key protection need iOS 26.

## Good to know

- Passkeys live in BrowserA's own vault, not in iCloud Keychain.
- Torrent trackers are reached over HTTP and UDP; HTTPS trackers are not supported.
- iOS decides how long apps may run in the background.

## Licenses

BrowserA is MIT licensed, see [LICENSE](LICENSE). It uses [libtorrent](https://libtorrent.org) (BSD), [Boost](https://boost.org) (BSL) and [Dark Reader](https://darkreader.org) (MIT).
