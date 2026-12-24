"""myawloader, the console version (the window version is gui.py).

Run without arguments for interactive mode, or pass a link and options:

    python ytdownloader.py https://youtu.be/... --audio-only
    python ytdownloader.py https://www.tiktok.com/@user/video/... --with-mp3
    python ytdownloader.py https://www.instagram.com/reel/... --cookies-from-browser firefox

Add --plain for messages without the cute bits.
"""

import argparse
import sys

import downloader as dl

STAGE_TEXT = {
    dl.LOOKING: "Looking for the video...",
    dl.VIDEO: "Downloading video",
    dl.AUDIO: "Downloading audio",
    dl.FILE: "Downloading",
    dl.MERGING: "Merging video and audio",
    dl.MP3: "Converting to MP3",
    dl.REMUX: "Packing into MP4",
    dl.RECODE: "Re-encoding for QuickTime",
    dl.DONE: "Finishing",
}

# The few messages that have a cute side; --plain picks the plain one.
MESSAGES = {
    "y_or_n": ("Type 'y' or 'n', pls!", "Type 'y' or 'n'."),
    "done": ("Done! ♡⸜(˶˃ ᵕ ˂˶)⸝♡ Saved:", "Done! Saved:"),
    "error": ("An error occurred. :( {error}", "An error occurred: {error}"),
}
kawaii = True


def say(key, **values):
    cute, plain = MESSAGES[key]
    return (cute if kawaii else plain).format(**values)


HINTS = {
    "ffmpeg": "Get ffmpeg from https://ffmpeg.org/download.html and make sure it's in PATH.",
    "login": "Try --cookies-from-browser firefox (or chrome, edge...) with a browser where you're logged in.",
}


def ask_yes_no(question):
    """Keep asking until the user answers y or n (any case, 'yes'/'no' work too)."""
    while True:
        answer = input(f"{question} y/n: ").strip().lower()
        if answer in ("y", "yes"):
            return True
        if answer in ("n", "no"):
            return False
        print(say("y_or_n"))


def print_progress(p):
    width = 30
    filled = int(width * p.percent / 100)
    bar = "#" * filled + "-" * (width - filled)
    item = f" ({p.item}/{p.items})" if p.items > 1 else ""
    text = f"{STAGE_TEXT.get(p.stage, '')}{item}"
    print(f"\r[{bar}] {p.percent:5.1f}%  {text:<35}", end="", flush=True)


def parse_args():
    parser = argparse.ArgumentParser(description="myawloader: download videos or audio from YouTube, TikTok and Instagram.")
    parser.add_argument("--version", action="version", version=f"myawloader {dl.__version__}")
    parser.add_argument("url", nargs="?", help="video or playlist link (asked interactively if omitted)")
    parser.add_argument("-o", "--output", default=dl.DEFAULT_OUTPUT, help=f"folder to save to (default: {dl.DEFAULT_OUTPUT})")
    parser.add_argument("-a", "--audio-only", action="store_true", help="download only the audio as MP3")
    parser.add_argument("--with-mp3", action="store_true", help="also save the audio as a separate MP3")
    parser.add_argument("-r", "--max-res", type=int, metavar="P", help="max video height, e.g. 720 or 1080")
    parser.add_argument("--quicktime", action="store_true",
                        help="make the video play in QuickTime / on iPhone (H.264 + AAC); may re-encode, which is slow")
    parser.add_argument("--cookies-from-browser", metavar="BROWSER",
                        help="use your login from this browser (firefox, chrome, edge...); Instagram often needs it")
    parser.add_argument("--plain", action="store_true", help="plain messages, without emoticons")
    return parser.parse_args()


def main():
    global kawaii
    args = parse_args()
    kawaii = not args.plain
    interactive = args.url is None
    code = 0
    try:
        url, audio_only, with_mp3 = args.url, args.audio_only, args.with_mp3
        if interactive:
            url = input("Insert your YouTube / TikTok / Instagram link: ").strip()
            audio_only = ask_yes_no("Download only audio?")
            if not audio_only:
                with_mp3 = ask_yes_no("Want to have audio separately as MP3 too?")
            print()

        result = dl.download(
            url, audio_only=audio_only, output_folder=args.output, on_progress=print_progress,
            with_mp3=with_mp3, max_res=args.max_res, cookies_from_browser=args.cookies_from_browser,
            quicktime=args.quicktime,
        )
        print("\n\n" + say("done"))
        for path in result.files:
            print(f"  {path}")
    except KeyboardInterrupt:
        print("\nCancelled.")
        return 130
    except dl.DownloadFailed as e:
        print("\n\n" + say("error", error=e))
        if e.kind in HINTS:
            print(HINTS[e.kind])
        code = 1

    if interactive:
        # Keep the window open when the script was started by double-click.
        input("\nPress Enter to exit...")
    return code


if __name__ == "__main__":
    sys.exit(main())
