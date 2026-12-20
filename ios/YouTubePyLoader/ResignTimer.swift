import SwiftUI
import UserNotifications

/// When the app's signature runs out. A sideloaded app (Sideloadly, Xcode) carries its
/// provisioning profile inside the bundle as embedded.mobileprovision; its ExpirationDate is
/// when iOS stops opening the app (7 days with a free Apple ID, a year with a paid one).
struct SigningInfo {
    let expires: Date
    let created: Date?

    /// Free Apple ID profiles live for 7 days.
    var isFreeAccount: Bool {
        guard let created else { return false }
        return expires.timeIntervalSince(created) <= 8 * 86_400
    }
}

enum Signing {
    static let info: SigningInfo? = readProfile()

    private static func readProfile() -> SigningInfo? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              // The file is a signed (CMS) blob with a plain XML plist inside.
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let expires = plist["ExpirationDate"] as? Date
        else { return nil }
        return SigningInfo(expires: expires, created: plist["CreationDate"] as? Date)
    }

    /// Remind a day and a few hours before the app stops opening. Rescheduled on every launch,
    /// so after re-signing the reminders follow the new date.
    static func scheduleReminders() {
        guard let info else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let reminders: [(id: String, before: TimeInterval, body: String)] = [
                ("resign-1d", 86_400, "Завтра приложение перестанет открываться. Переподпиши его в Sideloadly ^^"),
                ("resign-3h", 3 * 3_600, "Осталось 3 часа до конца подписи! Переподпиши приложение >_<"),
            ]
            center.removePendingNotificationRequests(withIdentifiers: reminders.map(\.id))
            for reminder in reminders {
                let wait = info.expires.addingTimeInterval(-reminder.before).timeIntervalSinceNow
                guard wait > 60 else { continue }
                let content = UNMutableNotificationContent()
                content.title = "Пора переподписать ♡"
                content.body = reminder.body
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
                center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
            }
        }
    }
}

/// "переподпись через 5 д 3 ч", updated every minute; turns pink-red on the last day.
struct ResignTimerView: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let info = Signing.info {
                let left = info.expires.timeIntervalSince(context.date)
                Text(Self.label(left, info: info))
                    .foregroundStyle(left < 86_400 ? Theme.error : Theme.muted)
            } else {
                Text("срок подписи неизвестен (симулятор?)")
                    .foregroundStyle(Theme.muted)
            }
        }
        .font(Theme.font(12))
    }

    static func label(_ left: TimeInterval, info: SigningInfo) -> String {
        if left <= 0 { return "подпись истекла, переподпиши приложение >_<" }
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
        let date = info.expires.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return left < 86_400 ? "переподпиши сегодня! осталось \(time) >_<" : "переподпись через \(time) (\(date)) ♡"
    }
}
