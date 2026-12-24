"""Download engine shared by the window (gui.py) and the console version (ytdownloader.py).

Everything goes through yt-dlp, which supports YouTube, TikTok, Instagram and many more.
This module knows nothing about the UI: it reports progress through a callback and
raises DownloadFailed with a `kind` the UI can turn into a friendly message.
"""

import glob
import json
import os
import shutil
import subprocess
import threading
from dataclasses import dataclass, field
from typing import Callable, List, Optional
from urllib.parse import urlparse

import yt_dlp
from yt_dlp.postprocessor import FFmpegExtractAudioPP, PostProcessor
from yt_dlp.utils import DownloadError as YtDlpDownloadError

__version__ = "1.2"

DEFAULT_OUTPUT = os.path.join(os.path.expanduser("~"), "Downloads")
MP3_QUALITY = "192"  # kbps

SERVICES = {
    "youtube": ("youtube.com", "youtu.be"),
    "tiktok": ("tiktok.com",),
    "instagram": ("instagram.com",),
}

# Progress stages reported to the UI.
LOOKING = "looking"    # fetching video info
VIDEO = "video"        # downloading the video track
AUDIO = "audio"        # downloading the audio track
FILE = "file"          # downloading a single file that has both
MERGING = "merging"    # putting video and audio into one MP4
MP3 = "mp3"            # converting audio to MP3
REMUX = "remux"        # repackaging into MP4
RECODE = "recode"      # re-encoding into H.264 + AAC for QuickTime / iPhone
DONE = "done"

_PP_STAGES = {"Merger": MERGING, "ExtractAudio": MP3, "VideoRemuxer": REMUX}
_DOWNLOAD_SHARE = 0.9  # share of each item's progress bar spent downloading; the rest is ffmpeg

# Codecs QuickTime, iPhone and the Photos app play. Anything else (VP9, AV1, Opus) gets re-encoded.
_QUICKTIME_VIDEO = ("h264", "hevc")
_QUICKTIME_AUDIO = ("aac", "mp3")
_HIDE_CONSOLE = getattr(subprocess, "CREATE_NO_WINDOW", 0)  # no black ffmpeg window on Windows


@dataclass
class Progress:
    percent: float               # 0..100 for the whole job; for RECODE, 0..100 of the re-encoding
    stage: str                   # one of the stage constants above
    title: str = ""
    item: int = 1                # playlist position, 1-based
    items: int = 1               # playlist length (1 for a single video)
    speed: Optional[float] = None  # bytes per second
    eta: Optional[int] = None      # seconds left for the current file


@dataclass
class Result:
    files: List[str] = field(default_factory=list)


class DownloadFailed(Exception):
    """kind: ffmpeg, unsupported, login, unavailable, network, cancelled or other."""

    def __init__(self, kind, message):
        super().__init__(message)
        self.kind = kind


class Cancelled(Exception):
    pass


def detect_service(url):
    """Return 'youtube', 'tiktok', 'instagram' or None."""
    host = (urlparse(url.strip()).hostname or "").lower()
    for service, domains in SERVICES.items():
        if any(host == d or host.endswith("." + d) for d in domains):
            return service
    return None


def _clean_message(message):
    """Drop yt-dlp's prefixes, Python exception details and 'please report' boilerplate."""
    message = message.removeprefix("ERROR: ")
    for marker in (" (caused by", "; please report", ". Confirm you are on the latest"):
        message = message.split(marker)[0]
    return message.strip()


def _classify(message):
    text = message.lower()
    if "unsupported url" in text or "is not a valid url" in text:
        return "unsupported"
    if any(s in text for s in ("login", "log in", "sign in", "cookies", "rate-limit", "rate limit")):
        return "login"
    if any(s in text for s in ("private", "unavailable", "removed", "does not exist", "not available",
                                  "http error 404", "not found")):
        return "unavailable"
    if any(s in text for s in ("timed out", "connection", "connect", "network", "getaddrinfo", "resolve", "proxy")):
        return "network"
    if "ffmpeg" in text or "ffprobe" in text:
        return "ffmpeg"
    return "other"


class _Quiet:
    """yt-dlp logger that keeps the console clean; errors come back as exceptions."""

    def debug(self, msg):
        pass

    info = warning = debug

    def error(self, msg):
        pass


class _Job:
    def __init__(self, on_progress, cancel_event):
        self.on_progress = on_progress or (lambda p: None)
        self.cancel_event = cancel_event or threading.Event()
        self.title = ""
        self.item = 1
        self.items = 1
        self.item_fraction = 0.0
        self.parts = []          # files downloaded so far for the current item
        self.expected_parts = 1  # 2 when video and audio come separately
        self.temp_files = set()
        self.final_files = []

    def emit(self, stage, speed=None, eta=None, percent=None):
        if percent is None:
            percent = (self.item - 1 + min(self.item_fraction, 1.0)) / max(self.items, 1) * 100
        self.on_progress(Progress(
            percent=round(percent, 1), stage=stage, title=self.title,
            item=self.item, items=self.items, speed=speed, eta=eta,
        ))

    def _check_cancel(self):
        if self.cancel_event.is_set():
            raise Cancelled()

    def _set_item(self, info):
        item = info.get("playlist_index") or info.get("playlist_autonumber") or 1
        if item != self.item:
            self.item, self.item_fraction, self.parts = item, 0.0, []
        self.title = info.get("title") or self.title
        self.items = info.get("n_entries") or self.items

    # yt-dlp hooks ------------------------------------------------------------

    def progress_hook(self, d):
        if d["status"] == "downloading":
            # Only files we actually download get cleaned up, never ones that already existed.
            # Remember them before the cancel check, so a cancel right at the start cleans up too.
            self.temp_files.add(d.get("tmpfilename") or d.get("filename"))
            self.temp_files.add(d.get("filename"))
        self._check_cancel()
        info = d.get("info_dict") or {}
        self._set_item(info)

        vcodec, acodec = info.get("vcodec"), info.get("acodec")
        if vcodec == "none":
            stage = AUDIO
        elif acodec == "none":
            stage = VIDEO
        else:
            stage = FILE

        # Video+audio downloads come as two files, one after the other.
        name = d.get("filename")
        if name not in self.parts:
            self.parts.append(name)
            if len(self.parts) == 1:
                self.expected_parts = 2 if stage == VIDEO else 1
        index = min(self.parts.index(name), self.expected_parts - 1)
        weights = [0.85, 0.15] if self.expected_parts == 2 else [1.0]

        if d["status"] == "downloading":
            if d.get("fragment_count"):  # more stable than byte estimates for streams
                part = (d.get("fragment_index") or 0) / d["fragment_count"]
            elif d.get("total_bytes") or d.get("total_bytes_estimate"):
                part = (d.get("downloaded_bytes") or 0) / (d.get("total_bytes") or d["total_bytes_estimate"])
            else:
                part = 0.0
        elif d["status"] == "finished":
            part = 1.0
        else:
            return

        fraction = _DOWNLOAD_SHARE * (sum(weights[:index]) + weights[index] * min(part, 1.0))
        self.item_fraction = max(self.item_fraction, fraction)  # never go backwards
        self.emit(stage, d.get("speed"), d.get("eta"))

    def postprocessor_hook(self, d):
        stage = _PP_STAGES.get(d.get("postprocessor"))
        if stage is None:
            return
        if d["status"] == "started":
            self._check_cancel()
            self._set_item(d.get("info_dict") or {})
            self.item_fraction = max(self.item_fraction, _DOWNLOAD_SHARE + 0.02)
            self.emit(stage)
        elif d["status"] == "finished":
            self.item_fraction = max(self.item_fraction, 0.97)
            self.emit(stage)

    def post_hook(self, filename):
        # Called once per item with the final file, after all ffmpeg work.
        self.final_files.append(filename)
        self.item_fraction = 1.0
        self.emit(DONE)

    def cleanup(self):
        """After a failure or cancel, remove what this job downloaded but didn't finish:
        X.part, X.ytdl, X.part-FragN.part, and finished parts not yet merged/converted."""
        for name in filter(None, self.temp_files):
            base = name[:-len(".part")] if name.endswith(".part") else name
            leftovers = [base] + [
                p for p in glob.glob(glob.escape(base) + ".*")
                if ".part" in p[len(base):] or p.endswith(".ytdl")
            ]
            for path in leftovers:
                if os.path.exists(path) and path not in self.final_files:
                    try:
                        os.remove(path)
                    except OSError:
                        pass


def _probe(path):
    """Return (video codec, audio codec, pixel format, duration in seconds) of a file."""
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "stream=codec_type,codec_name,pix_fmt:format=duration",
         "-of", "json", path],
        capture_output=True, text=True, creationflags=_HIDE_CONSOLE,
    )
    data = json.loads(out.stdout or "{}")
    streams = data.get("streams", [])
    video = next((s for s in streams if s.get("codec_type") == "video"), {})
    audio = next((s for s in streams if s.get("codec_type") == "audio"), {})
    try:
        duration = float(data.get("format", {}).get("duration"))
    except (TypeError, ValueError):
        duration = None
    return video.get("codec_name"), audio.get("codec_name"), video.get("pix_fmt"), duration


class QuickTimePP(PostProcessor):
    """Make the MP4 play in QuickTime and on iPhone: re-encode VP9/AV1 video into H.264
    and Opus audio into AAC. Tracks that already fit are copied as they are."""

    def __init__(self, job, downloader=None):
        super().__init__(downloader)
        self.job = job

    def run(self, info):
        path = info["filepath"]
        vcodec, acodec, pix_fmt, duration = _probe(path)
        video_ok = vcodec is None or (vcodec in _QUICKTIME_VIDEO and pix_fmt in (None, "yuv420p", "yuvj420p"))
        audio_ok = acodec is None or acodec in _QUICKTIME_AUDIO
        if video_ok and audio_ok:
            return [], info

        temp = os.path.splitext(path)[0] + ".quicktime.mp4"
        command = ["ffmpeg", "-y", "-v", "error", "-nostats", "-progress", "pipe:1", "-i", path, "-map", "0:v:0?", "-map", "0:a:0?"]
        command += ["-c:v", "copy"] if video_ok else ["-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p"]
        command += ["-c:a", "copy"] if audio_ok else ["-c:a", "aac", "-b:a", "192k"]
        command += ["-movflags", "+faststart", temp]

        duration = duration or info.get("duration")
        # Re-encoding can take longer than the download, so the bar shows it from 0 to 100% on its own.
        self.job.emit(RECODE, percent=0)
        process = subprocess.Popen(
            command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, creationflags=_HIDE_CONSOLE,
        )
        try:
            done_seconds, speed = 0.0, None
            for line in process.stdout:
                if self.job.cancel_event.is_set():
                    raise Cancelled()
                key, _, value = line.strip().partition("=")
                if key == "out_time_us" and value.isdigit():
                    done_seconds = int(value) / 1e6
                elif key == "speed" and value.endswith("x"):
                    try:
                        speed = float(value[:-1])
                    except ValueError:
                        pass
                elif key == "progress" and duration:  # ffmpeg ends each report with this line
                    eta = (duration - done_seconds) / speed if speed else None
                    self.job.emit(RECODE, eta=eta, percent=min(done_seconds / duration, 1.0) * 100)
            process.wait()
            if process.returncode != 0:
                raise DownloadFailed("ffmpeg", f"ffmpeg failed: {process.stderr.read().strip()[-300:]}")
        except BaseException as e:
            process.kill()
            process.wait()
            if os.path.exists(temp):
                os.remove(temp)
            # Cancelled: also drop the not-yet-compatible MP4 if this job just downloaded it.
            if isinstance(e, Cancelled) and self.job.temp_files and os.path.exists(path):
                os.remove(path)
            raise
        os.replace(temp, path)
        self.job.item_fraction = max(self.job.item_fraction, 0.97)
        return [], info


def download(
    url,
    audio_only=False,
    output_folder=DEFAULT_OUTPUT,
    on_progress: Optional[Callable[[Progress], None]] = None,
    with_mp3=False,
    max_res=None,
    cookies_from_browser=None,
    cancel_event: Optional[threading.Event] = None,
    quicktime=False,
) -> Result:
    """Download a video (MP4) or its audio (MP3) from any site yt-dlp supports.

    with_mp3: when downloading video, also keep a separate MP3 of the audio.
    max_res: maximum video height (e.g. 1080).
    cookies_from_browser: 'chrome', 'firefox', 'edge'... to use that browser's login
        (Instagram often needs this).
    cancel_event: set it from another thread to stop the download.
    quicktime: make the video play in QuickTime and on iPhone (H.264 + AAC). Picks H.264
        when the site has it, otherwise re-encodes, which is slow for high resolutions.
        With max_res=None ("best") it takes the best H.264 instead of re-encoding 4K.
    """
    url = url.strip()
    if not url:
        raise DownloadFailed("unsupported", "No link given.")
    if shutil.which("ffmpeg") is None:
        raise DownloadFailed("ffmpeg", "ffmpeg isn't installed or isn't in PATH.")

    output_folder = os.path.expanduser(output_folder)
    os.makedirs(output_folder, exist_ok=True)
    job = _Job(on_progress, cancel_event)

    if audio_only:
        format_opts = {"format": "ba/b"}
    else:
        resolution = f"res:{max_res}" if max_res else "res"
        if quicktime and not max_res:
            # "Best" in QuickTime mode: the best H.264 there is, so 4K VP9 isn't re-encoded for ages.
            format_sort = ["vcodec:h264", resolution, "acodec:aac"]
        else:
            # Highest resolution first; at equal resolution prefer the most compatible codecs.
            format_sort = [resolution, "vcodec:h264", "acodec:aac"]
        format_opts = {
            "format": "bv*+ba/b",
            "format_sort": format_sort,
            "merge_output_format": "mp4",
            "postprocessors": [{"key": "FFmpegVideoRemuxer", "preferedformat": "mp4"}],
            "keepvideo": with_mp3,  # keep the MP4 when the MP3 is extracted from it
        }

    options = {
        # The id keeps names unique: Instagram titles are often just "Video by <user>".
        "outtmpl": os.path.join(output_folder, "%(title).80B [%(id)s].%(ext)s"),
        "windowsfilenames": True,
        "noplaylist": True,  # a video opened from a playlist downloads just that video
        "progress_hooks": [job.progress_hook],
        "postprocessor_hooks": [job.postprocessor_hook],
        "post_hooks": [job.post_hook],
        "logger": _Quiet(),
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        **format_opts,
    }
    if cookies_from_browser:
        options["cookiesfrombrowser"] = (cookies_from_browser,)

    job.emit(LOOKING)
    try:
        with yt_dlp.YoutubeDL(options) as ydl:
            # Added here rather than in the options, so they run in this order:
            # QuickTime fix on the finished MP4 first, then the MP3 is taken from it.
            if quicktime and not audio_only:
                ydl.add_post_processor(QuickTimePP(job))
            if audio_only or with_mp3:
                ydl.add_post_processor(FFmpegExtractAudioPP(ydl, preferredcodec="mp3", preferredquality=MP3_QUALITY))
            ydl.download([url])
    except KeyboardInterrupt:
        job.cleanup()
        raise
    except Cancelled:
        job.cleanup()
        raise DownloadFailed("cancelled", "Cancelled.")
    except YtDlpDownloadError as e:
        job.cleanup()
        if isinstance(e.exc_info[1] if e.exc_info else None, Cancelled):
            raise DownloadFailed("cancelled", "Cancelled.")
        message = _clean_message(str(e))
        raise DownloadFailed(_classify(str(e)), message) from e
    except DownloadFailed:
        job.cleanup()
        raise
    except Exception as e:
        job.cleanup()
        raise DownloadFailed(_classify(str(e)), str(e)) from e

    files = list(job.final_files)
    if with_mp3 and not audio_only:
        # keepvideo leaves the MP4 next to the MP3; yt-dlp only reports the MP3.
        for path in job.final_files:
            video = os.path.splitext(path)[0] + ".mp4"
            if os.path.exists(video) and video not in files:
                files.append(video)
    return Result(files=files)
