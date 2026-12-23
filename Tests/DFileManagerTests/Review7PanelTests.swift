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

extension ServerLockTests {
    /// D-248 (1): only an address with its scheme goes to Connect; `web:/etc` and `host` are names of folders.
    @Test func goToPathTakesAnAddress() async throws {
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
        #expect(app.tools.versions.keys.filter { $0.hasSuffix(" fail2ban") }.isEmpty, "its version wasn't asked: not known")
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

// MARK: - Nearby (Connect…), Share…

@Test func anAnnouncedAddressIsOnlyAPlainLocalOne() {
    func address(_ host: String, _ port: Int = 22, mount: Bool = false) -> String? { NearbyFind(name: "x", host: host, port: port, mount: mount).address }
    #expect(address("mint.local") == "mint.local" && address("mint.local", 2222) == "ssh://mint.local:2222")
    #expect(address("nas.local", 445, mount: true) == "smb://nas.local" && address("nas.local", 4450, mount: true) == "smb://nas.local:4450")
    for h in ["-oProxyCommand=x.local", "-v.local", "root@web.local", "a b.local", "a/b.local", "a:b.local", "a\n.local", "\u{202E}x.local", "web.example.com", "local", ""] {
        #expect(address(h) == nil && address(h, 445, mount: true) == nil, "\(h)")
    }
    for p in [0, -1, 65536] { #expect(address("mint.local", p) == nil) }
}

extension ServerLockTests {
    /// Nothing is looked for till the row asks; then the finds come under the saved servers with what's typed and
    /// highlighted left alone, a saved server isn't listed twice, and the search ends with the list.
    @Test func connectFindsComputersNearbyOnceAsked() async throws {
        let d = UserDefaults.standard, was = (d.object(forKey: "findNearby"), d.object(forKey: "recentServers"), Nearby.browse)
        d.removeObject(forKey: "findNearby")
        d.set(["me@recent.local", "smb://seen.local"], forKey: "recentServers")
        var running = 0, mounts: [Bool] = []
        var got: (@MainActor (Nearby.Event) -> Void)?
        Nearby.browse = { m, g in
            running += 1
            mounts.append(m)
            got = g
            return { running -= 1 }
        }
        let app = AppDelegate()
        app.window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        defer {
            Picker.dismiss(); app.window = nil; app.savedServers = []
            d.set(was.0, forKey: "findNearby"); d.set(was.1, forKey: "recentServers"); Nearby.browse = was.2
        }
        var web = SavedServer(address: "me@web.local")!, byIP = SavedServer(address: "root@192.0.2.7")!
        (web.name, byIP.name, byIP.prod) = ("web", "prod", true)
        app.savedServers = [web, byIP]
        func find(_ name: String, _ host: String, _ port: Int = 22, mount: Bool = false, ip: String = "192.0.2.50") { got?(.found(NearbyFind(name: name, host: host, port: port, mount: mount, ip: ip))) }
        func nearby() -> [String] { (Picker.current?.rows ?? []).filter { $0.group == "Nearby" }.map(\.title) }

        app.showConnect()
        var p = try #require(Picker.current)
        #expect(nearby() == ["Find Computers Nearby…"] && p.rows.last?.title == "Find Computers Nearby…" && running == 0)
        #expect(Set(p.rows.map(\.id)).count == p.rows.count && !p.rows.contains { $0.id.isEmpty }, "each row is found again by its id")
        p.rows.last?.run()
        #expect(running == 1 && mounts == [true] && d.bool(forKey: "findNearby"))
        await until { p.isHolding }
        #expect(p.isHolding, "macOS's question doesn't close the list")
        #expect(nearby() == ["Looking for computers nearby…"] && p.rows.last?.busy == true)

        let table = try #require(views(p.panel.contentView!, PickerTable.self).first)
        table.selectRowIndexes([1], byExtendingSelection: false)
        #expect(p.highlighted?.title == "web")
        find("zed", "zed.local")
        find("mint\u{202E}\n", "mint.local")
        find("mint again", "mint.local", ip: "2001:db8::1")   // SFTP besides SSH
        find("box", "mint.local", 2222)
        find("Files", "nas.local", 445, mount: true)
        find("web", "web.local")
        find("recent", "RECENT.local")
        find("seen", "seen.local", 445, mount: true)
        find("not prod", "innocent.local", ip: "192.0.2.7")
        find("bad", "-oProxyCommand=x.local")
        #expect(nearby() == ["box", "Files", "mint⟨U+202E⟩␤", "zed", "Looking for computers nearby…"], "\(nearby())")
        #expect(p.highlighted?.title == "web" && p.groups == ["Nearby"])
        #expect(p.rows.first { $0.title == "Files" }?.verb == "Mount" && p.rows.first { $0.title == "zed" }?.detail == "SFTP")
        #expect(p.rows.filter { $0.group == "Nearby" }.allSatisfy { $0.badges.isEmpty }, "never PROD by its name")

        // Typed: the saved server first, a stranger with a better name after it, under the header.
        p.field.stringValue = "web"
        p.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        find("web", "web-1.local")
        #expect(p.field.stringValue == "web" && p.highlighted?.id == "typed" && p.groups == ["Nearby"])
        #expect(p.rows.map(\.title).last == "web" && p.rows.last?.group == "Nearby" && p.rows.dropLast().contains { $0.title == "web" })
        Picker.dismiss()
        #expect(running == 0)
        await until { !p.isHolding }
        #expect(!p.isHolding)

        // Asked once: from then on it looks by itself, says nothing when nobody's there; ⌘K looks for no shares.
        app.showConnect(ssh: true)
        p = try #require(Picker.current)
        #expect(running == 1 && mounts == [true, false] && nearby().isEmpty && p.groups.isEmpty)
        got?(.failed(-65570))
        #expect(nearby() == ["Local Network is off for Kermo"] && running == 0 && p.rows.last?.verb == "Open Settings")
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)   // allowed meanwhile
        #expect(running == 1 && nearby().isEmpty)
        got?(.failed(-65537))
        #expect(p.rows.last?.verb == "Try Again")
        for i in 0..<150 { find("h\(i)", "h\(i).local") }
        #expect(nearby().count <= 101, "a flood stays small")
        Picker.dismiss()
        #expect(running == 0)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(running == 0, "a closed list looks for nothing")
    }

    /// Share…: the marked files, or the cursor's, to macOS's own list; none on a server.
    @Test func shareHandsOverTheMarkedFiles() async throws {
        let (app, a, _, done) = try toolsApp()
        let was = PanelViewController.showShare, d = try folder()
        defer { PanelViewController.showShare = was; done(); try? FileManager.default.removeItem(atPath: d) }
        for n in ["a.txt", "b.txt"] { try Data("x".utf8).write(to: URL(fileURLWithPath: d + "/" + n)) }
        var shared: [[String]] = []
        PanelViewController.showShare = { urls, _, _ in shared.append(urls.map(\.lastPathComponent)) }
        a.navigate(to: d)
        await until { a.listedItems.count == 2 }
        a.moveCursor(toName: "b.txt")
        app.run("file.share")
        #expect(shared == [["b.txt"]])
        a.markAll()
        app.run("file.share")
        #expect(shared.last.map(Set.init) == ["a.txt", "b.txt"])
        func item() -> NSMenuItem? {
            let m = NSMenu()
            a.fillMenu(m, row: a.table.selectedRow)
            return m.items.first { $0.title == "Share…" }
        }
        #expect(item()?.action != nil)
        a.loadRemote(.local(), dir: d, select: nil)
        await until { a.remote != nil && a.listedItems.count == 2 }
        app.run("file.share")
        a.share()
        #expect(shared.count == 2 && a.targetURLs.isEmpty, "nothing of this Mac's behind a server's panel")
        a.moveCursor(toName: "a.txt")
        #expect(item() != nil && item()?.action == nil, "greyed")
        #expect(!AppDelegate.runsInList("file.share"))
    }
}

/// Whatever is ticked, before the panel shows or after, and however wide it is: no column past its edge — Name gives way.
@MainActor @Test(arguments: [true, false]) func noColumnEndsPastThePanelsEdge(_ before: Bool) throws {
    let d = try folder()
    defer { try? FileManager.default.removeItem(atPath: d) }
    let panel = PanelViewController(tabs: [d], index: 0, showHidden: false)
    if before { panel.hiddenColumns = [] }
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 495, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentViewController = panel
    defer { panel.shutdown(); w.close() }
    func check(_ width: CGFloat, _ what: String) {
        w.setContentSize(NSSize(width: width, height: 400))
        w.contentView!.layoutSubtreeIfNeeded()
        let shown = panel.table.tableColumns.indices.filter { !panel.table.tableColumns[$0].isHidden }
        let end = panel.table.rect(ofColumn: shown.last!).maxX, room = panel.table.enclosingScrollView!.contentSize.width
        #expect(end <= room + 1 && panel.table.tableColumns[0].width >= 100, "\(what) at \(width): \(end) in \(room), Name \(panel.table.tableColumns[0].width)")
    }
    check(495, "first")
    panel.hiddenColumns = []
    for width in [495.0, 700, 420, 300, 495, 900, 560] { check(width, "all") }
    panel.hiddenColumns = ["size", "owner"]
    check(495, "some")
    panel.hiddenColumns = []
    check(495, "all again")
}

// It connects: not while a test of the locks stands in for Touch ID.
extension ServerLockTests {
    /// A folder that keeps changing (a build, a download) re-lists itself, and so does a panel after a copy: that dropped the
    /// move the user had begun — into a slow folder, or to a server — and the panel stayed where it was.
    @Test func aReListDoesntDropAMoveUnderWay() async throws {
        let from = try folder(), slow = try folder()
        defer { for d in [from, slow] { try? FileManager.default.removeItem(atPath: d) } }
        let panel = PanelViewController(tabs: [from], index: 0, showHidden: false)
        panel.loadViewIfNeeded()
        defer { panel.shutdown() }
        func listed(_ n: String) -> Bool { panel.listedItems.contains { $0.name == n } }
        FileManager.default.createFile(atPath: from + "/one", contents: Data())
        await until { panel.path == from && listed("one") }

        // The slow folder's listing waits; meanwhile the folder shown changes, and a copy's end re-lists it.
        let gate = DispatchSemaphore(value: 0)
        let held = Task { await PanelViewController.listings.run(slow) { gate.wait(); return .failure(CocoaError(.fileReadUnknown)) } }
        await Task.yield()
        panel.navigate(to: slow)
        FileManager.default.createFile(atPath: from + "/two", contents: Data())
        panel.reload()
        try await Task.sleep(for: .milliseconds(500))
        gate.signal()
        _ = await held.value
        await until(5) { panel.path == slow }
        #expect(panel.path == slow, "the move went through")

        // One that fails: the panel stays, and shows what changed meanwhile.
        panel.navigate(to: from)
        await until { panel.path == from && listed("two") }
        panel.navigate(to: from + "/nope")
        FileManager.default.createFile(atPath: from + "/three", contents: Data())
        panel.reload()
        await until { listed("three") }
        #expect(panel.path == from && listed("three"))

        // ⎋ drops a move that hangs, and what waited for it is shown.
        let gate3 = DispatchSemaphore(value: 0)
        let dead = Task { await PanelViewController.listings.run(slow) { gate3.wait(); return .failure(CocoaError(.fileReadUnknown)) } }
        await Task.yield()
        panel.navigate(to: slow)
        await until { panel.busyMessage?.hasSuffix(" ⎋ cancels") == true }
        _ = await panel.busy("Checking…") { _ in usleep(50_000) }
        #expect(panel.busyMessage?.hasPrefix("Loading ") == true, "said again after another wait's words, and ⎋ still stops it")
        FileManager.default.createFile(atPath: from + "/four", contents: Data())
        panel.reload()
        #expect(panel.table.onKey?(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                                 characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))) == true)
        #expect(panel.busyMessage == nil)
        await until { listed("four") }
        gate3.signal()
        _ = await dead.value
        try await Task.sleep(for: .milliseconds(300))
        #expect(panel.path == from && listed("four"))

        // ⌘R does too.
        let gate2 = DispatchSemaphore(value: 0)
        let hung = Task { await PanelViewController.listings.run(slow) { gate2.wait(); return .failure(CocoaError(.fileReadUnknown)) } }
        await Task.yield()
        panel.navigate(to: slow)
        panel.reload(asked: true)
        gate2.signal()
        _ = await hung.value
        try await Task.sleep(for: .milliseconds(300))
        #expect(panel.path == from)

        // A server that can't be reached: what changed here meanwhile is shown.
        panel.loadRemote(.local(server: "/usr/bin/false"), dir: slow, select: nil)
        FileManager.default.createFile(atPath: from + "/five", contents: Data())
        panel.reload()
        await until { listed("five") }
        #expect(panel.remote == nil && listed("five"))

        // To a server: the same.
        panel.loadRemote(.local(), dir: slow, select: nil)
        panel.reload()
        await until(10) { panel.remote?.dir == slow }
        #expect(panel.remote?.dir == slow, "connected")
    }
}
