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

    private func resetCancel() {
        cancelLock.lock()
        cancelled = false
        cancelLock.unlock()
    }

    func cancel() {
        cancelLock.lock()
        cancelled = true
        cancelLock.unlock()
    }

    /// Call one of the engine's functions (run, probe, update, about) with a JSON argument.
    /// `onEvent` gets each progress event (JSON) on the engine thread. Returns the engine's JSON answer.
    ///
    /// Calls run one at a time, in order. `cancellable` calls (downloads, updates) clear the cancel
    /// flag right now, when they're asked for, so a cancel pressed while one waits behind a
    /// preview isn't lost; other calls never see a cancel.
    func call(_ function: String, _ argument: [String: Any] = [:], cancellable: Bool = false,
              onEvent: ((String) -> Void)? = nil) async -> String {
        let json = String(data: (try? JSONSerialization.data(withJSONObject: argument)) ?? Data(), encoding: .utf8) ?? "{}"
        if cancellable { resetCancel() }
        return await withCheckedContinuation { continuation in
            enqueue {
                if let error = self.startPython() {
                    continuation.resume(returning: Self.errorJSON(error))
                    return
                }
                self.eventHandler = onEvent
                let answer = ytp_call(function, json, pythonEmit, cancellable ? pythonShouldCancel : pythonNeverCancel)
                self.eventHandler = nil

                let text = answer.map { String(cString: $0) } ?? Self.errorJSON("No answer from Python")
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

private let pythonNeverCancel: ytp_cancel_fn = { 0 }
