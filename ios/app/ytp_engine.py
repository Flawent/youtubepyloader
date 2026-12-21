"""Download engine for the iPhone app. Runs inside the app's embedded Python.

iOS apps can't start other programs, so there is no ffmpeg here. Instead:
- only formats iOS can play are chosen (H.264/HEVC video, AAC audio);
- video and audio are downloaded as two separate files, and the Swift side
  (MediaMerger.swift) puts them together with AVFoundation.

Swift calls run(job_json, emit_address, cancel_address):
- job_json: {"url", "audio_only", "max_res", "work_dir", "cookies_file"}
- emit_address: address of a C function void emit(const char *json), used for progress
- cancel_address: address of a C function int should_cancel(void)
and gets back a JSON string:
  {"ok": true, "items": [{"title", "id", "parts": [{"path", "kind": "video"|"audio"|"both"}]}]}
  {"ok": false, "kind": "...", "message": "..."}
"""

import copy
import ctypes
import json
import os
import sys
import traceback

_EMIT_TYPE = ctypes.CFUNCTYPE(None, ctypes.c_char_p)
_CANCEL_TYPE = ctypes.CFUNCTYPE(ctypes.c_int)

# Formats iOS (AVFoundation, Photos) can play. "?" also lets through formats whose codec is unknown.
_VIDEO_OK = "[vcodec~=?'^(avc|h264|hvc|hev|h265)']"
_AUDIO_OK = "[acodec~=?'^(mp4a|aac)']"


class Cancelled(Exception):
    pass


class Failed(Exception):
    def __init__(self, kind, message):
        super().__init__(message)
        self.kind = kind


def _setup_certificates():
    # iOS Python has no system CA bundle; certifi ships one.
    try:
        import certifi
        os.environ.setdefault("SSL_CERT_FILE", certifi.where())
    except ImportError:
        pass


def _clean_message(message):
    message = message.removeprefix("ERROR: ")
    for marker in (" (caused by", "; please report", ". Confirm you are on the latest"):
        message = message.split(marker)[0]
    return message.strip()


def _classify(message):
    text = message.lower()
    if "requested format is not available" in text:
        return "incompatible"
    if "unsupported url" in text or "is not a valid url" in text:
        return "unsupported"
    if any(s in text for s in ("login", "log in", "sign in", "cookies", "rate-limit", "rate limit")):
        return "login"
    if any(s in text for s in ("private", "unavailable", "removed", "does not exist", "not available",
                                "http error 404", "not found")):
        return "unavailable"
    if any(s in text for s in ("timed out", "connection", "connect", "network", "getaddrinfo", "resolve", "proxy")):
        return "network"
    return "other"


class _Quiet:
    def debug(self, msg):
        pass

    info = warning = debug

    def error(self, msg):
        pass


class _Job:
    def __init__(self, job, emit, should_cancel):
        self.job = job
        self._emit = emit
        self._should_cancel = should_cancel
        self.item = 1
        self.items = 1
        self.part = 0
        self.weights = [1.0]
        self.part_fraction = 0.0
        self.title = ""

    def check_cancel(self):
        if self._should_cancel():
            raise Cancelled()

    def emit(self, stage, speed=None, eta=None):
        item_fraction = sum(self.weights[:self.part]) + self.weights[self.part] * self.part_fraction
        percent = (self.item - 1 + min(item_fraction, 1.0)) / max(self.items, 1) * 100
        self._emit(json.dumps({
            "type": "progress", "percent": round(percent, 1), "stage": stage, "title": self.title,
            "item": self.item, "items": self.items, "speed": speed, "eta": eta,
        }).encode())

    def progress_hook(self, d):
        self.check_cancel()
        if d["status"] == "downloading":
            if d.get("fragment_count"):
                fraction = (d.get("fragment_index") or 0) / d["fragment_count"]
            elif d.get("total_bytes") or d.get("total_bytes_estimate"):
                fraction = (d.get("downloaded_bytes") or 0) / (d.get("total_bytes") or d["total_bytes_estimate"])
            else:
                fraction = 0.0
        elif d["status"] == "finished":
            fraction = 1.0
        else:
            return
        self.part_fraction = max(self.part_fraction, min(fraction, 1.0))  # never go backwards
        info = d.get("info_dict") or {}
        if info.get("vcodec") == "none":
            stage = "audio"
        elif info.get("acodec") == "none":
            stage = "video"
        else:
            stage = "file"
        self.emit(stage, d.get("speed"), d.get("eta"))


def _options(job, **extra):
    options = {
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "logger": _Quiet(),
        "noplaylist": True,
        "windowsfilenames": True,
        "ffmpeg_location": "/nonexistent",  # make sure yt-dlp never tries to run ffmpeg
    }
    if job.get("cookies_file") and os.path.exists(job["cookies_file"]):
        options["cookiefile"] = job["cookies_file"]
    options.update(extra)
    return options


def _format_options(job):
    if job.get("audio_only"):
        # A separate AAC track if there is one, else a video file whose audio Swift extracts.
        return {"format": f"ba{_AUDIO_OK}/b{_AUDIO_OK}"}
    max_res = job.get("max_res")
    return {
        "format": f"bv*{_VIDEO_OK}+ba{_AUDIO_OK}/b{_VIDEO_OK}{_AUDIO_OK}/b{_VIDEO_OK}",
        "format_sort": [f"res:{max_res}" if max_res else "res", "vcodec:h264", "acodec:aac"],
    }


def _resolve(ydl, url):
    """Return the unprocessed info of each video (one, or several for a playlist)."""
    info = ydl.extract_info(url, download=False, process=False)
    if info.get("_type") not in ("playlist", "multi_video"):
        return [_full(ydl, info)]
    videos = []
    for entry in info.get("entries") or []:
        if entry:
            videos.append(_full(ydl, entry))
    return videos


def _full(ydl, info):
    if info.get("_type") in ("url", "url_transparent"):
        return ydl.extract_info(info["url"], download=False, process=False, ie_key=info.get("ie_key"))
    return info


def _download(job, emit, should_cancel):
    import yt_dlp

    state = _Job(job, emit, should_cancel)
    state.emit("looking")
    work_dir = job["work_dir"]
    os.makedirs(work_dir, exist_ok=True)
    format_opts = _format_options(job)

    with yt_dlp.YoutubeDL(_options(job, **format_opts)) as chooser:
        videos = _resolve(chooser, job["url"])
        state.items = len(videos)
        results = []
        for number, raw in enumerate(videos, start=1):
            state.check_cancel()
            state.item, state.part, state.part_fraction = number, 0, 0.0
            # Let yt-dlp pick the formats without downloading anything...
            chosen = chooser.process_ie_result(copy.deepcopy(raw), download=False)
            parts = chosen.get("requested_formats") or [chosen]
            state.title = chosen.get("title") or ""
            state.weights = [0.85, 0.15] if len(parts) == 2 else [1.0 / len(parts)] * len(parts)

            # ...then download each chosen format on its own (yt-dlp would refuse to merge without ffmpeg).
            files = []
            for index, part in enumerate(parts):
                state.part, state.part_fraction = index, 0.0
                finished = []
                hooks = [state.progress_hook, lambda d: finished.append(d["filename"]) if d["status"] == "finished" else None]
                options = _options(
                    job, format=part["format_id"], progress_hooks=hooks,
                    outtmpl=os.path.join(work_dir, f"{number:03d}-{index}.%(ext)s"),
                )
                with yt_dlp.YoutubeDL(options) as ydl:
                    # Same cookies as the extraction: TikTok sets some while the page is read
                    # and answers 403 to a download without them.
                    ydl.cookiejar = chooser.cookiejar
                    ydl.process_ie_result(copy.deepcopy(raw), download=True)
                if not finished:
                    raise Failed("other", "Nothing was downloaded.")
                if part.get("vcodec") == "none":
                    kind = "audio"
                elif part.get("acodec") == "none":
                    kind = "video"
                else:
                    kind = "both"
                files.append({"path": finished[-1], "kind": kind})
            results.append({"title": state.title, "id": chosen.get("id") or "", "parts": files})
        return results


def run(job_json, emit_address, cancel_address):
    """Entry point called from Swift (through PythonBridge.c). Never raises."""
    emit = _EMIT_TYPE(emit_address)
    should_cancel = _CANCEL_TYPE(cancel_address)
    try:
        _setup_certificates()
        job = json.loads(job_json)
        items = _download(job, emit, should_cancel)
        return json.dumps({"ok": True, "items": items})
    except Cancelled:
        return json.dumps({"ok": False, "kind": "cancelled", "message": "Cancelled."})
    except Failed as e:
        return json.dumps({"ok": False, "kind": e.kind, "message": str(e)})
    except Exception as e:
        cause = e
        # yt-dlp wraps our Cancelled in its own DownloadError.
        exc_info = getattr(e, "exc_info", None)
        if exc_info and isinstance(exc_info[1], Cancelled):
            return json.dumps({"ok": False, "kind": "cancelled", "message": "Cancelled."})
        message = str(cause)
        traceback.print_exc(file=sys.stderr)  # goes to the Xcode console
        return json.dumps({"ok": False, "kind": _classify(message), "message": _clean_message(message)})


def version():
    import yt_dlp
    return yt_dlp.version.__version__
