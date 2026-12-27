import AppKit
import DFMCore
import os
import SwiftTerm

/// ⌃O (MC's subshell): a terminal workspace in a drawer under the panels (Р6) — or over all of their room (⌃⇧O,
/// `isFull`) — with tabs: local login shells and SSH sessions (system OpenSSH, one PTY and one `ssh` process per
/// session). A tab holds up to four of them side by side (`Group`, VS Code's split); `Tab` is one session, a pane. For
/// the current pane when it's a local shell: the active panel follows its `cd`, and goes to its folder when it hides;
/// showing it again `cd`s it to the panel's.
@MainActor
final class EmbeddedTerminal: NSObject, LocalProcessTerminalViewDelegate, NSSplitViewDelegate, TabStripHost {
    enum Kind: Equatable { case shell, ssh(SFTPTarget) }

    @MainActor
    final class Tab {
        let id = UUID()
        let kind: Kind
        let view: DropTerminalView
        var title = ""            // set by the remote / local shell (OSC 0/2)
        var exitStatus: Int32?    // set when the process's end was told (raw wait status; -1 = never started, `bySignal`)
        var reconnect: NSButton?, reconnectAll: NSButton?
        /// Its ssh: logged in (and when, uptime); ended by Kermo (Disconnect, a close); started, by itself after a drop.
        var loggedIn = false { didSet { loggedInAt = loggedIn ? ProcessInfo.processInfo.systemUptime : .infinity } }
        private var loggedInAt = TimeInterval.infinity
        var byKermo = false, began: TimeInterval = 0, auto = false
        /// The folder its session was started in, if one was asked for.
        var asked: String?
        /// Dropped, and Kermo is trying to log in again (`retry`).
        var retrying = false
        /// Sessions on its server that start once it's logged in (`reconnectAll`).
        var followers: [Tab] = []
        /// A command waited for (`toggleNotify`).
        var awaited: Awaited?
        var command: String?      // SSH: what to run instead of a login shell, once
        /// The "deploy@web-01" its shell put first into its title: left out of the tab's name, which has the server
        /// already. Only the session's first title counts: another one later is another login (an `ssh` onward, a
        /// `sudo -i`) and stays. "": none, or a command ran first and the title may be that one's — a local shell not at
        /// its prompt (an `ssh` in it), something typed in an SSH session since its login.
        private(set) var home: String?
        func titles(plain: Bool) { (title, home) = ("", plain ? nil : "") }
        func titled(_ new: String) {
            if home == nil { home = (host == nil ? isAtPrompt : view.lastInput < loggedInAt) ? Self.login(new)?.who ?? "" : "" }
            title = new
        }
        /// "deploy@web-01: ~/src" → who and what's after; nil: another kind of title.
        static func login(_ title: String) -> (who: String, rest: String)? {
            guard let colon = title.firstIndex(of: ":"), case let who = title[..<colon], who.contains("@"), !who.contains(where: \.isWhitespace) else { return nil }
            return (String(who), title[title.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        var cwd: String?          // the folder its shell last told (OSC 7); SSH: on the server
        /// A local shell back from a restart and not started yet: the folder it starts in, once its tab is shown
        /// (`wake`) — a launch doesn't pay for each tab's .zshrc. Till then nothing runs: not busy, takes no line.
        var waiting: String?
        var waking = false   // that folder is being looked for
        var entering = false      // a `cd` typed and not seen done (`enter`): busy — a line now would run before it
        /// What happened in it while it wasn't shown (a tab behind another, a pane under a zoom): until it shows again.
        var news: News?
        enum News { case output, bell }
        let box = NSStackView()   // the pane: its header (while the tab has several) over the view
        let header = NSView()
        init(kind: Kind, view: DropTerminalView) {
            self.kind = kind
            self.view = view
            box.orientation = .vertical
            box.alignment = .width
            box.distribution = .fill   // the header at its height, the view the rest
            box.spacing = 0
            box.addArrangedSubview(header)
            box.addArrangedSubview(view)
            for v in [header, view] { v.widthAnchor.constraint(equalTo: box.widthAnchor).isActive = true }   // `.width` alone sizes them to each other
            header.isHidden = true
            view.acceptsLocalPaths = kind == .shell
            // The folder a server's shell tells (OSC 7) is never taken for one of this Mac's. Paths never reach SwiftTerm's
            // own opening (which would read them as this Mac's): `TerminalLink` routes them, an SSH tab's to its server.
            view.resolvesLinksAgainstShellDirectory = kind == .shell
            // Lines pasted by a right-click into a production server, or as root, ask first.
            if case .ssh(let t) = kind {
                view.pasteRisk = {
                    let chips = Chip.of(t, root: t.host.hasPrefix("root@")).filter { $0 != .locked }
                    return chips.isEmpty ? nil : (chips, SavedServer.name(for: t))
                }
            }
        }

        var target: SFTPTarget? { if case .ssh(let t) = kind { t } else { nil } }
        var host: String? { target?.host }
        var isRunning: Bool { exitStatus == nil && view.process?.running == true }
        /// The shell itself has the terminal (not ssh, vim, mysql, sudo's password prompt…): only then may a typed
        /// `cd` go in.
        var isAtPrompt: Bool { EmbeddedTerminal.atPrompt(view.process) && (host != nil || started == nil || foreground == started) }
        /// The program a local tab's shell was started as ("zsh"): one it `exec`ed (`exec ssh host`) has its pid, not
        /// its name — never at the prompt for a typed `cd` or ⌘E ↩.
        var started: String?
        /// What closing the tab would end: an SSH connection, or a program still running in a local shell.
        var busyWith: String? {
            guard isRunning else { return nil }
            if let host { return "The connection to “\(host)”" }
            guard !isAtPrompt else { return nil }
            return foreground.map { "“\($0)” in a shell" } ?? "A program in a shell"
        }
        /// What has a local tab's terminal now: its shell, a program it runs, what the shell `exec`ed; nil: unknown.
        var foreground: String? {
            guard host == nil, let p = view.process, isRunning else { return nil }
            var name = [UInt8](repeating: 0, count: 256)
            let pg = tcgetpgrp(p.childfd)
            return pg > 0 && proc_name(pg, &name, 256) > 0 ? String(decoding: name.prefix { $0 != 0 }, as: UTF8.self) : nil
        }
        /// Who its text may be from, as far as Kermo can tell (D-227 (12)): its server — or a production server that an
        /// `ssh` running in it goes to, or that its title names after an "@" (the program there writes it): then that
        /// one, asked about and kept from Never Send as any production text. Matched by the saved server's name or host
        /// as written — and, once `ssh -G` has learned it (`learnedOrigin`), by where the `ssh` goes. `unsure`: a
        /// program that logs in elsewhere (or a multiplexer that may hold one) has a local
        /// tab's terminal — whoever is logged in there. Scrollback left by one that ended isn't seen; nor, in a server's
        /// tab, a `sudo -i` or a further `ssh` its title doesn't name.
        var origin: (server: SFTPTarget?, unsure: Bool) { origin(ran: nil) }
        /// The same for text a command line printed (`ran`, its prompt and all): an `ssh` typed there counts as one
        /// running — its output stays that server's once it ended —, and one there that logs in elsewhere, unsure.
        /// Only a line typed to this Mac's shell: a server's (an SSH tab's, a remote shell's in front) is its output.
        func origin(ran line: String?) -> (server: SFTPTarget?, unsure: Bool) {
            let fg = foreground, typed = typedHere(line).map(Self.ran)
            let said = title.lowercased().split(separator: "@").dropFirst().map { w in   // "deploy@web-01: ~" → web-01
                String(w.prefix { $0.isLetter || $0.isNumber || "._-".contains($0) })
            }
            let going = [fg == "ssh" ? foregroundArguments.flatMap(SSHCommand.destination) : nil].compactMap { $0 }
            return (Self.production(going, named: said, typed: typed?.ssh ?? []) ?? target?.asUser,
                    (fg.map(Self.logsIn.contains) ?? false) || typed?.unsure == true)
        }
        /// `origin` once `ssh -G` has said where an `ssh` running there, or typed in `ran`, goes (the first time it's
        /// seen, ~15 ms): what a chip is built with.
        func learnedOrigin(ran line: String? = nil) async -> (server: SFTPTarget?, unsure: Bool) {
            let going = [foreground == "ssh" ? foregroundArguments.flatMap(SSHCommand.destination) : nil].compactMap { $0 } + (typedHere(line).map { Self.ran($0).ssh } ?? [])
            let new = going.filter { !ServerLock.isLearned($0) }
            if !new.isEmpty { await ServerLock.learn(new) }
            return origin(ran: line)
        }
        private func typedHere(_ line: String?) -> String? { host == nil && !showsAnotherMachine ? line : nil }
        /// A saved production server among `going` (where an `ssh` running goes: as `ssh -G` may place it) or named by
        /// `words` (a title's "web-01") or by where a `typed` one goes — its name, its host or the host's first label,
        /// or the same place once learned (a word `ssh -G` can't place is no server's); nil: none.
        static func production(_ going: [SFTPTarget], named words: [String], typed: [SFTPTarget] = []) -> SFTPTarget? {
            /// "web" of "root@web.example.com"; an address stays whole.
            let label = { (h: String) -> String in
                let host = String(h.split(separator: "@").last ?? "")
                return host.contains(where: \.isLetter) ? String(host.split(separator: ".").first ?? "") : host
            }
            let said = words + (going + typed).map { String($0.host.split(separator: "@").last ?? "").lowercased() }
            let names = Set(said + said.map(label)).subtracting([""])
            let named = going + ServerLock.servers().filter { s in
                s.prod && ([s.name, s.host, label(s.host)].contains { names.contains($0.lowercased()) } || typed.contains { ServerLock.same(s.target, $0) })
            }.map(\.target)
            return named.first(where: SavedServer.isProd)?.asUser
        }
        /// A command line's words as typed (no shell's quoting): where each `ssh` among them goes, and whether one logs in
        /// elsewhere. A word of the prompt's (`/etc/ssh`) may add a place that isn't one — never take one away.
        static func ran(_ line: String) -> (ssh: [SFTPTarget], unsure: Bool) {
            let words = line.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'\"();&|`$<>")) }
            let program = { (w: String) in (w as NSString).lastPathComponent }
            let ssh = words.indices.filter { program(words[$0]) == "ssh" }.compactMap { SSHCommand.destination(Array(words[$0...])) }
            return (ssh, words.contains { logsIn.contains(program($0)) })
        }
        /// Programs that log in elsewhere, or as someone else.
        static let logsIn = remoteShells.union(["sudo", "su", "doas", "login", "tmux", "screen"])
        /// The arguments of what has a local tab's terminal; nil: unknown.
        private var foregroundArguments: [String]? {
            guard host == nil, let p = view.process, isRunning else { return nil }
            return Self.arguments(of: tcgetpgrp(p.childfd))
        }
        /// A process's argv, as KERN_PROCARGS2 has it; nil: gone, or not this user's.
        static func arguments(of pid: pid_t) -> [String]? {
            var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
            guard pid > 0, sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
            var buf = [UInt8](repeating: 0, count: size)
            guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return nil }
            let argc = buf.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
            // argc, the executable's path, padding, then argv
            return Array(buf[4..<size].split(separator: 0).dropFirst().prefix(argc).map { String(decoding: $0, as: UTF8.self) })
        }
        /// The shell's working directory, read from the kernel (works whatever the shell prints).
        var shellCwd: String? {
            guard let pid = view.process?.shellPid, pid > 0 else { return nil }
            var info = proc_vnodepathinfo()
            let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
            return withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        }
        /// Where its shell is. A local one: the kernel's word (a shell tells of a `cd` at its next prompt only) — not in
        /// its first second: between the fork and the shell that's Kermo's own folder. An SSH tab's `ssh` runs here, so
        /// there only what the server's shell told (OSC 7) counts.
        var folder: String? {
            guard host == nil else { return cwd }
            return waiting ?? (ProcessInfo.processInfo.systemUptime - began < 1 ? asked : nil) ?? shellCwd ?? cwd
        }
        /// What its shell says of itself (OSC 0/2), `home` left out, a folder by its name; else its folder.
        private var said: String? {
            guard !title.isEmpty else { return folder.map(EmbeddedTerminal.folderName) }
            guard let l = Self.login(title), l.who == home else { return title }
            return l.rest.hasPrefix("/") || l.rest.hasPrefix("~") ? EmbeddedTerminal.folderName(l.rest) : l.rest.isEmpty ? nil : l.rest
        }
        /// "web-01 · nginx": an SSH tab's server first, whatever its shell says; a local tab's, what its shell says.
        /// The title is the server's text: shown on one line, its bidi controls visible.
        var label: String {
            guard let target else { return (said ?? "Shell").listed }
            let name = SavedServer.name(for: target)
            return ([name] + [said].compactMap { $0 }.filter { $0 != "~" }).joined(separator: " · ").listed
        }
    }

    /// One tab's panes, side by side or one above another (⌘\\ / ⌘⇧\\): the first split picks the way, later ones
    /// follow it. One way only, as VS Code's.
    @MainActor
    final class Group {
        let id = UUID()
        /// Rename…'s: over its panes' own names, till it's emptied. The tab's, not a session's.
        var name: String?
        var panes: [Tab]
        var focused = 0             // the pane keys go to
        var vertical = true         // side by side (NSSplitView's word); false: one above another
        var needsEqualSizes = true  // restored or just split: equal sizes once it's laid out
        let split = PaneSplitView()
        /// ⇧⌘↩: the pane over the whole tab; `stand` holds its place in the split meanwhile.
        var zoomed: Tab?
        let stand = NSView()
        init(_ panes: [Tab]) { self.panes = panes }
        var pane: Tab { panes[min(focused, panes.count - 1)] }
        var title: String { name?.bidiVisible ?? panes.map(\.label).joined(separator: " │ ") }
    }
    nonisolated static let maxPanes = 4   // as many as file panels; past that a 13" screen has no room
    private static let minPane: CGFloat = 120

    /// A tab as a restart, Reopen Closed Tab and Duplicate Tab bring it back: each pane's place — never what ran there.
    struct SavedTab: Codable, Equatable {
        struct Pane: Codable, Equatable {
            var server: SFTPTarget?   // nil: a shell on this Mac
            var folder: String?       // as its shell told it; nil: unknown, or home
        }
        var vertical: Bool
        var panes: [Pane]
        var name: String?
        @MainActor init(_ g: Group, _ panes: [Tab]) {
            (vertical, name) = (g.vertical, panes.count == g.panes.count ? g.name : nil)
            self.panes = panes.map { Pane(server: $0.target, folder: $0.folder ?? $0.asked) }
        }
        init(_ s: SavedGroup) { (vertical, panes) = (s.vertical, s.panes.map { Pane(server: $0) }) }
    }
    struct SavedTabs: Codable, Equatable {
        var tabs: [SavedTab]
        var shown: Int
        /// Its SSH sessions, as a Kermo before 2.6 keeps them.
        var ssh: [SavedGroup] {
            tabs.compactMap { t in
                let p = t.panes.compactMap(\.server)
                return p.isEmpty ? nil : SavedGroup(vertical: t.vertical, panes: p)
            }
        }
    }
    var savedTabs: SavedTabs { SavedTabs(tabs: groups.map { SavedTab($0, $0.panes) }, shown: index) }
    /// What 1.4 to 2.5 bring back: each tab's SSH sessions and its way.
    struct SavedGroup: Codable, Equatable {
        var vertical: Bool
        var panes: [SFTPTarget]
    }

    /// "/Users/me/src/a b" → "a b", the home folder → "~", "/" → "/".
    nonisolated static func folderName(_ path: String) -> String { ((path as NSString).abbreviatingWithTildeInPath as NSString).lastPathComponent }

    private(set) var groups: [Group] = []
    /// Every session, tab by tab, pane by pane.
    var tabs: [Tab] { groups.flatMap(\.panes) }
    private var index = 0   // the current group
    /// The servers a dropped session is being logged in to again (`retry`): each one's way to stop.
    var retries: [SFTPTarget: CancelFlag] = [:]
    /// Kermo is in front, and the terminal's window is its main one: not the editor's over it, nor minimised (tests: theirs).
    lazy var inFront: @MainActor () -> Bool = { [unowned self] in NSApp.isActive && host.window?.isMainWindow == true }
    var onNotify: ((Tab) -> Void)?
    private var closing: [Tab] = []   // killed, waiting for the process to go
    private let container = NSStackView()
    let strip = TabStrip(least: 160)   // a state's dot, PROD and a server's name whole
    var tabBar: NSStackView { strip.tabs }   // tests read it
    /// The tabs and, at their right end, Split, Maximize and Hide: each a command (`onCommand`), Hide `onHide`.
    private let topRow = NSStackView()
    private let content = NSView()
    private unowned let host: NSView   // the panels; the drawer goes under them
    /// The panels on top, the terminal under them; with `isFull` the terminal alone. Made around the panels when they
    /// have a superview (at once in the app).
    private(set) var drawer: DrawerSplit?
    /// ⌃⇧O: the terminal takes the panels' room too, as ⌃O did before the drawer.
    var isFull: Bool { drawer?.bottomOnly ?? false }
    /// Where the drawer's height is kept, as dragged (the app's `terminalDrawerHeight`; tests' none).
    private let heightKey: String?
    var onCommand: ((String) -> Void)?
    var onHide: (() -> Void)?
    /// A command's key, as the keymap has it: the buttons' tooltips.
    var keyFor: ((String) -> String?)?
    /// «⋯»'s menu: View ▸ Terminal Pane's items.
    var moreMenu: (() -> NSMenu)?
    private let maximize = NSButton(title: "", target: nil, action: nil)
    private let rowSpace = NSView()   // with one shell and no tabs shown: the buttons at the row's right end still
    var onExit: (() -> Void)?          // last tab closed: panels come back
    var onChange: (() -> Void)?        // tabs / states changed (sidebar, saved session)
    var onDirectory: ((Tab) -> Void)?  // the current tab's shell told its folder (`cwd`)
    /// A link ⌘-clicked in a tab's text (not an OSC 8 one) and the click's keys: the app opens it (`openLink`).
    var onLink: ((Tab, TerminalLinkRequest, NSEvent.ModifierFlags) -> Void)?
    /// A tab's selection made or gone; a command ⌥-clicked, with its output (the chat's, task 23 PR 6).
    var onSelect: ((Tab) -> Void)?
    var onCommandClick: ((Tab, String) -> Void)?
    var chatReady: (() -> Bool)?
    /// A command its shell said failed: its code, it with its output, and how to show ✨ for it (Explain).
    var onFailed: ((Tab, Int32, String, @escaping DropTerminalView.ShowExplain) -> Void)?
    /// Every tab's shell is listened to for its commands' ends (OSC 133 D) — only while ✨ shows (the app's).
    var watchesExits = false { didSet { tabs.forEach { $0.view.watchExits(watchesExits) } } }
    /// ⌘+ / ⌘−, every tab; kept in `terminalFontSize` (clamped to 9…36; 13 if unset).
    private(set) var fontSize: CGFloat = (UserDefaults.standard.object(forKey: "terminalFontSize") as? Double).map { min(max($0, 9), 36) } ?? 13
    private var hiddenAt = -TimeInterval.infinity   // uptime; ⌃O ⌃O

    var isShown: Bool { drawer?.showsBottom ?? false }
    private var group: Group? { groups.indices.contains(index) ? groups[index] : nil }
    /// The current tab's focused pane: what keys, ⌃↩, ⌘R and the like act on.
    var current: Tab? { group?.pane }
    var hasFocus: Bool { isShown && (container.window?.firstResponder as? NSView)?.isDescendant(of: container) == true }

    /// `heightKey`: the defaults key the drawer's height is kept in (the app's; tests' none).
    init(covering host: NSView, heightKey: String? = nil) {
        self.host = host
        self.heightKey = heightKey
        super.init()
        container.orientation = .vertical
        container.spacing = 2
        container.edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 0, right: 0)
        container.distribution = .fill   // the tabs at their height, the panes the rest of the drawer
        content.setContentHuggingPriority(.init(1), for: .vertical)
        topRow.setContentHuggingPriority(.defaultHigh, for: .vertical)
        container.isHidden = true
        strip.host = self
        strip.numbered = true
        topRow.distribution = .fill
        topRow.spacing = 6
        topRow.addArrangedSubview(strip)
        rowSpace.setContentHuggingPriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(rowSpace)
        for (symbol, label, id) in [(Symbol.more, "Terminal", "term.more"), (.splitRight, "Split Terminal Right", "term.split.right"),
                                    (.maximize, "Maximize Terminal", "view.terminalFull"), (.collapse, "Hide Terminal", "view.terminal")] {
            let b = symbol == .maximize ? maximize : NSButton(title: "", target: nil, action: nil)
            b.image = symbol.image(label)
            b.isBordered = false
            b.refusesFirstResponder = true
            b.identifier = .init(id)
            b.target = self
            b.action = #selector(rowButton(_:))
            b.setContentHuggingPriority(.required, for: .horizontal)
            topRow.addArrangedSubview(b)
        }
        container.addArrangedSubview(topRow)
        container.addArrangedSubview(content)
        topRow.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -12).isActive = true
        content.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        wrap()
        // A click in another pane focuses it (the click makes its view first responder itself).
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            guard let self, let g = group, let i = paneIndex(under: e, in: g), i != g.focused else { return e }
            g.focused = i
            render()
            return e
        }
    }

    func paneIndex(under e: NSEvent, in g: Group) -> Int? {
        g.panes.firstIndex { t in
            e.window === t.view.window && !t.view.isHiddenOrHasHiddenAncestor && t.view.bounds.contains(t.view.convert(e.locationInWindow, from: nil))
        }
    }

    /// The panels and the terminal (hidden) into a `DrawerSplit`, in the panels' place.
    private func wrap() {
        guard drawer == nil, let sup = host.superview else { return }
        let frame = host.frame
        host.removeFromSuperview()
        host.translatesAutoresizingMaskIntoConstraints = true
        container.translatesAutoresizingMaskIntoConstraints = true
        let d = DrawerSplit(top: host, bottom: container, frame: frame)
        d.autoresizingMask = [.width, .height]
        if let heightKey, let h = UserDefaults.standard.object(forKey: heightKey) as? Double { d.height = h }
        d.onDragged = { [heightKey] h in if let heightKey { UserDefaults.standard.set(Double(h), forKey: heightKey) } }
        sup.addSubview(d)
        drawer = d
    }

    private func attach() { wrap() }

    /// ⌃⇧O: the terminal over the panels' room too, or back into its drawer.
    func setFull(_ on: Bool) {
        guard isShown, on != isFull, let drawer else { return }
        drawer.bottomOnly = on
        drawer.layoutSubtreeIfNeeded()   // the panes at their new size now, not at the next pass (none comes without a window)
        maximize.image = (on ? Symbol.restore : Symbol.maximize).image(on ? "Restore Terminal" : "Maximize Terminal")
        render()
    }

    @objc private func rowButton(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if id == "term.more" {   // under the button
            _ = moreMenu?().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY + 4 : -4), in: sender)
            return
        }
        id == "view.terminal" ? onHide?() : onCommand?(id)
    }

    // MARK: - Showing

    /// ⌃O on a local panel: shows a live local shell (the current one, any other, else one in `cwd`: `shell(in:)`) —
    /// never an SSH tab, even a restored or disconnected one. Returns the view to focus.
    func show(cwd: String) -> NSView {
        let shells = tabs.filter { $0.kind == .shell && $0.isRunning }
        if let t = shells.first(where: { $0 === current }) ?? shells.first {
            reveal(t)
            if t.isAtPrompt, t.shellCwd != Self.real(cwd), let line = ShellContext.typedCd(cwd) { t.view.type(line) }
        } else {
            shell(in: cwd)
        }
        return show()
    }

    /// Shows the workspace on the tab the caller picked: in its drawer, or over the panels while `isFull`.
    func show() -> NSView {
        attach()
        drawer?.showsBottom = true
        drawer?.layoutSubtreeIfNeeded()
        render()
        return current!.view
    }

    /// Hides the workspace; returns the current shell's folder (nil for SSH tabs). `e`: the event that hid it — only a
    /// pressed ⌃O arms ⌃O ⌃O, not a command that hides the terminal on its way.
    func hide(_ e: NSEvent? = nil) -> String? {
        let cwd = current.flatMap { $0.kind == .shell ? $0.shellCwd : nil }
        drawer?.showsBottom = false
        drawer?.bottomOnly = false
        drawer?.layoutSubtreeIfNeeded()
        hiddenAt = Self.pressedCtrlO(e) ? e!.timestamp : -.infinity
        return cwd
    }

    /// ⌃O ⌃O (within 0.4 s): the first one hid the terminal as always; the second brings the same tab back and goes to
    /// the program in it (nano's Write Out, bash's operate-and-get-next). Nil for any other key, a held ⌃O's repeats
    /// (else they'd run a half-typed line: zsh's ^O is accept-line-and-down-history) or later.
    func showPassingCtrlO(_ e: NSEvent?) -> NSView? {
        guard let e, Self.pressedCtrlO(e), (0..<0.4).contains(e.timestamp - hiddenAt), let t = current, t.isRunning else { return nil }
        let v = show()
        t.view.send([0x0f])
        return v
    }

    private static func pressedCtrlO(_ e: NSEvent?) -> Bool {
        guard let e, e.type == .keyDown, !e.isARepeat else { return false }
        return Shortcut(event: e) == Shortcut("ctrl+o")
    }

    /// Sidebar click while the terminal is up: the current shell goes there. False on an SSH tab or while a
    /// program runs in the shell.
    func cd(_ path: String) -> Bool {
        guard let t = current, t.kind == .shell, t.isAtPrompt, let line = ShellContext.typedCd(path) else { return false }
        t.view.type(line)
        return true
    }

    /// ⌘E ↩ on a local panel (MC's subshell): types `line` into a local shell at its prompt — the current tab's, else any,
    /// else a new one started in `cwd` — after a ` cd` when the shell is elsewhere, and shows the terminal. A program
    /// holding the terminal (vim, sudo's password prompt, cat) never gets the line: a new tab instead. Returns the view
    /// to focus; nil when the line or the folder can't be typed (`isTypeable`).
    func run(_ line: String, cwd: String) -> NSView? {
        guard ShellContext.isTypeable(line), ShellContext.isTypeable(cwd) else { return nil }
        let shells = tabs.filter { $0.kind == .shell && $0.isRunning && $0.isAtPrompt && !$0.entering }
        if let t = shells.first(where: { $0 === current }) ?? shells.first {
            reveal(t)
            // ^U first: a half-typed line would otherwise take the command as its tail. Elsewhere: only once the shell
            // is in `cwd`: the folder gone, or its `cd` failing, leaves the line untyped (the shell says why).
            if t.shellCwd == Self.real(cwd) { t.view.type("\u{15}" + line + "\r") }
            else { Task { if await enter(t, cwd) { t.view.type("\u{15}" + line + "\r") } } }
        } else {
            // Typed ahead: the pty holds it until the shell reads — the first prompt is unknowable (the child is the foreground
            // group from forkpty on, .zshrc still running). A .zshrc that flushes input loses it: a known limit.
            shell(in: cwd)
            let t = current!, asked = ProcessInfo.processInfo.systemUptime
            Task {   // not in the folder the shell ends up in if `cwd` is gone: an `rm *` there. Off the main thread: a share that doesn't answer
                let there = await Blocking.run { Self.isFolder(cwd) }
                if !there { t.view.say("[\(cwd.listed) is gone: not run]\r\n") }
                else if t.view.lastInput > asked { t.view.say("\r\n[you typed meanwhile: not run]\r\n") }   // it would go on in that line
                else { t.view.type(line + "\r") }
            }
        }
        return show()
    }

    /// ⌃↩ / ⌃⇧↩ while the terminal is up: types `text` into the current tab. Only into one on the panel's machine
    /// (`target`: the panel's server, nil for this Mac — after ⌃⇥ to another tab a local name would go to a server's
    /// shell), and only text the line editor passes on whole (`isTypeable`). What runs in the tab isn't checked: a
    /// name into vim's `:e ` is wanted too.
    func insert(_ text: String, on target: SFTPTarget?) -> Bool {
        guard let t = current, t.isRunning, t.target == target?.asUser, ShellContext.isTypeable(text) else { return false }
        t.view.noteInput()
        t.view.send(txt: text)
        return true
    }

    // MARK: - Tabs

    /// A shell started in `cwd`, shown: a tab back from a restart if there's one not started yet — that folder's, else
    /// any; the current one first, then its tab's other panes —, so they don't pile up; else a new tab.
    func shell(in cwd: String) {
        let waiting = tabs.filter { $0.waiting != nil }, there = waiting.filter { $0.waiting == cwd }   // compared as text: `realpath` would touch each one's disk
        let these = there.isEmpty ? waiting : there
        guard let t = these.first(where: { $0 === current }) ?? these.first(where: { t in group?.panes.contains { $0 === t } == true }) ?? these.first else {
            newShell(cwd: cwd)
            return
        }
        t.waiting = nil
        start(t, cwd: cwd)
        reveal(t)
        focus()
    }

    /// Starts a restored or reopened shell, its tab shown: in its folder, or the nearest above it still there — looked
    /// for off the main thread: it may be on a share that doesn't answer.
    private func wake(_ t: Tab) {
        guard let dir = t.waiting, !t.waking else { return }   // each render comes here: one look, a stalled share holds its thread
        t.waking = true
        Task {
            let there = await Blocking.run { Self.isFolder(dir) ? dir : PanelViewController.nearestFolder(above: dir) }
            t.waking = false
            guard t.waiting == dir, tabs.contains(where: { $0 === t }) else { return }   // started meanwhile, or closed
            t.waiting = nil
            if there != dir { t.view.say("[\(dir.listed) is gone: this is \(there.listed)]\r\n") }
            start(t, cwd: there)
            render()
        }
    }
    nonisolated static func isFolder(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    @discardableResult
    func newShell(cwd: String) -> NSView { add(Tab(kind: .shell, view: makeView()), cwd: cwd) }

    /// `command`: run on the server instead of a plain login shell, the first time only (a reconnect gets a shell).
    /// `dir`: that shell's folder.
    @discardableResult
    func newSSH(_ target: SFTPTarget, command: String? = nil, in dir: String? = nil) -> NSView {
        let tab = Tab(kind: .ssh(target.asUser), view: makeView())   // from a root panel too: a shell there is the user's
        tab.command = command
        return add(tab, cwd: dir)
    }

    /// After a restart: SSH sessions come back disconnected, in their tabs — ↩ / Reconnect connects each —, local shells
    /// not started till their tab is shown.
    func restore(_ saved: SavedTabs) {
        for s in saved.tabs where !s.panes.isEmpty {
            let g = insert(s, at: groups.count)
            for (t, p) in zip(g.panes, s.panes) {
                guard t.host != nil else { t.waiting = p.folder ?? NSHomeDirectory(); continue }
                t.cwd = p.folder
                ended(t, status: -1)
            }
        }
        index = groups.indices.contains(saved.shown) ? saved.shown : 0
    }
    func restore(_ saved: [SavedGroup]) { restore(SavedTabs(tabs: saved.map(SavedTab.init), shown: 0)) }

    /// `s` as a tab at `i`: nothing started.
    private func insert(_ s: SavedTab, at i: Int) -> Group {
        let g = Group(s.panes.prefix(Self.maxPanes).map { Tab(kind: $0.server.map { .ssh($0) } ?? .shell, view: makeView()) })
        (g.vertical, g.name) = (s.vertical, s.name)
        groups.insert(g, at: min(i, groups.count))
        install(g)
        return g
    }

    /// `s` as the current tab at `i`, a new session in each pane, where it was.
    private func open(_ s: SavedTab, at i: Int) {
        let g = insert(s, at: i)
        index = groups.firstIndex { $0 === g }!
        for (t, p) in zip(g.panes, s.panes) { if t.host == nil { t.waiting = p.folder ?? NSHomeDirectory() } else { start(t, cwd: p.folder) } }
        focus()
    }

    // MARK: Reopen

    /// Tabs closed here, the last one last (Reopen Closed Tab): in memory only, gone at Quit. Not a shell that ended by
    /// itself (`exit`).
    private(set) var closed: [(tab: SavedTab, at: Int, when: Date)] = []

    /// Remembers `panes`, about to be closed, tab by tab — each at its place among the tabs that stay: brought back last
    /// one first, they stand as they stood.
    private func remember(_ panes: [Tab]) {
        var stay = 0
        for g in groups {
            let gone = g.panes.filter { p in panes.contains { $0 === p } }
            if !gone.isEmpty { closed.append((SavedTab(g, gone), stay + (gone.count < g.panes.count ? 1 : 0), Date())) }   // a pane of several: a tab after them
            if gone.count < g.panes.count { stay += 1 }
        }
        closed.removeFirst(max(closed.count - 20, 0))
    }

    /// The tab closed last, back at its place: new sessions in the same folders. What ran there isn't run again.
    func reopenClosed() {
        guard let c = closed.popLast() else { return NSSound.beep() }
        open(c.tab, at: c.at)
    }

    /// Each in a tab of its own (what 1.3 and earlier saved: `sshTabs`).
    func restore(_ targets: [SFTPTarget]) { restore(targets.map { SavedGroup(vertical: true, panes: [$0]) }) }

    private func add(_ tab: Tab, cwd: String?) -> NSView {
        let g = Group([tab])
        groups.insert(g, at: groups.isEmpty ? 0 : index + 1)
        index = groups.firstIndex { $0 === g }!
        install(g)
        start(tab, cwd: cwd)
        focus()
        return tab.view
    }

    /// Makes `t` the current tab's focused pane.
    private func reveal(_ t: Tab) {
        guard let gi = groups.firstIndex(where: { $0.panes.contains { $0 === t } }) else { return }
        if let z = groups[gi].zoomed, z !== t { unzoom(groups[gi]) }   // keys never go to a pane out of sight
        index = gi
        groups[gi].focused = groups[gi].panes.firstIndex { $0 === t }!
    }

    // MARK: - Split

    /// ⌘\\ / ⌘⇧\\ (VS Code's Split Terminal): a new pane after the current one — beside it or under it; a tab that has
    /// several already keeps its way. An SSH pane: another session on that server, over its shared connection (no new
    /// login), in the folder its shell told (OSC 7), else home; a local one: a shell in the same folder.
    func split(vertical: Bool) {
        guard isShown, let g = group, let t = current, g.panes.count < Self.maxPanes else { return NSSound.beep() }
        unzoom(g)
        if g.panes.count == 1 { g.vertical = vertical }
        let new = Tab(kind: t.kind, view: makeView())
        g.panes.insert(new, at: g.focused + 1)
        g.focused += 1
        arrange(g)
        start(new, cwd: t.folder)
        focus()
    }

    /// ⌥⌘← → in a tab side by side, ↑ ↓ in one above another: the pane before or after.
    func focusPane(by d: Int, vertical: Bool) {
        guard isShown, let g = group, g.panes.count > 1, g.vertical == vertical, g.panes.indices.contains(g.focused + d) else { return NSSound.beep() }
        unzoom(g)
        g.focused += d
        focus()
    }

    /// ⌃⌘ arrows: the current pane's divider moves that way by a twentieth of the tab — its right (lower) one, the last
    /// pane's left (upper) one. Never closer than `minPane` to another divider.
    func resizePane(by d: Int, vertical: Bool) {
        guard isShown, let g = group, g.panes.count > 1, g.vertical == vertical else { return NSSound.beep() }
        if g.zoomed != nil {
            unzoom(g)
            focus()
        }
        let s = g.split, i = min(g.focused, g.panes.count - 2)
        let (a, b) = (g.panes[i].box.frame, g.panes[i + 1].box.frame)
        let lo = (vertical ? a.minX : a.minY) + Self.minPane, hi = (vertical ? b.maxX : b.maxY) - Self.minPane - s.dividerThickness
        let step = (vertical ? s.bounds.width : s.bounds.height) / 20
        s.setPosition(min(max((vertical ? a.maxX : a.maxY) + CGFloat(d) * step, lo), hi), ofDividerAt: i)
    }

    /// The tabs Join Tab… offers: all but the current one, while there's room for their panes.
    var joinable: [Group] {
        guard let g = group else { return [] }
        return groups.filter { $0 !== g && $0.panes.count + g.panes.count <= Self.maxPanes }
    }

    /// Join Tab…: another tab's panes go after the current tab's (up to `maxPanes`), the first of them focused; that tab goes.
    func join(_ other: Group) {
        guard let g = group, joinable.contains(where: { $0 === other }) else { return NSSound.beep() }
        unzoom(g)
        unzoom(other)
        other.split.removeFromSuperview()
        groups.removeAll { $0 === other }
        index = groups.firstIndex { $0 === g }!
        g.focused = g.panes.count
        g.panes += other.panes
        arrange(g)
        focus()
    }

    /// Move Pane to New Tab (VS Code's Unsplit): the current pane alone, in a tab after this one.
    func unsplit() {
        guard isShown, let g = group, g.panes.count > 1, let t = current else { return NSSound.beep() }
        unzoom(g)
        g.panes.remove(at: g.focused)
        g.focused = max(g.focused - 1, 0)
        arrange(g)
        let n = Group([t])
        groups.insert(n, at: index + 1)
        index += 1
        install(n)
        focus()
    }

    /// ⇧⌘↩ (iTerm2's, tmux's zoom): the current pane over its whole tab; again — back as it was. The split stays as it is
    /// meanwhile — a stand-in of the pane's size holds its place —, so the other panes keep their sizes: no reflow, no
    /// SIGWINCH for their programs. The zoomed pane grows (its marks go if its width changes, as with any width). What
    /// changes the panes (a split, ⌥⌘ / ⌃⌘ arrows, Join, a pane closed, going to another pane) puts it back first. The
    /// pane moves straight from one superview to the other, the keys given back to it after (`focus`).
    func zoom() {
        guard isShown, let g = group, g.zoomed != nil || g.panes.count > 1 else { return beep() }
        if g.zoomed != nil { unzoom(g) } else {
            let t = g.pane, i = g.split.arrangedSubviews.firstIndex(of: t.box)!
            g.stand.frame = t.box.frame
            pin(t.box)
            g.split.insertArrangedSubview(g.stand, at: i)
            g.zoomed = t
        }
        focus()
    }

    /// The zoomed pane back into its place in the split, shown (its tab may be behind another).
    private func unzoom(_ g: Group) {
        guard let t = g.zoomed else { return }
        let i = g.split.arrangedSubviews.firstIndex(of: g.stand) ?? g.split.arrangedSubviews.count
        g.zoomed = nil
        t.box.isHidden = false
        t.box.translatesAutoresizingMaskIntoConstraints = true
        t.box.frame = g.stand.frame
        g.split.insertArrangedSubview(t.box, at: i)
        g.stand.removeFromSuperview()
        render()
    }

    /// The group's panes into its split view, in order, its way; equal sizes once it's laid out.
    private func arrange(_ g: Group) {
        g.split.isVertical = g.vertical
        for v in g.split.arrangedSubviews where !g.panes.contains(where: { $0.box === v }) { v.removeFromSuperview() }
        for (i, t) in g.panes.enumerated() where g.split.arrangedSubviews.firstIndex(of: t.box) != i {
            t.box.removeFromSuperview()
            g.split.insertArrangedSubview(t.box, at: i)
        }
        g.needsEqualSizes = true
    }

    private func install(_ g: Group) {
        g.split.dividerStyle = .thin
        g.split.delegate = self
        g.split.onDoubleClick = { [weak self, weak g] in g.map { self?.equalize($0) } }
        pin(g.split)
        arrange(g)
    }

    /// A double-click on a divider, a split, a restored tab shown: every pane the same size.
    private func equalize(_ g: Group) {
        let s = g.split, n = CGFloat(g.panes.count)
        guard n > 1 else { return }
        container.layoutSubtreeIfNeeded()
        let total = s.isVertical ? s.bounds.width : s.bounds.height
        guard total > 0 else { return }
        g.needsEqualSizes = false
        let each = (total - s.dividerThickness * (n - 1)) / n
        equalizing = true   // the panes just added are still empty: `minPane` would hold the dividers where they are
        defer { equalizing = false }
        for i in 0..<g.panes.count - 1 { s.setPosition(each * CGFloat(i + 1) + s.dividerThickness * CGFloat(i), ofDividerAt: i) }
    }
    private var equalizing = false

    func splitView(_ s: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { equalizing ? p : p + Self.minPane }
    func splitView(_ s: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { equalizing ? p : p - Self.minPane }

    private func makeView() -> DropTerminalView {
        let t = DropTerminalView(frame: host.bounds)
        t.processDelegate = self
        t.onLink = { [unowned self, unowned t] r, f in
            guard let onLink, let tab = tabs.first(where: { $0.view === t }) else { return TerminalGate.refused() }
            onLink(tab, r, f)
        }
        t.onOutput = { [weak self, unowned t] in self?.tabs.first { $0.view === t }.map { self?.tell($0, .output) } }
        t.onSelect = { [weak self, unowned t] in if let self, let tab = tabs.first(where: { $0.view === t }) { onSelect?(tab) } }
        t.onCommandClick = { [weak self, unowned t] text in if let self, let tab = tabs.first(where: { $0.view === t }) { onCommandClick?(tab, text) } }
        t.chatReady = { [weak self] in self?.chatReady?() ?? false }
        t.onFailed = { [weak self, unowned t] code, text, show in if let self, let tab = tabs.first(where: { $0.view === t }) { onFailed?(tab, code, text, show) } }
        t.remoteNow = { [weak self, unowned t] in self?.tabs.first { $0.view === t }?.showsAnotherMachine ?? false }
        t.watchExits(watchesExits)
        t.onBell = { [weak self, unowned t] in
            guard let self else { return }
            guard let tab = tabs.first(where: { $0.view === t }), !shows(tab) else { return beep() }
            tell(tab, .bell)
        }
        t.font = Self.font(size: fontSize)
        t.changeScrollback(10_000)   // ponytail: fixed; a `terminalScrollback` key if someone asks
        t.optionAsMetaKey = UserDefaults.standard.object(forKey: "terminalOptionIsMeta") as? Bool ?? true   // false: ⌥ types the layout's @ | [ ]
        paint(t)
        return t
    }

    /// `terminalFont` (a name: "MesloLGS NF" for p10k / starship icons), else SF Mono.
    static func font(size: CGFloat) -> NSFont {
        UserDefaults.standard.string(forKey: "terminalFont").flatMap { NSFont(name: $0, size: size) } ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// Brighter than SwiftTerm's Terminal.app set, for dark backgrounds: blue `ls` folders and red errors stay
    /// readable (≥ 4.5:1 on every terminal background, `Theme.terminal`).
    static let palette: [SwiftTerm.Color] = [0x000000, 0xFF6B6B, 0x7EE787, 0xF2CC60, 0x6CB6FF, 0xD2A8FF, 0x76E3EA, 0xD0D0D0,
                                             0x8B8B8B, 0xFF8E8E, 0xA6F0AE, 0xFFE08A, 0x9CCEFF, 0xE4C7FF, 0xA5F0F5, 0xFFFFFF]
        .map { SwiftTerm.Color(red: UInt16($0 >> 16 & 255) * 257, green: UInt16($0 >> 8 & 255) * 257, blue: UInt16($0 & 255) * 257) }

    /// View ▸ Theme… also recolors the open tabs.
    func applyTheme() { tabs.forEach { paint($0.view) } }

    private func paint(_ t: DropTerminalView) {
        let (fg, bg) = Theme.current.terminal
        t.nativeForegroundColor = fg
        t.nativeBackgroundColor = bg
        t.layer?.backgroundColor = bg.cgColor   // SwiftTerm sets the layer's only at init
        t.installColors(Self.palette)           // after fg / bg: the 256-color cube is built between them
    }

    func zoom(by step: CGFloat) {
        fontSize = min(max(fontSize + step, 9), 36)
        UserDefaults.standard.set(Double(fontSize), forKey: "terminalFontSize")
        tabs.forEach { $0.view.font = Self.font(size: fontSize) }
    }

    private func pin(_ v: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: content.topAnchor), v.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: content.leadingAnchor), v.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
    }

    nonisolated static let loginShell = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"

    /// What a shell expects of its terminal, from the GUI's environment: the user's locale (LANG, LC_*), the agent
    /// socket and PATH (ProxyCommand needs it), TMPDIR, SHELL. Not SwiftTerm's list: it forces LANG=en_US.UTF-8 (first
    /// in the list, so it wins), sends a made-up LC_TYPE and drops the rest.
    nonisolated static func environment(_ env: [String: String]) -> [String] {
        let keep: Set = ["LANG", "HOME", "USER", "LOGNAME", "PATH", "SSH_AUTH_SOCK", "TMPDIR", "SHELL", "DISPLAY"]
        var e = env.filter { k, _ in keep.contains(k) || k.hasPrefix("LC_") && k != "LC_TYPE" }
        e["LANG"] = e["LANG"] ?? "en_US.UTF-8"   // a GUI app usually has none; vi & co. need some UTF-8 locale
        e["SHELL"] = e["SHELL"] ?? loginShell
        e["TMPDIR"] = e["TMPDIR"] ?? NSTemporaryDirectory()
        e["TERM"] = "xterm-256color"
        e["COLORTERM"] = "truecolor"
        e["TERM_PROGRAM"] = "Kermo"
        e["COLORFGBG"] = "15;0"   // light on dark (Theme.terminal, whatever the theme): vim & co. pick dark colours
        return e.map { "\($0)=\($1)" }.sorted()
    }
    private static let environment = environment(ProcessInfo.processInfo.environment)

    /// `cwd`: its shell's folder — on its server for an SSH tab —, else home.
    /// `auto`: after a drop, by itself — nothing is asked, in the tab neither.
    func start(_ tab: Tab, cwd: String?, auto: Bool = false) {
        tab.titles(plain: tab.command == nil)
        (tab.loggedIn, tab.byKermo, tab.auto, tab.began) = (false, false, auto, ProcessInfo.processInfo.systemUptime)
        tab.exitStatus = nil
        tab.view.say("\u{1b}[?2004l")   // a dropped session's bracketed paste isn't the new one's (`takesText`)
        (tab.cwd, tab.asked) = (nil, cwd)
        withdraw(tab)
        switch tab.kind {
        case .shell:
            let shell = Self.loginShell
            launch(tab, shell, [], execName: "-" + (shell as NSString).lastPathComponent,   // leading "-" = login shell
                   cwd: cwd ?? NSHomeDirectory())
        case .ssh(let t):
            if auto {
                guard !ServerLock.needsUnlock(t) else { return ended(tab, status: -1) }
                return startSSH(tab, t)
            }
            // New, reconnect, restored: a locked server asks first (ServerLock); learned meanwhile, for production's marks.
            guard ServerLock.needsUnlock(t) else {
                Task { await ServerLock.learn([t]) }
                return login(tab, ServerLock.locking(t))   // learned already, if it's a locked server's
            }
            Task {
                guard await ServerLock.authorize(t) else {
                    tab.view.say("\(t.host) stays locked\r\n")
                    return ended(tab, status: -1)
                }
                if tabs.contains(where: { $0 === tab }) { login(tab, ServerLock.locking(t)) }
            }
        }
        onChange?()
    }

    /// Prompts (password, passphrase, host key) come up in the tab itself: no SSH_ASKPASS here. But a saved
    /// password logs in first, in the background through askpass; ssh then rides on that connection.
    private func login(_ tab: Tab, _ t: SFTPTarget) {
        guard SFTP.hasPassword(t) else { return startSSH(tab, t) }
        tab.view.say("Logging in to \(t.host)…\r\n")
        Task {
            let r = await Blocking.run { Result { try SFTP.startMaster(t, env: SSHAskpass.env) } }
            if case .failure(let e) = r { tab.view.say(e.localizedDescription.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n") }
            if tabs.contains(where: { $0 === tab }) { startSSH(tab, t) }   // failed: ssh asks in the tab
        }
    }

    /// One login per server at a time (`SFTP.beginLogin`): an SFTP panel logging in now is waited for, then this ssh
    /// rides its connection; one that starts while this tab asks for a password waits until this connection is shared.
    private func startSSH(_ tab: Tab, _ t: SFTPTarget) {
        Task {
            let login = await Blocking.run { SFTP.beginLogin(t, cancel: nil) }
            guard tabs.contains(where: { $0 === tab }) else { login?.end(); return }
            guard !tab.byKermo, !(tab.auto && tab.view.lastInput > tab.began) else {   // Disconnect meanwhile; typed into a tab coming back: half a line would reach the new shell
                login?.end()
                tab.command = nil   // not run: nor by a ↩ later
                ended(tab, status: -1)
                return render()
            }
            if tab.auto { tab.view.say("\r\n\u{1b}[33m[new session on \(SavedServer.name(for: t).listed) in \(tab.asked?.listed ?? "its home folder")]\u{1b}[0m\r\n") }
            SFTP.noteMaster(t)   // ControlMaster=auto: this ssh may become the shared connection
            launch(tab, "/usr/bin/ssh", (tab.auto ? ["-o", "BatchMode=yes"] : []) + SSHCommand.arguments(t, command: tab.command ?? tab.asked.map { SSHCommand.shell(in: $0) }), cwd: NSHomeDirectory())
            tab.command = nil
            render()   // its tab was drawn before ssh ran: off till the next redraw (D-104)
            let pid = tab.view.process?.shellPid ?? 0
            Task.detached {   // its login: until the connection is shared, or the ssh is gone
                var tries = 0, up = false
                while tries < 240, pid > 0, kill(pid, 0) == 0 {
                    up = SFTP.isConnected(t)
                    if up { break }
                    tries += 1
                    try? await Task.sleep(for: .milliseconds(500))
                }
                login?.end()
                guard up else { return }
                await MainActor.run { [weak self] in
                    if tab.isRunning, tab.view.process?.shellPid == pid { self?.loggedIn(tab) }
                }
            }
        }
    }

    /// Starts the tab's process. SwiftTerm reaps it and tells `processTerminated` (also when it reads the pty's end
    /// first), or `processFailedToStart`. It ignores a start until it has told the last process's end — so a tab starts
    /// again only after `exitStatus` is set (`reconnect`).
    func launch(_ tab: Tab, _ executable: String, _ args: [String], execName: String? = nil, cwd: String?) {
        assert(tab.view.process.map { !$0.running && !$0.windingDown } ?? true, "started while its last process is there")
        tab.started = (executable as NSString).lastPathComponent
        TunnelListener.forking {   // a tunnel's socket half made now would go with the shell, its port held while it runs
            // Where an agent started in this tab finds Kermo (`Kermo --mcp`): only while agents are allowed.
            let mcp = AIAgents.socket.map { ["\(MCP.socketVariable)=\($0)"] } ?? []
            tab.view.startProcess(executable: executable, args: args, environment: Self.environment + mcp, execName: execName, currentDirectory: cwd)
        }
    }

    /// A session's sidebar row: its tab, that pane focused.
    func select(_ id: UUID) {
        guard let t = tabs.first(where: { $0.id == id }) else { return }
        reveal(t)
        focus()
    }

    func switchTab(by delta: Int) {
        guard groups.count > 1 else { return }
        index = (index + delta + groups.count) % groups.count
        focus()
    }

    /// × on a tab of several panes, Close Other Tabs: one question for all that would end, then each goes as `close`
    /// does. False: not closed now — asked (the answer closes them), or nothing to close.
    @discardableResult
    private func close(panes: [Tab]) -> Bool {
        guard panes.count > 1 else { return panes.first.map { close($0.id) } ?? false }
        let busy = panes.compactMap(\.busyWith)
        let end: @MainActor () -> Void = { [unowned self] in
            remember(panes)
            panes.forEach { $0.waiting = nil }   // current for a moment as the others go: not started for that
            for t in panes {
                if hangUp(t) { closing.append(t) }
                remove(t)
            }
        }
        guard busy.isEmpty else {
            ask(Self.closeQuestion(panes, busy: busy), then: end)
            return false
        }
        end()
        return true
    }

    /// "Close 3 sessions?": PROD / ROOT if any of them is (↩ is Cancel then); two panes on one server, one line.
    static func closeQuestion(_ panes: [Tab], busy: [String]) -> Confirm {
        var c = Confirm("Close \(panes.count) sessions?", action: "Close")
        c.chips = Chip.allCases.filter { chip in panes.contains { chips($0).contains(chip) } }
        c.place = panes.compactMap { $0.target.map(SavedServer.name(for:)) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ")
        let what = busy.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        (c.items, c.note) = (what.map { Confirm.Item(name: $0) }, "Anything running in them ends.")
        return c
    }

    /// ⌘W / × on a pane (or a tab of one): a finished session closes at once; a live one asks first (a sheet on the
    /// window: false then, the answer closes it). Then SIGHUP, and SIGKILL to the whole process group if it's still
    /// there after 2 s.
    @discardableResult
    func close(_ id: UUID? = nil, confirm: Bool = true) -> Bool {
        guard let tab = id.map({ i in tabs.first { $0.id == i } }) ?? current else { return false }
        let end: @MainActor () -> Void = { [unowned self] in
            remember([tab])
            if hangUp(tab) { closing.append(tab) }
            remove(tab)
        }
        if confirm, let what = tab.busyWith {
            var c = Confirm(tab.host != nil ? "Close the SSH session to \(SavedServer.name(for: tab.target!))?" : "Close the shell?", action: "Close")
            (c.chips, c.place) = (Self.chips(tab), tab.target.map(SavedServer.name(for:)) ?? "")
            (c.items, c.note) = ([Confirm.Item(name: what)], "Anything running in it ends.")
            ask(c, then: end)
            return false
        }
        end()
        return true
    }

    /// The question before tabs close: a sheet on the window; `then` on Close (once, whatever happened meanwhile).
    private func ask(_ c: Confirm, then: @escaping @MainActor () -> Void) {
        Task {
            let r = if let answer = AppDelegate.answering { answer(c.title, c.buttons, nil) }
                else if let w = host.window { await AppDelegate.sheet(c.alert(), on: w) } else { AppDelegate.modal(c.alert()) }
            if r == 0 { then() }
        }
    }

    /// Ends the running SSH tabs `match` picks (Disconnect); they stay, to reconnect.
    func hangUp(where match: (SFTPTarget) -> Bool) {
        for tab in tabs where tab.target.map(match) == true { hangUp(tab) }
    }

    /// SIGHUP, and SIGKILL to the whole process group if it's still there after 2 s. False if nothing ran.
    @discardableResult
    private func hangUp(_ tab: Tab) -> Bool {
        tab.byKermo = true
        guard tab.isRunning, let pid = tab.view.process?.shellPid, pid > 0 else { return false }
        kill(pid, SIGHUP)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                if tab.view.process?.shellPid == pid { killpg(pid, SIGKILL) }   // forkpty made it a session (group) leader
                self?.closing.removeAll { $0 === tab && !tab.isRunning }
            }
        }
        return true
    }

    /// The pane goes; the focus to the one taking its place (the one before it, for the last). Its tab goes with its last pane.
    private func remove(_ tab: Tab) {
        stopRetrying(tab)
        tab.awaited = nil
        guard let gi = groups.firstIndex(where: { $0.panes.contains { $0 === tab } }) else { return }
        let g = groups[gi]
        unzoom(g)
        let pi = g.panes.firstIndex { $0 === tab }!
        g.panes.remove(at: pi)
        if pi < g.focused || g.focused >= g.panes.count { g.focused = max(g.focused - 1, 0) }
        if g.panes.isEmpty {
            g.split.removeFromSuperview()
            groups.remove(at: gi)
            if gi < index || index >= groups.count { index = max(index - 1, 0) }
        } else {
            arrange(g)
        }
        if groups.isEmpty {
            drawer?.showsBottom = false
            drawer?.bottomOnly = false
            drawer?.layoutSubtreeIfNeeded()
            onChange?()
            onExit?()
        } else {
            focus()
        }
    }

    /// Reconnects the current SSH tab (or the one given) once its `ssh`'s end was told — not while it logs in or runs.
    func reconnect(_ id: UUID? = nil) {
        guard let tab = id.map({ i in tabs.first { $0.id == i } }) ?? current, tab.host != nil, tab.exitStatus != nil else { return NSSound.beep() }
        stopRetrying(tab)
        again(tab)
        render()
    }

    /// Previous / Next Mark (⌘↑ / ⌘↓ in the terminal): a beep where there's none.
    func goToMark(by d: Int) { if !(isShown && current?.view.goToMark(by: d) == true) { NSSound.beep() } }

    /// Copy Output of Last Command (⇧⌘A in the terminal): nothing printed — a beep, the clipboard as it was.
    func copyOutput() {
        guard isShown, let v = current?.view, let text = v.output() else { return NSSound.beep() }
        v.pasteboard.clearContents()
        v.pasteboard.setString(text, forType: .string)
    }

    /// ⌘K clears the tab, as in Terminal (not while a full-screen program — vim, less, mc — has it: theirs would shift). ↩ / ⎋ in a disconnected SSH tab reconnect / close it (its PTY is gone, so the
    /// keys would go nowhere). Any other key without ⌘ is on its way to the program: the view's marks see it (`typed`).
    func handleKey(_ e: NSEvent) -> Bool {
        guard isShown, !strip.isRenaming, let t = current else { return false }   // the name field's keys are its own
        if Shortcut(event: e) == Shortcut("cmd+k") {
            if t.view.terminalInputStateSnapshot()?.isAlternateBuffer == true { return true }
            // The scrollback and every line above the cursor's go; the cursor's line (the prompt) moves to the top.
            let c = t.view.terminalStateSnapshot().cursor
            t.view.say("\u{1b}[3J" + (c.row > 0 ? "\u{1b}[\(c.row)S" : "") + "\u{1b}[1;\(c.col + 1)H")
            t.view.dropMarks()
            return true
        }
        // The caret in the find bar's field: its field editor would take Find Next, with nothing of its own to find
        // (D-206). Not ⇧⌘G: that's Go to Path.
        if t.view.findBarHasKeys, Shortcut(event: e) == Shortcut("cmd+g") {
            let next = NSMenuItem()
            next.tag = NSTextFinder.Action.nextMatch.rawValue
            t.view.performTextFinderAction(next)
            return true
        }
        if t.host != nil, !t.isRunning, !t.view.findBarHasKeys,   // ↩ and ⎋ in the find bar are the bar's
           e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, [36, 76, 53].contains(e.keyCode) {
            if e.keyCode != 53 { reconnect() } else if t.retrying {   // ⎋ first stops it, then closes the tab
                giveUp([t])
            } else { close(t.id) }
            return true
        }
        if !e.modifierFlags.contains(.command) { t.view.typed(e) }
        return false
    }

    func render() {
        let off = disconnected.count
        for t in tabs {   // what shows has no news; what doesn't is watched for its first output
            if shows(t) { t.news = nil }
            t.view.watch(!shows(t) && t.news == nil)
            t.reconnectAll?.isHidden = off < 2
            t.reconnectAll?.title = "Reconnect All (\(off))"
        }
        strip.isHidden = groups.count < 2 && group?.panes.count == 1 && current?.kind == .shell && group?.name == nil && !strip.isRenaming
        rowSpace.isHidden = !strip.isHidden
        for b in topRow.arrangedSubviews.compactMap({ $0 as? NSButton }) {   // the row's buttons say their keys
            guard let id = b.identifier?.rawValue else { continue }
            let what = id == "view.terminal" ? "Hide Terminal" : id == "view.terminalFull" ? (isFull ? "Restore Terminal" : "Maximize Terminal")
                : id == "term.more" ? "Terminal: Open in Editor, Marks, Copy Output, Zoom" : "Split Terminal Right"
            b.toolTip = what + (keyFor?(id).map { "  " + $0 } ?? "")
            b.setAccessibilityLabel(what)
        }
        strip.show(groups.map { g in
            let leads = g.panes.map(Self.lead)   // a name of the user's hides no server: each pane's state and chips stay
            return .init(id: g.id, parts: g.name == nil ? zip(leads, g.panes).map { ($0, $1.label) } : leads.dropLast().map { ($0, "") } + [(leads.last!, g.title)],
                         tint: g.panes.count == 1 ? Self.tint(g.pane) : nil, tip: g.panes.map(Self.tip).joined(separator: "\n"))
        }, current: group?.id)
        for (i, g) in groups.enumerated() {
            g.split.isHidden = i != index || g.zoomed != nil
            g.zoomed?.box.isHidden = i != index
            for (j, t) in g.panes.enumerated() { header(t, index: j, focused: j == g.focused, shown: g.panes.count > 1 && g.zoomed == nil) }
        }
        if isShown, let g = group, g.needsEqualSizes { equalize(g) }
        if isShown { group?.panes.forEach(wake) }   // at the size it has
        onChange?()
    }

    /// Its tab is the current one and it isn't under another pane's zoom: what happens in it shows as it happens.
    func shows(_ t: Tab) -> Bool { group.map { g in g.panes.contains { $0 === t } && (g.zoomed == nil || g.zoomed === t) } ?? false }

    /// Output or a bell in a pane that isn't shown: its tab says so (`news`) until it shows.
    private func tell(_ t: Tab, _ n: Tab.News) {
        guard tabs.contains(where: { $0 === t }), !shows(t), t.news != .bell, t.news != n else { return }
        t.news = n
        render()
    }
    /// A bell in a shown pane: the system's sound. Tests: their own.
    var beep: @MainActor () -> Void = { NSSound.beep() }

    /// What happened while it wasn't shown (output: an ellipsis, not the state's dot; a bell), an SSH pane's state (on while ssh runs, off once it
    /// ended) and its server's chips — root for a root login.
    private static func lead(_ t: Tab) -> NSAttributedString? {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let news: NSAttributedString? = switch t.news {
        case .output: Symbol.news.text(Palette.accent, font: font, label: "new output")
        case .bell: Symbol.bell.text(Palette.warn, font: font, label: "rang")
        case nil: nil
        }
        let state: NSAttributedString? = t.host == nil ? nil : t.isRunning ? StateMark.on.text("connected", font: font)
            : t.retrying ? StateMark.attention.text("reconnecting", font: font) : StateMark.off.text("disconnected", font: font)
        let marks = [news, t.awaited.map { _ in Symbol.awaited.text(Palette.accent, font: font, label: "notifies when done") }, state, Chip.text(chips(t))].compactMap { $0 }
        guard let first = marks.first else { return nil }
        return marks.dropFirst().reduce(into: NSMutableAttributedString(attributedString: first)) { $0.append(NSAttributedString(string: " ")); $0.append($1) }
    }
    static func chips(_ t: Tab) -> [Chip] { t.target.map { Chip.of($0, root: $0.host.hasPrefix("root@")) } ?? [] }
    private static func tip(_ t: Tab) -> String {
        (t.host.map { h in t.isRunning ? "ssh \(h)" : "ssh \(h) — \(t.retrying ? "reconnecting" : "disconnected")" } ?? "Shell") + (t.title.isEmpty ? "" : " — " + t.title.listed) + (t.news == .bell ? " — rang" : t.news == .output ? " — new output" : "")
    }
    /// A production server's pane underlined in purple, a root login's in orange — as a panel's line.
    private static func tint(_ t: Tab) -> NSColor? { Chip.tint(chips(t)) }

    /// A pane's header while its tab has several: which server, which folder, whether keys go there (bold, the line).
    private func header(_ t: Tab, index j: Int, focused: Bool, shown: Bool) {
        t.header.subviews.forEach { $0.removeFromSuperview() }
        t.header.isHidden = !shown
        guard shown else { return }
        var title = t.label
        if t.host != nil, let dir = t.cwd, !title.contains(EmbeddedTerminal.folderName(dir)) { title += " · " + EmbeddedTerminal.folderName(dir) }
        let b = PanelViewController.tabButton(title, lead: Self.lead(t), tint: Self.tint(t), tip: Self.tip(t), index: j, current: focused,
                                              target: self, action: #selector(paneClicked(_:)), close: #selector(paneCloseClicked(_:)), closeTip: "Close Pane  ⌘W")
        b.menu = NSMenu()
        for (title, action) in [("Move Pane to New Tab", #selector(unsplitClicked(_:))), ("Close Pane", #selector(paneCloseClicked(_:)))] {
            let item = b.menu!.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = j
        }
        b.translatesAutoresizingMaskIntoConstraints = false
        t.header.addSubview(b)
        NSLayoutConstraint.activate([
            b.leadingAnchor.constraint(equalTo: t.header.leadingAnchor, constant: 4), b.trailingAnchor.constraint(equalTo: t.header.trailingAnchor, constant: -4),
            b.topAnchor.constraint(equalTo: t.header.topAnchor, constant: 2), b.bottomAnchor.constraint(equalTo: t.header.bottomAnchor, constant: -2),
        ])
    }

    /// After the current tab changed.
    private func focus() {
        render()
        if isShown, let v = current?.view { v.window?.makeFirstResponder(v) }
    }

    // MARK: The row of tabs (`TabStrip`)

    var tabIDs: [UUID] { groups.map(\.id) }
    var tabShown: UUID? { group?.id }
    private func group(_ id: UUID) -> Group? { groups.first { $0.id == id } }

    func tabChosen(_ id: UUID) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        index = i
        focus()
    }

    func closeTabs(_ ids: [UUID]) { close(panes: groups.filter { ids.contains($0.id) }.flatMap(\.panes)) }

    func moveTab(_ id: UUID, to i: Int) {
        guard let from = groups.firstIndex(where: { $0.id == id }), groups.indices.contains(i), let shown = group else { return }
        groups.insert(groups.remove(at: from), at: i)
        index = groups.firstIndex { $0 === shown }!
        render()
    }

    func tabDoubleClicked(_ id: UUID) { rename(id) }

    /// Rename… (a double-click on a tab, its menu, ⇧⌘P for the shown one): a field over it. ↩ keeps the name, an empty
    /// one gives the tab its own back; ⎋ or a click elsewhere changes nothing.
    func rename(_ id: UUID? = nil) {
        guard isShown, let g = id.map({ group($0) }) ?? group else { return NSSound.beep() }
        strip.isHidden = false   // one shell shows no tabs
        rowSpace.isHidden = true
        let now = g.name ?? g.title
        strip.rename(g.id, from: now) { [weak self, weak g] name in
            guard let self, let g else { return }
            if let name, name != now {   // ↩ at once: its own name goes on following the folder
                let line = name.filter { !$0.unicodeScalars.contains { $0.properties.generalCategory == .control } }.trimmingCharacters(in: .whitespacesAndNewlines)
                g.name = line.isEmpty ? nil : String(line.prefix(80))
            }
            focus()
        }
    }

    func tabMenu(_ id: UUID) -> [NSMenuItem] {
        guard let g = group(id) else { return [] }
        let pane = g.pane, notify = MenuAction.item("Notify When Done", on: pane.awaited != nil || pane.isRunning && !pane.takesText) { [weak self] in self?.onNotify?(pane) }
        notify.state = pane.awaited != nil ? .on : .off
        return [MenuAction.item("Rename…") { [weak self] in self?.rename(id) },
                MenuAction.item("Duplicate Tab") { [weak self] in self?.duplicate(id) },
                MenuAction.item("Join with Current Tab", on: joinable.contains { $0 === g }) { [weak self] in
                    if let self, let g = group(id) { join(g) }
                },
                .separator(),
                MenuAction.item("Reconnect", on: g.panes.contains { $0.host != nil && $0.exitStatus != nil }) { [weak self] in
                    self?.group(id)?.panes.filter { $0.host != nil && $0.exitStatus != nil }.forEach { self?.reconnect($0.id) }
                },
                MenuAction.item("Reconnect All SSH Sessions", on: !disconnected.isEmpty) { [weak self] in self?.reconnectAll() },
                notify,
                .separator(),
                MenuAction.item("Reopen Closed Tab", on: !closed.isEmpty) { [weak self] in self?.reopenClosed() }]
    }

    /// Duplicate Tab: its panes again in a tab after it — a new session each, where that one's shell is (as `split`).
    func duplicate(_ id: UUID) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        var s = SavedTab(groups[i], groups[i].panes)
        s.name = nil
        open(s, at: i + 1)
    }

    // A header's: the current tab's panes (only its headers show).
    @objc private func paneClicked(_ sender: NSButton) {
        guard let g = group, g.panes.indices.contains(sender.tag) else { return }
        g.focused = sender.tag
        focus()
    }

    @objc private func paneCloseClicked(_ sender: Any) {   // the ×, or the header's menu
        let tag = (sender as? NSMenuItem)?.tag ?? (sender as? NSControl)?.tag ?? -1
        if let g = group, g.panes.indices.contains(tag) { close(g.panes[tag].id) }
    }

    @objc private func unsplitClicked(_ sender: NSMenuItem) {
        guard let g = group, g.panes.indices.contains(sender.tag) else { return }
        g.focused = sender.tag
        unsplit()
    }

    @objc private func reconnectClicked(_ sender: NSButton) {
        tabs.first { $0.reconnect === sender }.map { reconnect($0.id) }
    }

    nonisolated static func atPrompt(_ p: LocalProcess?) -> Bool {
        guard let p, p.running, p.childfd >= 0 else { return false }
        return tcgetpgrp(p.childfd) == p.shellPid
    }

    /// An SSH tab stays after `ssh` ends: it says why and offers Reconnect.
    private func ended(_ tab: Tab, status: Int32) {
        tab.exitStatus = status
        tab.cwd = tab.cwd ?? tab.asked   // a login that failed: the next one goes there still
        tab.followers = []   // its server didn't let it in: they stay as they are
        guard tab.host != nil else { return }
        if tab.view.terminalInputStateSnapshot()?.isAlternateBuffer == true { tab.view.say("\u{1b}[?1049l") }   // vim went with it: what follows is under the shell's lines
        tab.view.say("\u{1b}[?1000l\u{1b}[?1002l\u{1b}[?1003l\u{1b}[?1006l\u{1b}[?1004l\u{1b}[=0;1u\u{1b}[?1l\u{1b}[?25h\u{1b}[0m")   // nor does it read the mouse, the focus, kitty's keys
        offer(tab, why: status == -1 ? "Not connected" : status == Self.bySignal ? "ssh ended by a signal" : SSHCommand.describe(status: status))
    }

    /// Why the session isn't there and what its keys do, with Reconnect and — several are off — Reconnect All; while
    /// Kermo logs in again by itself (`retry`), that.
    func offer(_ tab: Tab, why: String) {
        guard let t = tab.target else { return }
        tab.view.say("\r\n\u{1b}[2m[\(SavedServer.name(for: t).listed): " + (tab.retrying ? "connection lost — reconnecting…] ↩ Now   ⎋ Stop" : "\(why.listed)] ↩ Reconnect   ⎋ Close") + "\u{1b}[0m\r\n")
        withdraw(tab)
        let one = NSButton(title: "Reconnect", target: self, action: #selector(reconnectClicked(_:)))
        let all = NSButton(title: "Reconnect All", target: self, action: #selector(reconnectAllClicked(_:)))
        let row = NSStackView(views: [one, all])
        row.translatesAutoresizingMaskIntoConstraints = false
        tab.view.addSubview(row)
        NSLayoutConstraint.activate([
            row.trailingAnchor.constraint(equalTo: tab.view.trailingAnchor, constant: -24),
            row.bottomAnchor.constraint(equalTo: tab.view.bottomAnchor, constant: -12),
        ])
        (tab.reconnect, tab.reconnectAll, all.isHidden) = (one, all, true)   // `render` shows it
    }

    private func withdraw(_ tab: Tab) {
        tab.reconnect?.superview?.removeFromSuperview()
        (tab.reconnect, tab.reconnectAll) = (nil, nil)
    }

    @objc private func reconnectAllClicked(_ sender: NSButton) { reconnectAll() }

    // MARK: - LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    /// OSC 7 (`cd` in a shell that reports it: fish, Terminal's zsh setup, a remote one set up for it). The bytes are the
    /// same whoever prints them, so a local tab's counts only while the shell has the terminal and only for the folder
    /// it's in (the kernel's word): not what an `ssh` run in it, a `printf`, a `cat` or a `tail -f` says. An SSH tab's
    /// can't be checked (the remote shell's state isn't ours to see): a folder the server can't list moves nothing.
    /// Told to the app only while the terminal is up: hidden, the panels are the user's.
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let t = tabs.first(where: { $0.view === source }), let dir = directory.flatMap(Self.osc7Path), dir != t.cwd,
              t.host != nil || t.isAtPrompt
                && t.shellCwd == Self.real(dir)
        else { return }
        t.cwd = dir
        render()   // a local tab is named after its folder; a pane's header shows it
        if t === current, isShown { onDirectory?(t) }
    }

    /// The folder as the kernel names it (a shell's `shellCwd`): /tmp is /private/tmp, a symlinked folder its target.
    nonisolated static func real(_ path: String) -> String {
        guard let p = realpath(path, nil) else { return path }
        defer { free(p) }
        return String(cString: p)
    }

    /// Where the active panel goes as the terminal hides: the shell's folder, unless it's the panel's own written
    /// another way — the panel would lose its cursor and its path as typed for nothing.
    nonisolated static func follow(_ cwd: String?, from path: String) -> String? {
        guard let cwd, cwd != real(path) else { return nil }
        return cwd
    }

    /// "file://host/some%20dir" → "/some dir"; nil for a path with a control character (decoded: %0A is one too) —
    /// it goes on into lines a shell reads.
    nonisolated static func osc7Path(_ url: String) -> String? {
        guard let u = URL(string: url), u.isFileURL, !u.path.isEmpty, ShellContext.isTypeable(u.path) else { return nil }
        return u.path
    }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard let t = tabs.first(where: { $0.view === source }), t.title != title else { return }
        t.titled(title)
        render()
    }

    /// An exit status SwiftTerm doesn't tell: the process was killed (its exit code is nil then).
    static let bySignal: Int32 = -2

    /// The process is reaped and its last output shown; SwiftTerm takes a new start from now on (Reconnect, as soon as
    /// `exitStatus` says so).
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard let tab = (tabs + closing).first(where: { $0.view === source }) else { return }
        finished(tab, status: exitCode.map { $0 << 8 } ?? Self.bySignal)   // the tab's raw wait status
    }

    /// fork or the pty's writer failed (SwiftTerm has said so in the tab): an SSH tab offers Reconnect; a shell's tab
    /// stays, saying why, and closes without asking.
    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        guard let tab = tabs.first(where: { $0.view === source }) else { return }
        guard tab.host != nil else { tab.exitStatus = -1; return }
        finished(tab, status: -1)
    }

    /// The tab's process ended. `exit` in a shell closes its tab (the next ⌃O starts a fresh shell); an SSH tab stays,
    /// disconnected.
    private func finished(_ tab: Tab, status: Int32) {
        guard tab.exitStatus == nil else { return }
        tab.exitStatus = status
        closing.removeAll { $0 === tab }
        guard tabs.contains(where: { $0 === tab }) else { return }
        lost(tab, dropped: tab.host != nil && status == 255 << 8 && !tab.byKermo)
        guard let t = tab.target else { return remove(tab) }
        tab.retrying = drop(tab, status: status).reconnects
        ended(tab, status: status)
        render()
        if tab.retrying { retry(t) }
    }
}

/// A tab's panes; a double-click on a divider makes them the same size.
final class PaneSplitView: NSSplitView {
    var onDoubleClick: (() -> Void)?
    override func mouseDown(with e: NSEvent) { e.clickCount == 2 ? onDoubleClick?() : super.mouseDown(with: e) }
}

/// A tab's view that takes files dropped on it (from Finder or a panel) and types their quoted paths into the shell,
/// as Terminal does. Only a local tab's: this Mac's paths mean nothing to a server's shell.
final class DropTerminalView: LocalProcessTerminalView {
    var acceptsLocalPaths = true
    /// Where several lines pasted by a right-click ask first (`pasteQuestion`): a production server, a root@ login — its
    /// chips and name; nil: nowhere. A shell there that runs each line as it comes, without bracketed paste, would run
    /// them all.
    var pasteRisk: () -> (chips: [Chip], place: String)? = { nil }
    /// The question (tests answer it): the text — the lines that run, as they run —, where, the window; true pastes.
    /// ↩ is Cancel.
    static var pasteQuestion: @MainActor (String, (chips: [Chip], place: String), NSWindow?) async -> Bool = { text, risk, window in
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).count
        var c = Confirm("Paste \(lines) lines into \(risk.place)?", action: "Paste")
        (c.chips, c.place, c.command, c.returnCancels) = (risk.chips, risk.place, text, true)
        c.note = "Its shell runs each line as it arrives."
        guard let window else { return AppDelegate.modal(c.alert()) == 0 }
        return await AppDelegate.sheet(c.alert(), on: window) == 0
    }
    private var upMonitor: Any?   // a selection being dragged: copied once the button is up
    var pasteboard = NSPasteboard.general   // tests: their own

    // PuTTY's mouse. A selection goes to the clipboard as it's made (`terminalCopyOnSelect`); a right-click pastes
    // (`terminalRightClickPaste`) — in a program that reads the mouse itself (mc, htop, vim's mouse=a), ⇧-right-click.
    static func on(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// The mouse's left button is down now (a drag under way). Tests: not the real mouse, which someone may be pressing.
    static var leftButtonDown = { NSEvent.pressedMouseButtons & 1 != 0 }

    // A find's match is a selection too (SwiftTerm's find bar, ⌘F, ⌘G): it never goes to the clipboard. Decided as the
    // selection changes (`selectionChanged`), not after a hop to the main queue: these flags are gone by then.
    private var finding = false, saying = false
    /// Kermo's own words in the tab (a session's end, "Logging in…", ⌘K's clear): a program's output to the selection —
    /// one they move up (the scrollback full) isn't copied again: it may be a find's match.
    func say(_ text: String) { quietly { feed(text: text) } }
    override func processFailedToStart(_ source: LocalProcess, error: LocalProcessError) {   // SwiftTerm says why in the tab
        quietly { super.processFailedToStart(source, error: error) }
    }
    private func quietly(_ body: () -> Void) {
        let was = saying
        saying = true
        defer { saying = was }   // one inside another (a failed start's `ended`)
        body()
    }
    override func performTextFinderAction(_ sender: Any?) {
        finding = true
        defer { finding = false }
        super.performTextFinderAction(sender)
    }
    override func performFindPanelAction(_ sender: Any?) {
        finding = true
        defer { finding = false }
        super.performFindPanelAction(sender)
    }

    /// SwiftTerm's find bar while it's up. Its type is SwiftTerm's own; it's the view's one `NSVisualEffectView`.
    var findBar: NSView? { subviews.first { $0 is NSVisualEffectView && !$0.isHidden } }
    /// The find bar's field has the keys: ↩, ⇧↩ and ⎋ are its, and each letter finds.
    var findBarHasKeys: Bool { findBar.map { (window?.firstResponder as? NSView)?.isDescendant(of: $0) == true } ?? false }
    private func inFindBar(_ e: NSEvent) -> Bool { findBar?.frame.contains(convert(e.locationInWindow, from: nil)) == true }

    /// The find bar drives the selection: typed into, or clicked (its arrows, its switches). ponytail: a VoiceOver press
    /// on its arrows while the text has the keys isn't a click: that match is copied.
    private var findBarDrives: Bool {
        guard findBar != nil else { return false }
        if findBarHasKeys { return true }
        guard let e = NSApp?.currentEvent, e.window === window, e.type == .leftMouseDown || e.type == .leftMouseUp else { return false }
        return inFindBar(e)
    }

    /// Called with the terminal's lock held: the copy (`getSelection` takes the lock) waits for the main queue. Off the
    /// main thread it's the program's output dropping or moving the selection: nothing to copy.
    nonisolated override func selectionChanged(source: Terminal) {
        super.selectionChanged(source: source)
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated {
            guard !finding, !saying, !findBarDrives else { return }
            let copy = Self.on("terminalCopyOnSelect")   // decided now
            guard Self.leftButtonDown() else {   // ⌘A, or made at once
                return DispatchQueue.main.async { MainActor.assumeIsolated { self.selected(copy: copy) } }
            }
            guard upMonitor == nil else { return }   // dragging: once, when it ends — not on every move
            upMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] e in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.dragEnded(copy: copy) } }   // after the view's own mouseUp
                return e
            }
        }
    }

    private func dragEnded(copy: Bool) {
        upMonitor.map(NSEvent.removeMonitor)
        upMonitor = nil
        selected(copy: copy)
    }

    /// The user's selection is made (or gone): into the clipboard, and the app told (the chat's Add to Chat button and
    /// Follow selection).
    private func selected(copy: Bool) {
        if copy { copySelection() }
        onSelect?()
    }

    // MARK: To the chat (task 23 PR 6)

    /// A selection the user made, or one gone: the app's (`addToChat` decides the button).
    var onSelect: (() -> Void)?
    /// ⌥-click on a command's line: that command with what it printed, as the click found it — while the AI is set up
    /// (`chatReady`); else the click is SwiftTerm's.
    var onCommandClick: ((String) -> Void)?
    var chatReady: () -> Bool = { false }
    private(set) weak var chatButton: NSButton?

    /// "✨ Add to Chat" by the selection — where the mouse let go, else the view's lower right — while it's there; nil:
    /// none. Gone with the selection, a key, a scroll, a new size.
    func showChatButton(_ title: String?, act: @escaping () -> Void) {
        chatButton?.removeFromSuperview()
        guard let title, selectionActive else { return }
        let b = aiButton(title) { [weak self] in
            self?.chatButton?.removeFromSuperview()
            act()
        }
        let p = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }.flatMap { bounds.contains($0) ? $0 : nil }
            ?? NSPoint(x: bounds.maxX, y: 0)
        b.setFrameOrigin(NSPoint(x: min(max(p.x + 8, 4), bounds.maxX - b.frame.width - 16), y: min(max(p.y - b.frame.height - 6, 4), bounds.maxY - b.frame.height - 4)))
        addSubview(b)
        chatButton = b
    }

    /// A small ✨ button over the text, sized to its title.
    private func aiButton(_ title: String, _ act: @escaping () -> Void) -> NSButton {
        let b = ClosureButton(title: title, action: act)
        (b.image, b.imagePosition, b.bezelStyle, b.controlSize) = (Symbol.ai.image(), .imageLeading, .inline, .small)
        b.sizeToFit()
        return b
    }
    /// The mark on `row` if `row` is its command's line (or a row it wraps onto), still holding.
    private func commandMark(onRow row: Int) -> Mark? {
        guard let m = marks.last(where: { $0.row <= row }), holds(m),
              let s = terminalContentSnapshot(region: .rows(m.row..<row + 1), buffer: .normal),
              s.rows.dropFirst().allSatisfy(\.isWrapped) else { return nil }
        return m
    }

    /// A command and what it printed: the one whose line is `row`; nil `row` — the one ⌘↑ / ⌘↓ went to (in view), else
    /// the last that printed anything (as `output()`). Its line, prompt and all, then the output.
    func commandWithOutput(row: Int? = nil) -> String? {
        guard let now = look(), !now.alt else { return nil }
        let m: Mark, out: String?
        if let row {
            guard let found = commandMark(onRow: row) else { return nil }
            (m, out) = (found, output(of: found, cursor: now.cursor))
        } else {
            guard let (found, o) = outputMark(now) else { return nil }
            (m, out) = (found, o)
        }
        let end = min(mark(from: m.row, 1)?.row ?? now.cursor + 1, m.row + 50)   // its line only: a long command wraps
        guard let s = terminalContentSnapshot(region: .rows(m.row..<max(m.row + 1, end)), buffer: .normal) else { return nil }
        let line = Self.text(s.rows.prefix { $0.absoluteRow == m.row || $0.isWrapped }).text
        return out.map { line + "\n" + $0 } ?? line
    }

    /// The selection into the clipboard; nothing selected (a click cleared it): the clipboard stays.
    func copySelection() {
        guard let text = getSelection(), !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: ✨ Explain (task 23 PR 6b)

    /// A command its shell said failed (OSC 133 D): its code, it with its output as taken then, and how to show ✨ for
    /// it — the app does once it knows where it ran.
    var onFailed: ((Int32, String, @escaping ShowExplain) -> Void)?
    typealias ShowExplain = (_ act: @escaping () -> Void) -> Void
    /// A local tab's remote shell (`ssh`) has its terminal now: marks made meanwhile are another machine's commands.
    var remoteNow: () -> Bool = { false }
    private(set) weak var explainButton: NSButton?
    /// Its shell's OSC 133 heard — a copy, off the main thread (SwiftTerm's own 133, ⌘↑'s prompts, stays as it is);
    /// nil: not listened to.
    private var exits: TerminalOscObservation?
    var watchesExits: Bool { exits != nil }
    /// The mark whose command's end was heard: one end a mark (a shell says D at every prompt — an empty ↩, ⌃C).
    private var ended: Mark?
    /// The last end told as a failure, till the next command: ✨ still belongs.
    private var failedEnd: Int?

    func watchExits(_ on: Bool) {
        guard on != watchesExits else { return }
        if !on {
            failedEnd = nil
            explainButton?.removeFromSuperview()
        }
        exits = on ? observeOscEvents { [weak self] e in
            guard e.code == 133, let code = Self.exitCode(e.payload) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.commandEnded(code) } }
        } : nil
    }

    /// 133's `D;<code>[;…]`: a command's end and its exit code; nil — another of 133's, or a D without a code.
    nonisolated static func exitCode(_ payload: [UInt8]) -> Int32? {
        let parts = payload.split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false)
        guard parts.count > 1, parts[0].elementsEqual("D".utf8) else { return nil }
        return Int32(String(decoding: parts[1], as: UTF8.self))
    }

    /// Its shell said the command on the last mark ended with `code`: told if that's a failure — not ⌃C's 130 —, the
    /// line had a command (not the prompt as it stands again: an empty ↩), it printed something, and it's this shell's
    /// (a remote shell's mark ended by the local shell's end of `ssh`: that session's last command, not one that failed
    /// here). Its text is taken now: a new width drops the marks. ponytail: the next prompt may be drawn by now — a
    /// prompt's upper line (two-line prompts) counts as output, as in Copy Output; the end's own row would need SwiftTerm's.
    private func commandEnded(_ code: Int32) {
        guard watchesExits, let now = look(), !now.alt, let m = mark(from: now.cursor + 1, -1), m.row != ended?.row else { return }
        ended = m
        let col = terminalContentSnapshot(region: .rows(0..<0), buffer: .normal)?.cursorColumn ?? 0
        let left = { (row: Int, n: Int) in String((self.rowText(row) ?? "").prefix(n)).trimmingCharacters(in: .whitespaces) }   // a right prompt aside
        guard code != 0, code != 130, left(m.row, col + 1) != left(now.cursor, col), !(m.remote && !remoteNow()),
              output(of: m, cursor: now.cursor) != nil, let text = commandWithOutput(row: m.row) else { return }
        let row = m.row
        failedEnd = row
        onFailed?(code, text + "\n[exit \(code)]") { [weak self] act in self?.showExplain(code, row: row, act: act) }
    }

    /// "✨ Explain · exit N" at the tab's lower right for the end of the command on `row`, while it's the last told and
    /// watched — till the next command (a ↩ that runs).
    private func showExplain(_ code: Int32, row: Int, act: @escaping () -> Void) {
        guard watchesExits, failedEnd == row else { return }   // the next command, or a later failure, came meanwhile
        explainButton?.removeFromSuperview()
        let b = aiButton("Explain · exit \(code)") { [weak self] in
            self?.explainButton?.removeFromSuperview()
            act()
        }
        b.setFrameOrigin(NSPoint(x: bounds.maxX - b.frame.width - 16, y: 4))   // clear of the scroller
        b.autoresizingMask = [.minXMargin, .maxYMargin]
        addSubview(b)
        explainButton = b
    }

    // MARK: Marks (task 21)

    /// A ↩ typed outside a full-screen program marks the line it was typed on (Terminal.app's rule; nothing goes to the
    /// shell, nothing is set up there): ⌘↑ / ⌘↓ go from mark to mark, Copy Output takes what a command printed. A row is
    /// SwiftTerm's absolute one, which holds as the scrollback is cut. What renumbers rows drops the marks — ⌘K, `clear`,
    /// RIS (fewer rows held), ⌃L (those under the cursor), a width change, a lower drawer cutting a full scrollback —:
    /// a mark is only a place to go, never someone else's line.
    struct Mark: Equatable {
        let row: Int
        /// Made while a local tab's remote shell had the terminal (looked at only while ✨ is watched).
        var remote = false
        /// The row as it stood at the look after the mark (the shell may redraw it on ↩: a transient prompt): checked as
        /// the mark is used — a `clear` and more output than there was between two looks leave the numbers as they were.
        var text: String?
    }
    private(set) var marks: [Mark] = []
    /// When something was last typed, pasted or dropped (uptime) — told by each way in: SwiftTerm hands it to the process
    /// past the view —, and the last ↩ at a prompt.
    private(set) var lastInput = -TimeInterval.infinity
    private(set) var lastReturn: Date?
    func noteInput() { lastInput = ProcessInfo.processInfo.systemUptime }
    override func insertText(_ string: Any, replacementRange: NSRange) {   // an input method, dictation, the emoji picker
        noteInput()
        super.insertText(string, replacementRange: replacementRange)
    }
    override func paste(_ sender: Any) {
        noteInput()
        super.paste(sender)
    }
    /// The last look's rows held (the scrollback and the screen) and columns: fewer rows, other columns — renumbered.
    private var seen: (held: Int, cols: Int)?
    /// Its shell has turned bracketed paste on (zsh, bash 5.1+, fish do it at the prompt only, off while a command
    /// runs): from then on a ↩ without it isn't a command's — one pressed into `make`'s output, `read`, a password.
    private(set) var promptSaysSo = false
    /// The mark ⌘↑ / ⌘↓ went to, and the top row in view then. Scrolled since, or typed: from the view or the last again.
    private var at: (row: Int, top: Int)?

    /// ⌘K: the scrollback is gone (and with it the anchor's row).
    func dropMarks() { (marks, at, anchor, ended, failedEnd) = ([], nil, nil, nil, nil) }

    /// A new size may renumber the rows (a width's reflow, a lower drawer cutting a full scrollback): the marks are
    /// looked at as the rows stand just before it — out of a live resize SwiftTerm resizes in here.
    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size, !marks.isEmpty { _ = look() }
        if newSize != frame.size { chatButton?.removeFromSuperview() }   // SwiftTerm drops the selection on a new size
        super.setFrameSize(newSize)
    }

    /// A key without ⌘ on its way to the program (the app's key monitor has it before the view; SwiftTerm hands keys to
    /// the process itself, past its delegate): ⌘↑ goes from the last command again; a ↩ that runs — not one the find bar
    /// or an input method takes, nor ⌃↩ (the app's) — marks its line while the cursor is still on it.
    func typed(_ e: NSEvent) {
        noteInput()
        at = nil
        chatButton?.removeFromSuperview()
        if e.keyCode == 36 || e.keyCode == 76, !e.modifierFlags.contains(.control), !hasMarkedText(), !findBarHasKeys { markReturn() }
    }

    /// Kermo's own text into the program (a typed `cd`, ⌘E ↩'s line, Execute in Terminal's): marked as a ↩ typed would be.
    func type(_ bytes: [UInt8]) {
        noteInput()
        if Self.returns(bytes[...]) { markReturn() }
        send(bytes)
    }
    func type(_ text: String) { type(Array(text.utf8)) }

    /// A ↩ that runs: one outside a bracketed paste (a pasted line waits in the line editor for its ↩).
    nonisolated static func returns(_ data: ArraySlice<UInt8>) -> Bool {
        let end: [UInt8] = [0x1b, 0x5b, 0x32, 0x30, 0x31, 0x7e]   // ESC[201~: a paste goes in one piece
        return (data.ranges(of: end).last.map { data[$0.upperBound...] } ?? data).contains(0x0D)
    }

    /// The normal screen now (absolute rows: the first held, the cursor's, the live screen's top), its marks checked
    /// against it; nil before the view has a terminal. Not under the terminal's lock (it takes it).
    private func look() -> (top: Int, cursor: Int, live: Int, alt: Bool, bracketed: Bool)? {
        guard let s = terminalContentSnapshot(region: .rows(0..<0), buffer: .normal) else { return nil }
        let held = s.liveTopRow + s.dimensions.rows, top = s.capturedRange.lowerBound
        if let seen, held < seen.held || s.dimensions.cols != seen.cols { dropMarks() }
        seen = (held, s.dimensions.cols)
        marks.removeAll { $0.row < top || $0.row > s.cursorRow }
        for i in marks.indices where marks[i].text == nil { marks[i].text = rowText(marks[i].row) }
        if s.inputState.bracketedPasteMode { promptSaysSo = true }
        return (top, s.cursorRow, s.liveTopRow, s.inputState.isAlternateBuffer, s.inputState.bracketedPasteMode)
    }

    private func rowText(_ row: Int) -> String? { terminalContentSnapshot(region: .rows(row..<row + 1), buffer: .normal)?.rows.first?.text }

    /// The mark is still on its line; one that isn't goes.
    private func holds(_ m: Mark) -> Bool {
        guard let t = m.text, rowText(m.row) != t else { return true }
        marks.removeAll { $0 == m }
        return false
    }

    /// The nearest mark that holds before `row` (`d` −1) or after it (1).
    private func mark(from row: Int, _ d: Int) -> Mark? {
        while let m = d < 0 ? marks.last(where: { $0.row < row }) : marks.first(where: { $0.row > row }) {
            if holds(m) { return m }
        }
        return nil
    }

    /// ↩ on its way to the program: a mark on the first row of the cursor's line (a long command wraps), one per row —
    /// not in a full-screen program, nor where the shell says it isn't at its prompt (`promptSaysSo`).
    private func markReturn() {
        explainButton?.removeFromSuperview()   // the next command: the last one's ✨ goes
        failedEnd = nil
        guard let now = look(), !now.alt, now.bracketed || !promptSaysSo,
              let s = terminalContentSnapshot(region: .rows(max(now.top, now.cursor - 50)..<now.cursor + 1), buffer: .normal),
              var i = s.rows.indices.last else { return }
        lastReturn = Date()
        while i > 0, s.rows[i].isWrapped { i -= 1 }
        let row = s.rows[i].absoluteRow
        marks.removeAll { $0.row >= row }
        marks.append(Mark(row: row, remote: watchesExits && remoteNow()))
    }

    /// ⌘↑ (`d` −1) / ⌘↓ (1): the mark before or after the one gone to last — from the live screen ⌘↑ is the last
    /// command's; scrolled by hand, from the top row in view. That row goes to the top (as far as it scrolls) and a bar
    /// shows it a moment. A shell's OSC 133 prompts count where there's no mark (above the first: a width change dropped
    /// them). ⌘↓ after the last: the live screen. False: nowhere to go (a full-screen program has the tab).
    func goToMark(by d: Int) -> Bool {
        guard let now = look(), !now.alt else { return false }
        let view = now.top + terminalStateSnapshot().viewportRow
        let from = at.flatMap { $0.top == view ? $0.row : nil } ?? (view != now.live ? view : d < 0 ? now.cursor + 1 : nil)
        var row = from.flatMap { mark(from: $0, d)?.row }
        if from != nil, let p = (d < 0 ? previousSemanticPromptRow() : nextSemanticPromptRow()).map({ $0 + now.top }), p < marks.first?.row ?? .max,
           d < 0 ? row == nil : p < row ?? .max { row = p }
        guard let row else {
            guard d > 0, at != nil || view != now.live else { return false }
            scrollTo(row: now.live - now.top)
            at = nil
            return true
        }
        scrollTo(row: row - now.top)
        let top = now.top + terminalStateSnapshot().viewportRow
        at = (row, top)
        showMark(row - top)
        return true
    }

    private(set) weak var markBar: NSView?
    /// A bar left of the `n`th row in view for a moment: where ⌘↑ / ⌘↓ went, scrolled there or not.
    private func showMark(_ n: Int) {
        markBar?.removeFromSuperview()
        let h = caretFrame.height > 0 ? caretFrame.height : bounds.height / CGFloat(max(terminalStateSnapshot().dimensions.rows, 1))
        let bar = NSView(frame: NSRect(x: 0, y: bounds.height - CGFloat(n + 1) * h, width: 3, height: h))   // as SwiftTerm puts its caret: rows from the top, y up
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        bar.layer?.cornerRadius = 1.5
        addSubview(bar)
        markBar = bar
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; bar.animator().alphaValue = 0 },
                                                 completionHandler: { MainActor.assumeIsolated { bar.removeFromSuperview() } })
        }
    }

    /// What a command printed: the one ⌘↑ / ⌘↓ went to (while it's still in view), else the last that printed anything
    /// — its rows after the command's own up to the next mark, or to the cursor's (the prompt). Nil: nothing printed, or
    /// a full-screen program has the tab.
    func output() -> String? {
        guard let now = look(), !now.alt else { return nil }
        return outputMark(now)?.output
    }

    private func outputMark(_ now: (top: Int, cursor: Int, live: Int, alt: Bool, bracketed: Bool)) -> (mark: Mark, output: String)? {
        let view = now.top + terminalStateSnapshot().viewportRow
        if let at, at.top == view {
            guard let m = marks.first(where: { $0.row == at.row }), holds(m), let o = output(of: m, cursor: now.cursor) else { return nil }
            return (m, o)
        }
        var row = now.cursor + 1
        while let m = mark(from: row, -1) {
            if let o = output(of: m, cursor: now.cursor) { return (m, o) }
            row = m.row
        }
        return nil
    }

    private func output(of m: Mark, cursor: Int) -> String? {
        let end = mark(from: m.row, 1)?.row ?? cursor
        guard end > m.row, let s = terminalContentSnapshot(region: .rows(m.row..<end), buffer: .normal) else { return nil }
        let text = Self.text(s.rows.dropFirst().drop(while: \.isWrapped)).text   // not the command's own line
        return text.isEmpty ? nil : text
    }

    /// Open in Editor's text: the selection; else every row held — the scrollback and the screen, a full-screen
    /// program's screen only —, and the line of the row at the top of the view.
    func contents() -> (text: String, line: Int)? {
        if let s = getSelection(), !s.isEmpty { return (s, 0) }
        guard let s = terminalContentSnapshot(region: .all) else { return nil }
        return Self.text(s.rows, row: s.capturedRange.lowerBound + terminalStateSnapshot().viewportRow)
    }

    /// Rows as text: a wrapped row goes on with its line; a line without spaces at its end, no blank lines at the end.
    /// `line`: the line `row` is on.
    nonisolated static func text(_ rows: some Collection<TerminalContentRowSnapshot>, row: Int? = nil) -> (text: String, line: Int) {
        var lines: [String] = [], line = 0
        for r in rows {
            if r.isWrapped, !lines.isEmpty { lines[lines.count - 1] += r.text } else { lines.append(r.text) }
            if r.absoluteRow == row { line = lines.count - 1 }
        }
        lines = lines.map { String($0[..<($0.lastIndex { $0 != " " }.map($0.index(after:)) ?? $0.startIndex)]) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return (lines.joined(separator: "\n"), min(line, max(lines.count - 1, 0)))
    }

    /// A plain right-click is the program's when it reads the mouse itself (SwiftTerm reports it); ⇧ pastes there anyway.
    nonisolated static func rightClickPastes(shift: Bool, programReadsMouse: Bool) -> Bool { shift || !programReadsMouse }

    /// Several lines into a shell that runs each as it comes (no bracketed paste), where that's risky: ask.
    nonisolated static func pasteAsks(_ text: String, bracketed: Bool, risky: Bool) -> Bool { risky && !bracketed && text.contains { $0 == "\n" || $0 == "\r" } }

    override func rightMouseDown(with event: NSEvent) {
        guard Self.on("terminalRightClickPaste"),
              Self.rightClickPastes(shift: event.modifierFlags.contains(.shift), programReadsMouse: allowMouseReporting && currentMouseMode != .off)
        else { return super.rightMouseDown(with: event) }
        window?.makeFirstResponder(self)
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return NSSound.beep() }
        let risk = pasteRisk(), ask = Self.pasteAsks(text, bracketed: terminalInputStateSnapshot()?.bracketedPasteMode ?? false, risky: risk != nil)
        // The text read here, never the clipboard again (it may change while the question is up), as ⌘V pastes:
        // bracketed when the shell asked for it.
        noteInput()
        guard ask, let risk else { return pasteText(text) }
        Task {
            guard await Self.pasteQuestion(text, risk, window) else { return }
            noteInput()
            pasteText(text)
        }
    }

    // MARK: Anchor (task 21 PR 4)

    /// Where the last plain click was — an absolute row (as a mark's), the click's x, the row's text then: a ⇧-click
    /// with nothing selected selects from there, scrolled away meanwhile or not (Terminal.app's). Gone where the marks go
    /// (rows renumbered, ⌘K), and once its row reads otherwise: never someone else's line.
    private(set) var anchor: (row: Int, x: CGFloat, text: String?)?

    override func mouseDown(with event: NSEvent) {
        commandPress = event.modifierFlags.contains(.command)
        swallowUp = false   // a release that never came doesn't take this click's
        let keys = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let h = caretFrame.height   // a row's: SwiftTerm sizes the caret to a cell (wider on a wide character, never taller)
        guard event.clickCount == 1, keys.isEmpty || keys == .shift || keys == .option && chatReady(), h > 0,
              !(allowMouseReporting && currentMouseMode != .off), let now = look(), !now.alt
        else { return terminals { super.mouseDown(with: event) } }
        let top = now.top + terminalStateSnapshot().viewportRow   // the row at the view's top
        let p = convert(event.locationInWindow, from: nil), row = top + max(Int((bounds.height - p.y) / h), 0)
        if keys == .option {   // on a command's line: it and its output to the chat; elsewhere SwiftTerm's (a block selection)
            guard let text = commandWithOutput(row: row) else { return super.mouseDown(with: event) }
            swallowUp = true   // the press never reached SwiftTerm: nor does its release
            return onCommandClick?(text) ?? ()
        }
        guard keys == .shift else {
            anchor = (row, p.x, rowText(row))
            return super.mouseDown(with: event)
        }
        guard !selectionActive, let a = anchor, a.row >= now.top, rowText(a.row) == a.text else { return super.mouseDown(with: event) }
        // A press at the anchor — off the view if it's scrolled away: SwiftTerm takes that point for the row above or
        // below — and a release here: one selection, copied once, as it ends.
        let n = CGFloat(a.row - top)
        let at = NSPoint(x: a.x, y: bounds.height - (n + (n < 0 ? -0.5 : 0.5)) * h)   // its Int() rounds towards 0
        func mouse(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: convert(p, to: nil), modifierFlags: [], timestamp: event.timestamp, windowNumber: event.windowNumber,
                               context: nil, eventNumber: event.eventNumber, clickCount: 1, pressure: 0)!
        }
        quietly {
            super.mouseDown(with: mouse(.leftMouseDown, at))
            super.mouseUp(with: mouse(.leftMouseUp, p))
        }
        selected(copy: Self.on("terminalCopyOnSelect"))
    }

    /// A link ⌘-clicked in the text (never an OSC 8 one) and the click's keys: the tab's to open; nil: none opens.
    var onLink: ((TerminalLinkRequest, NSEvent.ModifierFlags) -> Void)?
    /// The last click's keys as it ended (SwiftTerm's request doesn't carry them).
    private(set) var clickFlags: NSEvent.ModifierFlags = []
    private var swallowUp = false
    override func mouseUp(with event: NSEvent) {
        if swallowUp { return swallowUp = false }
        clickFlags = event.modifierFlags
        defer { commandPress = false }
        guard !commandPress, event.modifierFlags.contains(.command) else { return terminals { super.mouseUp(with: event) } }
        // ⌘ came after the press: the click is as it began — a program's gets its release, no link opens.
        super.mouseUp(with: NSEvent.mouseEvent(with: event.type, location: event.locationInWindow, modifierFlags: event.modifierFlags.subtracting(.command),
                                               timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                               eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) ?? event)
    }
    override func mouseDragged(with event: NSEvent) { if !swallowUp { terminals { super.mouseDragged(with: event) } } }

    /// The press held ⌘: the click is the terminal's (a link), never a program's that reads the mouse — SwiftTerm would
    /// give it the press and keep the release for the link. Decided at the press, for the whole click.
    private var commandPress = false
    private func terminals(_ body: () -> Void) {
        guard commandPress, allowMouseReporting else { return body() }
        allowMouseReporting = false
        defer { allowMouseReporting = true }
        body()
    }

    // MARK: Activity (task 21 PR 5)

    /// Its program's first output while its tab isn't shown (`watch`), told once on the main queue; a bell (BEL). Kermo's
    /// own words (`say`) aren't its program's: they never reach the process's output handler.
    var onOutput: (() -> Void)?
    var onBell: (() -> Void)?
    /// Armed while the tab doesn't show: the parse thread's one check per batch, and one hop to the main queue per arming.
    /// After a size change its shell redraws its prompt (SIGWINCH) — a drawer dragged, ⌘+: not news. ponytail: half a
    /// second; a server's redraw later than that over a slow link still marks the tab.
    private let armed = OSAllocatedUnfairLock(initialState: (on: false, quietUntil: UInt64(0)))
    func watch(_ on: Bool) { armed.withLock { $0.on = on } }
    func resized() { armed.withLock { $0.quietUntil = DispatchTime.now().uptimeNanoseconds + 500_000_000 } }
    private func watchOutput() {
        nonisolated(unsafe) weak var me = self   // read on the main queue only
        setProcessOutputHandler { [armed] in
            guard armed.withLock({ s in
                guard s.on, DispatchTime.now().uptimeNanoseconds >= s.quietUntil else { return false }
                s.on = false
                return true
            }) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { me?.onOutput?() } }
        }
    }

    private lazy var gate = TerminalGate(self)   // `terminalDelegate` is weak: the view keeps it

    override init(frame: CGRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        terminalDelegate = gate
        watchOutput()
        // A path or an address in the text is a link while ⌘ is down (underlined under the mouse); without ⌘ nothing is
        // looked up as the mouse moves. An OSC 8 link's hidden target: the gate refuses it. A click on an OSC 133 prompt
        // doesn't move the cursor.
        linkReporting = .none
        linkHighlightMode = .hoverWithModifier
        semanticPromptClickBehavior = .disabled
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { acceptsLocalPaths ? .copy : [] }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drop(sender.draggingPasteboard) }

    /// Types the pasteboard's files; false (and a beep) on an SSH tab, without files, or for a path the line editor
    /// would act on (`isTypeable`).
    @discardableResult
    func drop(_ pb: NSPasteboard) -> Bool {
        guard acceptsLocalPaths, let line = Self.typed(from: pb) else { NSSound.beep(); return false }
        noteInput()
        send(txt: line)
        return true
    }

    /// "'/tmp/a b' /tmp/c " for the pasteboard's file URLs.
    static func typed(from pb: NSPasteboard) -> String? {
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return nil }
        let line = urls.map { ShellContext.quote($0.path) }.joined(separator: " ") + " "
        return ShellContext.isTypeable(line) ? line : nil
    }
}

/// The view's `terminalDelegate`, in front of SwiftTerm's own (the view itself, `LocalProcessTerminalView`). Text from
/// a program — a server's too — isn't trusted: it never reads the clipboard (OSC 52 `?`, kitty's OSC 5522), writes it
/// only from the tab in front, and a link's hidden target (OSC 8: "https://docs…" over a `file:` app) never opens. The
/// rest goes on to the view, each call by name: a call left out would get the protocol's default, not the view's.
@MainActor
final class TerminalGate: TerminalViewDelegate {
    private unowned let view: DropTerminalView
    init(_ view: DropTerminalView) { self.view = view }
    /// A link refused (tests: count them).
    static var refused: @MainActor () -> Void = { NSSound.beep() }

    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        guard !request.isExplicit, let open = view.onLink else { return Self.refused() }
        open(request, view.clickFlags)
    }
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) { Self.refused() }

    func clipboardRead(source: TerminalView) -> Data? { nil }
    /// OSC 52 (Claude Code's, tmux's, vim's copy): the program's text into the clipboard, a server's too — from the tab
    /// in front only (not a hidden one, nor one closed and winding down).
    func clipboardCopy(source: TerminalView, content: Data) {
        guard view.window != nil, !view.isHiddenOrHasHiddenAncestor, let text = String(data: content, encoding: .utf8), !text.isEmpty else { return }
        view.pasteboard.clearContents()
        view.pasteboard.setString(text, forType: .string)
    }
    // kitty's clipboard: none (and so DEC mode 5522 isn't offered). nil and .unsupported would mean SwiftTerm's own.
    func kittyClipboardCapabilities(source: TerminalView) -> KittyClipboardCapabilities { [] }
    func kittyClipboardAvailableMimeTypes(source: TerminalView, location: KittyClipboardLocation) -> [String]? { [] }
    func kittyClipboardRead(source: TerminalView, location: KittyClipboardLocation, mimeType: String) -> KittyClipboardReadResult? { .denied }
    func kittyClipboardWrite(source: TerminalView, location: KittyClipboardLocation, content: KittyClipboardWriteContent) -> KittyClipboardWriteResult { .denied }
    func kittyClipboardRequestPermission(source: TerminalView, request: KittyClipboardPermissionRequest) -> KittyClipboardPermissionResult { .deny }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        view.resized()
        view.sizeChanged(source: source, newCols: newCols, newRows: newRows)
    }
    func setTerminalTitle(source: TerminalView, title: String) { view.setTerminalTitle(source: source, title: title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) { view.hostCurrentDirectoryUpdate(source: source, directory: directory) }
    func send(source: TerminalView, data: ArraySlice<UInt8>) { view.send(source: source, data: data) }
    func scrolled(source: TerminalView, position: Double) {
        view.chatButton?.removeFromSuperview()   // it stood by the selection
        view.scrolled(source: source, position: position)
    }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) { view.rangeChanged(source: source, startY: startY, endY: endY) }
    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) { view.programStatusChanged(source: source, records: records) }
    func bell(source: TerminalView) {
        if let b = view.onBell { b() } else { view.bell(source: source) }
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) { view.iTermContent(source: source, content: content) }
}

/// The panels over the terminal's drawer, a line between them to drag (Р6): either can be alone — the panels while the
/// terminal is hidden, the terminal over all the room (⌃⇧O). Laid out by hand: a split view kept drawing a hidden
/// pane's divider, and its autosave kept the collapsed size.
@MainActor
final class DrawerSplit: NSView {
    let top: NSView, bottom: NSView
    private let handle = DrawerHandle()
    /// The drawer's height, as last dragged; nil: 40 % of the room.
    var height: CGFloat? { didSet { needsLayout = true } }
    var showsBottom = false { didSet { if showsBottom != oldValue { needsLayout = true } } }
    var bottomOnly = false { didSet { if bottomOnly != oldValue { needsLayout = true } } }
    /// A drag ended at this height.
    var onDragged: ((CGFloat) -> Void)?
    static let minBottom: CGFloat = 80, minTop: CGFloat = 120

    init(top: NSView, bottom: NSView, frame: NSRect) {
        self.top = top
        self.bottom = bottom
        super.init(frame: frame)
        for v in [top, bottom, handle] { addSubview(v) }   // the handle over both: it reaches 2 pt into each
        handle.onDrag = { [unowned self] y, done in
            height = y   // AppKit's y goes up from the bottom: the drawer's height
            layoutSubtreeIfNeeded()
            if done, let h = height { onDragged?(shownHeight(h)) }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The drawer's height as laid out: between its least and the panels' least.
    func shownHeight(_ h: CGFloat? = nil) -> CGFloat {
        min(max(h ?? height ?? bounds.height * 0.4, Self.minBottom), max(bounds.height - Self.minTop - 1, Self.minBottom))
    }

    override func layout() {
        super.layout()
        let b = bounds
        top.isHidden = showsBottom && bottomOnly
        bottom.isHidden = !showsBottom
        handle.isHidden = !showsBottom || bottomOnly
        if !showsBottom { top.frame = b }
        else if bottomOnly { bottom.frame = b }
        else {
            let h = shownHeight()
            bottom.frame = NSRect(x: 0, y: 0, width: b.width, height: h)
            handle.frame = NSRect(x: 0, y: h - 2, width: b.width, height: 5)   // easy to grab; draws 1 pt
            top.frame = NSRect(x: 0, y: h + 1, width: b.width, height: b.height - h - 1)
        }
    }
}

/// The line over the drawer: a 1 pt separator in a 5 pt strip that takes the drag, with the up-down cursor.
@MainActor
final class DrawerHandle: NSView {
    var onDrag: ((_ y: CGFloat, _ done: Bool) -> Void)?
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 2, width: bounds.width, height: 1).fill()
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) { drag(event, done: false) }
    override func mouseUp(with event: NSEvent) { drag(event, done: true) }
    private func drag(_ e: NSEvent, done: Bool) {
        guard let s = superview else { return }
        onDrag?(s.convert(e.locationInWindow, from: nil).y, done)
    }
}

