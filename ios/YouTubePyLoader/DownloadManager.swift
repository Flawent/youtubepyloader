import Photos
import SwiftUI
import UIKit

/// What the screen shows, and the steps of one download:
/// Python (yt-dlp) downloads the parts -> AVFoundation merges them -> the file goes to Documents
/// (Files app) and, if asked, to Photos.
@MainActor
final class DownloadManager: ObservableObject {
    @Published var service: Service = .youtube
    @Published var link = ""
    @Published private(set) var isBusy = false
    @Published private(set) var percent: Double = 0
    @Published private(set) var status = Kawaii.idle.randomElement()!
    @Published private(set) var statusIsError = false
    @Published private(set) var detail = ""
    @Published private(set) var lastFiles: [URL] = []

    /// Saved files go here; the Files app shows it as "On My iPhone › pyloader".
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Progress events from Python are applied only while this is true, so a late event
    /// can't overwrite the final "done" or error text.
    private var acceptsEvents = false
    private var cancelRequested = false

    // MARK: - Input

    func paste(_ text: String) {
        link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let detected = Service.detect(link) { service = detected }
    }

    /// pyloader://download?url=<link>[&audio=1]: for the Shortcuts app and the share sheet.
    func handleOpenURL(_ url: URL) {
        guard url.scheme == "pyloader",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let target = items.first(where: { $0.name == "url" })?.value
        else { return }
        paste(target)
        guard !isBusy else { return }
        let audio = items.first(where: { $0.name == "audio" })?.value == "1"
        let quality = Quality(rawValue: UserDefaults.standard.integer(forKey: "quality")) ?? .best
        start(audioOnly: audio, quality: quality, saveToPhotos: UserDefaults.standard.bool(forKey: "saveToPhotos"))
    }

    // MARK: - Download

    func start(audioOnly: Bool, quality: Quality, saveToPhotos: Bool) {
        guard !isBusy else { return }
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else {
            show("Сначала вставь ссылку >_<", error: true)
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
        status = "Отменяю... >_<"
        detail = ""
    }

    private func run(url: String, audioOnly: Bool, quality: Quality, saveToPhotos: Bool) async {
        isBusy = true
        cancelRequested = false
        lastFiles = []
        percent = 0
        show(Kawaii.stage("looking"))
        UIApplication.shared.isIdleTimerDisabled = true
        let background = BackgroundTime()

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jobs", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        defer {
            try? FileManager.default.removeItem(at: workDir)
            UIApplication.shared.isIdleTimerDisabled = false
            background.end()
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
        let answer = await PythonEngine.shared.run(job: job) { json in
            Task { @MainActor [weak self] in self?.apply(event: json) }
        }
        acceptsEvents = false

        guard let result = try? JSONDecoder().decode(EngineResult.self, from: Data(answer.utf8)) else {
            fail(kind: "other", message: "Непонятный ответ от движка")
            return
        }
        guard result.ok, let items = result.items, !items.isEmpty else {
            fail(kind: cancelRequested ? "cancelled" : (result.kind ?? "other"), message: result.message ?? "")
            return
        }

        do {
            var saved: [URL] = []
            for (index, item) in items.enumerated() {
                let files = try await finish(item, number: index + 1, of: items.count, audioOnly: audioOnly)
                saved.append(contentsOf: files)
            }
            var photosNote = ""
            if saveToPhotos && !audioOnly {
                photosNote = await saveVideosToPhotos(saved)
            }
            lastFiles = saved
            percent = 100
            show(Kawaii.done.randomElement()!)
            let names = saved.map(\.lastPathComponent)
            detail = (names.count == 1 ? "сохранено: \(names[0])" : "сохранено файлов: \(names.count)") + photosNote
        } catch MediaMerger.Failure.cancelled {
            fail(kind: "cancelled", message: "")
        } catch {
            fail(kind: cancelRequested ? "cancelled" : "other", message: error.localizedDescription)
        }
    }

    /// Turn one item's downloaded parts into the final file(s) in Documents.
    private func finish(_ item: EngineItem, number: Int, of total: Int, audioOnly: Bool) async throws -> [URL] {
        let name = FileNames.base(title: item.title ?? "video", id: item.id ?? "")
        let part = { (kind: String) in item.parts.first { $0.kind == kind }.map { URL(fileURLWithPath: $0.path) } }
        let video = part("video"), audio = part("audio"), both = part("both")
        let counter = total > 1 ? " (\(number)/\(total))" : ""
        let progress: (Double) -> Void = { fraction in
            Task { @MainActor [weak self] in
                guard let self, self.isBusy, !self.cancelRequested else { return }
                self.percent = max(self.percent, min(fraction, 1) * 100)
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
        status = Kawaii.stage(stage) + counter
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
        status = Kawaii.stage("saving")
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else {
            return "\nв Фото не сохранено: нет доступа (Настройки › pyloader › Фото)"
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for video in videos {
                    PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: video, options: nil)
                }
            }
            return " ♡ и в Фото"
        } catch {
            return "\nв Фото не сохранено: \(error.localizedDescription)"
        }
    }

    // MARK: - Status

    private func apply(event json: String) {
        guard acceptsEvents, !cancelRequested,
              let event = try? JSONDecoder().decode(EngineEvent.self, from: Data(json.utf8)),
              event.type == "progress"
        else { return }
        if let value = event.percent { percent = max(percent, value) }
        var text = Kawaii.stage(event.stage ?? "")
        if let items = event.items, items > 1, let item = event.item { text += " (\(item)/\(items))" }
        show(text)

        var parts: [String] = []
        if let title = event.title, !title.isEmpty { parts.append(String(title.prefix(40))) }
        if let speed = event.speed, speed > 0 { parts.append(Self.formatSpeed(speed)) }
        if let eta = event.eta, eta > 0 { parts.append("осталось " + Self.formatTime(Int(eta))) }
        detail = parts.joined(separator: " · ")
    }

    private func show(_ text: String, error: Bool = false) {
        status = text
        statusIsError = error
        if error || text == Kawaii.stage("looking") { detail = "" }
    }

    private func fail(kind: String, message: String) {
        percent = 0
        lastFiles = []
        show(Kawaii.error(kind), error: kind != "cancelled")
        detail = Kawaii.hint(kind, service: service) ?? (kind == "cancelled" ? "" : message)
    }

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        let units = ["Б/с", "КБ/с", "МБ/с", "ГБ/с"]
        var value = bytesPerSecond, unit = 0
        while value >= 1024 && unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return String(format: unit >= 2 ? "%.1f %@" : "%.0f %@", value, units[unit])
    }

    static func formatTime(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, secs = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }
}

/// Asks iOS for a little extra time when the app goes to the background mid-download
/// (about 30 seconds). When it runs out, the download is cancelled instead of the app being killed.
@MainActor
private final class BackgroundTime {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "download") { [weak self] in
            PythonEngine.shared.cancel()
            // iOS calls this on the main thread.
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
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

struct EngineItem: Decodable {
    let title: String?
    let id: String?
    let parts: [EnginePart]
}

struct EnginePart: Decodable {
    let path: String
    let kind: String
}
