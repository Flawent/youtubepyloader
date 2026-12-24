import Photos
import SwiftUI
import UIKit
import UserNotifications

/// What the screen shows, and the steps of one download:
/// Python (yt-dlp) downloads the parts -> AVFoundation merges them -> the file goes to Documents
/// (Files app and the "Мои файлы" tab) and, if asked, to Photos.
@MainActor
final class DownloadManager: ObservableObject {
    @Published var service: Service = .youtube
    @Published var link = "" {
        didSet { if link != oldValue { schedulePreview() } }
    }
    @Published private(set) var isBusy = false
    @Published private(set) var percent: Double = 0
    @Published private(set) var status: Status = .idle(Int.random(in: 0..<Words.idleCount))
    @Published private(set) var detail = ""
    @Published private(set) var lastFiles: [URL] = []

    /// What the link is (title, picture, sizes), looked up while the user decides.
    @Published private(set) var preview: PreviewState = .none

    /// yt-dlp's version and the state of an update, for the footer.
    @Published private(set) var engineVersion = ""
    @Published private(set) var engineNote: EngineNote?
    @Published private(set) var isUpdatingEngine = false

    /// Saved files go here; the Files app shows it as "On My iPhone › myawloader".
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Progress events from Python are applied only while this is true, so a late event
    /// can't overwrite the final "done" or error text.
    private var acceptsEvents = false
    private var cancelRequested = false
    private var previewTask: Task<Void, Never>?
    private var previewToken = 0

    // MARK: - Input

    func paste(_ text: String) {
        link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let detected = Service.detect(link) { service = detected }
    }

    /// myawloader://download?url=<link>[&audio=1] (or the old pyloader://): for Shortcuts.
    func handleOpenURL(_ url: URL) {
        guard ["myawloader", "pyloader"].contains(url.scheme ?? ""),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let target = items.first(where: { $0.name == "url" })?.value
        else { return }
        paste(target)
        guard !isBusy else { return }
        let audio = items.first(where: { $0.name == "audio" })?.value == "1"
        let quality = Quality(rawValue: UserDefaults.standard.integer(forKey: "quality")) ?? .best
        start(audioOnly: audio, quality: quality, saveToPhotos: UserDefaults.standard.bool(forKey: "saveToPhotos"))
    }

    // MARK: - Link preview

    private func schedulePreview() {
        previewTask?.cancel()
        previewToken += 1
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isBusy, let parsed = URL(string: url), ["http", "https"].contains(parsed.scheme?.lowercased() ?? ""),
              parsed.host != nil
        else {
            withAnimation(.easeOut(duration: 0.2)) { preview = .none }
            return
        }
        let token = previewToken
        previewTask = Task { [weak self] in
            // Wait until typing or pasting is over.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeOut(duration: 0.2)) { self.preview = .loading }
            var job: [String: Any] = ["url": url]
            if Service.detect(url) == .instagram, InstagramSession.shared.isLoggedIn {
                job["cookies_file"] = InstagramSession.cookieFile.path
            }
            let answer = await PythonEngine.shared.call("probe", job)
            guard token == self.previewToken else { return }  // the link changed meanwhile
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                self.preview = PreviewState(answer: answer)
            }
        }
    }

    // MARK: - Download

    func start(audioOnly: Bool, quality: Quality, saveToPhotos: Bool) {
        guard !isBusy else { return }
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else {
            status = .needLink
            detail = ""
            Haptics.error()
            return
        }
        if let detected = Service.detect(url) { service = detected }
        Task { await run(url: url, audioOnly: audioOnly, quality: quality, saveToPhotos: saveToPhotos) }
    }

    func cancel() {
        guard isBusy, !cancelRequested else { return }
        cancelRequested = true
        PythonEngine.shared.cancel()
        acceptsEvents = false
        status = .cancelling
        detail = ""
    }

    private func run(url: String, audioOnly: Bool, quality: Quality, saveToPhotos: Bool) async {
        isBusy = true
        cancelRequested = false
        lastFiles = []
        percent = 0
        status = .stage("looking", counter: "")
        detail = ""
        UIApplication.shared.isIdleTimerDisabled = true
        let title: String
        if case .ready(let info) = preview, !info.title.isEmpty { title = info.title } else { title = url }
        let background = BackgroundWork(title: "myawloader", subtitle: title)

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jobs", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        var succeeded = false
        defer {
            try? FileManager.default.removeItem(at: workDir)
            UIApplication.shared.isIdleTimerDisabled = false
            background.finish(success: succeeded)
            acceptsEvents = false
            isBusy = false
        }

        var job: [String: Any] = [
            "url": url,
            "audio_only": audioOnly,
            "work_dir": workDir.path,
        ]
        if !audioOnly, let height = quality.maxHeight { job["max_res"] = height }
        if service == .instagram, InstagramSession.shared.isLoggedIn {
            job["cookies_file"] = InstagramSession.cookieFile.path
        }

        acceptsEvents = true
        let answer = await PythonEngine.shared.call("run", job, cancellable: true) { [weak self] json in
            Task { @MainActor in self?.apply(event: json, background: background) }
        }
        acceptsEvents = false

        guard let result = try? JSONDecoder().decode(EngineResult.self, from: Data(answer.utf8)) else {
            fail(kind: "other", message: "Непонятный ответ от движка")
            return
        }
        guard result.ok, let items = result.items, !items.isEmpty else {
            fail(kind: cancelRequested || PythonEngine.shared.isCancelled ? "cancelled" : (result.kind ?? "other"),
                 message: result.message ?? "")
            return
        }

        do {
            var saved: [URL] = []
            for (index, item) in items.enumerated() {
                let files = try await finish(item, number: index + 1, of: items.count, audioOnly: audioOnly,
                                             background: background)
                saved.append(contentsOf: files)
            }
            var photosNote = ""
            if saveToPhotos && !audioOnly {
                photosNote = await saveVideosToPhotos(saved)
            }
            Library.shared.reload()
            succeeded = true
            lastFiles = saved
            withAnimation(.easeOut(duration: 0.3)) { percent = 100 }
            status = .done(Int.random(in: 0..<Words.doneCount))
            let names = saved.map(\.lastPathComponent)
            detail = (names.count == 1 ? "сохранено: \(names[0])" : "сохранено файлов: \(names.count)") + photosNote
            Haptics.success()
            notifyIfInBackground(Words.current.backgroundDone(names.count == 1 ? names[0] : "\(names.count) файлов"))
        } catch MediaMerger.Failure.cancelled {
            fail(kind: "cancelled", message: "")
        } catch {
            fail(kind: cancelRequested ? "cancelled" : "other", message: error.localizedDescription)
        }
    }

    /// Turn one item's downloaded parts into the final file(s) in Documents.
    private func finish(_ item: EngineItem, number: Int, of total: Int, audioOnly: Bool,
                        background: BackgroundWork) async throws -> [URL] {
        let name = FileNames.base(title: item.title ?? "video", id: item.id ?? "")
        let part = { (kind: String) in item.parts.first { $0.kind == kind }.map { URL(fileURLWithPath: $0.path) } }
        let video = part("video"), audio = part("audio"), both = part("both")
        let counter = total > 1 ? " (\(number)/\(total))" : ""
        let progress: (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in
                guard let self, self.isBusy, !self.cancelRequested else { return }
                self.percent = max(self.percent, min(fraction, 1) * 100)
                background.update(percent: self.percent, subtitle: Words.current.status(self.status))
            }
        }
        let isCancelled: () -> Bool = { PythonEngine.shared.isCancelled }

        if audioOnly {
            if let audio { return [try move(audio, name: name)] }
            if let source = both ?? video {
                startStage("extracting", counter: counter)
                return [try await MediaMerger.extractAudio(from: source, into: Self.documents, name: name,
                                                          progress: progress, isCancelled: isCancelled)]
            }
        } else {
            if let video, let audio {
                startStage("merging", counter: counter)
                return [try await MediaMerger.merge(video: video, audio: audio, into: Self.documents, name: name,
                                                   progress: progress, isCancelled: isCancelled)]
            }
            if let single = both ?? video ?? audio { return [try move(single, name: name)] }
        }
        throw MediaMerger.Failure.exportFailed("Движок не вернул файлов")
    }

    private func startStage(_ stage: String, counter: String) {
        percent = 0
        status = .stage(stage, counter: counter)
        detail = ""
    }

    private func move(_ file: URL, name: String) throws -> URL {
        let ext = file.pathExtension.isEmpty ? "mp4" : file.pathExtension
        let target = FileNames.unique(in: Self.documents, name: name, ext: ext)
        try FileManager.default.moveItem(at: file, to: target)
        return target
    }

    /// Returns a note for the status line ("" when everything went fine).
    private func saveVideosToPhotos(_ files: [URL]) async -> String {
        let videos = files.filter { ["mp4", "mov", "m4v"].contains($0.pathExtension.lowercased()) }
        guard !videos.isEmpty else { return "" }
        status = .stage("saving", counter: "")
        switch await PhotosSaver.save(videos) {
        case .saved: return " · и в Фото"
        case .noAccess: return "\nв Фото не сохранено: нет доступа (Настройки › myawloader › Фото)"
        case .failed(let message): return "\nв Фото не сохранено: \(message)"
        }
    }

    // MARK: - Engine update

    /// The version for the footer; also says if an update waits for a restart.
    func loadEngineInfo() async {
        let answer = await PythonEngine.shared.call("about")
        guard let about = try? JSONDecoder().decode(EngineAbout.self, from: Data(answer.utf8)), about.ok else {
            engineVersion = "?"
            return
        }
        engineVersion = about.version ?? "?"
        if let pending = about.pending { engineNote = .updated(pending) }
    }

    func updateEngine() {
        guard !isUpdatingEngine, !isBusy else { return }
        isUpdatingEngine = true
        engineNote = .working("checking", 0)
        Task { [weak self] in
            let answer = await PythonEngine.shared.call("update", cancellable: true) { [weak self] json in
                Task { @MainActor in
                    guard let self, self.isUpdatingEngine,
                          let event = try? JSONDecoder().decode(EngineEvent.self, from: Data(json.utf8))
                    else { return }
                    self.engineNote = .working(event.stage ?? "", event.percent ?? 0)
                }
            }
            guard let self else { return }
            isUpdatingEngine = false
            guard let result = try? JSONDecoder().decode(EngineUpdate.self, from: Data(answer.utf8)) else {
                engineNote = .failed("непонятный ответ")
                return
            }
            if !result.ok {
                engineNote = .failed(result.message ?? result.kind ?? "")
                Haptics.error()
            } else if result.updated == true || result.restart == true {
                engineNote = .updated(result.version ?? "")
                Haptics.success()
            } else {
                engineNote = .upToDate(result.version ?? engineVersion)
            }
        }
    }

    // MARK: - Status

    private func apply(event json: String, background: BackgroundWork) {
        guard acceptsEvents, !cancelRequested,
              let event = try? JSONDecoder().decode(EngineEvent.self, from: Data(json.utf8)),
              event.type == "progress"
        else { return }
        if let value = event.percent { percent = max(percent, value) }
        var counter = ""
        if let items = event.items, items > 1, let item = event.item { counter = " (\(item)/\(items))" }
        status = .stage(event.stage ?? "", counter: counter)

        var parts: [String] = []
        if let title = event.title, !title.isEmpty { parts.append(String(title.prefix(40))) }
        if let speed = event.speed, speed > 0 { parts.append(Self.formatSpeed(speed)) }
        if let eta = event.eta, eta > 0 { parts.append("осталось " + Self.formatTime(Int(eta))) }
        detail = parts.joined(separator: " · ")
        background.update(percent: percent, subtitle: Words.current.status(status))
    }

    private func fail(kind: String, message: String) {
        withAnimation(.easeOut(duration: 0.25)) { percent = 0 }
        lastFiles = []
        status = .failed(kind)
        detail = Words.current.hint(kind, service: service) ?? (kind == "cancelled" ? "" : message)
        if kind != "cancelled" {
            Haptics.error()
            notifyIfInBackground(Words.current.error(kind))
        }
    }

    /// The download finished while the app was in the background: say so with a notification.
    private func notifyIfInBackground(_ text: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "myawloader"
        content.body = text
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "download-\(UUID().uuidString)", content: content, trigger: nil))
    }

    nonisolated static func formatSpeed(_ bytesPerSecond: Double) -> String {
        let units = ["Б/с", "КБ/с", "МБ/с", "ГБ/с"]
        var value = bytesPerSecond, unit = 0
        while value >= 1024 && unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return String(format: unit >= 2 ? "%.1f %@" : "%.0f %@", value, units[unit])
    }

    nonisolated static func formatTime(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, secs = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    nonisolated static func formatSize(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    nonisolated static func formatDuration(_ seconds: Double) -> String {
        formatTime(Int(seconds.rounded()))
    }
}

// MARK: - Preview and engine notes

/// What the engine's "probe" found out about a link.
struct LinkPreview: Decodable, Equatable {
    struct Option: Decodable, Equatable {
        let height: Int?
        let size: Int?
    }

    let playlist: Bool
    let title: String
    let uploader: String?
    let duration: Double?
    let thumbnail: String?
    let count: Int?
    let options: [String: Option]?

    func option(for quality: Quality) -> Option? { options?[quality.probeKey] }
    var audio: Option? { options?["audio"] }
}

enum PreviewState: Equatable {
    case none, loading
    case ready(LinkPreview)
    case failed(String)  // an error kind; downloading still may work, so it's only shown, nothing is blocked

    init(answer: String) {
        let data = Data(answer.utf8)
        if let preview = try? JSONDecoder().decode(LinkPreview.self, from: data) {
            self = .ready(preview)
        } else {
            let error = try? JSONDecoder().decode(EngineResult.self, from: data)
            self = .failed(error?.kind ?? "other")
        }
    }
}

enum EngineNote: Equatable {
    case working(String, Double)  // update stage and percent
    case updated(String)          // installed, waits for a restart
    case upToDate(String)
    case failed(String)
}

// MARK: - Background

/// Keeps a download going when the app is left. On iOS 26 and newer the system lets it run to the
/// end and shows its progress on the Lock Screen; older iOS gives about 30 seconds, after which
/// the download is cancelled cleanly.
@MainActor
final class BackgroundWork {
    private var shortTask: UIBackgroundTaskIdentifier = .invalid
    private let longTask: AnyObject?  // ContinuedTask on iOS 26+

    init(title: String, subtitle: String) {
        if #available(iOS 26.0, *), let task = ContinuedTask(title: title, subtitle: subtitle) {
            longTask = task
        } else {
            longTask = nil
            shortTask = UIApplication.shared.beginBackgroundTask(withName: "download") { [weak self] in
                PythonEngine.shared.cancel()
                MainActor.assumeIsolated { self?.endShortTask() }  // iOS calls this on the main thread
            }
        }
    }

    func update(percent: Double, subtitle: String) {
        if #available(iOS 26.0, *), let task = longTask as? ContinuedTask {
            task.update(percent: percent, subtitle: subtitle)
        }
    }

    func finish(success: Bool) {
        if #available(iOS 26.0, *), let task = longTask as? ContinuedTask {
            task.finish(success: success)
        }
        endShortTask()
    }

    private func endShortTask() {
        guard shortTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(shortTask)
        shortTask = .invalid
    }
}

// MARK: - Haptics

enum Haptics {
    @MainActor static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    @MainActor static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    @MainActor static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

// MARK: - Photos

enum PhotosSaver {
    enum Outcome { case saved, noAccess, failed(String) }

    static func save(_ videos: [URL]) async -> Outcome {
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else { return .noAccess }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for video in videos {
                    PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: video, options: nil)
                }
            }
            return .saved
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

// MARK: - Engine JSON

private struct EngineEvent: Decodable {
    let type: String
    let percent: Double?
    let stage: String?
    let title: String?
    let item: Int?
    let items: Int?
    let speed: Double?
    let eta: Double?
}

private struct EngineResult: Decodable {
    let ok: Bool
    let kind: String?
    let message: String?
    let items: [EngineItem]?
}

private struct EngineAbout: Decodable {
    let ok: Bool
    let version: String?
    let pending: String?
}

private struct EngineUpdate: Decodable {
    let ok: Bool
    let kind: String?
    let message: String?
    let updated: Bool?
    let version: String?
    let restart: Bool?
}

struct EngineItem: Decodable {
    let title: String?
    let id: String?
    let parts: [EnginePart]
}

struct EnginePart: Decodable {
    let path: String
    let kind: String
}
