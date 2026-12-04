import AppKit
@testable import DFMCore
import Testing
@testable import DFileManager

private typealias RunPlace = AppDelegate.RunPlace

// Task 24 PR 1: Run On ▸ — a file run in the terminal on the machine it is on.

private func tempDir() throws -> String {
    let dir = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/dfm-run-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
}
private func put(_ data: Data, _ path: String, mode: mode_t) throws {
    try data.write(to: URL(fileURLWithPath: path))
    chmod(path, mode)
}
private let script = Data("#!/bin/sh\necho ran\n".utf8)

extension ServerLockTests {
    /// Run On ▸ on a file that runs, after Open in Terminal: its machine ("here"), with ⌥ Run With Arguments On ▸;
    /// This Mac off for a Linux program; nothing for a folder, a plain file, a FAT disk's x bit on a photo, an
    /// archive's; off with several marked.
    @Test func runOnIsInTheMenuOfAFileThatRuns() async throws {
        _ = NSApplication.shared
        let d = try tempDir()
        let app = AppDelegate(), hook = PanelViewController.runItems
        PanelViewController.runItems = { app.runItems($1, in: $0) }
        defer { PanelViewController.runItems = hook; try? FileManager.default.removeItem(atPath: d) }
        try put(script, d + "/tool", mode: 0o755)
        try put(Data([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0]), d + "/netprobe", mode: 0o755)
        try put(Data([0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1]), d + "/macprog", mode: 0o755)
        try put(Data("echo\n".utf8), d + "/s.sh", mode: 0o644)
        try put(Data("x\n".utf8), d + "/notes.txt", mode: 0o644)
        try put(Data([0xff, 0xd8, 0xff, 0xe0]), d + "/photo.jpg", mode: 0o777)
        try FileManager.default.createDirectory(atPath: d + "/sub", withIntermediateDirectories: true)
        chmod(d + "/sub", 0o755)
        let panel = PanelViewController(tabs: [d], index: 0, showHidden: false)
        panel.loadViewIfNeeded()
        app.panels = [panel]
        defer { panel.shutdown() }
        await until("listed") { panel.listedItems.count == 7 }
        var web = SavedServer(address: "u24@dfm-web24.invalid")!
        (web.name, web.prod) = ("web-01", true)
        app.savedServers = [web]
        ServerLock.servers = { [web] }
        defer { ServerLock.servers = { [] } }
        func opened(_ it: NSMenuItem) -> [NSMenuItem] {
            guard let m = it.submenu else { return [] }
            m.delegate?.menuNeedsUpdate?(m)
            return m.items
        }
        func menu(_ name: String) -> NSMenu {
            panel.moveCursor(toName: name)
            let m = NSMenu()
            panel.fillMenu(m, row: panel.table.selectedRow)
            return m
        }

        for name in ["tool", "s.sh"] {
            let m = menu(name), titles = m.items.map(\.title)
            let run = try #require(m.items.first { $0.title == "Run On" }), alt = try #require(m.items.first { $0.title == "Run With Arguments On" })
            #expect(titles.firstIndex(of: "Run On") == titles.firstIndex(of: "Open in Terminal")! + 2 && m.items[titles.firstIndex(of: "Run On")! - 1].isSeparatorItem)
            #expect(!run.isAlternate && alt.isAlternate && alt.keyEquivalentModifierMask == .option && alt.keyEquivalent == run.keyEquivalent, "\(name): ⌥ swaps them")
            let report = try #require(m.items.first { $0.title == "Report On" })
            #expect(m.items.firstIndex(of: report) == m.items.firstIndex(of: alt)! + 1 && !report.isAlternate && opened(report).map(\.title) == opened(run).map(\.title))
            let rows = opened(run), alts = opened(alt)
            #expect(rows.count >= 3 && rows[0].title == "This Mac" && rows[0].action != nil && rows[0].badge?.stringValue == "here" && rows[1].isSeparatorItem)
            let web = try #require(rows.first { $0.title.hasSuffix("web-01") })
            #expect(web.action != nil && web.badge?.stringValue?.hasPrefix("copies ") == true && web.attributedTitle?.string == "PROD web-01", "another machine: a copy goes there")
            #expect(alts.first?.isSectionHeader == true && alts.dropFirst().map(\.title) == rows.map(\.title), "the same machines under its header")
            #expect(opened(alt).count == alts.count, "built again as it opens, not added to")
        }
        let linux = opened(try #require(menu("netprobe").items.first { $0.title == "Run On" }))
        #expect(linux[0].title == "This Mac" && linux[0].action == nil && linux[0].badge?.stringValue == "Linux program", "a Linux program: not here")
        #expect(linux.first { $0.title.hasSuffix("web-01") }?.action != nil, "but on a server")
        let mac = opened(try #require(menu("macprog").items.first { $0.title == "Run On" }))
        #expect(mac[0].action != nil && mac.dropFirst(2).allSatisfy { $0.action == nil && $0.badge?.stringValue == "Mac program" }, "a Mac program: on no server")
        for name in ["notes.txt", "photo.jpg", "sub"] {
            #expect(!menu(name).items.contains { $0.title.hasPrefix("Run ") || $0.title.hasPrefix("Report ") }, "\(name)")
        }
        panel.moveCursor(toName: "tool")
        #expect(panel.setMarks(["tool", "s.sh"]) == 2)
        let m = NSMenu()
        panel.fillMenu(m, row: panel.table.selectedRow)
        let off = m.items.filter { $0.title.hasPrefix("Run ") || $0.title == "Report On" }
        #expect(off.count == 3 && off.allSatisfy { $0.submenu == nil && $0.action == nil && $0.badge?.stringValue == "one file at a time" })
        panel.unmarkAll()
        // The palette's: on the cursor's file; nothing for what doesn't run.
        for (name, said) in [("notes.txt", "“notes.txt” isn't a program or a script"), ("sub", "Only a file runs")] {
            panel.moveCursor(toName: name)
            app.runFileOn()
            #expect(panel.statusText == said)
        }
        #expect(panel.setMarks(["tool", "s.sh"]) == 2)
        app.runFileOn()
        #expect(panel.statusText == "One file at a time — nothing run")
        panel.unmarkAll()
    }

    /// Run: in the file's folder — a same-named file elsewhere never runs instead (each run takes the shell to its
    /// folder); ⌥: the line waits, a `cd` in front, no ↩. A server's file: production asks (↩ = Cancel), then a new SSH
    /// tab runs it as the user — never root from a root panel — and its log has the file's path and hash. Its name, as
    /// nasty as it gets, is one quoted word.
    @Test func runOnRunsTheFileInItsFolder() async throws {
        _ = NSApplication.shared
        let dir = try tempDir()
        let a = AppDelegate()
        a.window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        a.panels = [PanelViewController(tabs: [dir], index: 0, showHidden: false)]
        a.panels.forEach { $0.loadViewIfNeeded() }
        a.commands = a.makeCommands()
        let panels = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        a.window.setContentSize(panels.frame.size)
        a.window.contentView!.addSubview(panels)
        a.terminal = EmbeddedTerminal(covering: panels)
        var typed: [(tab: UUID, text: String)] = []
        let typing = EmbeddedTerminal.typing, log = AuditLog.path
        EmbeddedTerminal.typing = { t, b in   // a `cd` reaches the shell: Run waits till the kernel shows it there
            let s = String(decoding: b, as: UTF8.self)
            typed.append((t.id, s))
            if s.hasPrefix("\u{15} cd ") { t.view.type(b) }
        }
        AuditLog.path = dir + "/audit.jsonl"
        defer {
            (EmbeddedTerminal.typing, AuditLog.path) = (typing, log)
            (AppDelegate.answering, ServerLock.servers) = (nil, { [] })
            a.terminal.tabs.forEach { $0.view.process?.terminate() }
            a.panels.forEach { $0.shutdown() }
            try? FileManager.default.removeItem(atPath: dir)
        }
        for d in ["one", "two"] {
            try FileManager.default.createDirectory(atPath: dir + "/" + d, withIntermediateDirectories: true)
            try put(script, dir + "/\(d)/tool", mode: 0o755)
        }
        let tool = RunFile(program: nil, interpreter: nil)
        func paste(_ t: EmbeddedTerminal.Tab, _ s: String) -> String { t.bracketed ? "\u{1b}[200~" + s + "\u{1b}[201~" : s }

        // This Mac: a new shell in the first folder; the second run takes it to its own folder first.
        await a.runFile(.init(target: nil, path: dir + "/one/tool", run: tool, size: 0), typed: false)
        let shell = try #require(a.terminal.current)
        #expect(a.terminal.tabs.count == 1 && shell.host == nil)
        await until("at its prompt") { shell.isAtPrompt }
        await a.runFile(.init(target: nil, path: dir + "/two/tool", run: tool, size: 0), typed: false)
        #expect(typed.suffix(2).map(\.text) == ["\u{15} cd \(ShellContext.quote(dir + "/two"))\r", "\u{15}" + paste(shell, "./tool") + "\r"])
        // ⌥: whichever tab takes it, the folder comes with the line; nothing runs.
        await until("back at its prompt") { shell.isAtPrompt }
        await a.runFile(.init(target: nil, path: dir + "/one/tool", run: tool, size: 0), typed: true)
        #expect(typed.last?.tab == shell.id && typed.last?.text == paste(shell, "cd -- \(ShellContext.quote(dir + "/one")) && ./tool "), "no ^U, no ↩")
        #expect(FileManager.default.isExecutableFile(atPath: dir + "/one/tool") && (try? FileManager.default.attributesOfItem(atPath: dir + "/two/tool")[.posixPermissions] as? Int) == 0o755)

        // A production server's file from a root panel: asked (↩ = Cancel: nothing), then run as the user, logged.
        let t = SFTPTarget(host: "pr24@dfm-pr24.invalid")
        var prod = SavedServer(address: "pr24@dfm-pr24.invalid")!
        prod.prod = true
        ServerLock.servers = { [prod] }
        let name = "a b$(touch x);'c.sh", nasty = AppDelegate.RunPlace(target: t.asRoot(), path: "/srv/app/" + name, run: RunFile(program: nil, interpreter: ["bash"]), size: 0)
        var asked: [String] = []
        AppDelegate.answering = { q, buttons, safe in asked.append(q); #expect(safe == buttons.count - 1, "↩ is Cancel"); return safe ?? buttons.count - 1 }   // ↩
        let tabs = a.terminal.tabs.count
        await a.runFile(nasty, typed: false)
        #expect(asked == ["Run “\(name)” on pr24@dfm-pr24.invalid?"] && a.terminal.tabs.count == tabs, "cancelled: no tab")
        AppDelegate.answering = { _, _, _ in 0 }   // ⌘↩ Run
        await a.runFile(nasty, typed: false)
        let ssh = try #require(a.terminal.current)
        let line = "bash 'a b$(touch x);'\\''c.sh'"
        #expect(ssh.kind == .ssh(t) && ssh.command == TerminalText.command(line, in: "/srv/app"), "as the user, never root; one word")
        Config.flush()
        let logged = String(decoding: FileManager.default.contents(atPath: dir + "/audit.jsonl") ?? Data(), as: UTF8.self)
        #expect(logged.contains("\"command\":\"bash 'a b$(touch x);'\\\\''c.sh'\"") && logged.contains("\"paths\":[\"/srv/app/a b$(touch x);'c.sh\"]") && !logged.contains("\"root\""))
    }

    /// Run On another machine (a `.local()` server: this Mac's sftp-server and sh): the copy goes through the queue
    /// into a folder of its own — owner-only, the file itself untouched — and runs from there; a Linux program's copy
    /// to This Mac goes again, nothing run. To production: one question for both (↩ = Cancel: nothing made, nothing
    /// copied), then a new SSH tab runs the copy as the user; the copy and the run in its log.
    @Test func runOnAnotherMachineRunsACopy() async throws {
        _ = NSApplication.shared
        let dir = try tempDir()
        let a = AppDelegate()
        a.window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        a.panels = [PanelViewController(tabs: [dir], index: 0, showHidden: false)]
        a.panels.forEach { $0.loadViewIfNeeded() }
        a.ops = OpsController(window: a.window) { [unowned a] in a.jobFinished($0) }
        let panels = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        a.window.setContentSize(panels.frame.size)
        a.window.contentView!.addSubview(panels)
        a.terminal = EmbeddedTerminal(covering: panels)
        var typed: [String] = []
        let typing = EmbeddedTerminal.typing, log = AuditLog.path, copies = AppDelegate.runCopies, there = AppDelegate.runCopiesThere
        EmbeddedTerminal.typing = { t, b in
            let s = String(decoding: b, as: UTF8.self)
            typed.append(s)
            if s.hasPrefix("\u{15} cd ") { t.view.type(b) }
        }
        (AuditLog.path, AppDelegate.runCopies, AppDelegate.runCopiesThere) = (dir + "/audit.jsonl", dir + "/mac", ShellContext.quote(dir + "/there"))
        defer {
            (EmbeddedTerminal.typing, AuditLog.path, AppDelegate.runCopies, AppDelegate.runCopiesThere) = (typing, log, copies, there)
            (AppDelegate.answering, ServerLock.servers) = (nil, { [] })
            a.terminal.tabs.forEach { $0.view.process?.terminate() }
            a.panels.forEach { $0.shutdown() }
            try? FileManager.default.removeItem(atPath: dir)
        }
        let fm = FileManager.default, src = dir + "/src"
        try fm.createDirectory(atPath: src, withIntermediateDirectories: true)
        try put(script, src + "/tool", mode: 0o755)
        try put(Data([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0]), src + "/lx", mode: 0o755)
        let server = SFTPTarget.local(port: 24), me = RunFile(program: nil, interpreter: nil)
        func folders(_ d: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: d)) ?? []).map { d + "/" + $0 } }
        func mode(_ p: String) -> Int? { (try? fm.attributesOfItem(atPath: p)[.posixPermissions]) as? Int }

        // A server's file to This Mac: copied, owner-only, run from its folder in a new shell.
        await a.runCopy(.init(target: server, path: src + "/tool", run: me, size: Int64(script.count)), on: nil, .run)
        let made = try #require(folders(dir + "/mac").first)
        #expect(folders(dir + "/mac").count == 1 && mode(dir + "/mac") == 0o700 && mode(made) == 0o700 && mode(made + "/tool") == 0o700 && mode(src + "/tool") == 0o755)
        let shell = try #require(a.terminal.current)
        await until("ran") { typed.last?.hasSuffix("./tool\r") == true || typed.last?.hasSuffix("./tool\u{1b}[201~\r") == true }
        #expect(shell.host == nil && shell.shellCwd == (made as NSString).resolvingSymlinksInPath, "in the copy's folder")
        #expect(a.ops.history.entries.contains { $0.title.hasPrefix("Copy “tool” → This Mac") }, "in Activity, as a copy")

        // A Linux program to This Mac: its copy goes again, nothing typed.
        await until("at its prompt") { shell.isAtPrompt }
        let n = typed.count
        await a.runCopy(.init(target: server, path: src + "/lx", run: me, size: 8), on: nil, .run)
        #expect(folders(dir + "/mac").count == 1 && typed.count == n && a.active.statusText == "“lx” is a Linux program: run it on a server — the copy is gone")

        // This Mac's file to a production server: one question, ↩ = Cancel — no folder, no copy.
        var prod = SavedServer(target: SFTPTarget(host: "localhost", port: 24))
        prod.prod = true
        ServerLock.servers = { [prod] }
        var asked: [String] = []
        AppDelegate.answering = { q, buttons, safe in asked.append(q); #expect(safe == buttons.count - 1, "↩ is Cancel"); return safe ?? buttons.count - 1 }   // ↩
        let mine = RunPlace(target: nil, path: src + "/tool", run: me, size: Int64(script.count))
        // A name the terminal won't take: refused before anything is asked or copied.
        await a.runCopy(.init(target: nil, path: src + "/a\u{1b}b", run: me, size: 1), on: server, .run)
        #expect(asked.isEmpty && folders(dir + "/there").isEmpty && a.active.statusText == TerminalText.Refusal.control.words)
        await a.runCopy(mine, on: server, .run)
        #expect(asked.count == 1 && asked[0].hasPrefix("Copy “tool” to ") && asked[0].hasSuffix(" and run it there?") && folders(dir + "/there").isEmpty)
        AppDelegate.answering = { q, _, _ in asked.append(q); return 0 }   // ⌘↩ Copy and Run
        await a.runCopy(mine, on: server, .run)
        let copy = try #require(folders(dir + "/there").first, "\(a.active.statusText)") + "/tool"
        #expect(asked.count == 2, "asked once for the copy and the run")
        #expect(mode(copy) == 0o700 && fm.contentsEqual(atPath: copy, andPath: src + "/tool"))
        let ssh = try #require(a.terminal.current)
        #expect(ssh.kind == .ssh(server.asUser) && ssh.command == TerminalText.command("./tool", in: (copy as NSString).deletingLastPathComponent))
        Config.flush()
        let logged = String(decoding: fm.contents(atPath: dir + "/audit.jsonl") ?? Data(), as: UTF8.self)
        #expect(logged.contains("\"action\":\"copy\"") && logged.contains("\"command\":\"./tool\""), "the copy and the run")
    }

    /// Report On: no terminal, stdin empty — a script that reads gets EOF, not a wait; the output under a cover till
    /// it ends, then stdout and stderr (red) and how it ended; ↩ closes. Past its wait: Wait More (↩), Show Output,
    /// Stop, and Run in Terminal while it said nothing; Stop ends it. On production: asked (↩ = Cancel: no window), its
    /// log line with the exit status once over.
    @Test func reportOnShowsTheOutputWhenItEnds() async throws {
        _ = NSApplication.shared
        let dir = try tempDir()
        let a = AppDelegate()
        a.window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        a.panels = [PanelViewController(tabs: [dir], index: 0, showHidden: false)]
        a.panels.forEach { $0.loadViewIfNeeded() }
        let wait = OutputWindow.reportWait, log = AuditLog.path
        AuditLog.path = dir + "/audit.jsonl"
        defer {
            (OutputWindow.reportWait, AuditLog.path) = (wait, log)
            (AppDelegate.answering, ServerLock.servers) = (nil, { [] })
            NSApp.windows.filter { $0.title.hasPrefix("Report — ") }.forEach { $0.close() }
            a.panels.forEach { $0.shutdown() }
            try? FileManager.default.removeItem(atPath: dir)
        }
        func window(_ name: String) -> NSWindow? { NSApp.windows.first { $0.title == "Report — " + name && $0.isVisible } }
        func text(_ w: NSWindow) -> String { (w.docFrame?.scroll.documentView as? NSTextView)?.string ?? "" }
        try put(Data("#!/bin/sh\necho out; read x || echo \"no input\"; echo err >&2; exit 3\n".utf8), dir + "/r.sh", mode: 0o755)
        let r = RunPlace(target: nil, path: dir + "/r.sh", run: RunFile(program: nil, interpreter: nil), size: 0)

        #expect(await a.reportFile(r))
        let w = try #require(window("r.sh"))
        await until("over") { w.docFrame?.text.hasPrefix("exit 3") == true }
        #expect(w.docFrame?.cover == nil && ["out\n", "no input\n", "err\n", "[exit 3]"].allSatisfy(text(w).contains), "\(text(w))")   // two pipes: in any order
        let red = (w.docFrame?.scroll.documentView as? NSTextView)?.textStorage?.attribute(.foregroundColor, at: (text(w) as NSString).range(of: "err").location, effectiveRange: nil) as? NSColor
        #expect(red == Palette.fail, "stderr in red")
        #expect(OutputWindow.keys(of: w)?.first?.key == "↩")
        // ↩ with its text focused closes it (the text view took the first one).
        w.makeFirstResponder(w.docFrame?.scroll.documentView)
        w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                     characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        #expect(!w.isVisible, "↩ closed it")

        // Past its wait: the choice; it said nothing yet, so Run in Terminal too. Wait More covers it again; Stop ends it.
        OutputWindow.reportWait = 1.5
        try put(Data("#!/bin/sh\nsleep 30\n".utf8), dir + "/slow", mode: 0o755)
        OutputWindow.runReport("./slow", in: dir, on: nil, title: "Report — slow", again: { _ in false }, inTerminal: {}) { _, _ in }
        let s = try #require(window("slow"))
        #expect(s.docFrame?.cover != nil && s.docFrame?.cover is Banner == false, "running: a spinner and the time")
        await until("asked") { s.docFrame?.cover is Banner }
        let titles = { (s.docFrame?.cover?.subviews.first as? NSStackView)?.views.compactMap { ($0 as? NSButton)?.title } ?? [] }
        #expect(titles() == ["Wait 1 Min More", "Show Output", "In Activity", "Stop", "Run in Terminal"])
        let press = { (title: String) in
            let b = (s.docFrame?.cover?.subviews.first as? NSStackView)?.views.compactMap { $0 as? NSButton }.first { $0.title == title }
            (b?.target as? NSObject)?.perform(b?.action, with: b)
        }
        press("Wait 1 Min More")
        #expect(s.docFrame?.cover != nil && !(s.docFrame?.cover is Banner))
        await until("asked again") { s.docFrame?.cover is Banner }
        press("Show Output")
        #expect(s.docFrame?.cover == nil && OutputWindow.keys(of: s)?.first?.title == "Stop", "the output as it comes; still running")
        s.windowController?.cancelOperation(nil)   // ⎋
        await until("stopped") { s.docFrame?.text.hasPrefix("exit") == true }
        #expect(s.docFrame?.cover == nil && OutputWindow.keys(of: s)?.first?.key == "↩")

        // Its folder gone before it starts: said, and over — not a spinner for ever.
        OutputWindow.runReport("./x", in: dir + "/gone", on: nil, title: "Report — gone", again: { _ in false }, inTerminal: {}) { _, _ in }
        let g = try #require(window("gone"))
        await until("over") { g.docFrame?.text.hasPrefix("exit 127") == true }
        #expect(g.docFrame?.cover == nil)

        // Production: asked, ↩ = Cancel — no window; Run — the log line, with how it ended.
        let t = SFTPTarget(host: "pr24@dfm-pr24r.invalid")
        var prod = SavedServer(address: "pr24@dfm-pr24r.invalid")!
        prod.prod = true
        ServerLock.servers = { [prod] }
        var asked: [String] = []
        AppDelegate.answering = { q, buttons, safe in asked.append(q); #expect(safe == buttons.count - 1, "↩ is Cancel"); return safe ?? buttons.count - 1 }
        let there = RunPlace(target: t.asRoot(), path: "/srv/x.sh", run: RunFile(program: nil, interpreter: ["bash"]), size: 0)
        #expect(await a.reportFile(there) == false && asked == ["Run “x.sh” on pr24@dfm-pr24r.invalid for a report?"] && window("x.sh") == nil)
        AppDelegate.answering = { _, _, _ in 0 }
        #expect(await a.reportFile(there))
        let x = try #require(window("x.sh"))
        await until("over") { x.docFrame?.text.hasPrefix("exit 255") == true }   // ssh can't reach it
        await until("logged") { Config.flush(); return (FileManager.default.contents(atPath: dir + "/audit.jsonl").map { String(decoding: $0, as: UTF8.self) } ?? "").contains("\"exit\":255") }
        let logged = String(decoding: FileManager.default.contents(atPath: dir + "/audit.jsonl") ?? Data(), as: UTF8.self).split(separator: "\n")
        #expect(logged.count == 2 && logged.allSatisfy { $0.contains("\"command\":\"bash x.sh\"") && !$0.contains("\"root\"") }
                && !logged[0].contains("\"exit\"") && logged[1].contains("\"exit\":255"), "as it starts, and how it ended: \(logged)")
    }

    /// Production's log gets the hash `toTerminal` is handed, taken only once the question passed; nowhere else asks it.
    @Test func runOnHashesOnlyWhatProductionRuns() async throws {
        _ = NSApplication.shared
        let dir = try tempDir()
        let a = AppDelegate()
        a.window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        a.panels = [PanelViewController(tabs: [dir], index: 0, showHidden: false)]
        a.panels.forEach { $0.loadViewIfNeeded() }
        let panels = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        a.window.contentView!.addSubview(panels)
        a.terminal = EmbeddedTerminal(covering: panels)
        let log = AuditLog.path
        AuditLog.path = dir + "/audit.jsonl"
        defer {
            AuditLog.path = log
            (AppDelegate.answering, ServerLock.servers) = (nil, { [] })
            a.terminal.tabs.forEach { $0.view.process?.terminate() }
            a.panels.forEach { $0.shutdown() }
            try? FileManager.default.removeItem(atPath: dir)
        }
        let t = SFTPTarget(host: "pr24@dfm-pr24b.invalid")
        var hashed = 0
        let sum: () async -> String? = { hashed += 1; return "ab12" }
        func run() async -> AppDelegate.ToTerminal {
            await a.toTerminal("./x", run: true, on: t, folder: "/srv", path: "/srv/x", owner: NSObject(), askOn: nil, sha256: sum)
        }
        #expect(await run() != .cancelled && hashed == 0, "not production: no log, no hash")
        var prod = SavedServer(address: "pr24@dfm-pr24b.invalid")!
        prod.prod = true
        ServerLock.servers = { [prod] }
        AppDelegate.answering = { _, buttons, _ in buttons.count - 1 }
        #expect(await run() == .cancelled && hashed == 0, "cancelled: nothing asked of the server")
        AppDelegate.answering = { _, _, _ in 0 }
        _ = await run()
        Config.flush()
        #expect(hashed == 1 && String(decoding: FileManager.default.contents(atPath: dir + "/audit.jsonl") ?? Data(), as: UTF8.self).contains("\"sha256\":\"ab12\""))
    }
}
