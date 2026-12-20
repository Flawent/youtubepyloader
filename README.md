# youtubepyloader

A small downloader for **YouTube, TikTok and Instagram** with a cute pink window ^^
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
- While downloading, press **✕ отмена** (or Esc) to stop. Half-downloaded files are removed.
- The bar shows what's happening right now (downloading video, merging, converting to MP3...).
- At the bottom you can change the download folder or open it. The choice is remembered.

### Instagram

Instagram often refuses downloads without a logged-in account. On the Instagram tab,
pick the browser where you're logged in to Instagram (**вход через браузер**): the app
uses that browser's login, the same way the site does. Nothing is sent anywhere else.

Firefox works best. With Chrome or Edge on Windows, close the browser first:
it locks its login data while running.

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
| `--cookies-from-browser` | use your login from `firefox`, `chrome`, `edge`... |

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
- `ytdownloader.py`: the console version

## Troubleshooting

- **Downloads suddenly stop working**: the site changed something. Update yt-dlp:
  `pip install -U "yt-dlp[default,deno]"`.
- **"Нет ffmpeg" / "ffmpeg isn't installed"**: install ffmpeg (see above) and reopen the terminal.
- **Instagram says you need to log in**: see [Instagram](#instagram).
- **Private videos** can't be downloaded.

have fun UwU
