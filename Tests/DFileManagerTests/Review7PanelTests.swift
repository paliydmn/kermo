import AppKit
@testable import DFMCore
import Testing
@testable import DFileManager

// Review 7, PR A: room before a copy, Go to Path with an address, a wrong path isn't a server in trouble, ↩ after a click
// in a Picker, ⌘G in the terminal's find field, a page that asks no sudo password, the panels' columns.

@MainActor private func views<T: NSView>(_ v: NSView, _ type: T.Type) -> [T] { ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap { views($0, type) } }
@MainActor private func press(_ b: NSButton) { _ = (b.target as? NSObject)?.perform(b.action, with: b) }
@MainActor private func pick(_ menu: NSMenu, _ title: String) throws {
    let it = try #require(menu.items.first { $0.title == title }, "\(menu.items.map(\.title))")
    _ = (it.target as? NSObject)?.perform(it.action, with: it)
}
private func folder() throws -> String {
    let d = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/k7-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    return d
}

@MainActor @Test func theRoomQuestionSaysHowMuchAndReturnCancels() throws {
    let q = OpsController.roomQuestion(need: 12_000_000_000, free: 3_000_000_000, volume: "USB", on: .local, move: false)
    #expect(q.title == "Not enough room on “USB”" && q.buttons == ["Copy Anyway", "Cancel"] && q.safe)
    #expect(q.note == "\(ByteCountFormatter.short(12_000_000_000)) still to copy, \(ByteCountFormatter.short(3_000_000_000)) free there.")
    #expect(q.alert().buttons.last?.keyEquivalent == "\r")
    let s = OpsController.roomQuestion(need: 2, free: 1, volume: nil, on: .sftp(SFTPTarget(host: "deploy@web-07.invalid")), move: true)
    #expect(s.title.hasPrefix("Not enough room on ") && s.title.contains("web-07.invalid") && s.buttons == ["Move Anyway", "Cancel"])
}

/// The assistant's copy (`asking: false`) isn't asked about room, as about nothing else; any other is.
@MainActor @Test func onlyAJobThatMayAskLooksAtRoom() throws {
    let d = try folder()
    defer { try? FileManager.default.removeItem(atPath: d) }
    let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
    let ops = OpsController(window: window) { _ in }
    for asking in [true, false] {
        let job = FileJob(.copy, sources: [d + "/none"], destDir: d)
        job.cancel()
        ops.enqueue(job, title: "", asking: asking)
        #expect((job.resolveRoom != nil) == asking)
    }
}

/// D-248 (1): only an address with its scheme goes to Connect; `web:/etc` and `host` are names of folders.
@MainActor @Test func goToPathTakesAnAddress() async throws {
    for a in ["sftp://me@web/etc", " SSH://web:2222", "smb://nas/share", "nfs://nas/x", "afp://nas/x"] { #expect(PanelViewController.isAddress(a)) }
    for p in ["web:/etc", "host", "/etc", "~/x", "sftp:", "https://x", "a/sftp://b"] { #expect(!PanelViewController.isAddress(p)) }
    let d = try folder()
    defer { try? FileManager.default.removeItem(atPath: d) }
    let panel = PanelViewController(tabs: [d], index: 0, showHidden: false)
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentViewController = panel
    defer { panel.shutdown(); w.close() }
    var got: [String] = [], results: [String?] = []
    panel.onAddress = { got.append($0) }
    panel.onRemoteResult = { results.append($1) }
    func go(_ s: String) {
        panel.beginPathEditing()
        (w.firstResponder as? NSTextView)?.string = s
        panel.fieldKey("path.go")
    }
    go("sftp://me@web-07.invalid/etc")
    #expect(got == ["sftp://me@web-07.invalid/etc"] && w.firstResponder === panel.table)
    panel.loadRemote(.local(), dir: d, select: nil)
    await until { panel.remote != nil }
    go("sftp://me@web-07.invalid/srv")
    #expect(got.last == "sftp://me@web-07.invalid/srv" && panel.remote?.dir == d, "not a path on this server")
    // A folder that isn't there: said in the status line; the server is fine.
    results = []
    go("/none-" + UUID().uuidString)
    await until { !results.isEmpty }
    #expect(results == [nil] && panel.remote?.dir == d)
    go("web:none")
    await until { results.count == 2 }
    #expect(results == [nil, nil] && got.count == 2)
}

extension ServerLockTests {
    /// The lock holds for an address typed in Go to Path, as for Connect.
    @Test func anAddressOfALockedServerAsksFirst() async throws {
        let (app, a, _, done) = try toolsApp()
        let was = (ServerLock.authenticate, ServerLock.servers, UserDefaults.standard.stringArray(forKey: "recentServers"))
        defer { done(); (ServerLock.authenticate, ServerLock.servers) = (was.0, was.1); UserDefaults.standard.set(was.2, forKey: "recentServers"); app.savedServers = [] }
        var web = SavedServer(address: "deploy@web-07.invalid")!
        web.locked = true
        app.savedServers = [web]
        ServerLock.servers = { [web] }
        var touched = 0
        ServerLock.authenticate = { _ in touched += 1; return false }
        a.onAddress?("sftp://deploy@web-07.invalid/etc")
        await until { touched == 1 && a.connecting == nil }
        #expect(touched == 1 && a.remote == nil)
    }

    /// D-165 (11): Banned IPs wants a sudo password Kermo doesn't have. Its page asks for none: a button says so, and a
    /// click asks and reads the line. One Kermo has is given without a word.
    @Test func aToolsPageAsksNoSudoPasswordByItself() async throws {
        let (app, _, _, done) = try toolsApp()
        let bench = try ToolsBench(), was = (SFTP.sudoPassword, SFTP.sudoPasswordKept)
        nonisolated(unsafe) var asked = 0
        nonisolated(unsafe) var kept: String?
        SFTP.sudoPassword = { _, _ in asked += 1; return "pw" }
        SFTP.sudoPasswordKept = { _ in kept }
        defer {
            ToolsWindow.main?.window.close(); ToolExec.forget(.local()); bench.done(); done(); app.savedServers = []
            (SFTP.sudoPassword, SFTP.sudoPasswordKept) = was
        }
        ToolExec.forget(.local())
        try Data("""
            #!/bin/sh
            n=; while [ $# -gt 0 ]; do case $1 in -n) n=1; shift ;; -S|-k) shift ;; -p) shift 2 ;; *) break ;; esac; done
            [ -n "$n" ] && { echo 'sudo: a password is required' >&2; exit 1; }
            IFS= read -r pw; [ "$pw" = pw ] || { echo 'Sorry, try again.' >&2; exit 1; }
            exec "$@"
            """.utf8).write(to: URL(fileURLWithPath: bench.dir + "/sudo"))
        app.savedServers = [SavedServer(address: "localhost")!]
        AppDelegate.connected = { _ in true }
        func page() async throws -> ToolsPage {
            ToolsWindow.main?.window.close()
            ToolsWindow.show(app, server: .local())
            let p = try #require(ToolsWindow.main?.page)
            await toolsUntil { app.tools.here(.local())?.tools.isEmpty == false }
            p.select("fail2ban")
            return p
        }
        let first = try await page()
        await toolsUntil { !first.askSudo.isHidden }
        #expect(!first.askSudo.isHidden && first.line.isHidden && asked == 0)
        press(first.askSudo)
        #expect(first.askSudo.isHidden)
        await toolsUntil { first.line.stringValue.hasPrefix("jails: sshd") }
        #expect(first.line.stringValue.hasPrefix("jails: sshd") && first.askSudo.isHidden && asked > 0, "\(first.line.stringValue) \(asked)")

        (asked, kept) = (0, "pw")
        let second = try await page()
        await toolsUntil { second.line.stringValue.hasPrefix("jails: sshd") }
        #expect(second.line.stringValue.hasPrefix("jails: sshd") && second.askSudo.isHidden && asked == 0)
    }

    /// D-248 (2): a click only highlights — the field keeps the keys — and ↩ runs what's highlighted then, not the
    /// row clicked before the arrows moved on.
    @Test func returnAfterAClickRunsTheHighlightedRow() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.titled], backing: .buffered, defer: true)
        var ran: [String] = []
        let p = Picker.show(over: window, placeholder: "", items: ["a", "b", "c", "d"].map { n in Picker.Item(title: n) { ran.append(n) } })
        defer { Picker.dismiss() }
        let table = try #require(views(p.panel.contentView!, PickerTable.self).first)
        #expect(table.refusesFirstResponder)
        table.selectRowIndexes([1], byExtendingSelection: false)   // what a click on "b" does
        let tv = try #require(p.field.currentEditor() as? NSTextView ?? { p.panel.makeFirstResponder(p.field); return p.field.currentEditor() as? NSTextView }())
        for _ in 0..<2 { _ = p.control(p.field, textView: tv, doCommandBy: #selector(NSResponder.moveDown(_:))) }
        _ = p.control(p.field, textView: tv, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        await until { !ran.isEmpty }
        #expect(ran == ["d"])
    }

    /// D-013: a tick a column, one choice for every panel; Permissions & Owner is still all three at once; what an
    /// older version's one switch said still holds.
    @Test func aPanelsColumnsAreChosenFromItsHeader() throws {
        let d = UserDefaults.standard, was = (d.object(forKey: "hiddenColumns"), d.object(forKey: "showPerms"))
        defer { d.set(was.0, forKey: "hiddenColumns"); d.set(was.1, forKey: "showPerms") }
        d.removeObject(forKey: "hiddenColumns")
        d.set(true, forKey: "showPerms")
        let (app, a, b, done) = try toolsApp()
        defer { done() }
        #expect(app.hiddenColumns.isEmpty && app.permsShown && a.hiddenColumns.isEmpty, "shown before the update, shown after")
        d.set(false, forKey: "showPerms")
        #expect(app.hiddenColumns == ["mode", "owner", "group"])
        app.hiddenColumns = app.hiddenColumns

        func hidden(_ p: PanelViewController) -> [String] { p.table.tableColumns.filter(\.isHidden).map(\.identifier.rawValue) }
        func menu(_ p: PanelViewController) throws -> NSMenu {
            let m = try #require(p.table.headerView?.menu)
            p.menuNeedsUpdate(m)
            return m
        }
        a.view.setFrameSize(NSSize(width: 900, height: 600))
        a.view.layoutSubtreeIfNeeded()
        #expect(try menu(a).items.map(\.title) == ["Size", "Modified", "Permissions", "Owner", "Group"])
        #expect(try menu(a).items.map(\.state) == [.on, .on, .off, .off, .off])
        try pick(menu(a), "Size")
        try pick(menu(a), "Owner")
        #expect(hidden(a) == ["git", "size", "mode", "group"] && b.hiddenColumns == a.hiddenColumns)
        #expect(app.permsShown && d.bool(forKey: "showPerms"), "any of the three")
        app.togglePerms()
        #expect(app.hiddenColumns == ["size", "mode", "owner", "group"] && !app.permsShown && !d.bool(forKey: "showPerms"))
        app.togglePerms()
        #expect(app.hiddenColumns == ["size"])
        // A narrow panel leaves out more, and the choice stays as it was.
        a.view.setFrameSize(NSSize(width: 230, height: 600))
        a.view.layoutSubtreeIfNeeded()
        #expect(hidden(a).count > 2 && app.hiddenColumns == ["size"])
        a.view.setFrameSize(NSSize(width: 900, height: 600))
        a.view.layoutSubtreeIfNeeded()
        #expect(hidden(a) == ["git", "size"])
        a.showList(ToolListSource(app, app.tools.library.tools[0], SavedServer(address: "localhost")!, .local()))
        #expect(try menu(a).items.isEmpty, "a list's columns are its own")
    }
}

/// D-028: what a root panel runs over ssh runs as the login; its failure says so.
@MainActor @Test func aRootPanelsFailureSaysWhoRanIt() {
    let e = JobErrorMessage("tar: x: Permission denied")
    #expect(AppDelegate.notRoot(e, on: SFTPTarget(host: "web")).localizedDescription == "tar: x: Permission denied")
    #expect(AppDelegate.notRoot(e, on: SFTPTarget(host: "web").asRoot()).localizedDescription.hasSuffix("This ran as you, not root."))
    #expect(AppDelegate.searchNote(nil, root: false) == nil && AppDelegate.searchNote("x", root: false) == "x")
    #expect(AppDelegate.searchNote(nil, root: true) == "Searched as you, not root" && AppDelegate.searchNote("x", root: true) == "x — Searched as you, not root")
}

/// D-206: ⌘G finds the next one with the caret in the find bar's field; ⇧⌘G stays Go to Path.
@MainActor @Test func commandGWorksInTheFindField() throws {
    _ = NSApplication.shared
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400)), over = NSView(frame: host.bounds)
    host.addSubview(over)
    let term = EmbeddedTerminal(covering: over)
    let w = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentView!.addSubview(host)
    defer { w.close() }
    term.restore([SFTPTarget(host: "k7-find.invalid")])
    let view = try #require(term.current).view
    _ = term.show()
    view.feed(text: "one two\r\none Two\r\none TWO\r\n")   // told apart by their letters
    let find = NSMenuItem()
    find.tag = NSTextFinder.Action.showFindInterface.rawValue
    let pb = NSPasteboard(name: .find), was = pb.string(forType: .string)
    defer { pb.clearContents(); if let was { pb.setString(was, forType: .string) } }
    func key(_ mods: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: w.windowNumber, context: nil,
                         characters: "п", charactersIgnoringModifiers: "п", isARepeat: false, keyCode: 5)!   // the physical G, a Ukrainian layout
    }
    #expect(!term.handleKey(key(.command)), "no find bar: the menu's")
    view.performTextFinderAction(find)
    #expect(view.findBarHasKeys)
    (w.firstResponder as? NSTextView)?.insertText("two", replacementRange: NSRange(location: NSNotFound, length: 0))
    let first = view.getSelection()
    #expect(term.handleKey(key(.command)) && view.findBarHasKeys)
    #expect(first != nil && view.getSelection() != first, "\(String(describing: first))")
    #expect(!term.handleKey(key([.command, .shift])))
}
