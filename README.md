# LiteSpot

Schlanker, moderner SwiftUI-Client für deinen Spotify-Account (offizielle Web API, Login per PKCE).
Die Musik spielt über Spotify Connect: die Spotify-App, ein PC oder ein Lautsprecher ist das Abspielgerät, LiteSpot ist Oberfläche und Fernbedienung.

## Einrichtung
1. https://developer.spotify.com/dashboard → Create app → Web API anhaken
2. Redirect URI: `litespot://callback`
3. Client ID in der App eintragen und anmelden (Premium nötig)

## Build
Jeder Push auf den Branch `litespot` baut per GitHub Actions eine unsignierte IPA und hängt sie an das Release `litespot-latest`.
Download: https://github.com/Amoo71/IPA/releases/download/litespot-latest/LiteSpot.ipa
