import AppKit
import DFMCore

// Run On ▸ (task 24): a file run in the embedded terminal on the machine it is on, in its folder, by `RunFile`'s line —
// through Execute in Terminal's one way in (`toTerminal`: that machine's tab, Touch ID for a locked server, production's
// question every time, its log). Under ⌥, Run With Arguments On ▸: the line waits in the terminal for arguments.

extension AppDelegate {
    /// A file to run and where it is (`target` nil: this Mac).
    struct RunPlace {
        let target: SFTPTarget?, path: String, run: RunFile
        var dir: String { (path as NSString).deletingLastPathComponent }
        var name: String { (path as NSString).lastPathComponent }
    }

    /// `item` of `p` as a file to run: a plain file of a folder or of search results, not an archive's; nil if it isn't
    /// one to run. This Mac's file is looked at first (`RunFile.head`), a server's isn't: the menu doesn't wait for one.
    func runPlace(_ item: FileItem, in p: PanelViewController) -> RunPlace? {
        guard item.kind == .file, p.archive == nil else { return nil }
        let target = p.remote?.target, path = ((p.remote?.dir ?? p.itemsDir) as NSString).appendingPathComponent(item.name)
        let name = (path as NSString).lastPathComponent
        guard RunFile.mayRun(name: name, mode: item.mode) else { return nil }   // nothing read for the rest
        return RunFile.of(name: name, mode: item.mode, head: target == nil && !item.isDataless ? RunFile.head(path) : nil).map { RunPlace(target: target, path: path, run: $0) }
    }

    /// The context menu's Run On ▸ and its ⌥ twin for the row of `row`: on the one marked file or the cursor's; with
    /// several marked, there but off. Its machines: the one the file is on. Nothing for a file that doesn't run.
    func runItems(_ row: FileItem, in p: PanelViewController) -> [NSMenuItem] {
        let marked = p.selectedItems
        guard let place = runPlace(marked.count == 1 ? marked[0] : row, in: p) else { return [] }
        return [false, true].map { typed in
            let it = NSMenuItem(title: typed ? "Run With Arguments On" : "Run On", action: nil, keyEquivalent: "")
            if typed { (it.isAlternate, it.keyEquivalentModifierMask) = (true, .option) }
            guard marked.count == 1 else {   // off: no submenu, no action
                it.badge = NSMenuItemBadge(string: "one file at a time")
                return it
            }
            it.submenu = NSMenu()
            if typed { it.submenu!.addItem(.sectionHeader(title: "Waits in the terminal: add arguments, ↩")) }
            it.submenu!.addItem(machineItem(place, typed: typed))
            return it
        }
    }

    /// The machine `f` is on, as a row of Run On ▸: a server's name with its chips; this Mac off for a Linux program.
    private func machineItem(_ f: RunPlace, typed: Bool) -> NSMenuItem {
        let user = f.target?.asUser
        let it = MenuAction.item(user.map { SavedServer.name(for: $0) } ?? "This Mac") { [unowned self] in Task { await runFile(f, typed: typed) } }
        if let user, case let chips = Chip.of(user, root: false), let last = chips.last {
            let title = NSMutableAttributedString()
            chips.dropLast().forEach { title.append($0.menuTitle("")) }
            title.append(last.menuTitle(it.title))
            it.attributedTitle = title
        }
        if user == nil, f.run.program == .linux {
            it.action = nil
            it.badge = NSMenuItemBadge(string: "Linux program")
            it.toolTip = "A Linux program: run it on a server"
        } else {
            it.badge = NSMenuItemBadge(string: "here")
        }
        return it
    }

    /// Runs `f` on its machine in its folder: Execute in Terminal's way (`toTerminal`), each time a fresh owner — no
    /// tab is a file's own, so a tab of this Mac's at its prompt is taken to the folder first. `typed`: the line waits
    /// in the terminal, no ↩ — with a `cd` to the folder in front, as whichever tab takes it may be elsewhere.
    func runFile(_ f: RunPlace, typed: Bool) async {
        let p = active, line = f.run.line(f.name), env = SSHAskpass.env
        // For production's log, as the user who runs it, over the connection that's there (no login for it); 10 s at most.
        let sum = f.target.map { t in { await Blocking.run(.userInitiated) { SFTP.isConnected(t.asUser) ? SSHCommand.sha256(t.asUser, f.path, env: env, timeout: 10) : nil } } }
        let r = await toTerminal(typed ? "cd -- \(ShellContext.quote(f.dir)) && \(line) " : line, run: !typed, on: f.target, folder: f.dir,
                                 path: f.path, owner: NSObject(), askOn: window, say: { p.flash($0) }, file: f.name, sha256: sum)
        switch r {
        case .sent(let words): p.flash(words)
        case .notSent(let why):
            NSSound.beep()
            p.flash(why, error: true)
        case .cancelled: break
        }
    }

    /// Run File On… (⇧⌘P): the active panel's marked file or the cursor's, on the machine it is on.
    func runFileOn() {
        let p = active, marked = p.selectedItems
        let f = marked.count == 1 ? runPlace(marked[0], in: p) : nil
        if let f, f.target != nil || f.run.program != .linux {
            Task { await runFile(f, typed: false) }
            return
        }
        let name = "“" + (f?.name ?? marked.first.map { ($0.name as NSString).lastPathComponent } ?? "").bidiVisible + "”"
        NSSound.beep()
        p.flash(f != nil ? name + " is a Linux program: run it on a server"
                : marked.count > 1 ? "One file at a time — nothing run"
                : marked.isEmpty ? "No file to run"
                : p.archive != nil ? "Nothing runs inside an archive"
                : marked[0].kind != .file ? "Only a file runs" : name + " isn't a program or a script", error: true)
    }
}
