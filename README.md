# Ledgepad

[![Release](https://img.shields.io/github/v/release/plmstd/ledgepad)](https://github.com/plmstd/ledgepad/releases/latest)
![Platforms](https://img.shields.io/badge/platform-macOS%2015%2B%20%7C%20iOS%2018%2B-blue)
[![License](https://img.shields.io/github/license/plmstd/ledgepad)](LICENSE)
[![Downloads](https://img.shields.io/github/downloads/plmstd/ledgepad/total)](https://github.com/plmstd/ledgepad/releases)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img alt="Ledgepad on a Mac and an iPhone: tabs with commands, snippets and messages, and a copy button next to a line" src="docs/hero-light.png">
</picture>

A minimal scratchpad for Mac, iPhone and iPad for text you need to keep around briefly and copy again: commands, snippets, texts, messages, API keys. Everything is built around **put it down → copy it**: every line has its own copy button.

<p align="center">
  <a href="https://github.com/plmstd/ledgepad/releases/latest/download/Ledgepad.zip">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/download-dark.png">
      <img alt="Download for Mac: free, macOS 15 or later" src="docs/download-light.png" width="288">
    </picture>
  </a>
</p>

One SwiftUI multiplatform target; tabs sync end-to-end encrypted through iCloud. There is also a **Files** section for photos, videos and files you want on all your devices for a while.

Made by [palmstudio](https://palmstudio.io). Free and open source under the [GPL-3.0](LICENSE).

## Download

- **Mac** (macOS 15 or later): [Ledgepad.zip](https://github.com/plmstd/ledgepad/releases/latest/download/Ledgepad.zip) from the [latest release](https://github.com/plmstd/ledgepad/releases/latest). Unzip it and move Ledgepad to Applications. It is signed and notarized and updates itself.
- **iPhone and iPad** (iOS 18 or later): not in the App Store yet. You can build it yourself, see [Build with your own Apple developer account](#build-with-your-own-apple-developer-account).

## Features (Mac)

- Lives in the menu bar; gets a Dock icon and app menu only while the window is visible
- Global hotkey (default **⌃⌥Space**) shows/hides the window, always on the screen the mouse pointer is on. **Esc** hides it again and returns to the previous app
- **Keep on Top:** the pin button (top right, ⌘⇧P) keeps the window above all other apps and on every Space
- Multiple tabs in one window, with a slim custom tab bar in the title bar
- Plaintext editor (default Menlo 15 pt, soft wrap; font and size in Settings › Style, ⌘+ / ⌘− / ⌘0 to zoom) with **every automatic substitution turned off** (smart quotes and dashes, autocorrect, spell check, text replacement, link and data detection, inline predictions)
- **Line numbers** in the gutter (one number per logical line, the current line is highlighted)
- **Per-line copy:** hover a line number and it turns into a copy button, with a ghost highlight up to the end of the line's text that shows what gets copied; click it, or press ⌘C with nothing selected (keyboard-first: with a selection, ⌘C copies the selection as usual) or ⌘⇧C. The line number turns into a checkmark and the copied text flashes briefly. The logical line is copied without its trailing newline and, by default, without spaces and tabs at its start and end (Settings › Copying lines)
- **Look (Settings › Style): Minimal or Editor.** Minimal (default for new installs) has no line numbers (point at the left margin and the copy button appears next to the line), no dividers, the status bar only at the bottom edge, the tab bar buttons only on hover, and the text in a centered column of at most 52 × the font size. Editor shows line numbers, status bar and buttons all the time. Fonts: System (SF Pro), New York or any monospaced font (new installs start with SF Pro)
- **Skins (Settings › Style):** System (follows light/dark mode), Light, Paper, Dark, Slate (blue-grey) and Midnight. Background, text, line numbers, selection and cursor can be changed individually; that becomes the "Custom" skin. Dark skins make the whole window dark (tab bar, status bar, find bar)
- **Status bar:** cursor position (for a selection: from its first to its last character) plus line, word and character count (of the selection, if there is one)
- Autosave with a 400 ms debounce, plus an immediate save when the window closes or the app quits. No files and no save dialogs
- History of closed tabs for 7 days; ⌘⇧T reopens them one by one
- Tabs sync through the private iCloud database; tab contents are end-to-end encrypted
- **Files:** the Notes | Files switch at the bottom right (⌥⌘1 / ⌥⌘2) shows Files instead of the notes: a grid of photos, videos and files, newest first, synced with iPhone and iPad (see below)
- **Sync:** a save to iCloud only goes through if no other device saved the tab in between. Otherwise the other version is merged in line by line and saved again, so every device ends up with the same text. While Ledgepad is open on two devices, changes from the other one show up within about 2 seconds, without moving the cursor. Otherwise it checks iCloud every 30 seconds, and only every 5 minutes while Ledgepad runs on no other device If both devices change the same line at the same time, both versions stay, one below the other
- **Devices (Settings › Devices):** every device that opens Ledgepad lists itself in iCloud: name, Mac, iPhone or iPad, system version and when it was last used. The name of this device can be changed (on iPhone and iPad, iOS only tells apps "iPhone" or "iPad"). Old devices can be removed; one still in use comes back the next time Ledgepad opens on it. While no other device has used Ledgepad for 30 days, notes still go to iCloud (a backup, and everything is there when a second device starts), but files stay on this device and are uploaded as soon as another device shows up
- If iCloud isn't available, the app runs locally without complaining

## Features (iPhone / iPad)

Same look, skins and tabs as on the Mac, built around copying with one finger:

- **Look: Minimal or Editor**, as on the Mac. Minimal (default for new installs) has no line numbers: the left margin next to the text is where you tap (or touch, hold and drag) to copy. A narrow margin (text about 23 pt from the edge), no dividers, the status bar only while text is selected, and on iPad a centered text column

- **Tap a line number** → the line is copied (checkmark in place of the number, a short mark over the copied text, haptic feedback and a "Line 4 copied" note)
- **Touch and hold a line number, then drag** over the numbers → several lines are marked with a live preview of exactly what gets copied; lifting the finger copies them. Dragging near the top or bottom edge scrolls
- With "Trim spaces at the start and end" (default), a block is copied the way you'd paste it into a terminal: blank lines at its edges and the indentation all lines share are dropped, relative indentation stays, trailing spaces are removed
- Selected text: **Copy Lines** in the edit menu copies the whole lines the selection touches; the bar above the keyboard (one capsule, like in Notes) has the same button plus undo, redo, a cursor controller (touch and drag: a floating cursor glides freely over the text like on a trackpad, further when you drag faster, and drops into the text where you let go), paste, select all, delete line (the whole lines of the cursor or selection; undo brings them back) and hide keyboard (fixed at the right; the other buttons scroll sideways if they don't fit)
- Tab bar with new tab, sync now (saves, sends and fetches right away; the arrows turn while it runs) and settings; long-press a tab to close or move it. The history (search, tap to restore) is the first row in Settings
- Status bar as on the Mac; pinch to change the font size
- No automatic substitutions (also the keyboard's double-space period is turned back into two spaces)
- iPad with keyboard: ⌘T, ⌘W, ⌘⇧T, ⌘R (sync now), ⌘Y (history), ⌘⇧[ / ⌘⇧] (tabs), ⌘+ / ⌘− / ⌘0, ⌘⇧C (copy lines)

Settings are per device (skins, font, trimming); tab contents sync.

### Files (iPhone / iPad)

- A Liquid Glass switch at the bottom moves between **Notes** and **Files**
- **+** adds photos and videos (originals, e.g. HEIC), files from the Files app, or whatever is on the clipboard
- The list shows the newest first, with a thumbnail, name, size and age, and the state of each file: waiting to upload, uploading with percent, in iCloud (tap to download), downloading with percent, or an error (tap to try again). Pull down to sync now
- Tap opens a preview with sharing; swipe right saves a photo or video to Photos; swipe left deletes it on all devices; touch and hold for share, save, download and delete
- Files are never deleted automatically. Files up to 50 MB download to every device by themselves, larger ones on a tap
- **Share › Ledgepad** from Photos or any other app (photos, videos, files, up to 50 at once) adds them to Files and uploads them right away, without opening Ledgepad; the sheet closes by itself when done. Closed early or offline, Ledgepad uploads the rest the next time it opens. The share extension puts the files into an inbox in the app group (`group.io.palmstudio.ledgepad`, `SharedInbox`), and the app takes them over when it becomes active (`FileStore.adoptFiles(fromInbox:)`), without uploading them again

### Files (Mac)

<img alt="The Files section on the Mac: an icon, a PDF invoice and two pictures" src="docs/files.png">

- **Notes | Files** switch floating at the bottom right in Liquid Glass (View › Notes ⌥⌘1, View › Files ⌥⌘2). The editor stays as it was while Files is shown
- The sync button in the tab bar (arrows, they turn while it runs; ⌘R) saves, sends and fetches right away, for notes and files
- **Works like a clipboard:** files dragged in from the Finder are moved (gone from where they were; if Ledgepad may not move one, it is copied and the original goes to the Trash, otherwise a note says it stayed), and a file dragged out to the Finder or another app is moved out (gone here and on the other devices). Hold ⌥ while dropping to copy instead, in both directions. Items from Photos, a browser and the like are always copied
- ⌘V pastes copied files (or an image, text …) as copies, ⌥⌘V (Edit › Move Item Here) moves the copied files in, **+** / File › Add Files… (⌘O) copies chosen files. Items keep their own names; without one, e.g. "Image 2026-12-16 09.47.10.png"
- Dragging a selected file drags the whole selection; files keep their exact names (AppKit file promises, not SwiftUI's `onDrag`, which changes "photo.jpg" into "photo.jpeg")
- ⌘C or Copy puts a file on the clipboard (it stays here); Export… saves copies (several at once into a folder)
- Click selects (⌘-click and ⇧-click for more), arrow keys move, double-click opens a file in its app like the Finder, Space opens Quick Look (arrow keys go through the files there), Delete removes the selection on all devices. Right click: Quick Look, Open, Copy, Export…, Share…, Download, Try Again, Delete
- Each file shows its state: an iCloud badge when it is waiting to upload or only in iCloud (double-click to download), a progress bar with percent while it uploads or downloads, a warning badge for errors (double-click to try again)

## Keyboard shortcuts (Mac)

| Shortcut | Action |
|---|---|
| ⌃⌥Space (configurable) | Show / hide window |
| ⌘T | New tab |
| ⌘W | Close tab (no confirmation; empty tabs are deleted) |
| ⌘⇧T | Reopen last closed tab (repeat to go further back) |
| ⌘1 … ⌘8 | Go to tab 1…8 |
| ⌘9 | Go to last tab |
| ⌃Tab / ⌃⇧Tab | Next / previous tab |
| ⌘R | Sync now: save, send and fetch right away (View menu; also on iPad with a keyboard) |
| ⌘Y | History of closed tabs (type to filter, ↑/↓, Return to restore, Esc to close) |
| ⌘C (nothing selected), ⌘⇧C | Copy the line the cursor is on |
| Esc | Close the find bar, otherwise hide the window |
| ⌘+ (or ⌘=) / ⌘− / ⌘0 | Larger / smaller / default font size |
| ⌘⇧P | Keep window on top (pin) |
| ⌥⌘1 / ⌥⌘2 | Notes / Files |
| ⌘O | Add files (opens Files) |
| ⌘V / ⌥⌘V | In Files: paste copied files as copies / move them in |
| ⌘F / ⌘G / ⌘⇧G / ⌘E | Find bar / next / previous / use selection |
| ⌘Z / ⌘⇧Z | Undo / redo (separate history per tab) |
| ⌘, | Settings |

The red close button only hides the window. Tabs stay as they are.

## Project structure

```
project.yml                 XcodeGen spec (targets, versions, CloudKit container and app group)
Config/
  Signing.xcconfig          Bundle ID and team of the official builds; Local.xcconfig (not checked in) overrides them
  Info.plist                Extra keys (CloudKit container ID, iOS background mode)
  Ledgepad-macOS-Debug.entitlements    CloudKit Development, sandbox, push
  Ledgepad-macOS-Release.entitlements  CloudKit Production (Developer ID)
  Ledgepad-iOS-*.entitlements          CloudKit Production, also for builds run from Xcode (same data as the Mac app)
Shared/                     Platform-independent: model, persistence, sync, logic
  Model/ScratchTab.swift
  Model/StashedFile.swift                A file in Files (name, type, size, iCloud state)
  Persistence/Persistence.swift          ModelContainer (local store) + fallback to memory
  Persistence/TabSync.swift              iCloud sync: conditional saves, merging on conflict, polling
  Persistence/FileTransfers.swift        Uploads and downloads of Files, one at a time, with progress
  Persistence/SyncLog.swift              Sync log (Library/Caches/Sync.log)
  Persistence/CloudStatusMonitor.swift   iCloud account status for Settings
  Logic/DeviceRegistry.swift             This device and the others (Settings › Devices); no other device: files stay here
  Logic/TabStore.swift                   Tabs, closing/restoring, history, autosave, 7-day cleanup
  Logic/FileStore.swift                  Files on this device (index, folders, thumbnails) and their transfer state
  Logic/Thumbnail.swift                  JPEG thumbnails via QuickLook
  Logic/FileImport.swift                 Drops and clipboard items → files to add
  Logic/TabTitle.swift                   Title and preview derivation
  Logic/LogicalLine.swift                Logical line ranges (UTF-16, matches TextKit)
  Logic/LineCopy.swift                   What gets copied for one or more lines (trim / dedent)
  Logic/TextMerge.swift                  Minimal text edits, cursor shifting, line-by-line three-way merge
  Logic/EditorTheme.swift                Skins (presets, custom colors)
  Settings/AppSettings.swift             Per-device preferences (font, skin, trimming)
  Editor/EditorColors.swift              Skin → NSColor / UIColor
  Views/                                 Skin picker, status bar, device list (used by both apps)
macOS/
  App/        App entry and menu commands, AppDelegate, window, status item, login item
  Editor/     NSTextView (TextKit 1), copy gutter (NSRulerView), SwiftUI bridge
  Views/      Main view, tab bar with Notes | Files switch, files grid, history, settings
iOS/
  App/        App entry, keyboard commands (iPad)
  Editor/     UITextView (TextKit 1), line-number gutter with tap / hold-and-drag copy, copy highlight
  Views/      Notes/Files switch, main view, tab bar, history, settings, Files list
ShareExtension/  iPhone share extension (Share › Ledgepad): adds to Files and uploads
Resources/    AppIcon.icon (Icon Composer, one icon for macOS and iOS), asset catalog, Localizable.xcstrings (en + de), PrivacyInfo.xcprivacy (privacy manifest: no tracking, no data collected, UserDefaults reason CA92.1)
Tests/        Unit tests (Swift Testing) for the shared logic
docs/         README images
Scripts/      release.sh (notarized Developer ID build + Sparkle update), publish.sh (GitHub release in plmstd/ledgepad)
```

## App icon

The icon lives in `Resources/AppIcon.icon` and is edited with Icon Composer (open the file, change it, save). It is shared by macOS, iPhone and iPad (`supported-platforms: squares: shared`); `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` points at it. Xcode renders the light, dark and tinted variants and, for older systems, `AppIcon.icns` (macOS) and PNG icons (iOS) at build time.

## Build

Requirements: Xcode 16 or later (tested with Xcode 27), XcodeGen (`brew install xcodegen`).

```bash
xcodegen generate
open Ledgepad.xcodeproj
```

Command line, without signing (CloudKit is disabled automatically and the app runs locally; on iOS via the `LedgepadCodeSigningAllowed` Info.plist key):

```bash
xcodebuild -project Ledgepad.xcodeproj -scheme Ledgepad -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Ledgepad.xcodeproj -scheme Ledgepad -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Ledgepad.xcodeproj -scheme Ledgepad -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
```

Debugging tip: the launch argument `-LedgepadInMemoryStore YES` starts the app with an in-memory store. In Debug builds, `-LedgepadSeedDemo YES` additionally fills it with sample text, `-LedgepadSeedDemoTabs N` adds tabs, `-LedgepadDebugGutterHover N` shows the copy button on line N, `-LedgepadShowWindow YES` shows the Mac window right away, `-LedgepadSeedDemoFiles YES` adds sample pictures to Files, `-LedgepadShowFiles YES` starts the Mac app in Files, `-LedgepadOpenSettings YES` opens Settings (`-LedgepadSettingsTab style` on the Style tab) and `-LedgepadDebugSelection "location,length"` selects text (handy for screenshots). iOS: `-LedgepadDebugMarkLines "2,4"` shows the drag state for lines 2–4, `-LedgepadSlowFeedback YES` keeps copy confirmations on screen longer. Both: `-LedgepadDebugRemoteEdits YES` simulates an iCloud import every 3 seconds (a line is added at the top of the selected tab), to check live updates without a second device. Launch arguments for the simulator: `xcrun simctl launch booted io.palmstudio.ledgepad -LedgepadInMemoryStore YES -LedgepadSeedDemo YES`. For the README images: `-LedgepadSeedShowcase YES` fills the tabs shown there and `-LedgepadSeedFilesFrom <folder>` adds copies of a folder's files to Files.

iPhone/iPad over the network (paired device, see `xcrun devicectl list devices`): `Scripts/install-ios.sh <device id>` builds an ad-hoc signed Release build and installs it. Builds run from Xcode get the *development* push environment, so CloudKit's pushes from the Production database don't reach them; the ad-hoc build behaves like the App Store version.

Run `xcodegen generate` again after adding or removing files. The `.xcodeproj` is generated, so don't edit it by hand.

### Build with your own Apple developer account

The official builds are signed by palmstudio's team, and Apple lets only that team use the bundle ID `io.palmstudio.ledgepad`, its iCloud container and its app group. To run Ledgepad with iCloud sync on your own devices, use your own:

1. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and enter your team ID and a bundle ID of your own. The file is not checked in and overrides `Config/Signing.xcconfig`.
2. `xcodegen generate`, open `Ledgepad.xcodeproj` and run the `Ledgepad` scheme on your Mac or iPhone. With automatic signing, Xcode registers the bundle IDs, the iCloud container `iCloud.<your bundle id>` and the app group `group.<your bundle id>` for your team.
3. Create the CloudKit schema in your container once (see *CloudKit notes* below). Debug builds on the Mac use the Development environment, iPhone builds use Production, so deploy the schema to Production too if you use both.

Your copy syncs only with other copies signed by your team, never with the official app. Debug builds don't look for updates. A Release build of your own would look for official updates (`SUFeedURL` and `SUPublicEDKey` in `Config/Info.plist`), so change or remove those two keys if you distribute it.

Without a developer account, the unsigned command-line builds above work too: Ledgepad then keeps everything on the device.

### Release (Developer ID, notarized)

For palmstudio's official releases.

One-time setup per Mac: store a notarization profile in the keychain (Apple ID plus an app-specific password from account.apple.com):

```bash
xcrun notarytool store-credentials "ledgepad-notary" --team-id 2244MP44PP
```

Then build, sign, notarize and staple in one go (release notes in Markdown are optional; Sparkle shows them in its update window):

```bash
Scripts/release.sh release-notes.md
```

The result is `build/release/Ledgepad.app` plus `build/release/Ledgepad.zip`, and the update in `build/release/update/` (`Ledgepad.zip`, signed `appcast.xml`). Before a new release, raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`: Sparkle compares the build number.

Publish it (creates the GitHub release `v<version>` in the public repo `plmstd/ledgepad` with the ZIP and the appcast):

```bash
Scripts/publish.sh
```

### Updates (Sparkle)

The Mac app updates itself with [Sparkle](https://sparkle-project.org). Releases are GitHub releases of this repo, [plmstd/ledgepad](https://github.com/plmstd/ledgepad), and `SUFeedURL` points at `https://github.com/plmstd/ledgepad/releases/latest/download/appcast.xml`, which always is the newest release's appcast. The download link for new users is `https://github.com/plmstd/ledgepad/releases/latest/download/Ledgepad.zip`.

- Ledgepad checks once a day, downloads a new version in the background and installs it as soon as no window is open: the app relaunches into the menu bar. With a window open it waits (checked every minute), at the latest until the app quits. Settings › General can turn automatic installing off; the menu bar menu and the app menu have "Check for Updates…".
- The app is sandboxed, so Sparkle installs through its installer XPC service (`SUEnableInstallerLauncherService` plus the `-spks`/`-spki` mach-lookup exceptions in the macOS entitlements).
- Updates are signed with the EdDSA key "ledgepad" in the login keychain (public key: `SUPublicEDKey` in `Config/Info.plist`). **Back it up**: without it, installed copies can't be updated anymore. Export with `build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account ledgepad -x ledgepad-sparkle-key.txt`, store the file in a password manager and delete it.
- Debug builds don't check for updates. For testing: `-LedgepadEnableUpdater YES`, optionally `-LedgepadFeedURL <url>` and `-LedgepadCheckUpdatesNow YES` (silent check right away).

## CloudKit notes

- Container: `iCloud.<bundle-id>` (setting `CLOUDKIT_CONTAINER_ID` in `project.yml`). The same value goes into the entitlements and into `Info.plist`, where the app reads it at runtime.
- **Debug** builds use the CloudKit **Development** environment. **Release** builds (Developer ID) use **Production** via `com.apple.developer.icloud-container-environment`.
- **Sync (`TabSync`, since 1.5.21):** the local SwiftData store is not mirrored by SwiftData any more. Each tab is one `Tab` record in the zone `Tabs` of the private database: `content` (encrypted), `createdAt`, `sortIndex`, `closedAt`. Every tab keeps the last version it got from iCloud or saved there (`ScratchTab.cloud`: values plus the record's system fields).
  - **Saving** uses `.ifServerRecordUnchanged`: it goes through only if iCloud still has the version the tab builds on. If another device saved in between, iCloud refuses and returns its record; `TabStore.cloudChanged` merges it with the local text against the last known version (`TextMerge.merge`) and the result is saved again.
  - **Fetching** (`recordZoneChanges` with a change token) runs at launch, when the app comes to the front (iOS) or the window is shown (Mac), on View › Sync Now (⌘R), and while the app is in use: every 2 s while another device is in use too, otherwise every 30 s, or every 5 min while there is no other device (see Devices). Another device counts as in use for 10 minutes after a fetch or a refused save brings a record it changed (a version tag this device didn't write, saved less than 10 minutes ago). Without another device around, edits are also sent at most every 10 s instead of with every save, and right away when the app goes to the background, the window closes or on ⌘R. Nothing is fetched in the background or with the window hidden. No pushes. Sending and fetching run one after the other, never at the same time, so a fetched record is never mistaken for one that is still being saved.
  - **What gets sent** is worked out from the data: every tab whose text, position or closed date differs from its last known iCloud version. Deleted tabs are remembered until iCloud confirms the deletion.
  - **`TextMerge`** works on whole lines: lines changed on one side are taken from that side, lines added on both sides at the same place are all kept (the same line only once), a line both sides changed differently stays in both versions, local first. A tab that never was in iCloud (both devices had it when they switched to this sync) is combined with `TextMerge.union`: shared lines once, the others from both.
  - **Up to 1.5.19**, SwiftData mirrored the store to CloudKit (`CD_ScratchTab` records) and a separate live channel (`LiveText` records) carried text while typing. Those records stay in iCloud but aren't read any more. After the update, every device uploads its tabs once; the store file is the same, it just isn't mirrored now. Older versions on other devices don't see the new records.
  - `SyncSimulationTests` simulates two devices typing and deleting words in their own lines, in the same line and in new lines, with saves, answers and fetches at random moments, against a fake iCloud that refuses saves like CloudKit does.
- **Files (since 1.5.28):** each file is one `File` record in the same zone: `name` (encrypted), `typeIdentifier`, `size`, `createdAt`, `asset` and `thumbnail` (CKAssets). The zone fetch asks only for the small fields and the thumbnail (`desiredKeys`), so file contents are never downloaded with it. `FileTransfers` uploads new files and downloads contents on request or by themselves up to 50 MB, one at a time and outside the tab loop, so a long video never holds up the text. Files never change, so there are no conflicts; a deletion is sent like a tab deletion. Versions before Files skipped `File` records while fetching but moved the change token on, so the first launch with Files fetches the whole zone once (`TabSyncFetchesFiles`). On disk: `Application Support/Ledgepad/Files/<id>/<name>` plus `thumbnail.jpg`, and an index `Files/index.json`.
- **Devices (since 1.5.38):** each device saves one `Device` record about itself in the same zone (`DeviceRegistry`): `deviceName` (encrypted), `deviceKind` (mac, iPhone, iPad), `system`, `lastSeenAt` (written when the app becomes active, at most hourly), `createdAt`. The record name is a UUID kept in the defaults, so a reinstall lists the device again (remove the old entry). With no other device seen within 30 days, `FileTransfers` uploads nothing (`uploadsAllowed`) and the poll interval is 5 min; a fetch that brings another device starts the held-back uploads. A recent save by another device (an older version without the device list) counts as another device too. The share extension reads the same answer from the app group defaults (`SharedInbox.hasOtherDevicesKey`) and leaves files for the app instead of uploading. The first launch with the device list fetches the whole zone once (`TabSyncFetchesDevices`).
- **Before a release with a new record type or field, deploy the schema to Production.** First create it in the Development environment from a signed Debug build (iCloud signed in). The app saves a sample record with every field, deletes it again, prints the result and quits, without touching the real store:
  ```bash
  build/DerivedData/Build/Products/Debug/Ledgepad.app/Contents/MacOS/Ledgepad -LedgepadInitializeCloudKitSchema YES
  ```
  Then open the CloudKit Console → container → *Schema* → **Deploy Schema Changes…** to Production. Without this step, Release builds can't sync. Schema changes in Production can only **add** record types and fields, and an encrypted field can't become unencrypted later.
- When iCloud isn't available (not signed in, no entitlement in unsigned builds), the app keeps working with the local store at `~/Library/Containers/<bundle-id>/Data/Library/Application Support/Ledgepad/`.

## Design decisions

- **AppKit window instead of a SwiftUI `Window` scene.** Hotkey, status item and activation-policy switching need direct control over show, hide and focus. The SwiftUI `Settings` scene and the menu commands are still SwiftUI.
- **TextKit 1** (explicit `NSLayoutManager`). The gutter uses line-fragment geometry (`lineFragmentRect`), so the copy icon stays correct while scrolling, typing, resizing and soft-wrapping.
- **The gutter is an `NSRulerView`**, so it scrolls in sync with the text automatically.
- **Window on launch:** the window opens only on the very first launch. Every other launch, including the login item, stays in the menu bar. Opening the app again from Finder, Spotlight or the Dock (`applicationShouldHandleReopen`) shows the window.
- **⌘9** jumps to the last tab, as in browsers.
- **Empty or whitespace-only tabs** count as empty: they're deleted when closed and never show up in the history.
- When a tab is restored and the only open tab is the automatically created empty one, the empty tab is replaced.
- **Login item:** registered via `SMAppService.mainApp` on first launch (default on), in Release builds only. A Debug build never registers itself and removes a leftover registration of itself on launch, so DerivedData builds don't start at login next to the installed app.
- Tab drag & drop for reordering works through SwiftUI `draggable`/`dropDestination`.

## License

Copyright © 2026 palmstudio GmbH

Ledgepad is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See [LICENSE](LICENSE) for the full text.

Ledgepad uses [Sparkle](https://github.com/sparkle-project/Sparkle) and [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts), both under the MIT license.
