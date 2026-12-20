import SwiftUI

/// Colors and cute texts, the same as the desktop window (gui.py).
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

    var header: String {
        switch self {
        case .youtube: return "YouTube ^^"
        case .tiktok: return "TikTok OwO"
        case .instagram: return "Instagram ✧"
        }
    }

    var placeholder: String {
        switch self {
        case .youtube: return "вставь ссылку на YouTube UwU"
        case .tiktok: return "вставь ссылку на TikTok ^^"
        case .instagram: return "вставь ссылку на Instagram UwU"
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
    var label: String { self == .best ? "лучшее ✧" : "\(rawValue)p" }
}

enum Kawaii {
    static func stage(_ stage: String) -> String {
        switch stage {
        case "looking": return "Ищу видео... (・・ )?"
        case "video": return "Качаю видео... UwU"
        case "audio": return "Качаю звук... ^^"
        case "file": return "Качаю... OwO"
        case "merging": return "Склеиваю видео и звук... >_<"
        case "extracting": return "Достаю звук... ♪"
        case "saving": return "Сохраняю... ♡"
        default: return "Работаю... ^^"
        }
    }

    static let done = ["Готово! ♡ UwU", "Ня! Всё скачалось ^^", "Ура, готово! (≧◡≦) ♡", "Сделано! OwO ✧"]
    static let idle = ["Вставь ссылку и жми кнопку ^^", "Жду ссылочку~ UwU", "Что качаем сегодня? OwO"]

    static func error(_ kind: String) -> String {
        switch kind {
        case "unsupported": return "Это не похоже на ссылку на видео >_<"
        case "login": return "Нужен вход в аккаунт (｡•́︿•̀｡)"
        case "unavailable": return "Видео не найдено или приватное (╥﹏╥)"
        case "network": return "Проблемы с интернетом... >_<"
        case "incompatible": return "У видео нет формата для iPhone (╥﹏╥)"
        case "cancelled": return "Отменено. Ничего страшного ^^"
        default: return "Ой-ой, что-то сломалось (╥﹏╥)"
        }
    }

    static func hint(_ kind: String, service: Service) -> String? {
        switch kind {
        case "login":
            return service == .instagram
                ? "Войди в Instagram кнопкой ниже и попробуй снова"
                : "Попробуй войти в Instagram на его вкладке"
        case "incompatible":
            return "Есть только VP9/AV1, а iPhone их не склеивает. Скачай на компьютере"
        default:
            return nil
        }
    }
}
