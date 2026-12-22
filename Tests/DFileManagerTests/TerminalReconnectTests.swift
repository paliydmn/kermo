import AppKit
@testable import DFMCore
import Testing
@testable import DFileManager

// Task 25: SSH sessions that ended — reconnected all at once, or by themselves after a drop — and Notify When Done.
// No server is asked anything: the logins are stand-ins, and ssh to an .invalid host ends by itself.

@MainActor private var windows: [NSWindow] = []   // the terminal holds its host view unowned

/// A terminal with an SSH tab a host, none connected.
@MainActor private func terminal(_ hosts: [String]) -> EmbeddedTerminal {
    _ = NSApplication.shared
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    let panels = NSView(frame: w.contentView!.bounds)
    w.contentView!.addSubview(panels)
    windows.append(w)
    let term = EmbeddedTerminal(covering: panels)
    term.restore(hosts.map { SFTPTarget(host: $0) })
    _ = term.show()
    return term
}

private struct Refused: LocalizedError { var errorDescription: String? }

/// How often a stand-in login ran, and what became of each.
private final class Logins: @unchecked Sendable {
    private let lock = NSLock()
    private var hosts: [String] = [], held = false
    var count: Int { lock.withLock { hosts.count } }
    func note(_ t: SFTPTarget) { lock.withLock { hosts.append(t.host) } }
}

@MainActor private func text(_ t: EmbeddedTerminal.Tab) -> String { t.view.contents()?.text ?? "" }

/// Each condition alone keeps a session from coming back by itself.
@MainActor @Test func onlyADropReconnectsByItself() {
    typealias Drop = EmbeddedTerminal.Drop
    let real = Drop(status: 255 << 8, loggedIn: true)
    #expect(real.reconnects)
    func but(_ change: (inout Drop) -> Void) -> Bool { var d = real; change(&d); return d.reconnects }
    #expect(!but { $0.status = 0 } && !but { $0.status = 1 << 8 } && !but { $0.status = EmbeddedTerminal.bySignal } && !but { $0.status = -1 })
    #expect(!but { $0.loggedIn = false }, "a password prompt cut short")
    #expect(!but { $0.byKermo = true }, "Disconnect gives 255 too")
    #expect(!but { $0.prod = true } && !but { $0.root = true } && !but { $0.locked = true } && !but { $0.on = false })
    #expect(!but { $0.quiet = 1 } && but { $0.quiet = 4 }, "typed just before: an `exit`, or half a line")
    #expect(!but { $0.again = 20 } && but { $0.again = 90 }, "not over and over")
}

extension ServerLockTests {
/// Dropped sessions: one quiet login for a server's tabs, then a new shell in each that says so; refused — one try, and
/// ↩ from then on; unreachable — as many as there are waits; Disconnect, ⎋ and a close stop it.
@MainActor @Test func droppedSessionsComeBackQuietly() async throws {
    let (login, waits, online) = (EmbeddedTerminal.quietLogin, EmbeddedTerminal.waits, Masters.online)
    defer { (EmbeddedTerminal.quietLogin, EmbeddedTerminal.waits, Masters.online) = (login, waits, online) }
    (EmbeddedTerminal.waits, Masters.online) = ([0.01, 0.01, 0.01], { true })
    func dropped(_ term: EmbeddedTerminal) async {
        for t in term.tabs {   // a session's process that ends as a dropped ssh does
            t.exitStatus = nil
            (t.loggedIn, t.cwd) = (true, "/srv/app")
            term.launch(t, "/bin/sh", ["-c", "exit 255"], cwd: "/")
        }
        await until { term.tabs.allSatisfy { $0.exitStatus != nil } }
    }

    let ok = Logins()
    EmbeddedTerminal.quietLogin = { t, _ in ok.note(t) }
    var term = terminal(["me@dfm-25.invalid", "me@dfm-25.invalid"])
    await dropped(term)
    await until { term.tabs.allSatisfy { text($0).contains("new session") } }
    #expect(ok.count == 1, "one login for both: \(ok.count)")
    #expect(term.tabs.allSatisfy { text($0).contains("connection lost") && text($0).contains("[new session on me@dfm-25.invalid in /srv/app]") && $0.auto })
    await until { term.tabs.allSatisfy { $0.exitStatus != nil } }
    #expect(term.tabs.allSatisfy { !$0.retrying } && term.retries.isEmpty, "it didn't stay up: ↩ now")

    let refused = Logins()
    EmbeddedTerminal.quietLogin = { t, _ in refused.note(t); throw Refused(errorDescription: "me@dfm-25.invalid: Permission denied (publickey).") }
    term = terminal(["me@dfm-25.invalid", "me@dfm-25.invalid"])
    await dropped(term)
    await until { term.retries.isEmpty }
    #expect(refused.count == 1 && term.tabs.allSatisfy { !$0.retrying && text($0).contains("Permission denied") && $0.reconnect != nil })

    // Another host key: one try, and the tab says that, not where the old key is.
    let changed = Logins(), new = HostKeyChange(host: "dfm-25.invalid", file: "/tmp/known_hosts", line: 12, keyType: "ED25519", fingerprint: "SHA256:x")
    EmbeddedTerminal.quietLogin = { t, _ in changed.note(t); throw SFTPError(message: new.message(t.host), connection: true, hostKey: new) }
    term = terminal(["me@dfm-25.invalid"])
    await dropped(term)
    await until { term.retries.isEmpty }
    #expect(changed.count == 1 && text(term.tabs[0]).contains("host key has changed") && !text(term.tabs[0]).contains("Old key"))

    let away = Logins()
    EmbeddedTerminal.quietLogin = { t, _ in away.note(t); throw Refused(errorDescription: "ssh: connect to host x port 22: Operation timed out") }
    term = terminal(["me@dfm-25.invalid"])
    await dropped(term)
    await until { term.retries.isEmpty }
    #expect(away.count == 3 && !term.tabs[0].retrying && text(term.tabs[0]).contains("timed out"))

    // Held in the login: each way out cancels it, and its late yes starts nothing.
    for way in ["disconnect", "escape", "close", "lock"] {
        let held = Logins()
        EmbeddedTerminal.quietLogin = { t, cancel in
            held.note(t)
            for _ in 0..<500 where !cancel.isCancelled { usleep(10_000) }
        }
        term = terminal(["me@dfm-25.invalid"])
        await dropped(term)
        await until { held.count == 1 }
        let t = term.tabs[0]
        #expect(t.retrying && term.retries.count == 1)
        switch way {
        case "disconnect": term.letGo { _ in true }
        case "lock": term.giveUp(term.tabs)
        case "escape": #expect(term.handleKey(key(53)) && term.tabs.count == 1, "⎋ stops it, the tab stays")
        default: term.close(t.id)
        }
        #expect(!t.retrying && term.retries.isEmpty, "\(way)")
        try await Task.sleep(for: .milliseconds(100))
        #expect(!text(t).contains("new session") && !t.isRunning, "\(way)")
    }
}

/// Production, root and a locked server: nothing is tried, no Touch ID comes up; the tab offers ↩.
@MainActor @Test func aDropOnProductionWaitsForYou() async {
    var prod = SavedServer(address: "me@prod-25.invalid")!, locked = SavedServer(address: "me@locked-25.invalid")!
    (prod.prod, locked.locked) = (true, true)
    ServerLock.servers = { [prod, locked] }
    defer { ServerLock.servers = { [] } }
    let term = terminal(["me@prod-25.invalid", "root@other-25.invalid", "me@locked-25.invalid", "me@plain-25.invalid"])
    await ServerLock.learn(term.tabs.compactMap(\.target))
    term.tabs.forEach { $0.loggedIn = true }
    #expect(term.tabs.map { term.drop($0, status: 255 << 8).reconnects } == [false, false, false, true])
    term.tabs[3].view.type("exi")
    #expect(!term.drop(term.tabs[3], status: 255 << 8).reconnects, "typed a moment ago")
}
}

@MainActor private func key(_ code: UInt16) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
}

/// Reconnect All: a server's first session starts alone, the others once it's in; the button counts them.
@MainActor @Test func reconnectAllLogsInOnceAServer() async {
    let term = terminal(["a@dfm-25.invalid", "a@dfm-25.invalid", "a@dfm-25.invalid"])
    #expect(term.tabs[0].reconnectAll?.title == "Reconnect All (3)" && term.tabs[0].reconnectAll?.isHidden == false)
    term.reconnectAll()
    await until { term.tabs[0].exitStatus == nil }
    #expect(term.tabs.map { $0.exitStatus == nil } == [true, false, false] && term.tabs[0].followers.count == 2, "the first logs in alone")
    term.loggedIn(term.tabs[0])
    #expect(term.tabs.allSatisfy { $0.exitStatus == nil } && term.tabs[0].followers.isEmpty)
    await until { term.tabs.allSatisfy { $0.exitStatus != nil } }
    term.reconnectAll()
    await until { term.tabs[0].exitStatus == nil }
    await until { term.tabs[0].exitStatus != nil }
    #expect(term.tabs[0].followers.isEmpty && term.tabs[1].exitStatus != nil, "not let in: the others aren't tried")
}

extension ServerLockTests {
/// Notify When Done: the tab, the exit code and the time — never the command —, only when it isn't seen; a connection
/// lost says it isn't known; nothing running: not turned on, and why.
@MainActor @Test func notifyWhenDoneSaysHowItEnded() async {
    let notices = ToolJobs.notices
    defer { ToolJobs.notices = notices }
    var posted: [(title: String, body: String, info: [String: String])] = []
    ToolJobs.notices = .init(allowed: { true }, ask: {}, post: { _, title, body, info in posted.append((title, body, info)) })
    let term = terminal(["me@dfm-25.invalid", "me@dfm-26.invalid"]), t = term.tabs[0]
    var front = false
    term.inFront = { front }
    #expect(term.toggleNotify(t) == "Nothing is running in this tab")
    // A stand-in for a server's shell: it asks for bracketed paste at its prompt only, and tells each command's end.
    func shell(_ after: String) async {
        t.exitStatus = nil
        term.launch(t, "/bin/sh", ["-c", "stty -echo; printf '\\033[?2004h$ '; read x; printf '\\033[?2004l'; sleep 1; \(after)"], cwd: "/")
        await until { t.takesText }
        t.view.type("mysql -psecret\r")
        await until { !t.takesText }
    }
    await shell("printf '\\033]133;D;3\\007\\033[?2004h$ '; sleep 30")
    #expect(term.toggleNotify(t) == nil && t.awaited != nil)
    await until { !posted.isEmpty }
    #expect(posted.first?.title == "me@dfm-25.invalid: command finished" && posted.first?.body.hasPrefix("exit 3 · 0:0") == true, "\(posted)")
    #expect(posted.first?.info == ["terminal": t.id.uuidString] && t.awaited == nil && !posted.contains { ($0.title + $0.body).contains("secret") })
    t.view.process.terminate()
    await until { t.exitStatus != nil }

    posted = []
    await shell("exit 255")
    #expect(term.toggleNotify(t) == nil)
    await until { !posted.isEmpty }
    #expect(posted.map(\.title) == ["me@dfm-25.invalid: connection lost"] && posted.first?.body == "not known whether the command finished")

    posted = []
    await shell("exit 0")   // `make; exit`
    #expect(term.toggleNotify(t) == nil)
    await until { !posted.isEmpty }
    #expect(posted.map(\.title) == ["me@dfm-25.invalid: session ended"])

    posted = []
    await shell("printf '\\033[?2004hGo on? '; sleep 30")   // no exit code: it may be a question
    #expect(term.toggleNotify(t) == nil)
    await until { !posted.isEmpty }
    #expect(posted.map(\.title) == ["me@dfm-25.invalid: ready for input"])
    t.view.process.terminate()
    await until { t.exitStatus != nil }

    posted = []
    front = true   // seen as it happens
    await shell("printf '\\033[?2004h$ '; sleep 30")
    #expect(term.toggleNotify(t) == nil)
    await until { t.awaited == nil }
    #expect(posted.isEmpty)
    t.view.process.terminate()
}
}

extension ServerLockTests {
/// Between the jobs of a loop the shell has the terminal a moment: that isn't its end. (`zsh -f`: no history of yours.)
@MainActor @Test func aLoopIsntDoneBetweenItsJobs() async throws {
    let notices = ToolJobs.notices
    defer { ToolJobs.notices = notices }
    var posted: [String] = []
    ToolJobs.notices = .init(allowed: { true }, ask: {}, post: { _, title, body, _ in posted.append(title + " " + body) })
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    let panels = NSView(frame: w.contentView!.bounds)
    w.contentView!.addSubview(panels)
    windows.append(w)
    let term = EmbeddedTerminal(covering: panels)   // not shown: its shell doesn't start by itself
    term.restore(.init(tabs: [try JSONDecoder().decode(EmbeddedTerminal.SavedTab.self, from: Data(#"{"vertical":true,"panes":[{"folder":"/"}]}"#.utf8))], shown: 0))
    let t = try #require(term.tabs.first)
    t.waiting = nil
    term.launch(t, "/bin/zsh", ["-f", "-i"], execName: "-zsh", cwd: "/")
    #expect(await term.waitForText(t, seconds: 20))
    t.view.type("for i in 1 2 3 4 5 6; do sleep 0.3; : {1..300000}; done; sleep 1\r")
    let from = Date()
    await until { !t.isAtPrompt }
    #expect(term.toggleNotify(t) == nil)
    await until { !posted.isEmpty }
    #expect(Date().timeIntervalSince(from) >= 2.8 && posted.count == 1, "\(posted)")
    #expect(posted.first?.contains("command finished") == true)
    term.close(t.id)
}
}
