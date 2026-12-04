import AppKit
import DFMCore

// Send to Terminal (⌃↩ in the editor) and Execute in Terminal (⌃⇧↩): text into the embedded terminal's line editor on
// the text's own machine — typed, or typed and run. One way in (`toTerminal`) with every rule on it, for whatever hands
// the terminal a command: the editor now.

extension EmbeddedTerminal.Tab {
    /// A line editor holds the terminal and takes text: a local shell at its prompt (the kernel's word: the shell is
    /// the terminal's foreground group); in an SSH tab, the remote side asked for bracketed paste and shows no full-screen
    /// program — the only sign the server gives: a shell or a REPL (mysql) does, vim, less, sudo's password prompt and a
    /// running command don't. Which shell it is (after a `sudo -i` or an `ssh` onward) it doesn't tell.
    var takesText: Bool {
        guard isRunning, !entering else { return false }
        if host == nil { return isAtPrompt }
        guard let t = view.terminalInputStateSnapshot() else { return false }
        return t.bracketedPasteMode && !t.isAlternateBuffer
    }
    var bracketed: Bool { view.terminalInputStateSnapshot()?.bracketedPasteMode ?? false }
}

extension EmbeddedTerminal {
    /// What goes into a tab, as bytes (tests: what was typed where, without a shell to read it).
    static var typing: @MainActor (Tab, [UInt8]) -> Void = { $0.view.type($1) }

    /// Till `t` takes text (`takesText`; a local shell: its line editor up too, if it asks for bracketed paste at all)
    /// or `seconds` pass, or it's gone. True: it takes text now.
    func waitForText(_ t: Tab, seconds: Double) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, tabs.contains(where: { $0 === t }), t.exitStatus == nil, !(t.takesText && (t.host != nil || t.bracketed)) {   // not started yet (a lock, a login): wait
            try? await Task.sleep(for: .milliseconds(50))
        }
        return tabs.contains { $0 === t } && t.takesText
    }

    /// Types a `cd` to `dir` into the local shell `t` and waits (5 s at most: a shell still starting) for the kernel to
    /// show the shell there; the tab is busy meanwhile (`entering`). False — the folder is gone or can't be entered
    /// (the shell's `cd` says so, no wait), a hook refused, the name can't be typed: type nothing after it, or the
    /// command runs where the shell still is (`cd x && line` wouldn't do: `line`'s own `||` or `;` would run anyway).
    /// `typing`: tests record Execute's own.
    func enter(_ t: Tab, _ dir: String, typing: @MainActor (Tab, [UInt8]) -> Void = { $0.view.type($1) }) async -> Bool {
        guard let line = ShellContext.typedCd(dir) else { return false }
        typing(t, Array(line.utf8))
        // The same folder by its device and inode, not its spelling: another case, a symlink, a firmlink.
        let id = { (path: String) -> (dev_t, ino_t)? in var s = stat(); return stat(path, &s) == 0 ? (s.st_dev, s.st_ino) : nil }
        var st = stat()
        guard stat(dir, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, access(dir, X_OK) == 0 else { return false }
        t.entering = true
        defer { t.entering = false }
        let end = Date().addingTimeInterval(5)
        while !(t.shellCwd.flatMap(id).map { $0 == (st.st_dev, st.st_ino) } ?? false) {
            guard Date() < end, tabs.contains(where: { $0 === t }) else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }
}

extension AppDelegate {
    /// What `toTerminal` came to, for the caller's status line.
    enum ToTerminal: Equatable { case sent(String), notSent(String), cancelled }

    /// Each caller's tab (an editor's document), one in its folder: its text goes on there while it takes text — a
    /// script's own `cd` holds from line to line.
    static let ownTabs = NSMapTable<AnyObject, NSUUID>.weakToStrongObjects()

    /// Send to Terminal (`run` false: the text waits in the line, nothing runs) or Execute in Terminal (`run`: ^U, the
    /// text, ↩). Only into a line editor on the text's machine: `target`'s SSH as its user (a root file's too — never a
    /// root shell), else this Mac's shell; never into a program that holds the terminal; never a control character;
    /// several lines only as one bracketed paste. The tab: `owner`'s own (one in `folder`) while it takes text; else
    /// the terminal's current one of that machine (a local shell at its prompt — Execute `cd`s it to `folder` first; an
    /// SSH one for Send only: its remote state is just a sign); else a new one in `folder`. A new SSH tab is never
    /// typed into before its shell takes text (a password prompt is in the tab): Execute starts it with the text as its
    /// command, Send waits for the prompt. Execute asks Touch ID for a locked server, asks on production every time
    /// (↩ = Cancel, on `askOn`) and goes into its production log (`path`: the file it came from; `sha256`: its hash, taken
    /// there once production's question passed — nil, the line has none; `file`: the question names it, not the text;
    /// `asked`: the caller put production's question already — Touch ID still asks if the unlock ran out). `fresh`: a
    /// server's text goes into a new SSH tab only, never one that may be someone else's (root) by now. `say`: words
    /// meanwhile.
    func toTerminal(_ text: String, run: Bool, on target: SFTPTarget?, folder: String?, path: String?, owner: AnyObject,
                    askOn: NSWindow?, say: @escaping @MainActor (String) -> Void = { _ in }, file: String? = nil, asked prodAsked: Bool = false,
                    fresh: Bool = false, sha256: (() async -> String?)? = nil) async -> ToTerminal {
        let body: String
        switch TerminalText.checked(text) {
        case .failure(let r): return .notSent(r.words)
        case .success(let t): body = t
        }
        let user = target?.asUser, name = user.map { SavedServer.name(for: $0) } ?? "this Mac"
        let dir = folder ?? (user == nil ? active.plainFolder ?? panels.lazy.compactMap(\.plainFolder).first ?? NSHomeDirectory() : ".")
        let mine = { (t: EmbeddedTerminal.Tab) in t.target == user && t.takesText }
        let own = { [unowned self] in Self.ownTabs.object(forKey: owner).flatMap { id in terminal.tabs.first { $0.id == id as UUID } }.flatMap { mine($0) ? $0 : nil } }
        let asked = own()
        if run, let target {
            switch await gate([target], to: "run “\(String(body.prefix(60)).bidiVisible)” on", on: askOn, question: {   // ↩ = Cancel
                guard !prodAsked, SavedServer.isProd(target) else { return nil }
                var c = Confirm(file.map { "Run “\($0.bidiVisible)” on \(name)?" } ?? "Run this in the terminal on \(name)?", on: user!, action: "Run")
                let tab = (owner as? Editor)?.terminal != nil ? "it was copied from" : "this file used before"   // a terminal's copy
                c.runs = asked != nil ? "In the SSH tab on \(name) \(tab) — as whoever is logged in there now."   // a `sudo -i` there isn't seen
                    : "In a new SSH tab on \(name), as its user" + (target.sudo ? " — not root" : "") + ", in \(dir)."
                c.command = body
                if sha256 != nil { c.note = "Goes into the production log with the file's SHA-256." }
                return c
            }) {
            case .locked: return .notSent("\(target.host) stays locked")
            case .cancelled: return .cancelled
            case .pass: break
            }
        }
        // Before the tab is chosen: nothing waits between that and the typing.
        let hashes = run && sha256 != nil && target.map(SavedServer.isProd) == true
        if hashes { say("Taking the file's SHA-256 for the production log…") }
        let sum = hashes ? await sha256?() : nil, unhashed = hashes && sum == nil ? " — the log has no SHA-256: the server gave none" : ""
        // The tab, chosen now (a question may have stood a while): the owner's, the current one, else a new one — on
        // production only the one the question named.
        var mineNow = fresh && user != nil ? nil : own()
        if run, let target, SavedServer.isProd(target), mineNow !== asked {
            if asked != nil { return .notSent("The SSH tab the question named is busy now — nothing run") }
            mineNow = nil
        }
        var tab = mineNow ?? terminal.current.flatMap { mine($0) && (user == nil || !run && !fresh) ? $0 : nil }, new = false
        if tab == nil {
            if let user {
                if run {   // it runs the text itself: nothing typed while ssh may ask for a password in the tab
                    let asks = await Blocking.run(.userInitiated) { !SFTP.isConnected(user) && !SFTP.hasPassword(user) }   // a login there: the keys go to it
                    terminal.newSSH(user, command: TerminalText.command(body, in: dir))
                    AuditLog.write(user, "command", paths: [path].compactMap { $0 }, command: body, exit: nil, sha256: sum)   // its end is the terminal's
                    guard let t = terminal.current else { return .notSent("No terminal tab") }
                    claim(t, for: owner)
                    show(t, keys: asks, askOn: askOn)
                    return .sent((asks ? "Started in a new SSH tab on \(name) — it runs once logged in" : "Ran in a new SSH tab on \(name)")
                                 + (target!.sudo ? ", as its user, not root" : "") + unhashed)
                }
                terminal.newSSH(user, command: SSHCommand.shell(in: dir))
                say("Waiting for \(name)'s prompt…")
            } else {
                terminal.newShell(cwd: dir)
            }
            guard let t = terminal.current else { return .notSent("No terminal tab") }
            // Shown before its shell starts reading: a view still in a closed drawer has no size yet, and a shell started
            // so lost the first line (seen in the GUI). Send's keys go there now (a password too), not after the wait.
            show(t, keys: !run, askOn: askOn)
            guard await terminal.waitForText(t, seconds: user == nil ? 3 : 30) else {
                if user == nil { return .notSent("The new shell didn't come up — nothing sent") }
                return .notSent(t.exitStatus != nil ? "Not connected to \(name) — nothing typed" : "\(name)'s shell didn't ask for text (bracketed paste) — nothing typed")
            }
            (tab, new) = (t, true)
        }
        let t = tab!
        let bytes: [UInt8]
        switch TerminalText.bytes(body, bracketed: t.bracketed, run: run, clear: run) {
        case .failure(let r): return .notSent(r.words)
        case .success(let b): bytes = b
        }
        // Execute in a shell of this Mac's that isn't this text's yet, elsewhere: its folder first.
        if run, user == nil, t !== mineNow, t.shellCwd != EmbeddedTerminal.real(dir) {
            guard ShellContext.isTypeable(dir) else { return .notSent("A control character in the folder's name — nothing sent") }
            guard await terminal.enter(t, dir, typing: EmbeddedTerminal.typing) else { return .notSent("The shell couldn't go to \((dir as NSString).lastPathComponent) — nothing run") }
        }
        EmbeddedTerminal.typing(t, bytes)
        if run, let user { AuditLog.write(user, "command", paths: [path].compactMap { $0 }, command: body, exit: nil, sha256: sum) }
        if run || new { claim(t, for: owner) }   // in its folder now: a Send into another tab isn't
        if run || !new { show(t, keys: !run, askOn: askOn) }   // a new tab's Send has the keys there already
        return .sent((run ? "Ran in" : "Typed into") + (new ? " a new tab: " : " ") + t.label + (run ? unhashed : " — ↩ there runs it"))
    }

    /// `t` is `owner`'s tab now — and no other's: their folder is gone from it (a `cd` to it comes first again).
    private func claim(_ t: EmbeddedTerminal.Tab, for owner: AnyObject) {
        let id = t.id as NSUUID
        for case let o as AnyObject in Self.ownTabs.keyEnumerator().allObjects where o !== owner && Self.ownTabs.object(forKey: o) == id { Self.ownTabs.removeObject(forKey: o) }
        Self.ownTabs.setObject(id, forKey: owner)
    }

    /// The tab in the main window's terminal. `keys`: in front with the keys in the tab (Send: the next thing to do is
    /// there; a new SSH tab: a password may be asked there); else under the caller's window, whose keys they stay.
    private func show(_ t: EmbeddedTerminal.Tab, keys: Bool, askOn: NSWindow?) {
        terminal.select(t.id)
        _ = terminal.show()
        if window.isMiniaturized { window.deminiaturize(nil) }
        if keys {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(t.view)   // `watchFocus` tells the key bar and the menu
        } else if let askOn, askOn.isVisible {
            window.order(.below, relativeTo: askOn.windowNumber)
        } else {
            window.orderFront(nil)
        }
    }

    /// Documents whose text is on its way (a question, a new tab's wait): pressed again meanwhile, nothing goes twice.
    static var sending = Set<ObjectIdentifier>()

    /// Open in Editor (⌥⌘O) / Open Output in Editor: the terminal's current pane — its selection, else all it holds (a
    /// full-screen program's screen only), or a command's output (`DropTerminalView.output`) — as a read-only copy in the
    /// editor window, in memory only till its Edit. Send / Execute from it go into that pane while it takes text, else as
    /// `toTerminal` picks — its machine, as its user.
    func terminalToEditor(output: Bool) {
        guard terminal.isShown, let t = terminal.current,
              let (text, line) = output ? t.view.output().map({ ($0, 0) }) : t.view.contents() else { return NSSound.beep() }
        let at = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short), host = t.target.map { SavedServer.name(for: $0) }
        let copy = Editor.terminalCopy(text, line: line, title: "\(output ? "Output" : "Terminal") — \(host ?? t.label) \(at)",
                                       place: t.folder.map { DocFrame.place($0, host: host) } ?? host ?? "", chips: EmbeddedTerminal.chips(t),
                                       target: t.target, folder: t.folder, pane: t.id, origin: t.origin.server)
        Self.ownTabs.setObject(t.id as NSUUID, forKey: copy)   // not `claim`: a script's document keeps the tab too
    }

    /// Edit ▸ Send to Terminal (⌃↩) / Execute in Terminal (⌃⇧↩) in the editor window: its shown tab's selection, else
    /// the caret's line. Execute without a selection then moves the caret to the next line with something on it.
    func editorToTerminal(run: Bool) {
        guard let h = editorKey, let e = h.active else { return NSSound.beep() }
        guard e.cover == nil else { NSSound.beep(); return e.flash("Its text isn't here yet") }
        guard let place = e.terminalPlace else { NSSound.beep(); return e.flash("Where this copy's file is isn't known — nothing sent") }
        let v = e.current!, sel = v.text.selectedRange(), text = e.storage.mutableString
        guard v.text.selectedRanges.count == 1 else { NSSound.beep(); return e.flash("One selection at a time — nothing sent") }   // a column's pieces aren't one line
        let line = sel.length > 0 ? sel : text.lineRange(for: NSRange(location: sel.location, length: 0))
        let picked = text.substring(with: line), id = ObjectIdentifier(e)
        guard Self.sending.insert(id).inserted else { return NSSound.beep() }
        Task {
            defer { Self.sending.remove(id) }
            let r = await toTerminal(picked, run: run, on: place.target, folder: place.folder, path: place.path, owner: e, askOn: h.window) { e.flash($0) }
            switch r {
            case .sent(let words):
                e.flash(words)
                if run, sel.length == 0, v.text.selectedRange() == sel { e.step(v, after: line) }
            case .notSent(let why):
                NSSound.beep()
                e.flash(why)
            case .cancelled: break
            }
        }
    }
}

extension Editor {
    /// After Execute of the caret's line: the caret to the start of the next line with something on it (step by step,
    /// as RStudio's ⌘↩) — at the end, where it is.
    func step(_ v: DocView, after line: NSRange) {
        let text = storage.mutableString
        var at = NSMaxRange(line)
        while at < text.length {
            let next = text.lineRange(for: NSRange(location: at, length: 0))
            if !text.substring(with: next).allSatisfy(\.isWhitespace) {
                v.text.setSelectedRange(NSRange(location: next.location, length: 0))
                v.text.scrollRangeToVisible(next)
                return
            }
            at = NSMaxRange(next)
        }
    }
}
