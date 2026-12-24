"""myawloader, the window version: tabs for YouTube / TikTok / Instagram, a link field,
two pink buttons and a progress bar. Run it with:  python gui.py   (or double-click gui.pyw on Windows)

All the texts live in texts.py, in a cute and a plain style (the UwU switch in the corner).
"""

import json
import os
import queue
import subprocess
import sys
import threading
from tkinter import filedialog

import customtkinter as ctk

import downloader as dl
import texts
from texts import Text

# ---------- look ----------

BG = "#000000"
FIELD = "#151515"
FIELD_BORDER = "#2a2a2a"
TRACK = "#262626"
PINK = "#FFB7D5"
PINK_HOVER = "#FF9DC8"
PINK_TEXT = "#3B0F26"      # dark text on pink buttons
PINK_DISABLED = "#5c4450"
TEXT = "#F7E8F0"
MUTED = "#8C7C85"
ERROR = "#FF8FA8"

TABS = {"youtube": "YouTube", "tiktok": "TikTok", "instagram": "Instagram"}

BROWSERS = ["не использовать", "firefox", "chrome", "edge", "brave", "opera", "safari"]

# Video quality menu: key -> maximum height (None = the best there is). The keys are also
# the menu labels, except "best", whose label comes from texts.py.
# If a video has nothing at or below the chosen height, the closest one above is used.
QUALITIES = {
    "best": None,
    "2160p (4K)": 2160,
    "1440p": 1440,
    "1080p": 1080,
    "720p": 720,
    "480p": 480,
    "360p": 360,
}

CONFIG_PATH = os.path.join(os.path.expanduser("~"), ".myawloader.json")
OLD_CONFIG_PATH = os.path.join(os.path.expanduser("~"), ".youtubepyloader.json")  # before the rename

# On Windows/Linux, Ctrl+V etc. don't work in Tk when a non-Latin layout (e.g. Russian)
# is active, because the key comes in as a Cyrillic letter. Match by physical key instead.
if sys.platform == "win32":
    _SHORTCUT_KEYCODES = {86: "<<Paste>>", 67: "<<Copy>>", 88: "<<Cut>>", 65: "<<SelectAll>>"}
elif sys.platform.startswith("linux"):
    _SHORTCUT_KEYCODES = {55: "<<Paste>>", 54: "<<Copy>>", 53: "<<Cut>>", 38: "<<SelectAll>>"}
else:
    _SHORTCUT_KEYCODES = {}


def load_config():
    # Settings saved before the rename are picked up from the old file (and then saved to the new one).
    for path in (CONFIG_PATH, OLD_CONFIG_PATH):
        try:
            with open(path, encoding="utf-8") as f:
                config = json.load(f)
        except (OSError, ValueError):
            continue
        if isinstance(config, dict):
            return config
    return {}


def save_config(config):
    try:
        with open(CONFIG_PATH, "w", encoding="utf-8") as f:
            json.dump(config, f, ensure_ascii=False, indent=2)
    except OSError:
        pass


def open_folder(path):
    if sys.platform == "win32":
        os.startfile(path)
    elif sys.platform == "darwin":
        subprocess.Popen(["open", path])
    else:
        subprocess.Popen(["xdg-open", path])


def short_path(path):
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path.startswith(home) else path


def human_speed(bytes_per_second):
    if not bytes_per_second:
        return ""
    mb = bytes_per_second / 1024 / 1024
    return f"{mb:.1f} МБ/с" if mb >= 1 else f"{bytes_per_second / 1024:.0f} КБ/с"


def human_eta(seconds):
    if seconds is None:
        return ""
    minutes, seconds = divmod(int(seconds), 60)
    return f"осталось {minutes}:{seconds:02d}"


class App(ctk.CTk):
    def __init__(self):
        super().__init__(fg_color=BG)
        self.geometry("600x440")
        self.resizable(False, False)

        self.config_data = load_config()
        self.kawaii = bool(self.config_data.get("kawaii", True))
        self._translated = []  # (widget, option, texts key) to update when the style changes
        self._status = (Text("idle"), TEXT, "")
        self.output_folder = self.config_data.get("output_folder") or dl.DEFAULT_OUTPUT
        self.events = queue.Queue()
        self.worker = None
        self.cancel_event = None
        self.closing = False
        self.service = "youtube"

        self._build()
        self._apply_style()
        self.select_tab("youtube")
        self.after(50, self._poll_events)
        self.protocol("WM_DELETE_WINDOW", self._on_close)

    # ---------- layout ----------

    def _build(self):
        font = ctk.CTkFont(size=14)
        bold = ctk.CTkFont(size=15, weight="bold")

        # Tabs on top: our own buttons, so the selected one can be pink with dark text.
        tab_bar = ctk.CTkFrame(self, fg_color="transparent")
        tab_bar.pack(pady=(18, 0))
        self.tab_buttons = {}
        for key, label in TABS.items():
            button = ctk.CTkButton(
                tab_bar, text=label, width=130, height=34, corner_radius=17, font=bold,
                border_width=2, border_color=PINK, command=lambda k=key: self.select_tab(k),
            )
            button.pack(side="left", padx=6)
            self.tab_buttons[key] = button

        # The kawaii switch: on = cute texts with ^^ and UwU, off = plain texts. Remembered.
        self.kawaii_var = ctk.BooleanVar(value=self.kawaii)
        self.kawaii_switch = ctk.CTkSwitch(
            self, text="UwU", variable=self.kawaii_var, command=self._on_kawaii_change,
            font=ctk.CTkFont(size=12, weight="bold"), text_color=PINK, width=0,
            switch_width=34, switch_height=18, fg_color=TRACK, progress_color=PINK,
            button_color=TEXT, button_hover_color="#FFFFFF",
        )
        self.kawaii_switch.place(relx=1.0, x=-14, y=35, anchor="e")  # level with the tabs

        self.header = ctk.CTkLabel(self, text="", text_color=TEXT, font=ctk.CTkFont(size=26, weight="bold"))
        self.header.pack(pady=(18, 10))

        # Link field + paste button.
        link_row = ctk.CTkFrame(self, fg_color="transparent")
        link_row.pack(padx=40, fill="x")
        self.entry = ctk.CTkEntry(
            link_row, height=40, corner_radius=12, font=font, fg_color=FIELD,
            border_color=FIELD_BORDER, text_color=TEXT, placeholder_text_color=MUTED,
        )
        self.entry.pack(side="left", fill="x", expand=True)
        self.entry.bind("<Return>", lambda e: self.start(audio_only=False))
        self.entry.bind("<Control-KeyPress>", self._layout_independent_shortcuts)
        self.paste_button = ctk.CTkButton(
            link_row, width=90, height=40, corner_radius=12, font=font,
            fg_color=FIELD, hover_color=FIELD_BORDER, text_color=PINK, border_width=1,
            border_color=FIELD_BORDER, command=self.paste,
        )
        self.paste_button.pack(side="left", padx=(8, 0))
        self._translate(self.paste_button, "paste")

        # The two main buttons.
        button_row = ctk.CTkFrame(self, fg_color="transparent")
        button_row.pack(pady=(16, 0))
        style = dict(
            width=200, height=44, corner_radius=22, font=bold, fg_color=PINK, hover_color=PINK_HOVER,
            text_color=PINK_TEXT, text_color_disabled=PINK_TEXT,
        )
        self.video_button = ctk.CTkButton(button_row, command=lambda: self.start(False), **style)
        self.video_button.pack(side="left", padx=8)
        self._translate(self.video_button, "download_video")
        self.audio_button = ctk.CTkButton(button_row, command=lambda: self.start(True), **style)
        self.audio_button.pack(side="left", padx=8)
        self._translate(self.audio_button, "download_audio")

        # Options: video quality (always) and browser login (Instagram tab only).
        options_row = ctk.CTkFrame(self, fg_color="transparent")
        options_row.pack(pady=(14, 0))
        small_font = ctk.CTkFont(size=13)
        menu_style = dict(
            height=28, corner_radius=14, fg_color=FIELD, button_color=PINK, button_hover_color=PINK_HOVER,
            text_color=TEXT, text_color_disabled=MUTED, dropdown_fg_color=FIELD, dropdown_text_color=TEXT,
            dropdown_hover_color=FIELD_BORDER, font=small_font, dropdown_font=small_font,
        )
        quality_label = ctk.CTkLabel(options_row, text_color=MUTED, font=small_font)
        quality_label.pack(side="left", padx=(0, 8))
        self._translate(quality_label, "quality")
        self.quality_menu = ctk.CTkOptionMenu(
            options_row, values=list(QUALITIES), width=130, command=self._on_quality_change, **menu_style,
        )
        # Older versions saved the menu label ("лучшее ✧"), which ends up as "best" here.
        saved_quality = self.config_data.get("quality")
        self.quality = saved_quality if saved_quality in QUALITIES else "best"
        self.quality_menu.pack(side="left")

        # Off by default: most players (VLC, browsers, Windows) play VP9/AV1 just fine.
        self.quicktime_var = ctk.BooleanVar(value=bool(self.config_data.get("quicktime", False)))
        self.quicktime_box = ctk.CTkCheckBox(
            options_row, variable=self.quicktime_var, font=small_font,
            text_color=MUTED, fg_color=PINK, hover_color=PINK_HOVER, border_color=PINK,
            checkmark_color=PINK_TEXT, checkbox_width=20, checkbox_height=20, corner_radius=6,
            command=self._on_quicktime_change,
        )
        self.quicktime_box.pack(side="left", padx=(18, 0))
        self._translate(self.quicktime_box, "quicktime")

        # Instagram often refuses anonymous downloads, so it can use a browser's login.
        self.cookies_box = ctk.CTkFrame(self, fg_color="transparent")
        browser_label = ctk.CTkLabel(self.cookies_box, text_color=MUTED, font=small_font)
        browser_label.pack(side="left", padx=(0, 8))
        self._translate(browser_label, "browser")
        self.browser_menu = ctk.CTkOptionMenu(
            self.cookies_box, values=BROWSERS, width=150, command=self._on_browser_change, **menu_style,
        )
        self.browser_menu.set(self.config_data.get("browser") or BROWSERS[0])
        self.browser_menu.pack(side="left")

        # Status: text, bar with percent, detail line.
        status_area = ctk.CTkFrame(self, fg_color="transparent")
        status_area.pack(side="bottom", fill="x", padx=40, pady=(0, 14))

        folder_row = ctk.CTkFrame(status_area, fg_color="transparent")
        folder_row.pack(side="bottom", fill="x", pady=(12, 0))
        self.folder_label = ctk.CTkLabel(folder_row, text="", text_color=MUTED, font=ctk.CTkFont(size=12), anchor="w")
        self.folder_label.pack(side="left")
        small = dict(width=10, height=22, fg_color="transparent", hover_color=FIELD, text_color=PINK, font=ctk.CTkFont(size=12, underline=True))
        open_button = ctk.CTkButton(folder_row, command=lambda: open_folder(self.output_folder), **small)
        open_button.pack(side="right")
        self._translate(open_button, "open_folder")
        change_button = ctk.CTkButton(folder_row, command=self.choose_folder, **small)
        change_button.pack(side="right", padx=(0, 6))
        self._translate(change_button, "change_folder")

        self.detail_label = ctk.CTkLabel(status_area, text="", text_color=MUTED, font=ctk.CTkFont(size=12), anchor="w")
        self.detail_label.pack(side="bottom", fill="x", pady=(4, 0))

        bar_row = ctk.CTkFrame(status_area, fg_color="transparent")
        bar_row.pack(side="bottom", fill="x")
        self.bar = ctk.CTkProgressBar(bar_row, height=16, corner_radius=8, fg_color=TRACK, progress_color=TRACK)
        self.bar.set(0)
        self.bar.pack(side="left", fill="x", expand=True)
        self.percent_label = ctk.CTkLabel(bar_row, text="0%", width=52, text_color=PINK, font=bold, anchor="e")
        self.percent_label.pack(side="left")

        status_row = ctk.CTkFrame(status_area, fg_color="transparent", height=30)
        status_row.pack(side="bottom", fill="x", pady=(0, 6))
        status_row.pack_propagate(False)  # keep the height when the cancel button hides
        self.status_label = ctk.CTkLabel(status_row, text="", text_color=TEXT, font=font, anchor="w")
        self.status_label.pack(side="left", fill="x", expand=True)
        # Shown only while downloading.
        self.cancel_button = ctk.CTkButton(
            status_row, width=96, height=28, corner_radius=14, font=small_font,
            fg_color="transparent", hover_color=FIELD, text_color=PINK, border_width=2, border_color=PINK,
            command=self.cancel,
        )
        self._translate(self.cancel_button, "cancel")
        self.bind("<Escape>", lambda e: self.cancel())

    # ---------- texts: cute or plain ----------

    def word(self, key, **values):
        return texts.lookup(self.kawaii, key, **values)

    def _translate(self, widget, key, option="text"):
        """Remember that this widget shows this text, so it can change with the style."""
        self._translated.append((widget, option, key))

    def _apply_style(self):
        """Show every text in the current style (cute or plain)."""
        self.title(self.word("title", version=dl.__version__))
        self.kawaii_switch.configure(text_color=PINK if self.kawaii else MUTED)
        for widget, option, key in self._translated:
            widget.configure(**{option: self.word(key)})
        self.quality_menu.configure(values=[self._quality_label(k) for k in QUALITIES])
        self.quality_menu.set(self._quality_label(self.quality))
        self._update_folder_label()
        self._update_tab_texts()
        self._show_status()

    def _on_kawaii_change(self):
        self.kawaii = self.kawaii_var.get()
        self.config_data["kawaii"] = self.kawaii
        save_config(self.config_data)
        self._apply_style()

    def _quality_label(self, key):
        return self.word("quality_best") if key == "best" else key

    # ---------- tabs and small actions ----------

    def select_tab(self, key):
        self.service = key
        for name, button in self.tab_buttons.items():
            if name == key:
                button.configure(fg_color=PINK, hover_color=PINK_HOVER, text_color=PINK_TEXT)
            else:
                button.configure(fg_color="transparent", hover_color=FIELD, text_color=PINK)
        self._update_tab_texts()
        if key == "instagram":
            self.cookies_box.pack(after=self.quality_menu.master, pady=(10, 0))
        else:
            self.cookies_box.pack_forget()

    def _update_tab_texts(self):
        self.header.configure(text=self.word(f"header.{self.service}"))
        self.entry.configure(placeholder_text=self.word(f"placeholder.{self.service}"))

    def paste(self):
        try:
            text = self.clipboard_get().strip()
        except Exception:
            return
        self.entry.delete(0, "end")
        self.entry.insert(0, text)
        service = dl.detect_service(text)
        if service and service != self.service:
            self.select_tab(service)

    def _layout_independent_shortcuts(self, event):
        virtual_event = _SHORTCUT_KEYCODES.get(event.keycode)
        if virtual_event and event.keysym.lower() not in ("v", "c", "x", "a"):
            event.widget.event_generate(virtual_event)
            return "break"

    def choose_folder(self):
        folder = filedialog.askdirectory(initialdir=self.output_folder, title=self.word("choose_folder"))
        if folder:
            self.output_folder = folder
            self.config_data["output_folder"] = folder
            save_config(self.config_data)
            self._update_folder_label()

    def _update_folder_label(self):
        self.folder_label.configure(text=self.word("folder", path=short_path(self.output_folder)))

    def _on_quicktime_change(self):
        self.config_data["quicktime"] = self.quicktime_var.get()
        save_config(self.config_data)

    def _on_quality_change(self, label):
        self.quality = label if label in QUALITIES else "best"
        self.config_data["quality"] = self.quality
        save_config(self.config_data)

    def _on_browser_change(self, value):
        self.config_data["browser"] = value
        save_config(self.config_data)

    def set_status(self, text, color=TEXT, detail=""):
        """text and detail: a Text (shown in the current style, redrawn when it changes) or a string."""
        self._status = (text, color, detail)
        self._show_status()

    def _show_status(self):
        text, color, detail = self._status
        self.status_label.configure(text=texts.render(text, self.kawaii), text_color=color)
        self.detail_label.configure(text=texts.render(detail, self.kawaii)[:90])

    def set_progress(self, percent):
        # At 0% the bar would still draw a small pink dot, so hide the color until it starts.
        self.bar.configure(progress_color=PINK if percent > 0 else TRACK)
        self.bar.set(percent / 100)
        self.percent_label.configure(text=f"{int(percent)}%")

    # ---------- downloading ----------

    def busy(self):
        return self.worker is not None and self.worker.is_alive()

    def cancel(self):
        if self.busy() and not self.cancel_event.is_set():
            self.cancel_event.set()
            self.cancel_button.configure(state="disabled")
            self.set_status(Text("cancelling"))

    def _set_busy(self, busy):
        """Lock the buttons and menus while downloading and show the cancel button."""
        state = "disabled" if busy else "normal"
        for button in (self.video_button, self.audio_button):
            button.configure(state=state, fg_color=PINK_DISABLED if busy else PINK)
        for widget in (self.quality_menu, self.browser_menu, self.quicktime_box):
            widget.configure(state=state)
        if busy:
            self.cancel_button.configure(state="normal")
            self.cancel_button.pack(side="right")
        else:
            self.cancel_button.pack_forget()

    def start(self, audio_only):
        if self.busy():
            return
        url = self.entry.get().strip()
        if not url:
            self.set_status(Text("no_link"), ERROR)
            return
        service = dl.detect_service(url)
        if service and service != self.service:
            self.select_tab(service)

        browser = self.browser_menu.get()
        cookies = browser if service == "instagram" and browser != BROWSERS[0] else None

        max_res = None if audio_only else QUALITIES[self.quality]
        quicktime = self.quicktime_var.get()

        self._set_busy(True)
        self.set_progress(0)
        self.set_status(Text(f"stage.{dl.LOOKING}"))

        self.cancel_event = threading.Event()
        self.worker = threading.Thread(
            target=self._work, args=(url, audio_only, max_res, quicktime, cookies, self.cancel_event), daemon=True,
        )
        self.worker.start()

    def _work(self, url, audio_only, max_res, quicktime, cookies, cancel_event):
        """Runs in a background thread; talks to the window only through the queue."""
        try:
            result = dl.download(
                url, audio_only=audio_only, output_folder=self.output_folder,
                on_progress=lambda p: self.events.put(("progress", p)),
                max_res=max_res, quicktime=quicktime, cookies_from_browser=cookies, cancel_event=cancel_event,
            )
            self.events.put(("done", result))
        except dl.DownloadFailed as e:
            self.events.put(("error", e))
        except Exception as e:  # never leave the window stuck in "downloading"
            self.events.put(("error", dl.DownloadFailed("other", str(e))))

    def _poll_events(self):
        try:
            while True:
                kind, payload = self.events.get_nowait()
                getattr(self, f"_on_{kind}")(payload)
        except queue.Empty:
            pass
        if self.closing and not (self.worker and self.worker.is_alive()):
            self.destroy()
            return
        self.after(50, self._poll_events)

    def _on_progress(self, p):
        self.set_progress(p.percent)
        suffix = f"  ({p.item}/{p.items})" if p.items > 1 else ""
        detail = "  ·  ".join(x for x in (p.title[:45], human_speed(p.speed), human_eta(p.eta)) if x)
        self.set_status(Text(f"stage.{p.stage}", suffix), detail=detail)

    def _on_done(self, result):
        self._reset_buttons()
        self.set_progress(100)
        names = ", ".join(os.path.basename(f) for f in result.files) or self.word("saved_somewhere")
        self.set_status(Text("done"), detail=Text("saved", names=names))

    def _on_error(self, error):
        self._reset_buttons()
        self.set_progress(0)
        if error.kind == "cancelled":
            self.set_status(Text("error.cancelled"))
            return
        if error.kind == "login":
            detail = Text("login_hint.instagram" if self.service == "instagram" else "login_hint.other")
        else:
            detail = str(error).splitlines()[0]
        kind = error.kind if f"error.{error.kind}" in texts.CUTE else "other"
        self.set_status(Text(f"error.{kind}"), ERROR, detail)

    def _reset_buttons(self):
        self._set_busy(False)

    def _on_close(self):
        if self.busy():
            # Stop the download first so half-finished files get cleaned up.
            self.closing = True
            self.cancel_event.set()
            self.set_status(Text("closing"))
        else:
            self.destroy()


def main():
    ctk.set_appearance_mode("dark")
    App().mainloop()


if __name__ == "__main__":
    main()
