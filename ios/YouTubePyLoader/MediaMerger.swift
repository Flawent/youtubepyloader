import AVFoundation

/// Does on the phone what ffmpeg does on the computer, with Apple's AVFoundation:
/// puts a video track and an audio track into one MP4, or takes the audio out of a video.
/// Nothing is re-encoded when merging ("passthrough"), so it's fast and lossless.
enum MediaMerger {
    enum Failure: LocalizedError {
        case noVideoTrack, cannotExport, exportFailed(String), cancelled

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "No video track in the downloaded file"
            case .cannotExport: return "iOS can't write this format"
            case .exportFailed(let reason): return reason
            case .cancelled: return "Cancelled"
            }
        }
    }

    /// Video + audio -> one .mp4 (or .mov if MP4 isn't possible). Returns the written file.
    static func merge(video: URL, audio: URL, into folder: URL, name: String,
                      progress: @escaping (Double) -> Void, isCancelled: @escaping () -> Bool) async throws -> URL {
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
            throw Failure.noVideoTrack
        }
        let duration = try await videoAsset.load(.duration)
        let composition = AVMutableComposition()

        guard let compositionVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw Failure.cannotExport
        }
        try compositionVideo.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: videoTrack, at: .zero)
        compositionVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

        if let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first,
           let compositionAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let audioDuration = try await audioAsset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: CMTimeMinimum(duration, audioDuration))
            try compositionAudio.insertTimeRange(range, of: audioTrack, at: .zero)
        }

        return try await export(composition, preset: AVAssetExportPresetPassthrough,
                                preferred: [(.mp4, "mp4"), (.mov, "mov")],
                                folder: folder, name: name, progress: progress, isCancelled: isCancelled)
    }

    /// The audio of a video file -> .m4a (AAC). Used when a site has no separate audio track (TikTok).
    static func extractAudio(from file: URL, into folder: URL, name: String,
                             progress: @escaping (Double) -> Void, isCancelled: @escaping () -> Bool) async throws -> URL {
        let asset = AVURLAsset(url: file)
        return try await export(asset, preset: AVAssetExportPresetAppleM4A, preferred: [(.m4a, "m4a")],
                                folder: folder, name: name, progress: progress, isCancelled: isCancelled)
    }

    private static func export(_ asset: AVAsset, preset: String, preferred: [(AVFileType, String)],
                               folder: URL, name: String,
                               progress: @escaping (Double) -> Void, isCancelled: @escaping () -> Bool) async throws -> URL {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw Failure.cannotExport
        }
        guard let match = preferred.first(where: { session.supportedFileTypes.contains($0.0) }) else {
            throw Failure.cannotExport
        }
        let (fileType, ext) = match
        let output = FileNames.unique(in: folder, name: name, ext: ext)
        session.outputURL = output
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true

        // Report progress and watch for cancel while the export runs.
        let watcher = Task {
            while !Task.isCancelled {
                progress(Double(session.progress))
                if isCancelled() { session.cancelExport() }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        defer { watcher.cancel() }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }

        switch session.status {
        case .completed:
            progress(1)
            return output
        case .cancelled:
            try? FileManager.default.removeItem(at: output)
            throw Failure.cancelled
        default:
            try? FileManager.default.removeItem(at: output)
            throw Failure.exportFailed(session.error?.localizedDescription ?? "Export failed")
        }
    }
}

/// File names for the saved files: "title [id].mp4", never overwriting anything.
enum FileNames {
    static func base(title: String, id: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var clean = title.components(separatedBy: forbidden).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if clean.isEmpty { clean = "video" }
        if clean.count > 80 { clean = String(clean.prefix(80)).trimmingCharacters(in: .whitespaces) }
        return id.isEmpty ? clean : "\(clean) [\(id)]"
    }

    static func unique(in folder: URL, name: String, ext: String) -> URL {
        var candidate = folder.appendingPathComponent("\(name).\(ext)")
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(name) (\(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }
}
