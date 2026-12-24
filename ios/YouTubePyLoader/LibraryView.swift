import AVFoundation
import AVKit
import SwiftUI
import UIKit

// MARK: - Library (the files in Documents)

/// The downloaded files, newest first. Other code calls `Library.shared.reload()` after a
/// download finishes; the "Мои файлы" tab also reloads when it appears and on pull to refresh.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    @Published private(set) var items: [LibraryItem] = []

    static let mediaExtensions: Set<String> = ["mp4", "mov", "m4v", "m4a", "mp3", "aac", "wav"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    private init() {
        items = Self.scan()
    }

    /// All files together, in bytes.
    var totalSize: Int { items.reduce(0) { $0 + $1.size } }

    /// Reads the folder again (it's quick, so right here on the main thread).
    func reload() {
        let fresh = Self.scan()
        guard fresh != items else { return }
        withAnimation(.easeInOut(duration: 0.3)) { items = fresh }
    }

    /// For pull to refresh: a short pause so the spinner doesn't just blink.
    func refresh() async {
        try? await Task.sleep(nanoseconds: 350_000_000)
        reload()
    }

    /// Removes the file; false if it couldn't be removed.
    @discardableResult
    func delete(_ item: LibraryItem) -> Bool {
        var removed = true
        do {
            try FileManager.default.removeItem(at: item.url)
        } catch {
            removed = !FileManager.default.fileExists(atPath: item.url.path)
        }
        reload()
        return removed
    }

    private static func scan() -> [LibraryItem] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: DownloadManager.documents, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }

        let keySet = Set(keys)
        let found: [LibraryItem] = urls.compactMap { url -> LibraryItem? in
            let ext = url.pathExtension.lowercased()
            guard Self.mediaExtensions.contains(ext),
                  let values = try? url.resourceValues(forKeys: keySet),
                  values.isRegularFile == true
            else { return nil }
            return LibraryItem(
                url: url,
                title: LibraryItem.title(from: url),
                isVideo: Self.videoExtensions.contains(ext),
                size: values.fileSize ?? 0,
                date: values.creationDate ?? values.contentModificationDate ?? .distantPast)
        }
        return found.sorted { first, second in
            if first.date != second.date { return first.date > second.date }
            return first.title.localizedStandardCompare(second.title) == .orderedAscending
        }
    }
}

/// One downloaded file.
struct LibraryItem: Identifiable, Hashable {
    let url: URL
    let title: String
    let isVideo: Bool
    let size: Int      // bytes
    let date: Date

    var id: URL { url }

    /// Changes when the file is replaced by another one with the same name.
    var cacheKey: String { "\(url.path)|\(size)|\(date.timeIntervalSince1970)" }

    /// "Me at the zoo [jNQXAC9IVRw].mp4" -> "Me at the zoo",
    /// "Me at the zoo [jNQXAC9IVRw] (1).mp4" -> "Me at the zoo (1)".
    static func title(from url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        let clean = name
            .replacingOccurrences(of: #"\s*\[[^\[\]]*\](?=(\s\(\d+\))?$)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? name : clean
    }
}

// MARK: - "Мои файлы" tab

struct LibraryView: View {
    @AppStorage("kawaii") private var kawaii = true
    @ObservedObject private var library = Library.shared

    @State private var playing: LibraryItem?
    @State private var pendingDelete: LibraryItem?
    @State private var toast: LibraryToast?
    @State private var toastCounter = 0

    private static let deleteTint = Color(hex: 0xE5486E)
    private static let shareTint = Color(hex: 0xB8678C)

    var body: some View {
        let words = Words(kawaii: kawaii)

        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                header(words)

                List {
                    ForEach(library.items) { item in
                        row(item, words: words)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Theme.background)
                .refreshable { await Library.shared.refresh() }
                .overlay {
                    if library.items.isEmpty {
                        emptyState(words)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: library.items.isEmpty)
            }
        }
        .overlay(alignment: .bottom) { toastView }
        .sheet(item: $playing) { item in
            LibraryPlayerView(item: item)
        }
        .confirmationDialog(
            deleteTitle(words),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { item in
            Button(words.delete, role: .destructive) { delete(item) }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text(kawaii ? "Файл удалится с iPhone насовсем (｡•́︿•̀｡)" : "Файл будет удалён с iPhone")
        }
        .onAppear { library.reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            library.reload()  // files may have been added or removed in the Files app
        }
    }

    // MARK: Parts

    private func header(_ words: Words) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(words.tabLibrary)
                .font(Theme.font(28, .bold))
                .foregroundStyle(Theme.pink)
            if !library.items.isEmpty {
                Text(summary)
                    .font(Theme.font(13, .medium))
                    .foregroundStyle(Theme.muted)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .animation(.easeInOut(duration: 0.25), value: summary)
    }

    /// "12 файлов · 1,2 ГБ"
    private var summary: String {
        let line = "\(Self.filesCount(library.items.count)) · \(DownloadManager.formatSize(library.totalSize))"
        return kawaii ? line + " ♡" : line
    }

    private func row(_ item: LibraryItem, words: Words) -> some View {
        Button {
            Haptics.tap()
            playing = item
        } label: {
            LibraryRow(item: item)
        }
        .buttonStyle(.plain)
        .listRowBackground(Theme.background)
        .listRowSeparatorTint(Theme.fieldBorder)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                pendingDelete = item
            } label: {
                Label(words.delete, systemImage: "trash")
            }
            .tint(Self.deleteTint)

            Button {
                LibraryShareSheet.present(item.url)
            } label: {
                Label(words.shareAction, systemImage: "square.and.arrow.up")
            }
            .tint(Self.shareTint)
        }
        .contextMenu {
            ShareLink(item: item.url) {
                Label(words.shareAction, systemImage: "square.and.arrow.up")
            }
            if item.isVideo {
                Button {
                    saveToPhotos(item)
                } label: {
                    Label(words.saveToPhotosAction, systemImage: "square.and.arrow.down")
                }
            }
            Divider()
            Button(role: .destructive) {
                pendingDelete = item
            } label: {
                Label(words.delete, systemImage: "trash")
            }
        }
        .transition(.opacity)
    }

    private func emptyState(_ words: Words) -> some View {
        VStack(spacing: 14) {
            Image(systemName: kawaii ? "sparkles" : "tray")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(Theme.pink.opacity(0.85))
                .shimmering(active: true, duration: 2.4)
            Text(words.libraryEmpty)
                .font(Theme.font(20, .semibold))
                .foregroundStyle(Theme.text)
            Text(words.libraryEmptyHint)
                .font(Theme.font(14))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            HStack(spacing: 8) {
                Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                Text(toast.text)
                    .multilineTextAlignment(.leading)
            }
            .font(Theme.font(14, .semibold))
            .foregroundStyle(toast.isError ? Theme.error : Theme.pinkText)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(toast.isError ? Theme.field : Theme.pink,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(toast.isError ? Theme.fieldBorder : Color.clear, lineWidth: 1)
            }
            .shadow(color: Theme.pink.opacity(0.25), radius: 12, y: 4)
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
            .id(toast.id)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .allowsHitTesting(false)
        }
    }

    // MARK: Actions

    private func deleteTitle(_ words: Words) -> String {
        guard let item = pendingDelete else { return words.delete }
        return "\(words.delete) «\(item.title)»?"
    }

    private func delete(_ item: LibraryItem) {
        if library.delete(item) {
            Haptics.tap()
        } else {
            Haptics.error()
            showToast(kawaii ? "Не получилось удалить файл >_<" : "Не удалось удалить файл", isError: true)
        }
    }

    private func saveToPhotos(_ item: LibraryItem) {
        Haptics.tap()
        let url = item.url
        Task { @MainActor in
            switch await PhotosSaver.save([url]) {
            case .saved:
                Haptics.success()
                showToast(kawaii ? "Сохранено в Фото ♡" : "Сохранено в Фото", isError: false)
            case .noAccess:
                Haptics.error()
                showToast("Нет доступа к Фото: Настройки › myawloader › Фото", isError: true)
            case .failed(let message):
                Haptics.error()
                showToast((kawaii ? "Не сохранилось >_< " : "Не удалось сохранить: ") + message, isError: true)
            }
        }
    }

    private func showToast(_ text: String, isError: Bool) {
        toastCounter += 1
        let current = LibraryToast(id: toastCounter, text: text, isError: isError)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { toast = current }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard toast == current else { return }  // a newer toast is showing
            withAnimation(.easeOut(duration: 0.4)) { toast = nil }
        }
    }

    /// Russian plural: 1 файл, 2 файла, 5 файлов, 11 файлов, 21 файл, 22 файла.
    private static func filesCount(_ count: Int) -> String {
        let mod10 = count % 10, mod100 = count % 100
        let word: String
        if mod10 == 1 && mod100 != 11 {
            word = "файл"
        } else if (2...4).contains(mod10) && !(12...14).contains(mod100) {
            word = "файла"
        } else {
            word = "файлов"
        }
        return "\(count) \(word)"
    }
}

private struct LibraryToast: Equatable {
    let id: Int
    let text: String
    let isError: Bool
}

// MARK: - Row

private struct LibraryRow: View {
    let item: LibraryItem

    @State private var thumbnail: UIImage?
    @State private var thumbnailFailed = false
    @State private var duration: Double?

    private static let corner: CGFloat = 8

    init(item: LibraryItem) {
        self.item = item
        _thumbnail = State(initialValue: LibraryMedia.cachedThumbnail(for: item))
        _duration = State(initialValue: LibraryMedia.cachedDuration(for: item))
    }

    var body: some View {
        HStack(spacing: 12) {
            thumb
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(Theme.font(15, .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(details)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .task(id: item) { await load() }
    }

    private var thumb: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        return ZStack {
            shape.fill(Theme.field)
            if item.isVideo {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 44)
                        .clipped()
                        .transition(.opacity)
                } else if thumbnailFailed {
                    Image(systemName: "film")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.muted)
                }
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.pink)
            }
        }
        .frame(width: 72, height: 44)
        .clipShape(shape)
        .overlay { shape.stroke(Theme.fieldBorder, lineWidth: 0.5) }
        .shimmering(active: item.isVideo && thumbnail == nil && !thumbnailFailed)
    }

    /// "12,3 МБ · 3:24 · вчера, 14:05"
    private var details: String {
        var parts = [DownloadManager.formatSize(item.size)]
        if let duration { parts.append(DownloadManager.formatDuration(duration)) }
        parts.append(LibraryDates.text(item.date))
        return parts.joined(separator: " · ")
    }

    private func load() async {
        if duration == nil, let seconds = await LibraryMedia.duration(for: item) {
            duration = seconds
        }
        if item.isVideo && thumbnail == nil {
            if let image = await LibraryMedia.thumbnail(for: item) {
                withAnimation(.easeOut(duration: 0.25)) { thumbnail = image }
            } else {
                withAnimation(.easeOut(duration: 0.25)) { thumbnailFailed = true }
            }
        }
    }
}

// MARK: - Thumbnails and durations (made off the main thread, kept in memory)

private enum LibraryMedia {
    private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300
        return cache
    }()

    private static let durations = NSCache<NSString, NSNumber>()

    static func cachedThumbnail(for item: LibraryItem) -> UIImage? {
        thumbnails.object(forKey: item.cacheKey as NSString)
    }

    static func cachedDuration(for item: LibraryItem) -> Double? {
        durations.object(forKey: item.cacheKey as NSString)?.doubleValue
    }

    static func thumbnail(for item: LibraryItem) async -> UIImage? {
        let key = item.cacheKey as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }

        let url = item.url
        let image: UIImage? = await Task.detached(priority: .utility) { () async -> UIImage? in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 240)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
            // A frame a second in (the very first one is often black); the start for short clips.
            for seconds in [1.0, 0.0] {
                let time = CMTime(seconds: seconds, preferredTimescale: 600)
                if let result = try? await generator.image(at: time) {
                    return UIImage(cgImage: result.image)
                }
            }
            return nil
        }.value

        if let image { thumbnails.setObject(image, forKey: key) }
        return image
    }

    static func duration(for item: LibraryItem) async -> Double? {
        let key = item.cacheKey as NSString
        if let cached = durations.object(forKey: key) { return cached.doubleValue }

        let asset = AVURLAsset(url: item.url)
        guard let time = try? await asset.load(.duration) else { return nil }
        let seconds = time.seconds
        guard seconds.isFinite, seconds > 0 else { return nil }
        durations.setObject(NSNumber(value: seconds), forKey: key)
        return seconds
    }
}

// MARK: - Dates

private enum LibraryDates {
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = format
        return formatter
    }

    private static let time = formatter("HH:mm")
    private static let day = formatter("d MMM")
    private static let dayAndYear = formatter("d MMM yyyy")

    /// "сегодня, 14:05", "вчера, 09:12", "12 дек.", "3 мар. 2025"
    static func text(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "сегодня, \(time.string(from: date))" }
        if calendar.isDateInYesterday(date) { return "вчера, \(time.string(from: date))" }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) { return day.string(from: date) }
        return dayAndYear.string(from: date)
    }
}

// MARK: - Share sheet (for the swipe action)

/// Shows the system share sheet from the topmost screen. Used by the swipe action, where a
/// ShareLink doesn't reliably open; the context menu uses a ShareLink.
@MainActor
private enum LibraryShareSheet {
    static func present(_ url: URL) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first,
              var top = window.rootViewController
        else { return }
        while let presented = top.presentedViewController { top = presented }

        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }
}

// MARK: - Player

/// Plays a video, or a sound file with a big note and the title, in a sheet.
private struct LibraryPlayerView: View {
    let item: LibraryItem

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                if let player {
                    if item.isVideo {
                        VideoPlayer(player: player)
                    } else {
                        VideoPlayer(player: player) {
                            audioArtwork
                        }
                    }
                } else {
                    Spacer()
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
        .onAppear { start() }
        .onDisappear { stop() }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            if item.isVideo {
                Text(item.title)
                    .font(Theme.font(16, .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.pink)
                    .frame(width: 32, height: 32)
                    .background(Theme.field, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Закрыть")
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    private var audioArtwork: some View {
        VStack(spacing: 22) {
            Image(systemName: "music.note")
                .font(.system(size: 80, weight: .semibold))
                .foregroundStyle(Theme.pink)
                .frame(width: 180, height: 180)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .stroke(Theme.fieldBorder, lineWidth: 1)
                }
                .shadow(color: Theme.pink.opacity(0.2), radius: 24)
            Text(item.title)
                .font(Theme.font(19, .semibold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 28)
        }
        .padding(.bottom, 90)  // room for the player controls
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [Theme.pink.opacity(0.10), Theme.background],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    private func start() {
        // Playback category: sound plays even with the silent switch on.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: item.isVideo ? .moviePlayback : .default, options: [])
        try? session.setActive(true, options: [])

        if player == nil { player = AVPlayer(url: item.url) }
        player?.play()
    }

    private func stop() {
        player?.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
