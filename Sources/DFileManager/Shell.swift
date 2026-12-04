import AppKit
import DFMCore
import UniformTypeIdentifiers

/// Runs shell commands in an output window (⌘E ⇧↩, a server panel's ⌘E, tar / diff / git) or hands them to the
/// terminal app (⌘↩). ⌘E ↩ on a local panel types into the ⌃O shell instead: `EmbeddedTerminal.run`.
@MainActor
enum Shell {
    /// Login shell, so PATH matches what the user has in their terminal (Homebrew etc.).
    /// `onExit` gets the exit status.
    /// `title`: what it does, for the window, in place of the command line. `failed`: said under it if it fails.
    static func run(_ command: String, in dir: String, diff: Bool = false, title: String? = nil, failed: String? = nil,
                    onExit: @escaping @MainActor (Int32) -> Void = { _ in }) {
        OutputWindow.start(command, in: dir, on: nil, diff: diff, title: title, failed: failed, onExit: onExit)
    }

    /// On a server, in its folder `dir`, over the panel's ssh connection (the login shell there runs it). `follow`: a
    /// simple command that runs until stopped (`journalctl -f`), which then ends there too (`SSHCommand.endsWithSSH`).
    static func run(_ command: String, on server: SFTPTarget, in dir: String, follow: Bool = false, title: String? = nil,
                    onExit: @escaping @MainActor (Int32) -> Void = { _ in }) {
        OutputWindow.start(command, in: dir, on: server, diff: false, follow: follow, title: title, onExit: onExit)
    }

    /// One command on several servers (Run on Servers…), in one output window: each line as it comes, "web1 │ …", stderr
    /// in red; then the summary. ⎋ stops them all and keeps the window; again, closes it. `ended`: each server's outcome
    /// (its index in `servers`) as soon as it's known — whatever becomes of the window. `skipped`: named in the summary
    /// (locked, Touch ID refused). `again`: ⌘R once it's over (given this window, for a question); true — it started
    /// again, in a window of its own — closes this one.
    static func run(_ command: String, on servers: [MultiRun.Server], skipped: [String], env: [String: String], title: String,
                    again: (@MainActor (NSWindow?) async -> Bool)? = nil, ended: @escaping @MainActor (Int, MultiRun.Outcome) -> Void) {
        OutputWindow.start(command, on: servers, skipped: skipped, env: env, title: title, again: again, ended: ended)
    }

    /// What the server's login shell runs for `command` in `dir`: a follow wrapped to end with ssh (its stdin then a
    /// pipe held open, see `OutputWindow`).
    static func remote(_ command: String, in dir: String, follow: Bool) -> String {
        SSHCommand.inDir(dir, follow ? SSHCommand.endsWithSSH(command) : command)
    }

    /// Fire-and-forget (GUI tools like `code --diff`): no output window.
    static func spawn(_ command: String, in dir: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", command]
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    /// At quit: what the output windows run (`tail -f`, a `| grep` pipeline) ends with the app.
    static func terminateAll() { OutputWindow.terminateAll() }
    /// For the quit confirmation: the output windows whose command (or what it left behind) still runs, or nil.
    static var busy: String? { OutputWindow.busy }

    /// R1: what asks first on a production server (`ShellRisk.isDangerous`).
    nonisolated static func isDangerous(_ command: String) -> Bool { ShellRisk.isDangerous(command) }

    static func runInTerminal(_ command: String, in dir: String, terminalApp: URL) {
        let script = "#!/bin/zsh -l\ncd \(ShellContext.quote(dir)) || exit 1\n\(command)\necho\nexec $SHELL -l\n"
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dfm-command-\(UUID().uuidString).command")   // swept a day later (TempCopies)
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            chmod(url.path, 0o700)
            NSWorkspace.shared.open([url], withApplicationAt: terminalApp, configuration: NSWorkspace.OpenConfiguration())
        } catch {
            (NSApp.delegate as? AppDelegate)?.showError(error)
        }
    }
}

/// Appends output from a pty (sftp's progress meter): CRLF line ends, a lone CR redraws the current line,
/// and `script` echoes the EOF of its empty stdin as "^D" + 2 backspaces. A chunk ending in CR may be the
/// first half of a CRLF, so that CR waits in `pendingCR` for the next chunk.
func appendTerminalOutput(_ chunk: String, to storage: NSTextStorage, pendingCR: inout Bool, attributes: [NSAttributedString.Key: Any]) {
    var s = (pendingCR ? "\r" : "") + chunk
    pendingCR = s.hasSuffix("\r")
    if pendingCR { s.removeLast() }
    s = s.replacingOccurrences(of: "^D\u{8}\u{8}", with: "").replacingOccurrences(of: "\r\n", with: "\n")
    for (i, part) in s.components(separatedBy: "\r").enumerated() {
        if i > 0 {
            let text = storage.string as NSString
            let newline = text.range(of: "\n", options: .backwards).location
            let from = newline == NSNotFound ? 0 : newline + 1
            storage.deleteCharacters(in: NSRange(location: from, length: text.length - from))
        }
        storage.append(NSAttributedString(string: part, attributes: attributes))
    }
}

/// `data` as text up to its last whole UTF-8 character: a character the read cut waits in `rest` and is finished by the
/// next chunk. Empty `data` is the end of the stream: what's left shows as is (a really bad byte: U+FFFD).
func utf8Chunk(_ data: Data, rest: inout Data) -> String {
    let all = rest + data
    let end = data.isEmpty ? all.count : FollowReader.utf8Boundary(all)
    rest = Data(all.dropFirst(end))
    return String(decoding: all.prefix(end), as: UTF8.self)
}

/// Output read off the pipes and not shown yet, per stream (stdout, stderr): a chatty command hops to the main thread
/// once per batch, not once per read.
final class Inbox: @unchecked Sendable {
    private let lock = NSLock()
    /// In the order read — an error line stays next to the output around it. Empty data: that stream's EOF.
    private var parts: [(stream: Int, data: Data)] = [], scheduled = false
    /// While the main thread is busy (a sheet, a slow Keychain) a firehose (`cat /dev/urandom | base64`) piled up
    /// here without end. Past `limit` the oldest pieces go, as the window drops its oldest lines anyway (`trimmed`).
    static let limit = 8 << 20
    private var bytes = 0, cut = false
    private(set) var peak = 0

    /// Adds a read (empty: EOF); true if the main thread has to be asked to take it.
    func put(_ d: Data, _ stream: Int) -> Bool {
        lock.withLock {
            // Pieces of up to 1 MB: the oldest go whole, nothing is copied to cut one.
            if !d.isEmpty, let last = parts.last, last.stream == stream, !last.data.isEmpty, last.data.count < 1 << 20 {
                parts[parts.count - 1].data.append(d)
            } else { parts.append((stream, d)) }
            bytes += d.count
            while bytes > Self.limit, let i = parts.firstIndex(where: { !$0.data.isEmpty }) {   // an EOF stays
                bytes -= parts.remove(at: i).data.count
                cut = true
            }
            peak = max(peak, bytes)
            defer { scheduled = true }
            return !scheduled
        }
    }

    /// What's there, and whether some of it went (`limit`).
    func take() -> (parts: [(stream: Int, data: Data)], cut: Bool) {
        lock.withLock {
            defer { parts = []; bytes = 0; cut = false; scheduled = false }
            return (parts, cut)
        }
    }
}

/// An output window, seeing its key equivalents before the main menu does (⌘R is Refresh there) — and ↩ before its
/// text does (a read-only text view took the first ↩, and focus went to the window).
private final class KeyWindow: NSWindow {
    var onKey: ((NSEvent) -> Bool)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool { onKey?(event) == true || super.performKeyEquivalent(with: event) }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, [36, 76].contains(event.keyCode), onKey?(event) == true { return }
        super.sendEvent(event)
    }
}

/// Lines of several servers (`MultiRun`) read off their pipes and not shown yet: the main thread takes them in batches.
private final class LineInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [(server: Int, text: String, error: Bool)] = [], scheduled = false

    /// True if the main thread has to be asked to take it.
    func put(_ line: (Int, String, Bool)) -> Bool {
        lock.withLock {
            lines.append(line)
            defer { scheduled = true }
            return !scheduled
        }
    }

    func take() -> [(server: Int, text: String, error: Bool)] {
        lock.withLock {
            defer { lines = []; scheduled = false }
            return lines
        }
    }
}

@MainActor
final class OutputWindow: NSWindowController, NSWindowDelegate {
    private static var open: [OutputWindow] = []
    private let process = Process()
    private let started = Date()
    /// Run on Servers': stops them all — no process of the window's own then.
    private var servers: CancelFlag?
    /// Set once they're all over: what `alive` reads, also at quit (no run loop to hear it then).
    private let over = CancelFlag()

    static func start(_ command: String, in dir: String, on server: SFTPTarget?, diff: Bool, follow: Bool = false, title: String?,
                      failed: String? = nil, onExit: @escaping @MainActor (Int32) -> Void) {
        let w = OutputWindow(command, dir, server, diff, follow, failed, onExit)
        w.target = server?.asUser
        if let title { w.window?.title = title.bidiVisible }
        open.append(w)
        w.showWindow(nil)
        w.window?.listInWindowsMenu()
    }

    /// The same, its window never shown: a panel shows its text (`text`) — a list row's log next door. Closing the
    /// window (`close()`) stops it as closing a shown one does. It isn't "a command running in an output window" at quit.
    static func embedded(_ command: String, on server: SFTPTarget?, follow: Bool) -> OutputWindow {
        let w = OutputWindow(command, "/", server, false, follow, nil) { _ in }
        w.embedded = true
        w.window?.setFrameAutosaveName("")   // the shown ones' size isn't this hidden one's
        open.append(w)   // `terminateAll` at quit
        return w
    }

    /// A run that's over already (a Tools action's `window`): what it said, stderr in red, how it ended. `save`: the
    /// name Save… offers (the action's `save`). `target`: the server it's about (Send To…). `command`: what ran, as its
    /// question showed it — a failed run has ✨ Explain (its text is the payload's masked one: a secret typed in its
    /// form is ••• there).
    @discardableResult
    static func show(_ out: String, errors: String, title: String, status: Int32, ok: Bool, save: String? = nil, target: SFTPTarget? = nil,
                     command: String? = nil) -> OutputWindow {
        let w = OutputWindow(out: out, errors: errors, status: status, ok: ok)
        w.window?.title = title.bidiVisible
        w.saveName = save
        w.target = target?.asUser
        w.command = command
        if !ok, let command, Self.app()?.explains == true {
            w.window?.docFrame?.actions = [("✨ Explain", { @MainActor [weak w] in w?.explain(command, on: target) })]
        }
        open.append(w)
        w.showWindow(nil)
        w.window?.listInWindowsMenu()
        return w
    }

    /// A Tools long job's log (§7.6): what Kermo has of it, more as it comes (`add`), how it went (`said`). Closing it
    /// stops nothing: the job runs on, and Activity follows it.
    static func log(_ text: Data, title: String, status: String, target: SFTPTarget? = nil) -> OutputWindow {
        let w = OutputWindow(out: "", errors: "", status: 0, ok: true)
        w.window?.title = title.bidiVisible
        w.target = target?.asUser
        w.add(text)
        w.said(status)
        open.append(w)
        w.showWindow(nil)
        w.window?.listInWindowsMenu()
        return w
    }

    func add(_ d: Data) { if let tv, !d.isEmpty { append(d, false, in: tv) } }
    func said(_ status: String) { window?.docFrame?.text = status }

    /// A Tools `follow` run (§2): its payload on `server`'s `sh -s` (this Mac's for a local target), its output after
    /// the start marker as it comes — a container runtime's prefix stripped (`cri`), stderr in red — stdin held open:
    /// closing the window ends ssh, and the watcher there the run. It holds one of the server's channels while it
    /// runs (`ToolExec.channel`). `embedded`: a panel shows its text next door, its window never shown.
    @discardableResult
    static func follow(_ p: ToolPayload, password: String?, on server: SFTPTarget, title: String, cri: Bool, embedded: Bool = false,
                       target: SFTPTarget? = nil) -> OutputWindow {
        let w = OutputWindow(p, password: password, on: server, cri: cri)
        w.window?.title = title.bidiVisible
        w.target = target?.asUser
        open.append(w)
        if embedded {
            w.embedded = true
            w.window?.setFrameAutosaveName("")
        } else {
            w.showWindow(nil)
            w.window?.listInWindowsMenu()
        }
        return w
    }

    private init(_ p: ToolPayload, password: String?, on server: SFTPTarget, cri: Bool) {   // the title names the place already
        let (w, tv) = Self.window()
        let cancel = CancelFlag()
        servers = cancel   // what stops it; `over` says it's over
        super.init(window: w)
        own(w)
        let inbox = inbox, over = over, env = SSHAskpass.env, command = ToolRunner.command, stdin = p.stdin(password: password)
        let hop: @Sendable (Data, Int) -> Void = { [weak self] d, stream in
            guard !d.isEmpty, inbox.put(d, stream) else { return }   // else a hop is on its way: it takes this too
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.drain(in: tv) } }
        }
        Thread { [weak self] in
            var reader = ToolRunOutput(nonce: p.nonce), strip = ToolCRI()
            let r = Result {
                try ToolExec.channel(server, cancel: cancel) {
                    try SSHCommand.run(server, command(p), env: env, cancel: cancel, stdin: stdin, holdStdin: cancel, onErrors: { hop(p.mask($0), 1) }) { chunk in
                        var d = reader.feed(chunk)
                        if cri { d = strip.feed(d) }
                        hop(p.mask(d), 0)   // a secret typed in its sheet, as stderr's
                    }
                }
            }
            over.cancel()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.drain(in: tv)
                    switch r {
                    case .success(let (status, _)): self.window?.docFrame?.text = cancel.isCancelled ? "stopped" : "exit \(status)"
                    case .failure(is CancellationError): self.window?.docFrame?.text = "stopped"
                    case .failure(let e): self.append(Data((e.localizedDescription + "\n").utf8), true, in: tv)
                    }
                    self.window?.docFrame?.showKeys()
                }
            }
        }.start()
    }

    /// Report On (task 24): `command` run as `start` runs it — no terminal, stdin empty; on a server it ends with ssh
    /// (`follow`) — its output under a cover till it ends: where it runs and for how long, Stop (⎋), In Activity. After
    /// a minute: Wait 1 Min More (↩), Show Output (from then on as it comes), In Activity, Stop — and, when it said
    /// nothing yet, Run in Terminal (`inTerminal`: waiting for input it never gets here?). Once over: the output, ↩
    /// closes, ⌘R `again`. In Activity — or closing the window — hides it and it runs on (Activity's card, `id`); only
    /// Stop stops it. `ended`: once over, the window still there to read (`reportOutput`, `lastLine`, `stopped`); one
    /// over while hidden closes then.
    static func runReport(_ command: String, in dir: String, on server: SFTPTarget?, title: String, id: UUID = UUID(),
                          again: @escaping @MainActor (NSWindow?) async -> Bool, inTerminal: @escaping @MainActor () -> Void,
                          ended: @escaping @MainActor (OutputWindow, Int32) -> Void) {
        weak var me: OutputWindow?
        let w = OutputWindow(command, dir, server, false, server != nil, nil) { status in me.map { ended($0, status) } }
        me = w
        w.target = server?.asUser
        w.window?.title = title.bidiVisible
        (w.again, w.inTerminal, w.reports, w.reportID) = (again, inTerminal, true, id)
        w.waitTill = w.started.addingTimeInterval(Self.reportWait)
        w.coverRunning()
        open.append(w)
        w.showWindow(nil)
        w.window?.listInWindowsMenu()
    }
    /// How long a report waits before asking. Tests: less.
    static var reportWait: TimeInterval = 60

    private var reports = false, waitTill = Date(), inTerminal: (@MainActor () -> Void)?
    /// A report's window: running (maybe hidden), over and still open, or its kept output (`Reports.show`).
    var reportID: UUID?
    /// In Activity — not minimized, nor Kermo hidden: its end closes it, unseen.
    private(set) var hidden = false
    override func showWindow(_ sender: Any?) {
        hidden = false
        super.showWindow(sender)
    }
    /// A report's window — running (maybe hidden) or still open.
    static func report(_ id: UUID) -> OutputWindow? { open.first { $0.reportID == id } }
    /// Stopped by the user (⎋, Stop, closed after a Stop): not an exit of its own.
    var stopped: Bool { stopAsked }
    /// Where the report's own text ends — before the "[exit N]" its end adds. nil: all of it.
    private var bodyLength: Int?

    /// In Activity — and closing a running report's window: hidden, it runs on (`close()` still stops it).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard reports, alive, !stopAsked else { return true }
        sender.orderOut(nil)
        hidden = true
        Self.app()?.ops?.changed()
        Self.app()?.tools.jobs.askToNotify()   // its end may come while Kermo isn't in front
        return false
    }
    private var inActivity: (String, @MainActor () -> Void) { ("In Activity", { [weak self] in self?.window?.performClose(nil) }) }
    /// The running cover's words and their clock.
    private var clock: (label: NSTextField, timer: Timer)?

    private func coverRunning() {
        let spin = NSProgressIndicator()
        spin.style = .spinning
        spin.startAnimation(nil)
        let label = NSTextField(labelWithString: "")
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        let buttons = NSStackView(views: [Activity.button("Stop") { [weak self] in self?.cancelOperation(nil) }, Activity.button(inActivity.0, inActivity.1)])
        let column = NSStackView(views: [spin, label, buttons]), view = NSView()
        column.orientation = .vertical
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        NSLayoutConstraint.activate([column.centerXAnchor.constraint(equalTo: view.centerXAnchor), column.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        window?.docFrame?.cover = view
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)   // on through a menu or a resize too
        clock = (label, timer)
        tick()
    }

    private func tick() {
        guard let clock else { return }
        let place = target.map { SavedServer.name(for: $0) } ?? "This Mac"
        clock.label.stringValue = "Running on \(place) · \(Activity.duration(Date().timeIntervalSince(started)))\n"
            + "Its output shows here when it ends. In Activity — or closing the window — keeps it running; ⎋ stops it."
        if Date() >= waitTill, !stopAsked { askToWait() }
    }

    /// A minute (more) gone: the choice, over the output so far.
    private func askToWait() {
        let quiet = tv?.string.isEmpty != false, t = Activity.duration(Date().timeIntervalSince(started))
        uncover()
        var choices: [(String, @MainActor () -> Void)] = [
            ("Wait 1 Min More", { [weak self] in self?.waitTill = Date().addingTimeInterval(Self.reportWait); self?.coverRunning() }),
            ("Show Output", { [weak self] in self?.uncover() }),
            inActivity,
            ("Stop", { [weak self] in self?.cancelOperation(nil) })]
        if quiet, let inTerminal { choices.append(("Run in Terminal", { [weak self] in self?.window?.close(); inTerminal() })) }
        window?.docFrame?.cover = Banner(cover: "Still running after \(t)"
                                         + (quiet ? ", with no output so far.\nWaiting for input? It gets none here." : "."), choices)
    }

    private func uncover() {
        clock?.timer.invalidate()
        clock = nil
        window?.docFrame?.cover = nil
        window?.makeFirstResponder(tv)   // ⌘F, ⌘A, the arrows: the text's
        if reports, !gone { window?.docFrame?.actions = stopAsked ? [] : [inActivity] }   // its output as it comes
    }

    /// A report over and shown: ↩ closes it. What it left running in the background isn't its run any more: closing
    /// leaves that alone (`gone` once the run is over).
    private var closable: Bool { reports && !alive && window?.docFrame?.cover == nil }

    /// Embedded: its text, taken out of the window for a panel to show.
    var text: NSScrollView? { window?.docFrame?.scroll }
    private var embedded = false

    static func start(_ command: String, on servers: [MultiRun.Server], skipped: [String], env: [String: String], title: String,
                      again: (@MainActor (NSWindow?) async -> Bool)?, ended: @escaping @MainActor (Int, MultiRun.Outcome) -> Void) {
        let w = OutputWindow(servers, skipped: skipped, command: command, env: env, again: again, ended: ended)
        w.window?.title = title.bidiVisible
        open.append(w)
        w.showWindow(nil)
        w.window?.listInWindowsMenu()
    }

    /// The window and its text view, empty.
    private static func window() -> (KeyWindow, NSTextView) {
        let w = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 520),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 4, height: 4)
        tv.usesFindBar = true
        w.contentView = DocFrame(scroll, size: w.contentRect(forFrameRect: w.frame).size)
        w.docFrame?.text = "running…"
        w.center()
        w.setFrameAutosaveName("Output")
        return (w, tv)
    }

    /// A follow's stdin, held open while its ssh runs and never written (`SSHCommand.endsWithSSH`).
    private var held: FileHandle?

    private init(_ command: String, _ dir: String, _ server: SFTPTarget?, _ diff: Bool, _ follow: Bool, _ failed: String?,
                 _ onExit: @escaping @MainActor (Int32) -> Void) {
        let (w, tv) = Self.window()
        w.title = command.bidiVisible
        w.subtitle = DocFrame.place(dir, host: server.map { SavedServer.name(for: $0) })
        self.command = diff ? nil : command   // a diff's text is the compared files', from wherever they are: not ⇧⌘I's
        super.init(window: w)
        own(w)

        if let server {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            process.arguments = SSHCommand.arguments(server, command: Shell.remote(command, in: dir, follow: follow), tty: false)
            process.environment = ProcessInfo.processInfo.environment.merging(SSHAskpass.env) { $1 }
            process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        } else {
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command]
            process.currentDirectoryURL = URL(fileURLWithPath: dir)
        }
        if server != nil, follow {
            let input = Pipe()
            process.standardInput = input
            held = input.fileHandleForWriting
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let inbox = inbox
        for (pipe, stream) in [(out, 0), (err, 1)] {
            let h = pipe.fileHandleForReading, fd = h.fileDescriptor   // fileDescriptor raises once the handle is closed
            // POSIX read: FileHandle.availableData raises (an uncatchable ObjC exception) on some read errors.
            Thread { [weak self] in
                var buf = [UInt8](repeating: 0, count: 1 << 16)
                while true {
                    let n = Darwin.read(fd, &buf, buf.count)
                    if n < 0 && errno == EINTR { continue }
                    // Empty: EOF, or a read error — the stream's end either way.
                    if inbox.put(n > 0 ? Data(buf[0..<n]) : Data(), stream) {   // else a hop is on its way: it takes this too
                        DispatchQueue.main.async { MainActor.assumeIsolated { self?.drain(in: tv) } }
                    }
                    if n <= 0 { break }
                }
                try? h.close()
            }.start()
        }
        process.terminationHandler = { [weak self] p in
            let status = p.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.status = status; try? self?.held?.close(); self?.ended() } }
            // A child that keeps a pipe (`./server &`) would hold the report forever: half a second after the exit it comes anyway.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.ended(now: true) } }
        }
        awaitsReport = true
        report = { [weak self] in
            guard let self else { return }
            let secs = String(format: "%.1fs", Date().timeIntervalSince(self.started))
            self.window?.docFrame?.text = "exit \(self.status) · \(secs)" + (self.trimmed ? " · only the last 4 MB kept" : "")
            self.window?.docFrame?.showKeys()
            if self.reports {
                self.bodyLength = tv.textStorage?.length
                self.window?.docFrame?.actions = []
            }
            if diff {
                // diff exits 1 when files differ — that's the normal case, not an error.
                Self.colorizeDiff(tv)
                if self.status == 0 { self.append(Data("Files are identical.\n".utf8), false, in: tv) }
            } else if self.status != 0 {
                self.append(Data("\n[exit \(self.status)]\n".utf8), true, in: tv)
                if let failed { self.append(Data((failed + "\n").utf8), false, in: tv) }
                if !self.stopAsked, !self.embedded, Self.app()?.explains == true {   // ✨: not for a run ⎋ stopped
                    self.window?.docFrame?.actions = [("✨ Explain", { @MainActor [weak self] in self?.explain(command, on: server) })]
                }
            }
            if self.reports {
                if self.stopAsked { self.forceKill() }   // a child that ignored the SIGTERM: `gone` would spare it
                self.gone = true
                self.uncover()
                self.window?.docFrame?.showKeys()   // ↩ closes it now
            }
            onExit(self.status)
            if self.reports, self.hidden { self.window?.close() }   // Activity has it now
            self.awaitsReport = false
            Self.stopping.removeAll { $0 === self }   // kept till here when it outlived its SIGKILL's 2 s (`windowWillClose`)
        }
        do { try process.run() } catch {   // its folder gone: said, and over — no pipe was handed on, so ours end them
            append(Data("\(error.localizedDescription)\n".utf8), true, in: tv)
            try? out.fileHandleForWriting.close()
            try? err.fileHandleForWriting.close()
            status = 127
            ended()
        }
    }

    private init(out: String, errors: String, status: Int32, ok: Bool) {   // the title names the place already
        let (w, tv) = Self.window()
        super.init(window: w)
        own(w)
        for (text, isErr) in [(out, false), (errors, true)] where !text.isEmpty {
            append(Data((text.hasSuffix("\n") ? text : text + "\n").utf8), isErr, in: tv)
            append(Data(), isErr, in: tv)   // its last character, if a read had cut it
        }
        w.docFrame?.text = ok ? "done" : "exit \(status)"
        w.docFrame?.showKeys()
    }

    /// Run on Servers': `MultiRun` on a thread of its own, its lines taken in batches; the summary once all are over.
    private init(_ list: [MultiRun.Server], skipped: [String], command: String, env: [String: String],
                 again: (@MainActor (NSWindow?) async -> Bool)?, ended: @escaping @MainActor (Int, MultiRun.Outcome) -> Void) {
        let (w, tv) = Self.window()
        let count = list.count + skipped.count
        w.subtitle = "\(count) server\(count == 1 ? "" : "s")"
        let cancel = CancelFlag()
        servers = cancel
        self.again = again
        super.init(window: w)
        own(w)
        let names = list.map(\.name), width = names.map(\.count).max() ?? 0   // the skipped have no lines
        let inbox = LineInbox(), over = over
        Thread { [weak self] in
            let outcomes = MultiRun.run(list, command, env: env, cancel: cancel, ended: { i, o in
                DispatchQueue.main.async { MainActor.assumeIsolated { ended(i, o) } }   // not through the window: it may be gone
            }) { i, text, error in
                guard inbox.put((i, text, error)) else { return }   // a hop is on its way already: it takes this too
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.show(inbox.take(), names, width, in: tv) } }
            }
            over.cancel()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.show(inbox.take(), names, width, in: tv)
                    let summary = MultiRun.summary(zip(names, outcomes).map { ($0, $1) } + skipped.map { ($0, .skipped) })
                    let text = NSMutableAttributedString(string: "\n" + summary + "\n", attributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .bold), .foregroundColor: NSColor.textColor])
                    let all = text.string as NSString, x = all.range(of: "✗")
                    if x.location != NSNotFound {   // the failures in red, with their names
                        let next = all.range(of: "  ", range: NSRange(location: x.location, length: all.length - x.location)).location
                        text.addAttribute(.foregroundColor, value: Palette.fail,
                                          range: NSRange(location: x.location, length: (next == NSNotFound ? all.length - 1 : next) - x.location))
                    }
                    tv.textStorage?.append(text)
                    self.kept(in: tv)
                    self.window?.docFrame?.text = (cancel.isCancelled ? "stopped" : "done") + " · " + String(format: "%.1fs", Date().timeIntervalSince(self.started))
                    self.window?.docFrame?.showKeys()
                }
            }
        }.start()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Run on Servers': the same command on the same servers, once it's over (⌘R, or its slot).
    private var again: (@MainActor (NSWindow?) async -> Bool)?
    private func runAgain() {
        guard let again else { return }
        if alive { NSSound.beep() } else { Task { if await again(window) { window?.close() } } }
    }

    /// Its keys, on its key bar and F1 over it: ⎋ stops what runs, then closes; ⌘R runs it again where it can; ⌘C with
    /// nothing selected copies it all, ⌘S saves it; F2 sends it to a tool, where one takes text.
    static func keys(of window: NSWindow?) -> [AppDelegate.KeyRow]? {
        open.first { $0.window === window && window != nil }.map { o in
            let running = !o.stopAsked && o.alive
            return [AppDelegate.KeyRow(section: "Output", title: running ? "Stop" : "Close", key: o.closable ? "↩" : "⎋") { o.cancelOperation(nil) }]
                + (o.again == nil || running ? [] : [AppDelegate.KeyRow(section: "Output", title: "Run Again", key: "⌘R") { o.runAgain() }])
                + [AppDelegate.KeyRow(section: "Output", title: "Copy", key: "⌘C") { o.copyAll() },
                   AppDelegate.KeyRow(section: "Output", title: "Save…", key: "⌘S") { o.save() }]
                + (o.receivers.isEmpty ? [] : [AppDelegate.KeyRow(section: "Output", title: "Send To…", key: "F2") { o.sendTo() }])
                + (keyed !== o || Self.app().map({ !AISettings.ready($0.defaults) }) ?? true ? [] : [AppDelegate.KeyRow(section: "Output", title: "Add to Chat", key: "⇧⌘I") { Self.app()?.addToChat() }])
        }
    }

    /// The server its text is about: the tools in use there that take text are Send To…'s.
    private(set) var target: SFTPTarget?
    private var receivers: [(tool: LoadedTool, action: ToolAction)] { Self.app()?.tools.accepting(target) ?? [] }
    /// Tests: the app whose tools Send To… offers (there's no app delegate there).
    static var app: () -> AppDelegate? = { NSApp.delegate as? AppDelegate }

    /// Send To… (F2): what's selected, else all of it, to one of the tools on its server that take text.
    private func sendTo() {
        guard let window, let tv, let app = Self.app(), let t = target else { return }
        let range = tv.selectedRange(), text = range.length > 0 ? (tv.string as NSString).substring(with: range) : tv.string
        guard !text.isEmpty else { return window.docFrame?.flash("Nothing to send: the window is empty") ?? () }
        let items = receivers.map { r in
            let p = r.tool.preset, mac = (r.action.run.where ?? p.where) == .mac
            return Picker.Item(title: "\(p.title): \(r.action.spec.title ?? r.action.spec.id)", subtitle: r.action.run.command?.all.first ?? r.action.run.script ?? "",
                               detail: mac ? "this Mac" : SavedServer.name(for: t), verb: "Send") { [weak window] in
                app.tools.send(text, to: r.action, of: r.tool, on: t, from: window)
            }
        }
        Picker.show(over: window, placeholder: range.length > 0 ? "Send the selection to" : "Send this output to", items: items)
    }

    /// ✨ Explain: the command and what it said — the last 16 KB go — from where it ran (`origin`).
    private func explain(_ command: String, on server: SFTPTarget?) {
        guard let tv, let app = Self.app() else { return }
        // The last 256 KB, not 4 MB, masked on the main thread: a key this cut leaves without its BEGIN line lies far
        // before the 16 KB that go.
        let text = "$ \(command)\n" + String(tv.string.suffix(256_000))
        Task { app.explain([AIPanel.failure(command, on: await Self.origin(command, server), text)]) }
    }

    /// Where a run's text is from: its server, else this Mac — or a production server an `ssh` in its command goes to.
    private static func origin(_ command: String?, _ server: SFTPTarget?) async -> SFTPTarget? {
        guard server == nil, let command else { return server }
        let going = EmbeddedTerminal.Tab.ran(command).ssh
        guard !going.isEmpty else { return nil }
        let new = going.filter { !ServerLock.isLearned($0) }
        if !new.isEmpty { await ServerLock.learn(new) }   // `learn([])` would learn every saved server
        return EmbeddedTerminal.Tab.production([], named: [], typed: going)
    }

    /// What ran in it, as its title or question said it (nil: a log, Run on Servers).
    private var command: String?

    /// The output window ⇧⌘I is pressed over: one whose text is from where it ran — a command's, a server's — not
    /// several servers' (Run on Servers) nor an agent's journal, whose text is from anywhere.
    static var keyed: OutputWindow? { open.first { $0.window?.isKeyWindow == true && !$0.embedded && ($0.command != nil || $0.target != nil) } }

    /// ⇧⌘I: what's selected in it, else its text — the last 16 KB go —, as the chat's chip, from where it ran. nil:
    /// nothing in it.
    func toChat() -> (() async -> AIPanel.Context)? {
        guard let tv else { return nil }
        let range = tv.selectedRange(), selected = range.length > 0, title = window?.title ?? "Output"
        let text = selected ? (tv.string as NSString).substring(with: range) : String(tv.string.suffix(256_000))
        guard !text.isEmpty else { return nil }
        let (command, server) = (command, target)
        return {
            let from = await Self.origin(command, server)
            return AIPanel.Context(id: "out:\(title):\(text.hashValue)", title: "\(selected ? "Selection" : "Output") · \(title)", symbol: .terminal,
                                   server: from?.asUser) { AISession.handOver(text, limit: 16_000, keepEnd: !selected) }
        }
    }

    /// Its delegate, and its keys — before the main menu's (Refresh, Copy, Save).
    private func own(_ w: KeyWindow) {
        w.delegate = self
        w.onKey = { [weak self] e in
            guard let self else { return false }
            switch Shortcut(event: e) {
            case Shortcut("cmd+r") where again != nil: runAgain()
            case Shortcut("return") where closable: window?.performClose(nil)
            case Shortcut("cmd+c") where tv?.selectedRange().length == 0: copyAll()
            case Shortcut("cmd+s"): save()
            case Shortcut("f2") where !receivers.isEmpty: sendTo()
            default: return false
            }
            return true
        }
    }

    private var tv: NSTextView? { text?.documentView as? NSTextView }
    /// The name Save… offers; nil: the title's.
    private(set) var saveName: String?
    var pasteboard = NSPasteboard.general   // tests: their own

    /// All it says, selected and copied.
    private func copyAll() {
        guard let tv else { return }
        tv.selectAll(nil)
        pasteboard.clearContents()
        pasteboard.setString(tv.string, forType: .string)
    }

    /// What it says so far, as a text file — in Downloads unless you choose.
    private func save() {
        guard let window, let text = tv?.string else { return }
        let panel = NSSavePanel()
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.nameFieldStringValue = (saveName ?? window.title + ".txt").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.allowedContentTypes = [.plainText]
        Task {
            guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return }
            do { try Data(text.utf8).write(to: url, options: .atomic) } catch { _ = await NSAlert(error: error).beginSheetModal(for: window) }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { window?.docFrame?.showKeys() }   // the menu's keys work by the key window

    /// Several servers' lines: "web1 │ " dimmed, then the line, red from stderr.
    private func show(_ lines: [(server: Int, text: String, error: Bool)], _ names: [String], _ width: Int, in tv: NSTextView) {
        guard let storage = tv.textStorage, !lines.isEmpty else { return }
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let batch = NSMutableAttributedString()
        for l in lines {
            let (text, runs) = ANSI.parse(l.text)   // ponytail: a color left on at a line's end doesn't go on into that server's next one
            batch.append(NSAttributedString(string: MultiRun.label(names[l.server], width: width), attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
            let line = NSMutableAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: l.error ? Palette.fail : NSColor.textColor])
            if !l.error { for r in runs { line.addAttributes(ANSIColors.attributes(r.style, font: font), range: r.range) } }   // stderr: red wins
            batch.append(line)
        }
        storage.append(batch)
        kept(in: tv)
    }

    /// A report's output for its history: at most `limit` bytes of its end — stderr's (red) wrapped in ANSI red, as `add`
    /// shows it again — and whether its start is cut (here or by the window's own `limit`). Not its "[exit N]".
    func reportOutput(_ limit: Int) -> (text: Data, cut: Bool) {
        guard let s = tv?.textStorage else { return (Data(), false) }
        let ns = s.string as NSString
        var runs: [(text: String, red: Bool)] = []
        s.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: min(bodyLength ?? s.length, s.length))) { v, r, _ in
            let red = v as? NSColor == Palette.fail, t = ns.substring(with: r)
            if let l = runs.last, l.red == red { runs[runs.count - 1].text += t } else { runs.append((t, red)) }
        }
        var out: [String] = [], room = limit, cut = trimmed
        for run in runs.reversed() {
            var bytes = Substring(run.text).utf8[...]
            let wrap = run.red ? 10 : 0   // "\e[31m" "\e[39m"
            if bytes.count + wrap > room {
                bytes = bytes.suffix(max(0, room - wrap))
                while let b = bytes.first, b & 0xC0 == 0x80 { bytes = bytes.dropFirst() }   // not half a character
                cut = true
            }
            let t = String(decoding: bytes, as: UTF8.self)
            if !t.isEmpty { out.append(run.red ? "\u{1B}[31m" + t + "\u{1B}[39m" : t) }
            room -= bytes.count + wrap
            if cut { break }
        }
        return (Data(out.reversed().joined().utf8), cut)
    }

    /// Its last line that isn't empty (300 characters at most) and whether it's stderr's — not its "[exit N]".
    var lastLine: (text: String, error: Bool)? {
        guard let s = tv?.textStorage else { return nil }
        let ns = s.string as NSString
        var end = min(bodyLength ?? ns.length, ns.length)
        while end > 0, [10, 13].contains(ns.character(at: end - 1)) { end -= 1 }
        guard end > 0 else { return nil }
        let nl = ns.rangeOfCharacter(from: .newlines, options: .backwards, range: NSRange(location: 0, length: end))
        let start = nl.location == NSNotFound ? 0 : NSMaxRange(nl)
        let red = s.attribute(.foregroundColor, at: start, effectiveRange: nil) as? NSColor == Palette.fail
        return (ns.substring(with: ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(end - start, 300)))), red)
    }

    /// What the window keeps (UTF-16 units): the oldest lines go — a `tail -f` left for a day would grow without end.
    static let limit = 4 << 20
    private var trimmed = false
    let inbox = Inbox()

    /// Shows what the pipes gave since the last hop; at EOF, a character cut by the last read too.
    private func drain(in tv: NSTextView) {
        let (parts, cut) = inbox.take()
        if cut { trimmed = true }
        for (stream, data) in parts {
            append(data, stream == 1, in: tv)   // empty at EOF: flushes a character a read cut
            if data.isEmpty { ended() }
        }
    }

    private var pendingCR = false
    private var rest = [Data(), Data()]   // stdout's and stderr's character cut by a read, finished by the next one
    /// stdout EOF, stderr EOF and the exit: `report` ("[exit N]", onExit) waits for all three, so it never comes before
    /// the last output — or, `now`, half a second after the exit when a backgrounded child still keeps a pipe. Once.
    private var ends = 0
    private var status: Int32 = 0
    private var report: () -> Void = {}
    /// A command's window till its `report` — and `onExit`, which Compress's packing file goes in — has run.
    private var awaitsReport = false

    private func ended(now: Bool = false) {
        ends += 1
        guard ends == 3 || now else { return }
        report(); report = {}
        _ = alive   // looked at now, a finished command's group is seen gone — and stays so (see `alive`)
    }

    /// Each stream's colors (`ANSI`): a sequence cut by a read waits for the next one, a color goes on.
    private var ansi = [ANSI(), ANSI()]

    /// stdout in its colors; stderr red whatever colors it has (red wins).
    private func append(_ data: Data, _ isErr: Bool, in tv: NSTextView) {
        guard let storage = tv.textStorage else { return }
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: isErr ? Palette.fail : NSColor.textColor]
        let (s, runs) = ansi[isErr ? 1 : 0].feed(utf8Chunk(data, rest: &rest[isErr ? 1 : 0]), end: data.isEmpty)
        // In pieces of one style each: a CR in any of them redraws the line, whatever its colors.
        let text = s as NSString
        var at = 0
        for r in isErr ? [] : runs {
            appendTerminalOutput(text.substring(with: NSRange(location: at, length: r.range.location - at)), to: storage, pendingCR: &pendingCR, attributes: base)
            appendTerminalOutput(text.substring(with: r.range), to: storage, pendingCR: &pendingCR,
                                 attributes: base.merging(ANSIColors.attributes(r.style, font: font)) { $1 })
            at = NSMaxRange(r.range)
        }
        appendTerminalOutput(text.substring(from: at), to: storage, pendingCR: &pendingCR, attributes: base)
        kept(in: tv)
    }

    /// What it keeps (`limit`), and the end in view.
    private func kept(in tv: NSTextView) {
        guard let storage = tv.textStorage else { return }
        let cut = FollowReader.trimCount(storage.mutableString, limit: Self.limit)
        if cut > 0 {
            storage.deleteCharacters(in: NSRange(location: 0, length: cut))
            trimmed = true
        }
        tv.scrollToEndOfDocument(nil)
    }

    private static func colorizeDiff(_ tv: NSTextView) {
        guard let storage = tv.textStorage else { return }
        let text = storage.string as NSString
        storage.beginEditing()
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, range, _, _ in
            guard let line else { return }
            let color: NSColor? = line.hasPrefix("+++") || line.hasPrefix("---") ? .secondaryLabelColor
                : line.hasPrefix("+") ? .systemGreen : line.hasPrefix("-") ? .systemRed : line.hasPrefix("@@") ? Palette.secondary : nil
            if let color { storage.addAttribute(.foregroundColor, value: color, range: range) }
        }
        storage.endEditing()
    }

    /// ⎋: what runs stops first, and the window stays with what it said (several servers': and the summary); ⎋ again —
    /// or with nothing running — closes it, a command that ignored the first one getting its SIGKILL as closing gives.
    private var stopAsked = false
    override func cancelOperation(_ sender: Any?) {
        if !stopAsked, stop() {
            stopAsked = true
            if reports {   // what it said so far, while it stops; hidden, no close would follow with its SIGKILL
                uncover()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in MainActor.assumeIsolated { self?.forceKill() } }
            }
            window?.docFrame?.text = "stopping…"
            window?.docFrame?.showKeys()
        } else {
            window?.performClose(nil)
        }
    }

    /// The process group is still there — the shell (Process made it a group leader), or a child it left behind
    /// (`sleep 30 &`, `tail -f x &`), which `process.isRunning` wouldn't see. Pid 0: the process never ran (killpg(0) would be us).
    /// Once seen gone it stays gone: pids wrap (99999), and a window left open for days would otherwise count — and at
    /// quit, SIGKILL — whatever process group got its number since. `ended` looks once the command is over, so the
    /// usual case latches right then.
    /// ponytail: a child left behind (`sleep 30 &`) that dies later, unlooked at, is open to that until the next look;
    /// a periodic look (or a kqueue on the group) would close it.
    private var gone = false
    private var alive: Bool {
        if servers != nil { return !over.isCancelled }
        guard !gone, process.processIdentifier > 0 else { return false }
        gone = killpg(process.processIdentifier, 0) != 0
        return !gone
    }

    /// SIGTERM to the whole process group — a `tail -f | grep` pipeline, not only the shell; false if nothing runs.
    /// `forceKill` is the SIGKILL for what ignores it.
    private func stop() -> Bool {
        guard alive else { return false }
        if let servers { servers.cancel() } else { killpg(process.processIdentifier, SIGTERM) }   // their ssh get a SIGTERM each
        return true
    }
    private func forceKill() { if servers == nil, alive { killpg(process.processIdentifier, SIGKILL) } }

    /// Closed while the command ran: stopping, SIGKILL in 2 s — and `terminateAll` reaches them meanwhile.
    private static var stopping: [OutputWindow] = []

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
        clock?.timer.invalidate()
        // A command's window stays till its report has run, though — over but not yet reported too: `onExit` may have
        // cleaning up to do, a report's history its end.
        let running = stop()
        if running || awaitsReport { Self.stopping.append(self) }
        guard running else { return }
        stopAsked = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in MainActor.assumeIsolated { forceKill(); if !awaitsReport { Self.stopping.removeAll { $0 === self } } } }
    }

    /// At quit (no run loop after this: waits here): every window's command, SIGKILL to what's still there after a second.
    static func terminateAll() {
        let stopped = (open + stopping).filter { $0.stop() }
        for _ in 0..<20 where stopped.contains(where: \.alive) { usleep(50_000) }
        stopped.forEach { $0.forceKill() }
    }

    /// For the quit confirmation: how many windows' commands quitting would end (a `cat parts > target` stops part way).
    static var busy: String? {
        let n = open.filter { $0.alive && !$0.embedded && !$0.reports }.count   // a report's: Reports' line
        return n > 0 ? "\(n) command\(n == 1 ? "" : "s") running in an output window (a split or combine stops part way)" : nil
    }
}
