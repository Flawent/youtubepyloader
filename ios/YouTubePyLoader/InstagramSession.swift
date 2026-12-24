import SwiftUI
import WebKit

/// Instagram often refuses downloads without a logged-in account. On the computer the app
/// borrows a browser's login; on the phone you log in once inside the app instead, and its
/// cookies are saved to a file that yt-dlp reads. They never leave the phone.
@MainActor
final class InstagramSession: ObservableObject {
    static let shared = InstagramSession()

    @Published private(set) var isLoggedIn = false

    nonisolated static var cookieFile: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("instagram-cookies.txt")
    }

    private init() {
        let text = (try? String(contentsOf: Self.cookieFile, encoding: .utf8)) ?? ""
        isLoggedIn = text.contains("\tsessionid\t")
    }

    /// Save the login web view's Instagram cookies in the Netscape format yt-dlp reads.
    func saveCookies() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies().filter { $0.domain.hasSuffix("instagram.com") }
        var lines = ["# Netscape HTTP Cookie File"]
        for cookie in cookies {
            let domain = cookie.domain
            lines.append([
                domain,
                domain.hasPrefix(".") ? "TRUE" : "FALSE",
                cookie.path,
                cookie.isSecure ? "TRUE" : "FALSE",
                String(Int(cookie.expiresDate?.timeIntervalSince1970 ?? 0)),
                cookie.name,
                cookie.value,
            ].joined(separator: "\t"))
        }
        try? (lines.joined(separator: "\n") + "\n").write(to: Self.cookieFile, atomically: true, encoding: .utf8)
        isLoggedIn = cookies.contains { $0.name == "sessionid" && !$0.value.isEmpty }
    }

    func logOut() async {
        try? FileManager.default.removeItem(at: Self.cookieFile)
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await store.allCookies() where cookie.domain.hasSuffix("instagram.com") {
            await store.deleteCookie(cookie)
        }
        isLoggedIn = false
    }
}

struct InstagramLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = InstagramSession.shared
    @AppStorage("kawaii") private var kawaii = true

    var body: some View {
        NavigationStack {
            LoginWebView(url: URL(string: "https://www.instagram.com/accounts/login/")!)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(Words(kawaii: kawaii).loginTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            Task {
                                await session.saveCookies()
                                dismiss()
                            }
                        }
                    }
                }
        }
        .tint(Theme.pink)
    }
}

private struct LoginWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
