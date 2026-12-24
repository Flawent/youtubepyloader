import SwiftUI

/// Colors and fonts, the same as the desktop window (gui.py).
enum Theme {
    static let background = Color.black
    static let field = Color(hex: 0x151515)
    static let fieldBorder = Color(hex: 0x2A2A2A)
    static let track = Color(hex: 0x262626)
    static let pink = Color(hex: 0xFFB7D5)
    static let pinkPressed = Color(hex: 0xFF9DC8)
    static let pinkText = Color(hex: 0x3B0F26)   // dark text on pink buttons
    static let pinkDisabled = Color(hex: 0x5C4450)
    static let text = Color(hex: 0xF7E8F0)
    static let muted = Color(hex: 0x8C7C85)
    static let error = Color(hex: 0xFF8FA8)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

enum Service: String, CaseIterable, Identifiable {
    case youtube, tiktok, instagram

    var id: String { rawValue }

    var label: String {
        switch self {
        case .youtube: return "YouTube"
        case .tiktok: return "TikTok"
        case .instagram: return "Instagram"
        }
    }

    private var domains: [String] {
        switch self {
        case .youtube: return ["youtube.com", "youtu.be"]
        case .tiktok: return ["tiktok.com"]
        case .instagram: return ["instagram.com"]
        }
    }

    /// Which service a link belongs to, or nil.
    static func detect(_ link: String) -> Service? {
        guard let host = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else {
            return nil
        }
        return allCases.first { service in
            service.domains.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }
}

/// Video quality menu. iPhone plays H.264/HEVC only, and YouTube has H.264 up to 1080p,
/// so there's no 1440p/4K here (the desktop app re-encodes for that, which a phone can't do).
enum Quality: Int, CaseIterable, Identifiable {
    case best = 0, p1080 = 1080, p720 = 720, p480 = 480, p360 = 360

    var id: Int { rawValue }
    var maxHeight: Int? { self == .best ? nil : rawValue }
    /// The key of this choice in the engine's probe answer.
    var probeKey: String { String(rawValue) }
}

/// What the status line says, kept as meaning rather than text, so flipping the kawaii
/// switch changes what's already on screen too.
enum Status: Equatable {
    case idle(Int)                       // a random greeting
    case needLink
    case stage(String, counter: String)  // an engine stage ("video", "merging", ...) and "(2/3)"
    case cancelling
    case done(Int)                       // a random "done" text
    case failed(String)                  // an error kind from the engine

    var isError: Bool {
        switch self {
        case .needLink: return true
        case .failed(let kind): return kind != "cancelled"
        default: return false
        }
    }
}

/// Every text on screen, in two styles: cute (^^, UwU) and plain. The switch in the corner
/// picks one; it's saved as "kawaii" in the settings.
struct Words {
    let kawaii: Bool

    static var current: Words { Words(kawaii: UserDefaults.standard.object(forKey: "kawaii") as? Bool ?? true) }

    private func pick(_ cute: String, _ plain: String) -> String { kawaii ? cute : plain }

    // MARK: Main screen

    func header(_ service: Service) -> String {
        guard kawaii else { return service.label }
        switch service {
        case .youtube: return "YouTube ^^"
        case .tiktok: return "TikTok OwO"
        case .instagram: return "Instagram ✧"
        }
    }

    func placeholder(_ service: Service) -> String {
        guard kawaii else { return "Ссылка на \(service.label)" }
        return "вставь ссылку на \(service.label) " + (service == .tiktok ? "^^" : "UwU")
    }

    var downloadAudio: String { pick("скачать аудио ♪", "Скачать аудио") }
    var downloadVideo: String { pick("скачать видео ▶", "Скачать видео") }
    var qualityTitle: String { pick("качество видео", "Качество видео") }
    var saveToPhotos: String { pick("сохранять видео в Фото", "Сохранять видео в Фото") }
    var cancel: String { pick("✕ отмена", "Отмена") }
    var share: String { pick("поделиться / сохранить", "Поделиться") }
    var tabDownload: String { pick("Скачать ♡", "Скачать") }
    var tabLibrary: String { pick("Мои файлы ✧", "Мои файлы") }
    var filesHint: String { pick("файлы: Файлы › На iPhone › myawloader ›", "Файлы › На iPhone › myawloader") }
    var kawaiiSwitch: String { "UwU" }
    var plainSwitch: String { "Aa" }

    func qualityLabel(_ quality: Quality) -> String {
        quality == .best ? pick("лучшее ✧", "Лучшее") : "\(quality.rawValue)p"
    }

    // MARK: Instagram

    var instagramLoggedIn: String { pick("вход в Instagram выполнен ✓", "Вход в Instagram выполнен") }
    var instagramLoggedOut: String { pick("без входа часть видео недоступна", "Без входа часть видео недоступна") }
    var logIn: String { pick("войти ✧", "Войти") }
    var logOut: String { pick("выйти", "Выйти") }
    var loginTitle: String { pick("Вход в Instagram ✧", "Вход в Instagram") }
    var loginCancel: String { "Отмена" }
    var loginDone: String { "Готово" }

    // MARK: Status line

    static let doneCount = 4
    static let idleCount = 3

    func status(_ status: Status) -> String {
        switch status {
        case .idle(let index):
            let cute = ["Вставь ссылку и жми кнопку ^^", "Жду ссылочку~ UwU", "Что качаем сегодня? OwO"]
            return pick(cute[index % cute.count], "Вставь ссылку и нажми кнопку")
        case .needLink:
            return pick("Сначала вставь ссылку >_<", "Сначала вставь ссылку")
        case .stage(let stage, let counter):
            return self.stage(stage) + counter
        case .cancelling:
            return pick("Отменяю... >_<", "Отменяю...")
        case .done(let index):
            let cute = ["Готово! ♡ UwU", "Ня! Всё скачалось ^^", "Ура, готово! (≧◡≦) ♡", "Сделано! OwO ✧"]
            return pick(cute[index % cute.count], "Готово")
        case .failed(let kind):
            return error(kind)
        }
    }

    func stage(_ stage: String) -> String {
        switch stage {
        case "looking": return pick("Ищу видео... (・・ )?", "Ищу видео...")
        case "video": return pick("Качаю видео... UwU", "Скачиваю видео...")
        case "audio": return pick("Качаю звук... ^^", "Скачиваю звук...")
        case "file": return pick("Качаю... OwO", "Скачиваю...")
        case "merging": return pick("Склеиваю видео и звук... >_<", "Объединяю видео и звук...")
        case "extracting": return pick("Достаю звук... ♪", "Извлекаю звук...")
        case "saving": return pick("Сохраняю... ♡", "Сохраняю...")
        default: return pick("Работаю... ^^", "Работаю...")
        }
    }

    func error(_ kind: String) -> String {
        switch kind {
        case "unsupported": return pick("Это не похоже на ссылку на видео >_<", "Это не ссылка на видео")
        case "login": return pick("Нужен вход в аккаунт (｡•́︿•̀｡)", "Нужен вход в аккаунт")
        case "unavailable": return pick("Видео не найдено или приватное (╥﹏╥)", "Видео не найдено или приватное")
        case "network": return pick("Проблемы с интернетом... >_<", "Нет связи с сайтом")
        case "incompatible": return pick("У видео нет формата для iPhone (╥﹏╥)", "У видео нет формата для iPhone")
        case "cancelled": return pick("Отменено. Ничего страшного ^^", "Отменено")
        case "restart": return pick("Перезапусти приложение >_<", "Перезапусти приложение")
        default: return pick("Ой-ой, что-то сломалось (╥﹏╥)", "Что-то пошло не так")
        }
    }

    /// A second line under an error, when there's something to do about it.
    func hint(_ kind: String, service: Service) -> String? {
        switch kind {
        case "login":
            return service == .instagram
                ? "Войди в Instagram кнопкой ниже и попробуй снова"
                : "Попробуй войти в Instagram на его вкладке"
        case "incompatible":
            return "Есть только VP9/AV1, а iPhone их не склеивает. Скачай на компьютере"
        case "restart":
            return "Смахни приложение вверх в переключателе приложений и открой снова"
        case "other", "unavailable":
            return service == .instagram ? nil : "Если раньше работало, обнови движок внизу экрана"
        default:
            return nil
        }
    }

    // MARK: Link preview

    var probing: String { pick("Смотрю, что за ссылка... (・・ )?", "Загружаю информацию...") }

    func playlist(_ count: Int?) -> String {
        let number = count.map { "\($0) " } ?? ""
        return pick("плейлист: \(number)видео ✧", "Плейлист: \(number)видео")
    }

    // MARK: Engine update (footer)

    func engineLine(_ version: String) -> String { pick("yt-dlp \(version) ♡", "yt-dlp \(version)") }
    var updateButton: String { pick("обновить", "Обновить") }

    func updateStage(_ stage: String) -> String {
        switch stage {
        case "checking": return pick("проверяю обновления... (・・ )?", "Проверяю обновления...")
        case "downloading": return pick("качаю новый движок... UwU", "Скачиваю обновление...")
        default: return pick("устанавливаю... ^^", "Устанавливаю...")
        }
    }

    func updated(_ version: String) -> String {
        pick("обновлено до \(version)! перезапусти приложение ^^", "Обновлено до \(version). Перезапусти приложение")
    }

    func upToDate(_ version: String) -> String {
        pick("yt-dlp \(version) — уже самый свежий ✧", "yt-dlp \(version) — последняя версия")
    }

    func updateFailed(_ message: String) -> String {
        pick("не получилось обновить >_< \(message)", "Не удалось обновить: \(message)")
    }

    // MARK: Library

    var libraryEmpty: String { pick("Тут пока пусто ^^", "Пока ничего нет") }
    var libraryEmptyHint: String { "Скачанные видео и звук появятся здесь" }
    var delete: String { "Удалить" }
    var saveToPhotosAction: String { "Сохранить в Фото" }
    var shareAction: String { "Поделиться" }

    // MARK: Re-sign timer and notifications

    func resignTimer(left: TimeInterval, expires: Date) -> String {
        if left <= 0 { return pick("подпись истекла, переподпиши приложение >_<", "Подпись истекла, переподпиши приложение") }
        let minutes = Int(left) / 60
        let days = minutes / 1_440, hours = minutes % 1_440 / 60, mins = minutes % 60
        let time: String
        if days > 0 {
            time = "\(days) д \(hours) ч"
        } else if hours > 0 {
            time = "\(hours) ч \(mins) мин"
        } else {
            time = "\(mins) мин"
        }
        if left < 86_400 {
            return pick("переподпиши сегодня! осталось \(time) >_<", "Переподпиши сегодня, осталось \(time)")
        }
        let date = expires.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return pick("переподпись через \(time) (\(date)) ♡", "Переподпись через \(time) (\(date))")
    }

    var unknownSigning: String { pick("срок подписи неизвестен (симулятор?)", "Срок подписи неизвестен") }
    var resignTitle: String { pick("Пора переподписать ♡", "Пора переподписать приложение") }
    var resignTomorrow: String {
        pick("Завтра приложение перестанет открываться. Переподпиши его в Sideloadly ^^",
             "Завтра приложение перестанет открываться. Переподпиши его в Sideloadly")
    }
    var resignSoon: String {
        pick("Осталось 3 часа до конца подписи! Переподпиши приложение >_<",
             "Через 3 часа подпись закончится. Переподпиши приложение")
    }

    func backgroundDone(_ name: String) -> String { pick("Готово! ♡ \(name)", "Скачано: \(name)") }
}
