# youtubepyloader

A small Python YouTube downloader. Give it a link, and it saves either the video
(best quality, with sound) or just the audio as an MP3. Playlists work too.

## Requirements

- Python 3.9+
- [ffmpeg](https://ffmpeg.org/download.html) installed and available in `PATH`
  (Windows: `winget install ffmpeg`, macOS: `brew install ffmpeg`, Linux: `sudo apt install ffmpeg`)
- Python packages from `requirements.txt`:

```bash
pip install -r requirements.txt
```

> The Python package is **`ffmpeg-python`**, not `ffmpeg`. If you installed `ffmpeg` by mistake,
> run `pip uninstall ffmpeg` first.

## Usage

Interactive mode: just run it (or double-click it) and answer the questions:

```bash
python ytdownloader.py
```

Or pass the link and options directly:

```bash
python ytdownloader.py "https://youtu.be/VIDEO_ID"                  # best video + audio -> MP4
python ytdownloader.py "https://youtu.be/VIDEO_ID" --audio-only     # audio only -> MP3
python ytdownloader.py "https://youtu.be/VIDEO_ID" --with-mp3       # MP4 and a separate MP3
python ytdownloader.py "https://youtu.be/VIDEO_ID" --max-res 1080   # no higher than 1080p
python ytdownloader.py "https://www.youtube.com/playlist?list=..." -o ~/Music -a
```

| Option | Meaning |
| --- | --- |
| `-o`, `--output` | folder to save to (default: your `Downloads` folder) |
| `-a`, `--audio-only` | download only the audio, as MP3 |
| `--with-mp3` | also save the audio as a separate MP3 |
| `-r`, `--max-res` | maximum video height, e.g. `720` or `1080` |

Files are named after the video title. Characters that aren't allowed in file names
are replaced with `_`, and an existing file is never overwritten: a ` (1)` is added instead.

## How it works

YouTube serves high-quality video and audio as two separate streams. The script downloads
both into a temporary folder, then ffmpeg copies them into one MP4 without re-encoding,
so it's fast and keeps the original quality. Temporary files are deleted afterwards,
even if something fails or you press Ctrl+C.

## Troubleshooting

- **Downloads suddenly fail**: YouTube changed something. Update pytubefix: `pip install -U pytubefix`.
- **"ffmpeg isn't installed"**: install ffmpeg (see above) and reopen the terminal.
- **Age-restricted or private videos** aren't supported.

have fun :)
