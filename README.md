# PhotoSifter

A tiny macOS + iOS app for decluttering an iCloud Photos library by hand: photos appear one at a time in fully random order, and you decide **delete**, **keep**, or **keep and file into an album**. Deleting from the library is what actually frees up iCloud storage (once Recently Deleted empties and iCloud syncs).

## Features

- **Random-order review** — your whole library shuffled; progress bar and running tallies
- **Delete** with a two-step confirm (first press arms it, second confirms within 3 seconds) so misclicks don't cost you photos
- **Keep** or **keep + album**, including creating new albums on the fly
- **Optional safety copies** — before deleting, stream the full-resolution original (even iCloud-only ones) into a `PhotoSifter-Safe` folder sorted by month
- **Video support** — videos stream from iCloud and play inline with native controls
- Photos and videos only; nothing is uploaded anywhere. All processing happens on-device against Apple's Photos framework

## How the iCloud space freeing works

1. Deleting in PhotoSifter removes the asset from your photo library
2. It lands in **Photos → Recently Deleted** (30-day retention) — empty it to free space sooner
3. iCloud Photos syncs the deletion; storage is reclaimed once Apple's servers process it (check Apple Account → iCloud → Storage after a few minutes)

## Requirements

- macOS 15+ / iOS 17+
- Xcode 16+ (built with Xcode 27)
- Full Photo library access (the app needs read-write, not just "add only")

## Build & run

Open `PhotoSifter.xcodeproj` in Xcode and pick a scheme:

| Scheme | Run on | Notes |
|---|---|---|
| `PhotoSifter` | My Mac | Grant photo access when prompted |
| `PhotoSifter-iOS` | iOS device / simulator | Set your Personal Team under Signing & Capabilities |

## Sideload the iOS app (free Apple ID)

Build an unsigned IPA and install it however you like (AltStore, SideStore, Sideloadly…):

```sh
./build-ipa.sh
```

This archives `PhotoSifter-iOS` for generic iOS devices with code signing disabled and drops `~/Desktop/PhotoSifter.ipa`, ready to AirDrop. The sideloading tool then signs it with your Apple ID.

Alternatively, install straight from Xcode over USB: select the `PhotoSifter-iOS` scheme, pick your device, press ⌘R. On first launch enable **Settings → Privacy & Security → Developer Mode** and trust the developer profile under **General → VPN & Device Management**.

### Free-team caveats

- Signing certificates from a free Apple ID expire after **7 days**; reinstall (Xcode) or refresh (AltStore/SideStore) when the app stops launching
- A paid Apple Developer account ($99/yr) extends this to a year and lifts sideload app limits — just swap the Team in Signing & Capabilities

## Keyboard shortcuts (macOS)

| Key | Action |
|---|---|
| `D` | Delete (press twice to confirm) |
| `Space` | Keep |
| `A` | Keep + album menu |
| `Esc` | End session |

## Project layout

```
PhotoSifter/
  PhotoSifterApp.swift    app entry, state routing (start / sifting / summary)
  SifterModel.swift       Photos framework logic: fetch, shuffle, delete, albums, streaming
  Views.swift             SwiftUI screens + platform-specific photo/video views
build-ipa.sh              unsigned archive + IPA export for sideloading
```

Both targets share the same sources; platform differences (image types, video player, safe-copy location) are handled with `#if os()` branches.

## Privacy

PhotoSifter talks only to Apple's Photos framework on your device. No analytics, no network calls of its own, no data leaves your devices except whatever iCloud Photos itself syncs.
