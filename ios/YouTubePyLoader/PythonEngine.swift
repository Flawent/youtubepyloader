import Foundation

/// Runs the Python download engine (app/ytp_engine.py) on its own thread.
///
/// All Python work happens on one long-lived thread with a big stack (Python needs more
/// than the 512 KB that background threads get by default). The main thread never waits
/// for Python: that matters because the YouTube plugin runs WebKit on the main thread.
final class PythonEngine: NSObject {
    static let shared = PythonEngine()

    private var thread: Thread!
    private let condition = NSCondition()
    private var tasks: [() -> Void] = []

    private var initialized = false
    private var initError: String?

    private let cancelLock = NSLock()
    private var cancelled = false

    /// Set only while a job runs, and only used on the engine thread.
    fileprivate var eventHandler: ((String) -> Void)?

    private override init() {
        super.init()
        thread = Thread(target: self, selector: #selector(loop), object: nil)
        thread.name = "python-engine"
        thread.stackSize = 16 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    @objc private func loop() {
        while true {
            condition.lock()
            while tasks.isEmpty { condition.wait() }
            let task = tasks.removeFirst()
            condition.unlock()
            autoreleasepool { task() }
        }
    }

    private func enqueue(_ task: @escaping () -> Void) {
        condition.lock()
        tasks.append(task)
        condition.signal()
        condition.unlock()
    }

    /// Start Python early so the first download doesn't wait for it.
    func warmUp() {
        enqueue { _ = self.startPython() }
    }

    /// Returns an error message, or nil when Python is ready. Engine thread only.
    private func startPython() -> String? {
        if initialized { return nil }
        if let initError { return initError }
        guard let resources = Bundle.main.resourcePath else {
            initError = "No app bundle"
            return initError
        }
        var error: UnsafeMutablePointer<CChar>?
        let code = ytp_initialize("\(resources)/python", "\(resources)/app", "\(resources)/app_packages", &error)
        if code == 0 {
            initialized = true
            return nil
        }
        initError = error.map { String(cString: $0) } ?? "Python didn't start"
        ytp_free(error)
        return initError
    }

    var isCancelled: Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return cancelled
    }

    func cancel() {
        cancelLock.lock()
        cancelled = true
        cancelLock.unlock()
    }

    /// Run one download job. `onEvent` gets each progress event (JSON) on the engine thread.
    /// Returns the engine's JSON answer.
    func run(job: [String: Any], onEvent: @escaping (String) -> Void) async -> String {
        let jobJSON = String(data: (try? JSONSerialization.data(withJSONObject: job)) ?? Data(), encoding: .utf8) ?? "{}"
        return await withCheckedContinuation { continuation in
            enqueue {
                if let error = self.startPython() {
                    continuation.resume(returning: Self.errorJSON(error))
                    return
                }
                self.cancelLock.lock()
                self.cancelled = false
                self.cancelLock.unlock()

                self.eventHandler = onEvent
                let answer = ytp_run_job(jobJSON, pythonEmit, pythonShouldCancel)
                self.eventHandler = nil

                let text = answer.map { String(cString: $0) } ?? Self.errorJSON("No answer from Python")
                ytp_free(answer)
                continuation.resume(returning: text)
            }
        }
    }

    /// yt-dlp's version, shown at the bottom of the screen.
    func engineVersion() async -> String {
        await withCheckedContinuation { continuation in
            enqueue {
                guard self.startPython() == nil else {
                    continuation.resume(returning: "?")
                    return
                }
                let answer = ytp_engine_version()
                let text = answer.map { String(cString: $0) } ?? "?"
                ytp_free(answer)
                continuation.resume(returning: text)
            }
        }
    }

    private static func errorJSON(_ message: String) -> String {
        let body: [String: Any] = ["ok": false, "kind": "other", "message": message]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

// C callbacks handed to Python. They can't capture anything, so they go through the shared engine.
private let pythonEmit: ytp_emit_fn = { json in
    guard let json else { return }
    PythonEngine.shared.eventHandler?(String(cString: json))
}

private let pythonShouldCancel: ytp_cancel_fn = {
    PythonEngine.shared.isCancelled ? 1 : 0
}
