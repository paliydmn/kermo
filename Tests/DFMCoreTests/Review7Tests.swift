import Foundation
import Testing
@testable import DFMCore

// Review 7, PR A: room at the destination, looked at before a copy (or as soon as its size is known).

private func roomTree() throws -> String {
    let d = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/k7room-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: d + "/src", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: d + "/dst", withIntermediateDirectories: true)
    for n in ["a", "b", "c"] { try Data(count: 1000).write(to: URL(fileURLWithPath: d + "/src/" + n)) }
    return d
}
private func names(_ dir: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: dir).sorted()) ?? [] }

/// A job over a tree of 3 × 1000 bytes, `free` at the destination; what it asked, and the answer it gets.
private func roomJob(_ d: String, _ kind: FileJob.Kind = .copy, free: Int64?, clones: Bool = false, answer: Bool, asked: Locked<[[Int64]]>) -> FileJob {
    let job = FileJob(kind, sources: ["a", "b", "c"].map { d + "/src/" + $0 }, destDir: d + "/dst")
    job.countWhileCopying = false
    job.freeAt = { _, _ in free }
    job.clones = { _ in clones }
    job.resolveRoom = { need, free in asked.update { $0.append([need, free]) }; return answer }
    return job
}

@Test func tooLittleRoomAsksOnceAndCancelCopiesNothing() throws {
    let d = try roomTree(), asked = Locked<[[Int64]]>([])
    defer { try? FileManager.default.removeItem(atPath: d) }
    let no = roomJob(d, free: 2999, answer: false, asked: asked)
    no.run()
    #expect(asked.value == [[3000, 2999]])
    #expect(no.progress.state == .cancelled && names(d + "/dst").isEmpty && names(d + "/src") == ["a", "b", "c"])
    let yes = roomJob(d, free: 2999, answer: true, asked: asked)
    yes.run()
    #expect(asked.value.count == 2 && yes.progress.state == .done && names(d + "/dst") == ["a", "b", "c"])
}

@Test func roomIsNotAskedAboutWhereItFitsCantBeToldOrIsntTaken() throws {
    let d = try roomTree(), asked = Locked<[[Int64]]>([])
    defer { try? FileManager.default.removeItem(atPath: d) }
    for job in [roomJob(d, free: 3000, answer: false, asked: asked), roomJob(d, free: nil, answer: false, asked: asked),
                roomJob(d, free: 0, clones: true, answer: false, asked: asked), roomJob(d, .move, free: 0, answer: false, asked: asked)] {   // the move: a rename
        job.resolveConflict = { _ in (.overwrite, false) }
        job.run()
        #expect(job.progress.state == .done)
    }
    #expect(asked.value.isEmpty && names(d + "/dst") == ["a", "b", "c"] && names(d + "/src").isEmpty)
}

/// A copy from this Mac's own disk has begun when its size is known: it stops there and asks about what's left. Cancel
/// keeps what's copied whole, and nothing half-written.
@Test func aCopyUnderWayAsksAboutTheRest() throws {
    let d = try roomTree(), asked = Locked<[[Int64]]>([])
    defer { try? FileManager.default.removeItem(atPath: d) }
    try Data("old".utf8).write(to: URL(fileURLWithPath: d + "/dst/a"))
    let job = roomJob(d, free: 1999, answer: false, asked: asked)
    job.countWhileCopying = true
    let begun = DispatchSemaphore(value: 0)
    job.beforeCounting = { begun.wait() }
    job.resolveConflict = { [unowned job] _ in
        begun.signal()
        for _ in 0..<500 where job.progress.counting { usleep(10_000) }
        return (.overwrite, false)
    }
    job.run()
    // "a" was past its stop when the count came in: copied; asked before "b".
    #expect(asked.value == [[2000, 1999]] && job.progress.state == .cancelled)
    #expect(names(d + "/dst") == ["a"] && FileJob.lstat(d + "/dst/a")?.st_size == 1000)
}

/// Pause doesn't answer the question, and the answer doesn't end the pause; a cancel while it's asked wins over Copy Anyway.
@Test(.timeLimit(.minutes(1))) func roomPauseAndCancelKeepApart() throws {
    let d = try roomTree(), asked = Locked<[[Int64]]>([])
    defer { try? FileManager.default.removeItem(atPath: d) }
    let job = roomJob(d, free: 0, answer: true, asked: asked)
    let done = DispatchSemaphore(value: 0)
    job.onFinish = { done.signal() }
    job.isPaused = true
    job.start()
    for _ in 0..<500 where asked.value.isEmpty { usleep(10_000) }
    #expect(done.wait(timeout: .now() + 0.3) == .timedOut)
    #expect(job.isPaused && names(d + "/dst").isEmpty)
    job.isPaused = false
    done.wait()
    #expect(job.progress.state == .done && asked.value.count == 1)

    let cancelled = roomJob(d, free: 0, answer: true, asked: asked)
    cancelled.resolveRoom = { [unowned cancelled] _, _ in cancelled.cancel(); return true }
    cancelled.resolveConflict = { _ in Issue.record("went on"); return (.skip, false) }
    cancelled.run()
    #expect(cancelled.progress.state == .cancelled)
}

/// Synchronize's pairs: the first one's folder. And this Mac's real figures: known here, none for a folder that isn't.
@Test func pairsLookAtTheirFolderAndThisMacKnowsItsRoom() throws {
    let d = try roomTree()
    defer { try? FileManager.default.removeItem(atPath: d) }
    let job = FileJob(copyPairs: [(d + "/src/a", d + "/dst/x")]), at = Locked("")
    job.countWhileCopying = false
    job.clones = { _ in false }
    job.freeAt = { _, dir in at.update { $0 = dir }; return 0 }
    job.resolveRoom = { _, _ in false }
    job.run()
    #expect(at.value == d + "/dst" && job.progress.state == .cancelled && names(d + "/dst").isEmpty)
    #expect(LocalFS().room(d) ?? 0 > 0 && LocalFS().room(d + "/none") == nil)
}

/// To a server: `statvfs@openssh.com`, one round trip a job and only for a job that can ask.
@Test func roomOnAServerCostsOneRoundTrip() throws {
    let d = try roomTree(), asked = Locked<[[Int64]]>([])
    defer { try? FileManager.default.removeItem(atPath: d) }
    func trips(_ name: String, _ set: (FileJob) -> Void) throws -> (Int, FileJob) {
        try FileManager.default.createDirectory(atPath: d + "/" + name, withIntermediateDirectories: true)
        let job = FileJob(.copy, sources: ["a", "b", "c"].map { d + "/src/" + $0 }, from: .local, to: .sftp(.local()), destDir: d + "/" + name)
        set(job)
        let fs = RemoteFS(.local(), env: [:]), c = try fs.session()
        job.runAcross(fs)
        return (c.roundTrips, job)
    }
    let (plain, a) = try trips("one") { _ in }
    let (looked, b) = try trips("two") { $0.resolveRoom = { _, _ in Issue.record("there's room"); return false } }
    #expect(a.progress.state == .done && b.progress.state == .done)
    #expect(looked == plain + 1)
    let (_, c) = try trips("three") { $0.freeAt = { _, _ in 1 }; $0.resolveRoom = { n, f in asked.update { $0.append([n, f]) }; return false } }
    #expect(asked.value == [[3000, 1]] && c.progress.state == .cancelled && names(d + "/three").isEmpty)
}

/// D-043: after a refused login (a wrong password, the dialog's Cancel) a client's retries fail with it for 30 s. A
/// network that's down doesn't quiet anything, a connection made meanwhile ends it, and a new gate (Turn On) asks at once.
@Test func aRefusedTunnelLoginIsQuietForHalfAMinute() throws {
    func fails(_ gate: LoginGate, _ e: Error, after: TimeInterval = 0, up: Bool = false, logins: inout Int) {
        #expect(throws: (any Error).self) { try gate.pass(since: Date().addingTimeInterval(after), up: { up }) { logins += 1; throw e } }
    }
    let refused = SFTPError(message: "deploy@web: Permission denied (publickey,password).", connection: true)
    let gate = LoginGate()
    var n = 0
    fails(gate, refused, logins: &n)
    fails(gate, refused, after: 5, logins: &n)
    fails(gate, refused, after: 29, logins: &n)
    #expect(n == 1)
    fails(gate, refused, after: 31, logins: &n)
    #expect(n == 2)
    fails(LoginGate(), refused, logins: &n)
    #expect(n == 3, "a new gate")
    fails(gate, refused, after: 5, up: true, logins: &n)
    #expect(n == 4, "connected meanwhile: gone on")

    let (net, down) = (LoginGate(), SFTPError(message: "ssh: connect to host web port 22: Operation timed out", connection: true))
    var m = 0
    for after in [0.0, 5, 6] { fails(net, down, after: after, logins: &m) }
    #expect(m == 3 && !LoginGate.refused(CancellationError()))
}
