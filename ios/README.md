# pyloader for iPhone

The same downloader as the desktop app, as an iPhone app: YouTube, TikTok and Instagram,
video or audio, a quality menu, a cancel button, the pink progress bar, and a timer that shows
when the app needs re-signing. No ads, no subscriptions. It's meant to be installed with
Xcode or Sideloadly, not from the App Store.

> **Status:** the Python engine and the C bridge are tested on a computer; the Swift part
> hasn't been built yet. Expect a few small fixes on the first Xcode build.

## How it works

```
SwiftUI screen ─▶ DownloadManager ─▶ PythonEngine (own thread) ─▶ C bridge ─▶ Python 3.14 + yt-dlp
                        │                                                         │
                        │   ◀── progress events (JSON) ────────────────────────────┘
                        ▼
                 MediaMerger (AVFoundation): video + audio ─▶ one .mp4
                        ▼
                 Documents (Files app) and, optionally, Photos
```

- **yt-dlp runs inside the app** on an embedded Python (BeeWare's `Python.xcframework`).
- **There's no ffmpeg on iOS** (apps can't start other programs). So the engine picks
  formats an iPhone can play without converting (H.264/HEVC video, AAC audio), downloads the
  video and the audio separately, and Swift merges them with AVFoundation, losslessly.
  Because of that the best quality is usually **1080p** on YouTube (higher resolutions are
  VP9/AV1 only). Videos that have *only* VP9/AV1 show "У видео нет формата для iPhone".
- **YouTube's JavaScript challenge** is solved by the `yt-dlp-apple-webkit-jsi` plugin, which
  runs it in iOS's own WebKit (there's no deno/node on a phone).
- **Instagram:** press "войти ✧" on the Instagram tab and log in once inside the app. The
  cookies are saved to a file on the phone and handed to yt-dlp. They never leave the phone.
- **Audio** is saved as `.m4a` (AAC), which iPhone plays everywhere. MP3 would need ffmpeg.

| File | What it does |
|---|---|
| `app/ytp_engine.py` | The download engine: yt-dlp without ffmpeg, progress, cancel, error kinds |
| `YouTubePyLoader/Bridge/PythonBridge.c` | Starts Python and calls the engine from Swift |
| `YouTubePyLoader/PythonEngine.swift` | Runs Python on its own thread with a big stack |
| `YouTubePyLoader/DownloadManager.swift` | One download, start to finish; the status texts |
| `YouTubePyLoader/MediaMerger.swift` | Merges video + audio, takes audio out of a video |
| `YouTubePyLoader/ContentView.swift` | The screen |
| `YouTubePyLoader/ResignTimer.swift` | Re-sign timer and reminders |
| `YouTubePyLoader/InstagramSession.swift` | Instagram login |
| `project.yml` | The Xcode project, for XcodeGen |
| `scripts/setup.sh` | Downloads Python for iOS and yt-dlp, generates the project |

## Build it (on a Mac)

You need Xcode (from the App Store) and [Homebrew](https://brew.sh).

```bash
brew install xcodegen
```

```bash
ios/scripts/setup.sh
```

```bash
open ios/YouTubePyLoader.xcodeproj
```

Then in Xcode:

1. Click the **YouTubePyLoader** project › target **YouTubePyLoader** › **Signing & Capabilities**,
   choose your **Team** (your Apple ID; add it in Xcode › Settings › Accounts).
   If Xcode says the bundle id is taken, change `com.pyloader.app` to something of your own.
2. Plug in the iPhone, choose it at the top, press **▶ Run**.
   The first time, on the phone: Settings › General › VPN & Device Management › trust your
   Apple ID; and Settings › Privacy & Security › **Developer Mode** › on.

### With Sideloadly instead

1. In Xcode: **Product › Archive**, then **Distribute App › Custom › Development** (or
   build for "Any iOS Device" and take `YouTubePyLoader.app` from the Products folder).
2. Make an `.ipa`: put `YouTubePyLoader.app` into a folder named `Payload`, zip it, and
   rename the zip to `pyloader.ipa`.
3. Drop the `.ipa` into Sideloadly and install it with your Apple ID.

To update yt-dlp later (when YouTube changes something), run `ios/scripts/setup.sh` again and
rebuild. `ios/scripts/setup.sh --fresh` also downloads Python again.

## The re-sign timer

A sideloaded app carries its provisioning profile (`embedded.mobileprovision`) inside it.
The app reads the profile's expiration date and shows at the bottom of the screen:

- "переподпись через 5 д 3 ч (24 дек., 18:00) ♡";
- on the last day, in pink-red: "переподпиши сегодня! осталось 3 ч 20 мин >_<".

It also sends notifications **a day** and **3 hours** before the date (allow notifications
on the first start). They're rescheduled on every launch, so after re-signing they follow
the new date.

With a free Apple ID the signature lasts **7 days** (and at most 3 such apps at once);
with a paid developer account, a year. Re-signing keeps the app's files.

## Using it

- Paste a link (the tab switches by itself), press **скачать видео ▶** or **скачать аудио ♪**.
- Files are in the **Files** app › **On My iPhone** › **pyloader**, and the
  **поделиться** button sends the last file anywhere. Turn on **сохранять видео в Фото** to
  also put videos into Photos.
- **Shortcuts:** the app opens `pyloader://download?url=<link>` (add `&audio=1` for audio), so a
  shortcut from the share sheet can start a download in one tap.

## Known limits

- **Keep the app open while it downloads.** iOS gives a background app about 30 seconds,
  then the download is cancelled cleanly. The screen doesn't go to sleep during a download.
- The YouTube WebKit plugin is young (version 0.1). If YouTube stops working, update
  yt-dlp first (`setup.sh` again).
- TikTok audio is taken out of the video (TikTok has no separate audio track).
