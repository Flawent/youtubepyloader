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
        let words = Words.current
        let center = UNUserNotificationCenter.current()
        guard let info else {
            // Still ask, so "done" notifications work for downloads finished in the background.
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
            return
        }
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let reminders: [(id: String, before: TimeInterval, body: String)] = [
                ("resign-1d", 86_400, words.resignTomorrow),
                ("resign-3h", 3 * 3_600, words.resignSoon),
            ]
            center.removePendingNotificationRequests(withIdentifiers: reminders.map(\.id))
            for reminder in reminders {
                let wait = info.expires.addingTimeInterval(-reminder.before).timeIntervalSinceNow
                guard wait > 60 else { continue }
                let content = UNMutableNotificationContent()
                content.title = words.resignTitle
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
    @AppStorage("kawaii") private var kawaii = true

    var body: some View {
        let words = Words(kawaii: kawaii)
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let info = Signing.info {
                let left = info.expires.timeIntervalSince(context.date)
                Text(words.resignTimer(left: left, expires: info.expires))
                    .foregroundStyle(left < 86_400 ? Theme.error : Theme.muted)
            } else {
                Text(words.unknownSigning)
                    .foregroundStyle(Theme.muted)
            }
        }
        .font(Theme.font(12))
        .animation(.easeOut(duration: 0.2), value: kawaii)
    }
}
