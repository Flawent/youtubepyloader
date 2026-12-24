"""Download engine for the iPhone app. Runs inside the app's embedded Python.

iOS apps can't start other programs, so there is no ffmpeg here. Instead:
- only formats iOS can play are chosen (H.264/HEVC video, AAC audio);
- video and audio are downloaded as two separate files, and the Swift side
  (MediaMerger.swift) puts them together with AVFoundation.

Swift calls (through PythonBridge.c) one of these, each as f(json, emit_address, cancel_address):
- run:    {"url", "audio_only", "max_res", "work_dir", "cookies_file"} -> downloads
          {"ok": true, "items": [{"title", "id", "parts": [{"path", "kind": "video"|"audio"|"both"}]}]}
- probe:  {"url", "cookies_file"} -> what the link is, before downloading
          {"ok": true, "title", "thumbnail", "duration", "uploader", "count", "options": {...}}
- update: {} -> installs the newest yt-dlp from PyPI into the app's own folder
          {"ok": true, "updated": bool, "version", "restart": bool}
- about:  {} -> {"ok": true, "version", "pending"}
Errors are {"ok": false, "kind": "...", "message": "..."}.
emit_address is a C function void emit(const char *json), used for progress;
cancel_address a C function int should_cancel(void).
"""

import copy
import ctypes
import hashlib
import json
import os
import re
import shutil
import sys
import time
import traceback
import zipfile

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


# --- Engine updates -----------------------------------------------------------------
# The app comes with a yt-dlp, but sites change often. update() puts the newest yt-dlp from
# PyPI into the app's own writable folder, which is searched before the built-in one, so the
# phone gets the fix without a rebuild. It's pure Python, nothing else is downloaded.

def _engine_dir():
    return os.environ.get("YTP_ENGINE_DIR") or os.path.join(
        os.path.expanduser("~"), "Library", "Application Support", "ytp-engine")


def _version_tuple(text):
    return tuple(int(part) for part in re.findall(r"\d+", text or ""))


def _read_version(package_dir):
    try:
        with open(os.path.join(package_dir, "version.py"), encoding="utf-8") as f:
            match = re.search(r"__version__\s*=\s*['\"]([^'\"]+)", f.read())
    except OSError:
        return None
    return match.group(1) if match else None


def _load_state():
    try:
        with open(os.path.join(_engine_dir(), "state.json"), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def _save_state(state):
    path = os.path.join(_engine_dir(), "state.json")
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(state, f)
    os.replace(path + ".tmp", path)


def _activate_update():
    """Put an installed update first on sys.path, if it's newer than the built-in yt-dlp."""
    import importlib.util
    spec = importlib.util.find_spec("yt_dlp")  # finds the built-in one without importing it
    bundled = _read_version(os.path.dirname(spec.origin)) if spec and spec.origin else None
    active = None
    root = _engine_dir()
    state = _load_state()
    folder = state.get("folder")
    if folder and os.path.isdir(os.path.join(root, folder, "yt_dlp")) \
            and _version_tuple(state.get("version")) > _version_tuple(bundled):
        sys.path.insert(0, os.path.join(root, folder))
        active = state.get("version")
    else:
        folder = None
    # Old updates (kept until now because the last run still used them) go away.
    if os.path.isdir(root):
        for name in os.listdir(root):
            if name != folder and name != "state.json" and os.path.isdir(os.path.join(root, name)):
                shutil.rmtree(os.path.join(root, name), ignore_errors=True)
    return bundled, active


_BUNDLED_VERSION, _ACTIVE_VERSION = _activate_update()


def _yt_dlp():
    try:
        import yt_dlp
    except Exception:
        if _ACTIVE_VERSION is None:
            raise
        # A broken update: forget it, the built-in yt-dlp is used after a restart.
        _save_state({})
        raise Failed("restart", "The updated yt-dlp doesn't start; it was switched off.")
    return yt_dlp


def _loaded_version():
    module = sys.modules.get("yt_dlp")
    if module is not None:
        return module.version.__version__
    return _ACTIVE_VERSION or _BUNDLED_VERSION


def _https_get(url, timeout=30):
    import ssl
    import urllib.request
    context = ssl.create_default_context(cafile=os.environ.get("SSL_CERT_FILE"))
    request = urllib.request.Request(url, headers={"User-Agent": "myawloader"})
    return urllib.request.urlopen(request, timeout=timeout, context=context)


def _pypi(name, version=None):
    url = f"https://pypi.org/pypi/{name}/{version}/json" if version else f"https://pypi.org/pypi/{name}/json"
    with _https_get(url) as response:
        return json.load(response)


def _required_version(release, name):
    """The exact version of `name` that a release pins (yt-dlp pins its yt-dlp-ejs)."""
    for requirement in release["info"].get("requires_dist") or []:
        match = re.match(r"\s*([A-Za-z0-9._-]+)\s*\(?\s*==\s*([^\s;,)]+)", requirement)
        if match and re.sub(r"[-_.]+", "-", match.group(1).lower()) == name:
            return match.group(2)
    return None


def _wheel(release):
    for file in release["urls"]:
        if file.get("packagetype") == "bdist_wheel" and file["filename"].endswith("-py3-none-any.whl"):
            return file
    raise Failed("other", f"No pure-Python wheel of {release['info']['name']}")


def _fetch(file, folder, should_cancel):
    digest = hashlib.sha256()
    path = os.path.join(folder, os.path.basename(file["filename"]))
    with _https_get(file["url"], timeout=60) as response, open(path, "wb") as out:
        while chunk := response.read(1 << 16):
            if should_cancel():
                raise Cancelled()
            digest.update(chunk)
            out.write(chunk)
    if digest.hexdigest() != file["digests"]["sha256"]:
        raise Failed("network", f"{file['filename']} arrived damaged")
    return path


def _update(job, emit, should_cancel):
    def progress(percent, stage):
        emit(json.dumps({"type": "progress", "percent": round(percent, 1), "stage": stage}).encode())

    progress(0, "checking")
    current = _ACTIVE_VERSION or _BUNDLED_VERSION
    pending = _load_state().get("version")
    if _version_tuple(pending) > _version_tuple(current):
        current = pending  # already downloaded, waiting for a restart
    latest = _pypi("yt-dlp")
    newest = latest["info"]["version"]
    if _version_tuple(newest) <= _version_tuple(current):
        return {"ok": True, "updated": False, "version": current,
                "restart": _version_tuple(current) > _version_tuple(_loaded_version())}

    releases = [latest, _pypi("yt-dlp-ejs", _required_version(latest, "yt-dlp-ejs")),
                _pypi("yt-dlp-apple-webkit-jsi")]
    root = _engine_dir()
    os.makedirs(root, exist_ok=True)
    folder = f"yt-dlp-{newest}"
    target = os.path.join(root, folder)
    staging = target + ".tmp"
    shutil.rmtree(staging, ignore_errors=True)
    os.makedirs(staging)
    try:
        for number, release in enumerate(releases):
            progress(number / len(releases) * 40, "downloading")
            wheel = _fetch(_wheel(release), staging, should_cancel)
            with zipfile.ZipFile(wheel) as archive:
                archive.extractall(staging)
            os.remove(wheel)
        for name in os.listdir(staging):
            if name.endswith(".data"):  # man pages and the command-line script
                shutil.rmtree(os.path.join(staging, name))

        # Compile now, so the app doesn't compile yt-dlp in memory on every start.
        import py_compile
        sources = [os.path.join(where, name) for where, _, names in os.walk(staging)
                   for name in names if name.endswith(".py")]
        for number, source in enumerate(sources):
            if should_cancel():
                raise Cancelled()
            if number % 25 == 0:
                progress(40 + number / max(len(sources), 1) * 60, "installing")
            try:
                py_compile.compile(source, doraise=True)
            except py_compile.PyCompileError:
                pass  # left as source; Python compiles it when needed
        if not _read_version(os.path.join(staging, "yt_dlp")):
            raise Failed("other", "The downloaded yt-dlp looks incomplete")
        shutil.rmtree(target, ignore_errors=True)
        os.rename(staging, target)
    except BaseException:
        shutil.rmtree(staging, ignore_errors=True)
        raise
    # The folder in use now (if any) is removed at the next start, not now: this run may
    # still import parts of it.
    _save_state({"folder": folder, "version": newest})
    progress(100, "installing")
    return {"ok": True, "updated": True, "version": newest, "restart": True}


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


# The last probed link: its info and its cookies (TikTok needs them), reused by run()
# so pressing "download" right after the preview doesn't look the link up again.
_CACHE = {}
_CACHE_SECONDS = 10 * 60


def _cached(job):
    if _CACHE.get("url") == job["url"] and _CACHE.get("cookies_file") == job.get("cookies_file") \
            and time.time() - _CACHE["time"] < _CACHE_SECONDS:
        return _CACHE
    return None


def _size(parts, duration):
    total = 0
    for part in parts:
        size = part.get("filesize") or part.get("filesize_approx")
        if not size and part.get("tbr") and duration:
            size = part["tbr"] * 1000 / 8 * duration
        if not size:
            return None
        total += size
    return int(total)


def _probe(job, emit, should_cancel):
    yt_dlp = _yt_dlp()
    with yt_dlp.YoutubeDL(_options(job)) as ydl:
        info = ydl.extract_info(job["url"], download=False, process=False)
        if info.get("_type") in ("playlist", "multi_video"):
            entries = info.get("entries")
            count = info.get("playlist_count")
            if count is None and isinstance(entries, list):
                count = len(entries)
            return {"ok": True, "playlist": True, "title": info.get("title") or "", "count": count,
                    "uploader": info.get("uploader") or info.get("channel") or "",
                    "thumbnail": (info.get("thumbnails") or [{}])[-1].get("url")}
        info = _full(ydl, info)

        # What each choice in the app's quality menu would download, and how big it is.
        video = _format_options({})
        choices = [("0", None)] + [(str(h), h) for h in (1080, 720, 480, 360)]
        options, chosen_any = {}, None
        for key, height in choices + [("audio", None)]:
            if should_cancel():
                raise Cancelled()
            if key == "audio":
                spec = _format_options({"audio_only": True})
            else:
                spec = _format_options({"max_res": height}) if height else video
            ydl.params["format_sort"] = spec.get("format_sort", [])
            ydl.format_selector = ydl.build_format_selector(spec["format"])
            try:
                chosen = ydl.process_ie_result(copy.deepcopy(info), download=False)
            except Exception:
                continue  # nothing an iPhone can play at this setting
            chosen_any = chosen_any or chosen
            parts = chosen.get("requested_formats") or [chosen]
            sides = [side for side in (chosen.get("width"), chosen.get("height")) if side]
            options[key] = {"height": min(sides) if sides and key != "audio" else None,  # "720p" of a vertical video too
                            "size": _size(parts, chosen.get("duration"))}
        if chosen_any is None:
            raise Failed("incompatible", "Requested format is not available")

        _CACHE.clear()
        _CACHE.update(url=job["url"], cookies_file=job.get("cookies_file"), time=time.time(),
                      videos=[info], cookiejar=ydl.cookiejar)
        return {"ok": True, "playlist": False, "title": chosen_any.get("title") or "",
                "uploader": chosen_any.get("uploader") or chosen_any.get("channel") or "",
                "duration": chosen_any.get("duration"), "thumbnail": chosen_any.get("thumbnail"),
                "options": options}


def _download(job, emit, should_cancel):
    yt_dlp = _yt_dlp()

    state = _Job(job, emit, should_cancel)
    state.emit("looking")
    work_dir = job["work_dir"]
    os.makedirs(work_dir, exist_ok=True)
    format_opts = _format_options(job)

    with yt_dlp.YoutubeDL(_options(job, **format_opts)) as chooser:
        cached = _cached(job)
        if cached:
            chooser.cookiejar = cached["cookiejar"]
            videos = cached["videos"]
        else:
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


def _answer(work, arg_json, emit_address, cancel_address):
    """Run one call from Swift and turn any outcome into JSON. Never raises."""
    emit = _EMIT_TYPE(emit_address)
    should_cancel = _CANCEL_TYPE(cancel_address)
    try:
        _setup_certificates()
        return json.dumps(work(json.loads(arg_json or "{}"), emit, should_cancel))
    except Cancelled:
        return json.dumps({"ok": False, "kind": "cancelled", "message": "Cancelled."})
    except Failed as e:
        return json.dumps({"ok": False, "kind": e.kind, "message": str(e)})
    except Exception as e:
        # yt-dlp wraps our Cancelled in its own DownloadError.
        exc_info = getattr(e, "exc_info", None)
        if exc_info and isinstance(exc_info[1], Cancelled):
            return json.dumps({"ok": False, "kind": "cancelled", "message": "Cancelled."})
        message = str(e)
        traceback.print_exc(file=sys.stderr)  # goes to the Xcode console
        return json.dumps({"ok": False, "kind": _classify(message), "message": _clean_message(message)})


def run(job_json, emit_address, cancel_address):
    return _answer(lambda job, emit, cancel: {"ok": True, "items": _download(job, emit, cancel)},
                   job_json, emit_address, cancel_address)


def probe(job_json, emit_address, cancel_address):
    return _answer(_probe, job_json, emit_address, cancel_address)


def update(job_json, emit_address, cancel_address):
    return _answer(_update, job_json, emit_address, cancel_address)


def about(job_json, emit_address, cancel_address):
    def work(job, emit, should_cancel):
        pending = _load_state().get("version")
        loaded = _loaded_version()
        return {"ok": True, "version": loaded,
                "pending": pending if _version_tuple(pending) > _version_tuple(loaded) else None}
    return _answer(work, job_json, emit_address, cancel_address)
