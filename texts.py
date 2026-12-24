"""Everything the window says, in two styles: cute (the default) and plain.

The kawaii switch in the top-right corner of the window picks the style.
A value is either a string or a list of strings (one is picked at random).
Strings may contain {placeholders} that the window fills in.
"""

import random

CUTE = {
    "title": "myawloader {version} ♡",
    "header.youtube": "YouTube ^^",
    "header.tiktok": "TikTok OwO",
    "header.instagram": "Instagram ✧",
    "placeholder.youtube": "вставь ссылку на YouTube UwU",
    "placeholder.tiktok": "вставь ссылку на TikTok ^^",
    "placeholder.instagram": "вставь ссылку на Instagram UwU",
    "paste": "вставить",
    "download_video": "Скачать видео ♡",
    "download_audio": "Скачать аудио ♪",
    "quality": "качество видео:",
    "quality_best": "лучшее ✧",
    "quicktime": "для QuickTime / iPhone",
    "browser": "вход через браузер:",
    "cancel": "✕ отмена",
    "folder": "папка: {path}",
    "open_folder": "открыть",
    "change_folder": "сменить",
    "choose_folder": "Куда сохранять? ^^",
    "saved": "сохранено: {names}",
    "saved_somewhere": "в папке загрузок",
    "idle": ["Вставь ссылку и жми кнопку ^^", "Жду ссылочку~ UwU", "Что качаем сегодня? OwO"],
    "no_link": "Сначала вставь ссылку >_<",
    "cancelling": "Отменяю... >_<",
    "closing": "Пока-пока~ убираю за собой ^^",
    "done": ["Готово! ♡ UwU", "Ня! Всё скачалось ^^", "Ура, готово! (≧◡≦) ♡", "Сделано! OwO ✧"],
    "stage.looking": "Ищу видео... (・・ )?",
    "stage.video": "Качаю видео... UwU",
    "stage.audio": "Качаю звук... ^^",
    "stage.file": "Качаю... OwO",
    "stage.merging": "Склеиваю видео и звук... >_<",
    "stage.mp3": "Превращаю в MP3... ✧",
    "stage.remux": "Упаковываю в MP4... ^^",
    "stage.recode": "Перекодирую для QuickTime... это небыстро >_<",
    "stage.done": "Почти всё... ♡",
    "error.ffmpeg": "Нет ffmpeg (╥﹏╥) Установи его, см. README",
    "error.unsupported": "Это не похоже на ссылку на видео >_<",
    "error.login": "Нужен вход в аккаунт (｡•́︿•̀｡)",
    "error.unavailable": "Видео не найдено или приватное (╥﹏╥)",
    "error.network": "Проблемы с интернетом... >_<",
    "error.cancelled": "Отменено. Ничего страшного ^^",
    "error.other": "Ой-ой, что-то сломалось (╥﹏╥)",
    "login_hint.instagram": "Выбери браузер, где открыт твой аккаунт Instagram, и попробуй снова",
    "login_hint.other": "Попробуй выбрать браузер со входом на вкладке Instagram",
}

PLAIN = {
    "title": "myawloader {version}",
    "header.youtube": "YouTube",
    "header.tiktok": "TikTok",
    "header.instagram": "Instagram",
    "placeholder.youtube": "Вставь ссылку на YouTube",
    "placeholder.tiktok": "Вставь ссылку на TikTok",
    "placeholder.instagram": "Вставь ссылку на Instagram",
    "paste": "Вставить",
    "download_video": "Скачать видео",
    "download_audio": "Скачать аудио",
    "quality": "Качество видео:",
    "quality_best": "Лучшее",
    "quicktime": "Для QuickTime / iPhone",
    "browser": "Вход через браузер:",
    "cancel": "Отмена",
    "folder": "Папка: {path}",
    "open_folder": "Открыть",
    "change_folder": "Сменить",
    "choose_folder": "Куда сохранять?",
    "saved": "Сохранено: {names}",
    "saved_somewhere": "в папке загрузок",
    "idle": ["Вставь ссылку и нажми кнопку"],
    "no_link": "Сначала вставь ссылку",
    "cancelling": "Отменяю...",
    "closing": "Закрываю и удаляю недокачанные файлы...",
    "done": ["Готово"],
    "stage.looking": "Ищу видео...",
    "stage.video": "Скачиваю видео...",
    "stage.audio": "Скачиваю звук...",
    "stage.file": "Скачиваю...",
    "stage.merging": "Склеиваю видео и звук...",
    "stage.mp3": "Конвертирую в MP3...",
    "stage.remux": "Упаковываю в MP4...",
    "stage.recode": "Перекодирую для QuickTime, это может занять время...",
    "stage.done": "Завершаю...",
    "error.ffmpeg": "Нет ffmpeg. Установи его, см. README",
    "error.unsupported": "Это не похоже на ссылку на видео",
    "error.login": "Нужен вход в аккаунт",
    "error.unavailable": "Видео не найдено или приватное",
    "error.network": "Проблемы с интернетом",
    "error.cancelled": "Отменено",
    "error.other": "Что-то пошло не так",
    "login_hint.instagram": "Выбери браузер, где открыт твой аккаунт Instagram, и попробуй снова",
    "login_hint.other": "Попробуй выбрать браузер со входом на вкладке Instagram",
}

assert CUTE.keys() == PLAIN.keys(), "every text needs both a cute and a plain version"


def lookup(kawaii, key, pick=0, **values):
    """The text for `key` in the chosen style. `pick` chooses among several variants."""
    text = (CUTE if kawaii else PLAIN).get(key, "")
    if isinstance(text, list):
        text = text[pick % len(text)]
    return text.format(**values) if values else text


class Text:
    """A text that is looked up again in the current style each time it's shown,
    so switching styles can redraw whatever is on screen right now."""

    def __init__(self, key, suffix="", **values):
        self.key = key
        self.suffix = suffix  # added as is, e.g. "  (2/5)" for playlists
        self.values = values
        self.pick = random.randrange(1000)  # keeps the same variant when the style changes

    def render(self, kawaii):
        return lookup(kawaii, self.key, self.pick, **self.values) + self.suffix


def render(text, kawaii):
    """Turn a Text (or a plain string, shown as is) into a string."""
    return text.render(kawaii) if isinstance(text, Text) else text
