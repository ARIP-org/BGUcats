import Foundation

/// A photo's bytes on their way to storage, through iOS's background
/// transfers: the upload goes on while the app is in the background or
/// suspended, and iOS finishes it even if the app is closed. The rest of
/// the upload queue (the photo's record, the confirmation, the post) is a
/// few hundred bytes a call and goes through the app's usual session.
///
/// The owner's phone, TestFlight build 154 (2026-12-02): eight photos
/// waited for half an hour. Each one's bytes were sent through the app's
/// own session, which iOS stops within seconds of the app leaving the
/// screen; every attempt died ("no connection", "timed out") and the next
/// started from nothing.
final class BackgroundUploads: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = BackgroundUploads()
    static let identifier = "org.arip.bgucats.uploads"

    /// What a send waits for, by the task's identifier.
    private struct Waiting {
        let continuation: CheckedContinuation<Int, Error>
        let progress: @Sendable (Double) -> Void
        let form: URL
    }

    private let lock = NSLock()
    private var waiting: [Int: Waiting] = [:]
    /// What iOS gave the app to call once it has handed over every event
    /// of a session it woke the app for.
    private var finished: (() -> Void)?
    /// iOS said it had handed everything over before the app had stored
    /// `finished` (the session starts delivering as soon as it is made).
    private var handedOver = false

    /// The forms (the fields and the photo, as storage takes them) sent
    /// from a file, as a background transfer must be. In the caches: a
    /// form is made again from the queue's own copy of the photo.
    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("upload-forms", isDirectory: true)

    /// One session of this name in the app, made once: iOS ties the
    /// transfers it carries on to the name.
    private var session: URLSession!

    private override init() {
        super.init()
        let configuration = URLSessionConfiguration.background(withIdentifier: BackgroundUploads.identifier)
        // Now, not when iOS finds it convenient: the member is waiting.
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        // A stalled link gives up after two minutes without a byte, and a
        // whole upload well within the hour its storage slot is good for
        // (`UPLOAD_URL_TTL_SECONDS`): the queue asks for a new slot then.
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 50 * 60
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// Sends one photo's form and answers storage's HTTP status. A transfer
    /// of the same photo left from before (the app was closed while iOS
    /// carried it on) is cancelled first: its slot may have run out, and
    /// two at once would share the link.
    func send(_ photoId: String, request: URLRequest, form: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> Int {
        let session: URLSession = self.session
        for left in await session.allTasks where left.taskDescription == photoId {
            let ours = lock.withLock { waiting[left.taskIdentifier] != nil }
            if !ours {
                left.cancel()
            }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("\(photoId).form")
        try form.write(to: file, options: .atomic)
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.uploadTask(with: request, fromFile: file)
            task.taskDescription = photoId
            lock.withLock {
                waiting[task.taskIdentifier] = Waiting(continuation: continuation, progress: progress, form: file)
            }
            task.resume()
        }
    }

    /// iOS woke the app for this session: whatever it finished is handed
    /// over, then `done` tells iOS the app has it.
    func wake(_ done: @escaping () -> Void) {
        let already = lock.withLock { () -> Bool in
            if handedOver {
                handedOver = false
                return true
            }
            finished = done
            return false
        }
        if already {
            DispatchQueue.main.async { done() }
        }
    }

    // ------------------------------------------------------------ URLSession

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        let one = lock.withLock { waiting[task.taskIdentifier] }
        one?.progress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let one = lock.withLock { waiting.removeValue(forKey: task.taskIdentifier) }
        guard let one else {
            // Finished, or cancelled, while nobody waited for it: the app
            // was closed meanwhile, and the queue sends that photo again
            // from its own copy.
            return
        }
        try? FileManager.default.removeItem(at: one.form)
        if let error {
            one.continuation.resume(throwing: error)
        } else {
            one.continuation.resume(returning: (task.response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let done = lock.withLock { () -> (() -> Void)? in
            defer { finished = nil }
            if finished == nil {
                handedOver = true
            }
            return finished
        }
        DispatchQueue.main.async { done?() }
    }
}
