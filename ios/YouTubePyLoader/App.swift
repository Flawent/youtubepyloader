import SwiftUI

@main
struct YouTubePyLoaderApp: App {
    @StateObject private var manager = DownloadManager()

    init() {
        PythonEngine.shared.warmUp()     // start Python while the screen appears
        Signing.scheduleReminders()      // re-sign reminders, a day and 3 hours before
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(manager)
                .preferredColorScheme(.dark)
                .tint(Theme.pink)
                .onOpenURL { manager.handleOpenURL($0) }
        }
    }
}
