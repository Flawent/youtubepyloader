# myawloader

**myawloader** (formerly youtubepyloader) is a small downloader for **YouTube, TikTok and Instagram**
with a cute pink window ^^
Paste a link, press a button, and get the video (MP4, best quality, with sound)
or just the audio (MP3). There's a console version too.

![The window](docs/screenshot.png)

## Install

You need:

- **Python 3.11+**
  (on Linux also `sudo apt install python3-tk`; Windows and macOS already have it)
- **[ffmpeg](https://ffmpeg.org/download.html)** installed and available in `PATH`
  (Windows: `winget install ffmpeg`, macOS: `brew install ffmpeg`, Linux: `sudo apt install ffmpeg`)
- the Python packages:

```bash
pip install -r requirements.txt
```

## The window

```bash
python gui.py
```

On Windows you can also just double-click `gui.pyw` (opens without a console).

- Pick a tab on top (YouTube / TikTok / Instagram) and paste a link.
  If you paste a link from another service, the right tab opens by itself.
- **Скачать видео** saves an MP4, **Скачать аудио** saves an MP3.
- **качество видео** picks the video quality: the best available, or a limit from 4K down to 360p.
  If a video has nothing at or below the chosen quality, the closest one above is used.
- **для QuickTime / iPhone** (off by default): makes the video play in QuickTime, on iPhone and
  in the Photos app, see [QuickTime](#quicktime-and-iphone) below.
- While downloading, press **✕ отмена** (or Esc) to stop. Half-downloaded files are removed.
- The bar shows what's happening right now (downloading video, merging, converting to MP3...).
- At the bottom you can change the download folder or open it. The choice is remembered.
- The **UwU** switch in the top-right corner turns the cute texts (^^, UwU, ♡ and friends)
  into plain ones and back. It's remembered too.

Settings are saved in `~/.myawloader.json`. Settings from before the rename
(`~/.youtubepyloader.json`) are picked up automatically.

### Instagram

Instagram often refuses downloads without a logged-in account. On the Instagram tab,
pick the browser where you're logged in to Instagram (**вход через браузер**): the app
uses that browser's login, the same way the site does. Nothing is sent anywhere else.

Firefox works best. With Chrome or Edge on Windows, close the browser first:
it locks its login data while running.

## QuickTime and iPhone

YouTube and Instagram often serve video in VP9 or AV1. VLC, browsers and Windows play it,
but QuickTime and iPhone only play H.264 (and HEVC), so they show a black screen with sound.

Tick **для QuickTime / iPhone** (or use `--quicktime` in the console version) and the app:

- picks H.264 when the site has it (YouTube has it up to 1080p): fast, nothing to re-encode;
- otherwise re-encodes the video to H.264 with ffmpeg. That's slow for 1440p/4K, so with
  **лучшее** it takes the best H.264 version instead of re-encoding a 4K one.
  To really get 1440p or 4K for QuickTime, pick it in **качество видео** and wait a bit.

## Console version

```bash
python ytdownloader.py                                       # asks questions
python ytdownloader.py "https://youtu.be/VIDEO_ID"           # best video + audio -> MP4
python ytdownloader.py "https://youtu.be/VIDEO_ID" -a        # audio only -> MP3
python ytdownloader.py "https://www.tiktok.com/@user/video/123" --with-mp3
python ytdownloader.py "https://www.instagram.com/reel/abc/" --cookies-from-browser firefox
python ytdownloader.py "https://www.youtube.com/playlist?list=..." -o ~/Music -a
```

| Option | Meaning |
| --- | --- |
| `-o`, `--output` | folder to save to (default: your `Downloads` folder) |
| `-a`, `--audio-only` | download only the audio, as MP3 |
| `--with-mp3` | also save the audio as a separate MP3 |
| `-r`, `--max-res` | maximum video height, e.g. `720` or `1080` |
| `--quicktime` | make the video play in QuickTime / on iPhone (H.264 + AAC) |
| `--cookies-from-browser` | use your login from `firefox`, `chrome`, `edge`... |
| `--plain` | plain messages, without emoticons |

## iPhone app

There's an iPhone version in [`ios/`](ios/README.md): the same features plus a re-sign timer,
a link preview, a "Мои файлы" tab, background downloads (iOS 26+) and a button that updates
yt-dlp on the phone. It's built on a Mac and installed with Xcode or Sideloadly.

## Files

Files are named `title [id].mp4` (or `.mp3`). The id keeps names unique: Instagram
titles are often just "Video by someone". If the same video is already in the folder,
it isn't downloaded again.

## How it works

All the downloading is done by [yt-dlp](https://github.com/yt-dlp/yt-dlp).
YouTube serves good quality video and audio as two separate streams: both are downloaded,
then ffmpeg puts them into one MP4 without re-encoding, so it's fast and keeps the quality.
Half-downloaded files are cleaned up if you cancel, close the window or something fails.

- `downloader.py`: the download engine, shared by both versions
- `gui.py` / `gui.pyw`: the window
- `texts.py`: everything the window says, in the cute and the plain style
- `ytdownloader.py`: the console version

## Troubleshooting

- **Downloads suddenly stop working**: the site changed something. Update yt-dlp:
  `pip install -U "yt-dlp[default,deno]"`.
- **"Нет ffmpeg" / "ffmpeg isn't installed"**: install ffmpeg (see above) and reopen the terminal.
- **Instagram says you need to log in**: see [Instagram](#instagram).
- **QuickTime plays only the sound**: see [QuickTime and iPhone](#quicktime-and-iphone).
- **Private videos** can't be downloaded.

have fun UwU
