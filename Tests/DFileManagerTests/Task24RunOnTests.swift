import AppKit
@testable import DFMCore
import Testing
@testable import DFileManager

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
        try put(Data("echo\n".utf8), d + "/s.sh", mode: 0o644)
        try put(Data("x\n".utf8), d + "/notes.txt", mode: 0o644)
        try put(Data([0xff, 0xd8, 0xff, 0xe0]), d + "/photo.jpg", mode: 0o777)
        try FileManager.default.createDirectory(atPath: d + "/sub", withIntermediateDirectories: true)
        chmod(d + "/sub", 0o755)
        let panel = PanelViewController(tabs: [d], index: 0, showHidden: false)
        panel.loadViewIfNeeded()
        app.panels = [panel]
        defer { panel.shutdown() }
        await until("listed") { panel.listedItems.count == 6 }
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
            let here = try #require(run.submenu?.items.first)
            #expect(run.submenu?.items.count == 1 && here.title == "This Mac" && here.action != nil && here.badge?.stringValue == "here")
            #expect(alt.submenu?.items.map(\.isSectionHeader) == [true, false] && alt.submenu?.items.last?.title == "This Mac")
        }
        let linux = try #require(menu("netprobe").items.first { $0.title == "Run On" }?.submenu?.items.first)
        #expect(linux.title == "This Mac" && linux.action == nil && linux.badge?.stringValue == "Linux program", "a Linux program: not here")
        for name in ["notes.txt", "photo.jpg", "sub"] {
            #expect(!menu(name).items.contains { $0.title.hasPrefix("Run ") }, "\(name)")
        }
        panel.moveCursor(toName: "tool")
        #expect(panel.setMarks(["tool", "s.sh"]) == 2)
        let m = NSMenu()
        panel.fillMenu(m, row: panel.table.selectedRow)
        let off = m.items.filter { $0.title.hasPrefix("Run ") }
        #expect(off.count == 2 && off.allSatisfy { $0.submenu == nil && $0.action == nil && $0.badge?.stringValue == "one file at a time" })
        panel.unmarkAll()
        // The palette's: on the cursor's file; nothing for what doesn't run.
        for (name, said) in [("notes.txt", "“notes.txt” isn't a program or a script"), ("sub", "Only a file runs"),
                             ("netprobe", "“netprobe” is a Linux program: run it on a server")] {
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
        await a.runFile(.init(target: nil, path: dir + "/one/tool", run: tool), typed: false)
        let shell = try #require(a.terminal.current)
        #expect(a.terminal.tabs.count == 1 && shell.host == nil)
        await until("at its prompt") { shell.isAtPrompt }
        await a.runFile(.init(target: nil, path: dir + "/two/tool", run: tool), typed: false)
        #expect(typed.suffix(2).map(\.text) == ["\u{15} cd \(ShellContext.quote(dir + "/two"))\r", "\u{15}" + paste(shell, "./tool") + "\r"])
        // ⌥: whichever tab takes it, the folder comes with the line; nothing runs.
        await until("back at its prompt") { shell.isAtPrompt }
        await a.runFile(.init(target: nil, path: dir + "/one/tool", run: tool), typed: true)
        #expect(typed.last?.tab == shell.id && typed.last?.text == paste(shell, "cd -- \(ShellContext.quote(dir + "/one")) && ./tool "), "no ^U, no ↩")
        #expect(FileManager.default.isExecutableFile(atPath: dir + "/one/tool") && (try? FileManager.default.attributesOfItem(atPath: dir + "/two/tool")[.posixPermissions] as? Int) == 0o755)

        // A production server's file from a root panel: asked (↩ = Cancel: nothing), then run as the user, logged.
        let t = SFTPTarget(host: "pr24@dfm-pr24.invalid")
        var prod = SavedServer(address: "pr24@dfm-pr24.invalid")!
        prod.prod = true
        ServerLock.servers = { [prod] }
        let name = "a b$(touch x);'c.sh", nasty = AppDelegate.RunPlace(target: t.asRoot(), path: "/srv/app/" + name, run: RunFile(program: nil, interpreter: ["bash"]))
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
