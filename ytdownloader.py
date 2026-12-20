"""Simple YouTube downloader: video (merged with the best audio) or audio-only MP3.

Run without arguments for interactive mode, or pass a link and options:

    python ytdownloader.py https://youtu.be/... --audio-only
    python ytdownloader.py https://youtu.be/... --max-res 1080 --with-mp3
    python ytdownloader.py "https://www.youtube.com/playlist?list=..." -o ~/Music
"""

import argparse
import os
import re
import shutil
import sys
import tempfile
from urllib.parse import urlparse

import ffmpeg
from pytubefix import Playlist, YouTube
from pytubefix.cli import on_progress
from pytubefix.exceptions import RegexMatchError

DEFAULT_OUTPUT = os.path.join(os.path.expanduser("~"), "Downloads")
MP3_BITRATE = "192k"

# Characters Windows does not allow in file names, plus control characters.
_INVALID_CHARS = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
_RESERVED_NAMES = {
    "CON", "PRN", "AUX", "NUL",
    *(f"COM{i}" for i in range(1, 10)),
    *(f"LPT{i}" for i in range(1, 10)),
}


class DownloadError(Exception):
    """A problem we can explain to the user in one line."""


# ---------- helpers ----------

def safe_filename(title, max_length=150):
    """Turn a video title into a file name that works on Windows, macOS and Linux."""
    name = _INVALID_CHARS.sub("_", title)
    name = re.sub(r"\s+", " ", name).strip().rstrip(". ")
    name = name[:max_length].rstrip(". ")
    if not name:
        name = "video"
    if name.upper() in _RESERVED_NAMES:
        name = f"_{name}"
    return name


def unique_path(folder, name, ext):
    """Return folder/name.ext, adding ' (1)', ' (2)'... if that file already exists."""
    path = os.path.join(folder, f"{name}{ext}")
    counter = 1
    while os.path.exists(path):
        path = os.path.join(folder, f"{name} ({counter}){ext}")
        counter += 1
    return path


def ask_yes_no(question):
    """Keep asking until the user answers y or n (any case, 'yes'/'no' work too)."""
    while True:
        answer = input(f"{question} y/n: ").strip().lower()
        if answer in ("y", "yes"):
            return True
        if answer in ("n", "no"):
            return False
        print("Type 'y' or 'n', pls!")


def is_playlist_url(url):
    return urlparse(url).path.rstrip("/") == "/playlist"


def run_ffmpeg(stream, dst):
    """Run an ffmpeg-python graph and turn its errors into readable messages.

    On failure the half-written output file is removed.
    """
    try:
        stream.run(overwrite_output=True, quiet=True)
    except (ffmpeg.Error, KeyboardInterrupt) as e:
        if os.path.exists(dst):
            os.remove(dst)
        if isinstance(e, KeyboardInterrupt):
            raise
        details = e.stderr.decode(errors="replace").strip().splitlines()
        last_line = details[-1] if details else "unknown error"
        raise DownloadError(f"ffmpeg failed: {last_line}") from e


# ---------- streams ----------

def pick_video_stream(yt, max_res=None):
    streams = yt.streams.filter(adaptive=True, file_extension="mp4", only_video=True)
    candidates = list(streams.order_by("resolution").desc())
    if max_res:
        limited = [s for s in candidates if int(s.resolution.rstrip("p")) <= max_res]
        if limited:
            candidates = limited
        elif candidates:
            print(f"No stream at {max_res}p or lower, taking the lowest one available.")
            candidates = candidates[-1:]
    if not candidates:
        raise DownloadError("No downloadable MP4 video stream (live streams aren't supported).")
    return candidates[0]


def pick_audio_stream(yt):
    stream = (
        yt.streams.filter(adaptive=True, file_extension="mp4", only_audio=True)
        .order_by("abr")
        .desc()
        .first()
    )
    if stream is None:
        raise DownloadError("No downloadable audio stream for this video.")
    return stream


# ---------- converting ----------

def convert_to_mp3(src, dst):
    """Re-encode the AAC audio from YouTube into a real MP3 that any program opens."""
    run_ffmpeg(ffmpeg.output(ffmpeg.input(src), dst, acodec="libmp3lame", audio_bitrate=MP3_BITRATE), dst)


def merge(video_path, audio_path, dst):
    """Put the video and audio tracks into one MP4.

    YouTube serves video and audio as separate streams. Both are already in codecs
    MP4 supports, so we just copy them into one container: fast and lossless.
    If copying fails for some odd stream, fall back to re-encoding.
    """
    video = ffmpeg.input(video_path).video
    audio = ffmpeg.input(audio_path).audio
    try:
        run_ffmpeg(ffmpeg.output(video, audio, dst, vcodec="copy", acodec="copy"), dst)
    except DownloadError:
        print("Fast merge didn't work, re-encoding instead (this takes longer)...")
        run_ffmpeg(ffmpeg.output(video, audio, dst, vcodec="libx264", acodec="aac"), dst)


# ---------- main actions ----------

def download_one(url, output_folder, audio_only, with_mp3, max_res):
    yt = YouTube(url, on_progress_callback=on_progress)
    title = yt.title
    name = safe_filename(title)
    print(f"\nVideo title: {title}\n")

    audio_stream = pick_audio_stream(yt)
    video_stream = None if audio_only else pick_video_stream(yt, max_res)

    # Temp files live in their own folder, which is deleted even on errors or Ctrl+C.
    with tempfile.TemporaryDirectory(prefix="ytdownloader_") as tmp:
        print("Downloading audio stream now...")
        audio_path = audio_stream.download(tmp, filename="audio.mp4")
        print("\nDownloaded the audio stream! >o<\n")

        if audio_only or with_mp3:
            mp3_path = unique_path(output_folder, name, ".mp3")
            print("Converting audio to MP3 so it works in any program...")
            convert_to_mp3(audio_path, mp3_path)
            print(f"Here's your audio twin!! :P Saved as: {mp3_path}\n")

        if audio_only:
            return

        print(f"Downloading video stream ({video_stream.resolution}) now...")
        video_path = video_stream.download(tmp, filename="video.mp4")
        print("\nDownloaded the video stream too! >o<\n")

        final_path = unique_path(output_folder, name, ".mp4")
        print("Merging now...")
        merge(video_path, audio_path, final_path)
        print(f"Done! ♡⸜(˶˃ ᵕ ˂˶)⸝♡ Saved as: {final_path}\n")


def download(url, output_folder, audio_only, with_mp3, max_res):
    if not is_playlist_url(url):
        download_one(url, output_folder, audio_only, with_mp3, max_res)
        return

    playlist = Playlist(url)
    urls = list(playlist.video_urls)
    print(f"Playlist: {playlist.title} ({len(urls)} videos)")
    failed = []
    for number, video_url in enumerate(urls, start=1):
        print(f"\n===== {number}/{len(urls)} =====")
        try:
            download_one(video_url, output_folder, audio_only, with_mp3, max_res)
        except RegexMatchError:
            print(f"Skipped: not a valid video link: {video_url}")
            failed.append(video_url)
        except Exception as e:  # one broken video shouldn't stop the whole playlist
            print(f"Skipped: {e}")
            failed.append(video_url)
    if failed:
        print(f"\n{len(failed)} video(s) failed:")
        for video_url in failed:
            print(f"  {video_url}")


def parse_args():
    parser = argparse.ArgumentParser(description="Download YouTube videos or audio.")
    parser.add_argument("url", nargs="?", help="video or playlist link (asked interactively if omitted)")
    parser.add_argument("-o", "--output", default=DEFAULT_OUTPUT, help=f"folder to save to (default: {DEFAULT_OUTPUT})")
    parser.add_argument("-a", "--audio-only", action="store_true", help="download only the audio as MP3")
    parser.add_argument("--with-mp3", action="store_true", help="also save the audio as a separate MP3")
    parser.add_argument("-r", "--max-res", type=int, metavar="P", help="max video height, e.g. 720 or 1080")
    return parser.parse_args()


def main():
    args = parse_args()
    interactive = args.url is None

    code = 0
    try:
        if shutil.which("ffmpeg") is None:
            raise DownloadError("ffmpeg isn't installed or isn't in PATH. Get it from https://ffmpeg.org/download.html")
        url = args.url
        audio_only, with_mp3 = args.audio_only, args.with_mp3
        if interactive:
            url = input("Insert your YouTube link: ").strip()
            audio_only = ask_yes_no("Download only audio?")
            if not audio_only:
                with_mp3 = ask_yes_no("Want to have audio separately as MP3 too?")

        output_folder = os.path.expanduser(args.output)
        os.makedirs(output_folder, exist_ok=True)
        download(url, output_folder, audio_only, with_mp3, args.max_res)
    except KeyboardInterrupt:
        print("\nCancelled. Temp files were cleaned up.")
        return 130
    except RegexMatchError:
        print("That doesn't look like a YouTube link. :(")
        code = 1
    except Exception as e:
        print(f"An error occurred. :( {e}")
        code = 1

    if interactive:
        # Keep the window open when the script was started by double-click.
        input("Press Enter to exit...")
    return code


if __name__ == "__main__":
    sys.exit(main())
