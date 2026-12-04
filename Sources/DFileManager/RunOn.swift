import AppKit
import DFMCore

// Run On ▸ (task 24): a file run in the embedded terminal, in its folder, by `RunFile`'s line — through Execute in
// Terminal's one way in (`toTerminal`: that machine's tab, Touch ID for a locked server, production's question every
// time, its log). On the machine it is on, or on another one from a copy there (`runCopy`). Under ⌥, Run With
// Arguments On ▸: the line waits in the terminal for arguments.

extension AppDelegate {
    /// A file to run and where it is (`target` nil: this Mac).
    struct RunPlace {
        let target: SFTPTarget?, path: String, run: RunFile, size: Int64
        var dir: String { (path as NSString).deletingLastPathComponent }
        var name: String { (path as NSString).lastPathComponent }
    }

    /// A machine Run On ▸ offers (`target` nil: this Mac, else as its user): the file's own one, or one a copy goes to;
    /// `off`: why the file can't run there.
    struct RunMachine {
        let target: SFTPTarget?, title: String, here: Bool, off: String?
    }

    /// How Run On ▸ runs it: in the terminal, typed there for arguments (⌥), or for a Report (no terminal).
    enum RunHow { case run, typed, report }

    /// Where copies to run go: a folder each (`RunFile.folderCommand`) under this Mac's caches, and a server's
    /// `~/.cache/kermo/run` (a shell word). Tests: folders of their own.
    static var runCopies = (NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true)[0] as NSString)
        .appendingPathComponent("com.dmn.dfilemanager/run")
    static var runCopiesThere = RunFile.serverBase

    /// `item` of `p` as a file to run: a plain file of a folder or of search results, not an archive's; nil if it isn't
    /// one to run. This Mac's file is looked at first (`RunFile.head`), a server's isn't: the menu doesn't wait for one.
    func runPlace(_ item: FileItem, in p: PanelViewController) -> RunPlace? {
        guard item.kind == .file, p.archive == nil else { return nil }
        let target = p.remote?.target, path = ((p.remote?.dir ?? p.itemsDir) as NSString).appendingPathComponent(item.name)
        let name = (path as NSString).lastPathComponent
        guard RunFile.mayRun(name: name, mode: item.mode) else { return nil }   // nothing read for the rest
        return RunFile.of(name: name, mode: item.mode, head: target == nil && !item.isDataless ? RunFile.head(path) : nil)
            .map { RunPlace(target: target, path: path, run: $0, size: item.size) }
    }

    /// The file's own machine first, then This Mac and the servers as Connect… lists them; a Linux program can't run
    /// on This Mac, a Mac one on a server.
    func runMachines(_ f: RunPlace) -> [RunMachine] {
        let here = f.target?.asUser
        let others: [(String, SFTPTarget?)] = (here == nil ? [] : [("This Mac", nil)])
            + serverChoices().map { ($0.title, $0.target.asUser) }.filter { c in here.map { !ServerLock.same(c.1, $0) } ?? true }
        return ([(here.map { SavedServer.name(for: $0) } ?? "This Mac", here)] + others).enumerated().map { i, m in
            RunMachine(target: m.1, title: m.0, here: i == 0,
                       off: m.1 == nil ? (f.run.program == .linux ? "Linux program" : nil) : (f.run.program == .mac ? "Mac program" : nil))
        }
    }

    /// The context menu's Run On ▸, its ⌥ twin and Report On ▸ for the row of `row`: on the one marked file or the
    /// cursor's; with several marked, there but off. Their machines are listed as they open. Nothing for a file that
    /// doesn't run.
    func runItems(_ row: FileItem, in p: PanelViewController) -> [NSMenuItem] {
        let marked = p.selectedItems
        guard let place = runPlace(marked.count == 1 ? marked[0] : row, in: p) else { return [] }
        return [RunHow.run, .typed, .report].map { how in
            let title = switch how { case .run: "Run On"; case .typed: "Run With Arguments On"; case .report: "Report On" }
            let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            if how == .typed { (it.isAlternate, it.keyEquivalentModifierMask) = (true, .option) }
            guard marked.count == 1 else {   // off: no submenu, no action
                it.badge = NSMenuItemBadge(string: "one file at a time")
                return it
            }
            let menu = LiveMenu(title: it.title) { [unowned self] in
                let items = runMachines(place).map { machineItem($0, place, how) }
                return items.count > 1 ? [items[0], .separator()] + items.dropFirst() : items
            }
            if how == .typed {
                let header = NSMenuItem.sectionHeader(title: "Waits in the terminal: add arguments, ↩")
                menu.addItem(header)
                menu.fixed = [header]
            }
            it.submenu = menu
            return it
        }
    }

    /// A row of Run On ▸: the machine's name with its chips, and here / what goes there / why not.
    private func machineItem(_ m: RunMachine, _ f: RunPlace, _ how: RunHow) -> NSMenuItem {
        let it = MenuAction.item(m.title) { [unowned self] in Task { await runOn(f, m, how) } }
        if let t = m.target, case let chips = Chip.of(t, root: false), let last = chips.last {
            let title = NSMutableAttributedString()
            chips.dropLast().forEach { title.append($0.menuTitle("")) }
            title.append(last.menuTitle(m.title))
            it.attributedTitle = title
        }
        if let off = m.off {
            it.action = nil
            it.toolTip = m.target == nil ? "A Linux program: run it on a server" : "A program for macOS: run it on This Mac"
            it.badge = NSMenuItemBadge(string: off)
        } else {
            it.badge = NSMenuItemBadge(string: m.here ? "here" : "copies " + ByteCountFormatter.short(f.size))
        }
        return it
    }

    func runOn(_ f: RunPlace, _ m: RunMachine, _ how: RunHow) async {
        guard m.here else { return await runCopy(f, on: m.target, how) }
        if how == .report { await reportFile(f) } else { await runFile(f, typed: how == .typed) }
    }

    /// Runs `f` on its machine in its folder: Execute in Terminal's way (`toTerminal`), each time a fresh owner — no
    /// tab is a file's own, so a tab of this Mac's at its prompt is taken to the folder first; a server's goes into a
    /// new SSH tab, ⌥'s too (one at its prompt may be root by now). `typed`: the line waits in the terminal, no ↩ —
    /// with a `cd` to the folder in front, as a shell of this Mac's that takes it may be elsewhere. `asked`: production's
    /// question was the copy's. True: it went into the terminal.
    @discardableResult
    func runFile(_ f: RunPlace, typed: Bool, asked: Bool = false) async -> Bool {
        let p = active, line = f.run.line(f.name)
        let sum: (() async -> String?)? = f.target == nil ? nil : { [unowned self] in await sha256(f) }
        let r = await toTerminal(typed ? "cd -- \(ShellContext.quote(f.dir)) && \(line) " : line, run: !typed, on: f.target, folder: f.dir,
                                 path: f.path, owner: NSObject(), askOn: window, say: { p.flash($0) }, file: f.name, prodAsked: asked, fresh: true, sha256: sum)
        switch r {
        case .sent(let words):
            p.flash(words)
            return true
        case .notSent(let why):
            NSSound.beep()
            p.flash(why, error: true)
        case .cancelled: break
        }
        return false
    }

    /// Report On: `f` run on its machine in its folder without a terminal (`OutputWindow.runReport`): its output in a
    /// window of its own, stdin empty. Touch ID for a locked server; production asks every time (↩ = Cancel, on `askOn`;
    /// `asked`: the copy's question was it) and its log gets the line with the file's SHA-256 as it starts, and how it
    /// ended ("stopped" for a Stop) once it's over. A server's runs as its user, never root; Stop stops it there too —
    /// closing the window only hides it: Activity has it, and its history its output (`Reports`). `copyOf`: `f` is a
    /// copy of that file — Run Again and ⌘R copy it again. True: it started.
    @discardableResult
    func reportFile(_ f: RunPlace, asked: Bool = false, askOn: NSWindow? = nil, copyOf: RunPlace? = nil) async -> Bool {
        let p = active, line = f.run.line(f.name), user = f.target?.asUser, what = "“\(f.name.bidiVisible)”"
        if let user {
            let name = SavedServer.name(for: user)
            switch await gate([user], to: "run \(what) on", on: askOn ?? window, question: {
                guard !asked, SavedServer.isProd(user) else { return nil }
                var c = Confirm("Run \(what) on \(name) for a report?", on: user, action: "Run")
                c.runs = "On \(name) as its user" + (f.target?.sudo == true ? " — not root" : "") + ", without a terminal, in \(f.dir); its output in a window."
                c.command = line
                c.note = "Goes into the production log with the file's SHA-256 and how it ended."
                return c
            }) {
            case .locked(let t):
                NSSound.beep()
                p.flash("\(t.host) stays locked", error: true)
                return false
            case .cancelled: return false
            case .pass: break
            }
        }
        let prod = user.map(SavedServer.isProd) == true, sum = prod ? await sha256(f) : nil
        if prod, let user { AuditLog.write(user, "command", paths: [f.path], command: line, exit: nil, sha256: sum) }   // a quit mid-run writes no end
        let file = copyOf ?? f, reports = reports
        let r = Report(file: file.target, path: file.path, run: file.run, size: file.size, on: user, place: user.map(SavedServer.name) ?? "This Mac",
                       copied: copyOf != nil, started: Date())
        reports.start(r)
        OutputWindow.runReport(line, in: f.dir, on: user, title: "Report — \(f.name)", id: r.id, again: { w in await reports.again(r, askOn: w) },
                               inTerminal: { [unowned self] in Task { await runFile(f, typed: false) } }) { w, status in
            if prod, let user { AuditLog.write(user, "command", paths: [f.path], command: line, exit: w.stopped ? nil : status, error: w.stopped ? "stopped" : nil) }
            reports.ended(r.id, w, status: status)
        }
        return true
    }

    /// A server's file's SHA-256 for production's log, hashed there as the user who runs it, over the connection that's
    /// there (no login for it); 10 s at most. nil: this Mac's, or none came.
    private func sha256(_ f: RunPlace) async -> String? {
        guard let t = f.target?.asUser else { return nil }
        let env = SSHAskpass.env
        return await Blocking.run(.userInitiated) { SFTP.isConnected(t) ? SSHCommand.sha256(t, f.path, env: env, timeout: 10) : nil }
    }

    /// Runs `f` on another machine (`dest` nil: this Mac): Touch ID for a locked one of the two, production's one
    /// question for the copy and the run, then the copy — through the transfer queue (Activity), into a folder of its
    /// own there (`runFolder`), owner-only (`chmod 700` on the copy; the file itself is never touched) — and the run
    /// from it, by the line the question showed. A copy that didn't finish, a program that can't run there, a run that
    /// didn't start: nothing runs and the copy's folder goes.
    func runCopy(_ f: RunPlace, on dest: SFTPTarget?, _ how: RunHow) async {
        let typed = how == .typed
        let p = active, to = dest.map { SavedServer.name(for: $0) } ?? "This Mac", what = "“\(f.name.bidiVisible)”"
        let refuse = { (why: String) in
            NSSound.beep()
            p.flash(why, error: true)
        }
        // What the terminal would refuse, refused before anything is asked or copied (a control character in the name).
        if case .failure(let r) = TerminalText.checked(f.run.line(f.name)) { return refuse(r.words) }
        switch await gate([f.target, dest].compactMap { $0 }, to: "run \(what) from a copy, with", on: window, question: {
            guard let dest, SavedServer.isProd(dest) else { return nil }
            var c = Confirm(typed ? "Copy \(what) to \(to)?" : "Copy \(what) to \(to) and run it there?", on: dest, action: typed ? "Copy" : "Copy and Run")
            c.runs = "Into a folder of its own in ~/.cache/kermo/run on \(to), then " + (typed ? "typed in a new SSH tab there, for your ↩."
                : how == .report ? "run there as its user, without a terminal: its output in a window." : "run in a new SSH tab there, as its user.")
            c.command = f.run.line(f.name)
            if !typed { c.note = "Goes into the production log with the file's SHA-256" + (how == .report ? " and how it ended." : ".") }
            return c
        }) {
        case .locked(let t): return refuse("\(t.host) stays locked")
        case .cancelled: return
        case .pass: break
        }

        p.flash("Copying \(what) to \(to)…")
        let env = SSHAskpass.env.merging(dest == nil ? [:] : ["DFM_ASKPASS_WHY": "For Run \(what) on \(to)"]) { $1 }
        guard let dir = await runFolder(on: dest, env: env, refuse: refuse) else { return }
        let drop = { await Blocking.run(.utility) {
            if let dest { _ = SSHCommand.output(dest, "rm -rf -- " + ShellContext.quote(dir), env: env) } else { try? FileManager.default.removeItem(atPath: dir) }
        } }

        let job = FileJob(.copy, sources: [f.path], from: f.target.map { .sftp($0) } ?? .local, to: dest.map { .sftp($0) } ?? .local, destDir: dir, sshEnv: env)
        let copied = await withCheckedContinuation { c in
            ops.enqueue(job, title: "Copy \(what) → \(to), to run", retry: false) { c.resume(returning: $0.progress.state == .done && $0.progress.failed.isEmpty) }
        }
        guard copied else {
            await drop()
            return refuse("The copy to \(to) didn't finish — nothing run")
        }
        // Owner-only and runnable, the copy alone (absolute: no `--`, which BSD's chmod takes as a name). On a server it
        // runs by the line the question showed; on this Mac by what came (a server's file wasn't read before).
        let copy = (dir as NSString).appendingPathComponent(f.name)
        let made: RunFile?? = await Blocking.run(.userInitiated) {
            if let dest { return SSHCommand.output(dest, "chmod 700 " + ShellContext.quote(copy), env: env) == nil ? nil : f.run }
            return chmod(copy, 0o700) == 0 ? RunFile.of(name: f.name, mode: 0o700, head: RunFile.head(copy)) : nil
        }
        guard let made, let run = made, run.program != .linux || dest != nil else {
            await drop()
            return refuse(made == nil ? "The copy on \(to) couldn't be made runnable — nothing run, the copy is gone"
                          : made??.program == .linux ? "\(what) is a Linux program: run it on a server — the copy is gone"
                          : "\(what) isn't a program or a script — nothing run, the copy is gone")
        }
        let there = RunPlace(target: dest, path: copy, run: run, size: f.size)
        let started = how == .report
            ? await reportFile(there, asked: true, copyOf: f)   // ⌘R, Run Again: the file as it is now
            : await runFile(there, typed: typed, asked: true)
        if !started { await drop() }
    }

    /// A copy's own folder on `dest` (nil: this Mac) by `RunFile.folderCommand` — on a server after the login (kept for
    /// the run's tab and hash; the gate unlocked it, `dest` is the saved server's own target, its key). 30 s at most.
    private func runFolder(on dest: SFTPTarget?, env: [String: String], refuse: (String) -> Void) async -> String? {
        let to = dest.map { SavedServer.name(for: $0) } ?? "This Mac"
        if let dest {
            if case .failure(let e) = await Blocking.run(.userInitiated, { Result { try SFTP.startMaster(dest, env: env) } }) {
                refuse("Not connected to \(to): \(e.localizedDescription) — nothing run")
                return nil
            }
            noteLook(dest)
        }
        let (command, name) = RunFile.folderCommand(base: dest == nil ? ShellContext.quote(Self.runCopies) : Self.runCopiesThere)
        let said = await Blocking.run(.userInitiated) {
            dest.map { SSHCommand.output($0, command, env: env, timeout: 30).map { String(decoding: $0, as: UTF8.self) } } ?? Self.sh(command)
        }
        guard let dir = said.flatMap({ RunFile.folder(from: $0, name: name) }) else {
            refuse("No folder for the copy on \(to) — nothing run")
            return nil
        }
        return dir
    }

    /// `script` run by this Mac's `sh`: its output, nil if it failed.
    nonisolated static func sh(_ script: String) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// Run File On… / Report File On… (File menu, ⇧⌘P): the active panel's marked file or the cursor's — where it is, if
    /// that's the one place it can run, else where it's picked.
    func runFileOn(_ how: RunHow = .run) {
        let p = active, marked = p.selectedItems
        let f = marked.count == 1 ? runPlace(marked[0], in: p) : nil
        let machines = f.map { runMachines($0).filter { $0.off == nil } } ?? []
        if let f, machines.count == 1, machines[0].here {   // a copy elsewhere: only where it's picked
            Task { await runOn(f, machines[0], how) }
            return
        }
        if let f, !machines.isEmpty {
            Picker.show(over: window, placeholder: (how == .report ? "Report on “" : "Run “") + f.name.bidiVisible + "” on…", items: machines.map { m in
                Picker.Item(title: m.title, subtitle: m.here ? "here" : "a copy goes there · " + ByteCountFormatter.short(f.size),
                            badges: m.target.map { Chip.of($0, root: false).map(\.image) } ?? [], verb: how == .report ? "Report" : "Run") { [unowned self] in
                    Task { await runOn(f, m, how) }
                }
            })
            return
        }
        let name = "“" + (f?.name ?? marked.first.map { ($0.name as NSString).lastPathComponent } ?? "").bidiVisible + "”"
        NSSound.beep()
        p.flash(f != nil ? name + " is a Linux program, and there's no server to run it on"
                : marked.count > 1 ? "One file at a time — nothing run"
                : marked.isEmpty ? "No file to run"
                : p.archive != nil ? "Nothing runs inside an archive"
                : marked[0].kind != .file ? "Only a file runs" : name + " isn't a program or a script", error: true)
    }
}
