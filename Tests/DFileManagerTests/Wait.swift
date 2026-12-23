import Foundation
import Testing

/// DFM_TEST_SLOW (3 on CI): the waits below last that many times longer — a loaded machine, not a slower Kermo.
let testSlowness: Double = {
    steadyTestProcess
    return Double(ProcessInfo.processInfo.environment["DFM_TEST_SLOW"] ?? "") ?? 1
}()

/// The run's main ends in `CFRunLoopRun(); exit(0)`. AppKit may stop that loop (its event thread does, at any window
/// server event), and the run ended midway, with status 0 and no summary. So the loop runs inside a block of its own
/// (not of the main queue, which goes on being served) and starts again when stopped; the run's end calls `exit` itself.
private let steadyTestProcess: Void = {
    // A window's opening animation waits for the screen: with it off (or none, on CI) each window kept a thread of the
    // shared 64 for good, and then nothing was read in the background any more.
    UserDefaults.standard.register(defaults: ["NSAutomaticWindowAnimationsEnabled": false])
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) { while true { CFRunLoopRun() } }
    CFRunLoopWakeUp(CFRunLoopGetMain())
}()

/// Checks `done` every 10 ms, on the caller's actor, until it holds or `seconds` (× DFM_TEST_SLOW) pass: whether it held.
@discardableResult
func until(_ seconds: Double = 60, isolation: isolated (any Actor)? = #isolation, _ done: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds * testSlowness)
    while !done() {
        guard ContinuousClock.now < end, !Task.isCancelled else { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// The same; a test issue "timed out: `what`" if it never held.
func until(_ what: String, seconds: Double = 60, isolation: isolated (any Actor)? = #isolation, _ done: () -> Bool,
           sourceLocation: SourceLocation = #_sourceLocation) async {
    if await !until(seconds, done) { Issue.record("timed out: \(what)", sourceLocation: sourceLocation) }
}

/// Without `steadyTestProcess` this ends the whole run: no failure, no summary, status 0.
@Test func aStoppedMainLoopDoesntEndTheRun() async {
    _ = testSlowness
    for _ in 0..<3 {
        CFRunLoopStop(CFRunLoopGetMain())
        try? await Task.sleep(for: .milliseconds(100))
        await MainActor.run {}
    }
}
