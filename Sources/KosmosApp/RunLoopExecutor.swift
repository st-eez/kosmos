import Foundation
import Synchronization

/// Runs `body` on the main actor from any thread, after the blocks already queued there.
func onMain(_ body: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated(body) }
}

extension Duration {
    var milliseconds: Double { self / .milliseconds(1) }
}

/// A serial executor on a thread's own run loop, so a call that blocks, as into a hung app,
/// holds only that thread. Once `stop()` is called, any late actor jobs or blocks drain
/// serially on a fallback queue after the run loop exits so `await` callers never hang.
final class RunLoopExecutor: SerialExecutor, @unchecked Sendable {
    let runLoop: CFRunLoop
    private let stopped = Mutex(false)
    private let threadDone = DispatchGroup()
    private let fallbackQueue: DispatchQueue
    private let fallbackKey = DispatchSpecificKey<UInt8>()

    init(name: String) {
        fallbackQueue = DispatchQueue(label: "\(name).stopped", qos: .userInteractive)
        fallbackQueue.setSpecific(key: fallbackKey, value: 1)
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var loop: CFRunLoop?
        let doneGroup = threadDone
        doneGroup.enter()
        let thread = Thread {
            defer { doneGroup.leave() }
            loop = CFRunLoopGetCurrent()
            // A run loop with no sources returns at once; the port keeps this one alive.
            RunLoop.current.add(NSMachPort(), forMode: .default)
            ready.signal()
            CFRunLoopRun()
            // Drain any blocks queued on this run loop right before CFRunLoopStop returned.
            _ = CFRunLoopRunInMode(.defaultMode, 0, false)
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        runLoop = loop!
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let executor = asUnownedSerialExecutor()
        perform { job.runSynchronously(on: executor) }
    }

    /// Runs a block on the thread, in order with the actor's jobs and other blocks.
    func perform(_ block: @escaping @Sendable () -> Void) {
        let isStopped = stopped.withLock { stopped -> Bool in
            if stopped { return true }
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
            CFRunLoopWakeUp(runLoop)
            return false
        }
        if isStopped {
            threadDone.notify(queue: fallbackQueue, execute: block)
        }
    }

    func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        UnownedSerialExecutor(ordinary: self)
    }

    func checkIsolated() {
        let onRunLoop = CFRunLoopGetCurrent() === runLoop
        let onFallback = DispatchQueue.getSpecific(key: fallbackKey) != nil
        precondition(onRunLoop || onFallback, "not on this executor's thread")
    }

    func stop() {
        stopped.withLock { stopped in
            guard !stopped else { return }
            stopped = true
            CFRunLoopStop(runLoop)
        }
    }
}
