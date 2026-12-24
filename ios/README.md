# myawloader for iPhone

The same downloader as the desktop app, as an iPhone app: YouTube, TikTok and Instagram,
video or audio, a quality menu, a cancel button, the pink progress bar, and a timer that shows
when the app needs re-signing. On top of that: a preview of the link with sizes, a
"Мои файлы" tab with a player, downloads that keep going in the background (iOS 26+), a
button that updates yt-dlp right on the phone, and a UwU switch for plain texts.
No ads, no subscriptions. It's meant to be installed with
Xcode or Sideloadly, not from the App Store.

> The app used to be called pyloader; its bundle id is still `com.pyloader.app`, so a new
> build installs over the old one and keeps the downloaded files.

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
- **Preview:** a moment after a link is pasted, the engine looks it up (title, picture, length,
  and the size for every quality) and keeps the result for 10 minutes, so pressing a button
  right after doesn't look the link up again.
- **Engine update:** "обновить" at the bottom of the screen downloads the newest yt-dlp (and the
  yt-dlp-ejs it pins, and the WebKit plugin) from PyPI, checks their SHA-256, compiles them,
  and puts them into the app's own folder (`Library/Application Support/ytp-engine`), which is
  searched before the built-in yt-dlp. It's used from the next start of the app. A newer
  built-in yt-dlp (after a rebuild) wins over an older update, and an update that doesn't
  start is switched off by itself.
- **Background:** on iOS 26 and newer a download is a "continued processing" task: it goes on
  after you leave the app, iOS shows its progress on the Lock Screen and in the Dynamic Island,
  and a notification says when it's done. Older iOS gives about 30 seconds.

| File | What it does |
|---|---|
| `app/ytp_engine.py` | The download engine: yt-dlp without ffmpeg, progress, cancel, error kinds |
| `YouTubePyLoader/Bridge/PythonBridge.c` | Starts Python and calls the engine from Swift |
| `YouTubePyLoader/PythonEngine.swift` | Runs Python on its own thread with a big stack |
| `YouTubePyLoader/DownloadManager.swift` | One download, start to finish; the status texts |
| `YouTubePyLoader/MediaMerger.swift` | Merges video + audio, takes audio out of a video |
| `YouTubePyLoader/ContentView.swift` | The main screen, the tabs, the UwU switch, the pink bar |
| `YouTubePyLoader/PreviewCard.swift` | The link preview card and the sizes on the buttons |
| `YouTubePyLoader/LibraryView.swift` | The "Мои файлы" tab and its player |
| `YouTubePyLoader/ContinuedTask.swift` | Background downloads on iOS 26+ |
| `YouTubePyLoader/Theme.swift` | Colors, and every text in cute and plain style (`Words`) |
| `YouTubePyLoader/ResignTimer.swift` | Re-sign timer and reminders |
| `YouTubePyLoader/InstagramSession.swift` | Instagram login |
| `project.yml` | The Xcode project, for XcodeGen |
| `scripts/setup.sh` | Downloads Python for iOS and yt-dlp, generates the project |
| `scripts/build_ipa.sh` | Builds an unsigned `.ipa` for Sideloadly |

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

### With Sideloadly instead (no Team setup in Xcode)

```bash
ios/scripts/build_ipa.sh
```

It builds an unsigned `ios/build/myawloader.ipa`. Drop it into Sideloadly and install it with
your Apple ID: Sideloadly signs it.

yt-dlp can be updated from the app itself (see above). To build it in, run
`ios/scripts/setup.sh` again and rebuild. The icon is drawn by `ios/scripts/make_icon.py`. `ios/scripts/setup.sh --fresh` also downloads Python again.

## The re-sign timer

A sideloaded app carries its provisioning profile (`embedded.mobileprovision`) inside it.
The app reads the profile's expiration date and shows at the bottom of the screen:

- "переподпись через 5 д 3 ч (24 дек., 18:00) ♡" (without the ♡ in plain mode);
- on the last day, in pink-red: "переподпиши сегодня! осталось 3 ч 20 мин >_<".

It also sends notifications **a day** and **3 hours** before the date (allow notifications
on the first start). They're rescheduled on every launch, so after re-signing they follow
the new date.

With a free Apple ID the signature lasts **7 days** (and at most 3 such apps at once);
with a paid developer account, a year. Re-signing keeps the app's files.

## Using it

- Paste a link (the tab switches by itself), press **скачать видео ▶** or **скачать аудио ♪**.
- The **UwU / Aa** switch in the top right corner turns the cute texts into plain ones.
- **Мои файлы** lists what's downloaded: tap to play, swipe to share or delete.
- Files are also in the **Files** app › **On My iPhone** › **myawloader**, and the
  **поделиться** button sends the last file anywhere. Turn on **сохранять видео в Фото** to
  also put videos into Photos.
- **Shortcuts:** the app opens `myawloader://download?url=<link>` (add `&audio=1` for audio;
  the old `pyloader://` works too), so a
  shortcut from the share sheet can start a download in one tap.

## Known limits

- **Before iOS 26, keep the app open while it downloads.** iOS gives a background app about
  30 seconds, then the download is cancelled cleanly. The screen doesn't go to sleep during a
  download. Background downloads need the app's bundle id to be the one it was built with; if
  Sideloadly changes it, the app falls back to the 30 seconds.
- The YouTube WebKit plugin is young (version 0.1). If YouTube stops working, press
  "обновить" at the bottom of the screen first.
- TikTok audio is taken out of the video (TikTok has no separate audio track).
