import BackgroundTasks
import Foundation

/// iOS 26's "continued processing": a task the user started that may keep running after they
/// leave the app. iOS shows its title and progress on the Lock Screen and in the Dynamic Island,
/// and the user can stop it there (that cancels the download).
///
/// Each download submits its own request, "<bundle id>.download.<random>", allowed by the
/// "<bundle id>.download.*" entry in Info.plist's BGTaskSchedulerPermittedIdentifiers.
@available(iOS 26.0, *)
final class ContinuedTask {
    private let lock = NSLock()
    private var task: BGContinuedProcessingTask?
    private var finished = false
    private var lastPercent: Int64 = -1
    private let title: String

    /// nil when iOS doesn't allow it right now (then the short background time is used instead).
    init?(title: String, subtitle: String) {
        guard let bundle = Bundle.main.bundleIdentifier else { return nil }
        self.title = title
        let identifier = "\(bundle).download.\(UUID().uuidString.prefix(8))"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.attach(task) ?? task.setTaskCompleted(success: false)
        }
        guard registered else { return nil }

        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail  // start now or not at all
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            NSLog("myawloader: continued processing not available: \(error)")
            return nil
        }
    }

    private func attach(_ task: BGContinuedProcessingTask) {
        lock.lock()
        defer { lock.unlock() }
        if finished {
            task.setTaskCompleted(success: true)
            return
        }
        self.task = task
        task.progress.totalUnitCount = 100
        task.progress.completedUnitCount = max(lastPercent, 0)
        // The user pressed stop, or iOS needs the resources back.
        task.expirationHandler = { PythonEngine.shared.cancel() }
    }

    func update(percent: Double, subtitle: String) {
        lock.lock()
        defer { lock.unlock() }
        let value = Int64(min(max(percent, 0), 100))
        guard value != lastPercent || task == nil else { return }
        lastPercent = value
        guard let task else { return }
        task.progress.completedUnitCount = value
        task.updateTitle(title, subtitle: subtitle)
    }

    func finish(success: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        task?.setTaskCompleted(success: success)
        task = nil
    }
}
