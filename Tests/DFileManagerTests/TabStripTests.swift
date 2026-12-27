import AppKit
import DFMCore
import Testing
@testable import DFileManager

// Task 25: rows of tabs — the mouse on them, in the editor window, the terminal and the panels.

/// A press on `tab`, dragged through `to` (places in the window) and let go there.
@MainActor func mousePress(_ tab: NSView, dragTo to: [NSPoint] = [], clicks: Int = 1) {
    let w = tab.window!, at = middle(tab)
    func event(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                           context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    StripTab.queued = [event(.leftMouseUp, to.last ?? at)] + to.reversed().map { event(.leftMouseDragged, $0) }
    defer { StripTab.queued = nil }
    tab.mouseDown(with: event(.leftMouseDown, at))
}

/// The middle of `v`, in the window.
@MainActor func middle(_ v: NSView) -> NSPoint { v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil) }

extension EditorWindowTests {
    /// The editor's tabs under the mouse: a press chooses, a drag past a neighbour's middle moves, a double-click
    /// renames, the middle button closes.
    @Test func theMouseOnAnEditorTab() async throws {
        _ = NSApplication.shared
        let docs = (0..<3).map { _ in Editor.untitled() }
        defer { docs.forEach { $0.close() } }
        let h = EditorHost.tabs, p = h.pane!
        func tab(_ e: Editor) -> NSView { p.strip.layoutSubtreeIfNeeded(); return p.strip.arrangedSubviews[p.docs.firstIndex { $0 === e }!] }
        func order() -> [Int] { p.docs.compactMap { d in docs.firstIndex { $0 === d } } }
        #expect(order() == [0, 1, 2])
        mousePress(tab(docs[0]))
        #expect(h.active === docs[0] && order() == [0, 1, 2], "a click chooses")
        let end = middle(tab(docs[2]))
        mousePress(tab(docs[0]), dragTo: [middle(tab(docs[1])), NSPoint(x: end.x + 20, y: end.y)])
        #expect(order() == [1, 2, 0] && h.active === docs[0], "dragged to the end: \(order())")
        mousePress(tab(docs[1]), dragTo: [NSPoint(x: middle(tab(docs[1])).x + 2, y: end.y)])
        #expect(order() == [1, 2, 0] && h.active === docs[1], "2 pt is a click")
        (tab(docs[2]) as? StripTab)?.middleClicked()
        await until("closed") { !p.docs.contains { $0 === docs[2] } }
        #expect(order() == [1, 0])
    }
}

// MARK: - The terminal's and a panel's rows

@MainActor private var windows: [NSWindow] = []   // the terminal holds its host view unowned

/// A terminal in a window `width` wide, shown, with an SSH tab for each host — back from a restart, so nothing connects.
@MainActor private func terminal(_ hosts: [String], width: CGFloat = 1200) -> EmbeddedTerminal {
    _ = NSApplication.shared
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    let panels = NSView(frame: w.contentView!.bounds)
    w.contentView!.addSubview(panels)
    windows.append(w)
    let term = EmbeddedTerminal(covering: panels)
    term.restore(hosts.map { SFTPTarget(host: $0) })
    _ = term.show()
    w.layoutIfNeeded()
    return term
}
@MainActor private func hosts(_ term: EmbeddedTerminal) -> [String] { term.groups.map { $0.pane.host ?? "shell" } }
@MainActor private func tab(_ row: TabStrip, _ i: Int) -> SessionTab { row.layoutSubtreeIfNeeded(); return row.tabs.arrangedSubviews[i] as! SessionTab }

/// A new title sets a tab's words and leaves the row's tabs as they are; moved, closed or another one chosen — made anew.
@MainActor @Test func aTitleKeepsTheRowsTabs() {
    let term = terminal(["a@x.invalid", "b@x.invalid", "c@x.invalid"]), row = term.strip
    func words() -> [String] { row.tabs.arrangedSubviews.map { String(($0 as! SessionTab).attributedTitle.string.suffix(11)) } }
    let made = row.tabs.arrangedSubviews
    term.groups[1].name = "nightly-run"
    term.render()
    #expect(row.tabs.arrangedSubviews == made && words() == ["a@x.invalid", "nightly-run", "c@x.invalid"])
    #expect(row.tabs.arrangedSubviews[1].menu?.title == "nightly-run")
    term.moveTab(term.groups[1].id, to: 0)
    term.groups[2].name = "third-tab-x"
    term.render()
    #expect(words() == ["nightly-run", "a@x.invalid", "third-tab-x"] && row.tabs.arrangedSubviews.map { ($0 as! SessionTab).id } == term.tabIDs)
}

/// The terminal's tabs under the mouse: a click chooses, a drag moves without choosing — the row made anew in the middle
/// of it (a title) or not —, the middle button closes the tab it's on.
@MainActor @Test func theMouseOnATerminalTab() {
    let term = terminal(["a@x.invalid", "b@x.invalid", "c@x.invalid", "d@x.invalid"]), row = term.strip
    #expect(hosts(term).map(\.first) == ["a", "b", "c", "d"] && term.current?.host == "a@x.invalid")
    mousePress(tab(row, 2))
    #expect(term.current?.host == "c@x.invalid", "a click chooses")
    let far = middle(tab(row, 3))
    mousePress(tab(row, 0), dragTo: [middle(tab(row, 1)), NSPoint(x: far.x + 30, y: far.y)])
    #expect(hosts(term).map(\.first) == ["b", "c", "d", "a"] && term.current?.host == "c@x.invalid", "moved, not chosen: \(hosts(term))")
    let b = tab(row, 0)
    row.drag(b.id, to: middle(tab(row, 2)))   // past c, not yet past d's middle
    #expect(hosts(term).map(\.first) == ["c", "b", "d", "a"])
    term.setTerminalTitle(source: term.tabs[2].view, title: "make: *** [all]")   // the row made anew: its frames aren't laid out yet
    row.drag(b.id, to: middle(tab(row, 1)))
    #expect(hosts(term).map(\.first) == ["c", "b", "d", "a"], "still over its own place: \(hosts(term))")
    tab(row, 3).middleClicked()
    #expect(hosts(term).map(\.first) == ["c", "b", "d"])
}

/// A tab's menu keeps its tab by id: open while the row is made anew in another order, it acts on the one clicked.
@MainActor @Test func aTabsMenuKeepsItsTab() throws {
    let term = terminal(["a@x.invalid", "b@x.invalid", "c@x.invalid"])
    func item(_ title: String, _ menu: [NSMenuItem]) throws -> NSMenuItem { try #require(menu.first { $0.title == title }) }
    func pick(_ it: NSMenuItem) { _ = it.target?.perform(it.action, with: it) }
    let menu = term.menu(for: term.groups[1].id)
    #expect(try item("Close Tabs to the Right", menu).isEnabled && item("Join with Current Tab", menu).isEnabled)
    #expect(try !item("Join with Current Tab", term.menu(for: term.groups[0].id)).isEnabled, "not with itself")
    term.moveTab(term.groups[1].id, to: 0)
    #expect(hosts(term).map(\.first) == ["b", "a", "c"] && term.current?.host == "a@x.invalid")
    pick(try item("Close Tab", menu))
    #expect(hosts(term).map(\.first) == ["a", "c"])
    term.moveTab(by: 1)
    #expect(hosts(term).map(\.first) == ["c", "a"] && term.current?.host == "a@x.invalid", "Move Tab Right")
    term.closeOtherTabs()
    #expect(hosts(term).map(\.first) == ["a"])
}

/// Past the least width the row scrolls: every tab at least that wide, the current one in view, "+N" says how many
/// aren't — and goes once they fit.
@MainActor @Test func aFullRowScrollsAndCounts() {
    let term = terminal((0..<12).map { "h\($0)@x.invalid" }, width: 900), row = term.strip
    func seen(_ i: Int) -> Bool { let t = tab(row, i); return row.scroll.contentView.documentVisibleRect.insetBy(dx: -1, dy: 0).contains(t.frame) }
    #expect((0..<12).allSatisfy { tab(row, $0).frame.width >= 160 } && !row.more.isHidden && seen(0) && !seen(11))
    let out = Int(row.more.title.dropFirst())
    #expect(out == (0..<12).filter { !seen($0) }.count, "\(row.more.title)")
    term.tabChosen(term.groups[11].id)
    #expect(seen(11) && !seen(0), "the last one, clear of the button")
    term.closeTabs(Array(term.tabIDs.prefix(9)))
    row.layoutSubtreeIfNeeded()
    #expect(row.more.isHidden && (0..<3).allSatisfy(seen), "three fit")
    let widths = (0..<3).map { tab(row, $0).frame.width }
    #expect(widths.max()! - widths.min()! < 2 && widths.reduce(0, +) > row.bounds.width * 0.95, "equal, the whole row: \(widths) of \(row.bounds.width)")
}

/// A panel's tabs: a drag moves without going there, and is kept; the middle button closes; Close Other Tabs of a tab
/// behind the shown one leaves that one; a parked server's tab duplicated stays parked.
@MainActor @Test func theMouseOnAPanelTab() throws {
    _ = NSApplication.shared
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
    windows.append(w)
    let dir = NSTemporaryDirectory() + "dfm-25-" + UUID().uuidString, names = ["a", "b", "c", "d"]
    for n in names { try FileManager.default.createDirectory(atPath: "\(dir)/\(n)", withIntermediateDirectories: true) }
    defer { try? FileManager.default.removeItem(atPath: dir) }
    let panel = PanelViewController(session: names.map { Session.Tab(path: "\(dir)/\($0)") } + [Session.Tab(path: dir, server: SFTPTarget(host: "me@x.invalid"), dir: "/srv")],
                                    index: 0, showHidden: false)
    w.contentView = panel.view
    defer { panel.shutdown() }
    w.setContentSize(NSSize(width: 900, height: 500))
    w.layoutIfNeeded()
    func order() -> [String] { panel.sessionTabs.map { $0.dir ?? ($0.path as NSString).lastPathComponent } }
    var saved = 0
    panel.onPathChange = { saved += 1 }
    let row = panel.strip, far = middle(tab(row, 3))
    mousePress(tab(row, 1), dragTo: [NSPoint(x: far.x + 10, y: far.y)])
    #expect(order() == ["a", "c", "d", "b", "/srv"] && panel.tabIndex == 0 && saved > 0, "\(order())")
    tab(row, 1).middleClicked()
    #expect(order() == ["a", "d", "b", "/srv"] && panel.path.hasSuffix("/a"))
    let menu = panel.menu(for: panel.tabIDs[3])
    #expect(menu.first { $0.title == "Copy Path" }?.isEnabled == true)
    let it = try #require(menu.first { $0.title == "Duplicate Tab" })
    _ = it.target?.perform(it.action, with: it)
    #expect(order() == ["a", "d", "b", "/srv", "/srv"] && panel.parked?.dir == "/srv" && panel.remote == nil && panel.tabIndex == 4)
    panel.closeTabs(panel.tabs(besides: panel.tabIDs[2]))
    #expect(order() == ["b"] && panel.path.hasSuffix("/b"))
}

// MARK: - Names

extension ServerLockTests {
/// A terminal tab's name: its server's first, by the name it's saved under; then what its shell says, without the login
/// it began with. Another login — further on, or as root — stays whole: that's where the keys go.
@MainActor @Test func aTerminalTabIsNamedByItsServerAndFolder() {
    var web = SavedServer(address: "deploy@192.0.2.10")!
    web.name = "web-01"
    ServerLock.servers = { [web] }
    defer { ServerLock.servers = { [] } }
    let term = terminal(["deploy@192.0.2.10"]), t = term.tabs[0]
    func says(_ titles: [String], plain: Bool = true) -> String {
        t.titles(plain: plain)
        titles.forEach(t.titled)
        return t.label
    }
    #expect(says([]) == "web-01")
    #expect(says(["deploy@web-01: ~"]) == "web-01")
    #expect(says(["deploy@web-01: ~", "deploy@web-01: /etc/nginx"]) == "web-01 · nginx")
    #expect(says(["deploy@web-01:~/src"]) == "web-01 · src")
    #expect(says(["deploy@web-01: ~", "vim nginx.conf"]) == "web-01 · vim nginx.conf")
    #expect(says(["deploy@web-01: ~", "root@db-01: ~"]) == "web-01 · root@db-01: ~", "an ssh onward")
    #expect(says(["deploy@web-01: ~", "root@web-01: /root"]) == "web-01 · root@web-01: /root", "a sudo -i")
    #expect(says(["make", "root@db-01: ~"]) == "web-01 · root@db-01: ~", "not the first title: not taken for home")
    #expect(says(["root@db-01: ~"], plain: false) == "web-01 · root@db-01: ~", "a command ran first: it may have been an ssh")
    #expect(says(["a\u{202E}b\u{7}\nc"]) == "web-01 · a⟨U+202E⟩b?␤c")
}

/// Rename: the name over the tab's own, its server's chips and state still before it; an empty one gives its own back;
/// ⎋ changes nothing; titles coming meanwhile leave the field. Two tabs of one name are numbered.
@MainActor @Test func renameATerminalTab() throws {
    var prod = SavedServer(address: "me@x.invalid")!
    (prod.name, prod.prod) = ("web-01", true)
    ServerLock.servers = { [prod] }
    defer { ServerLock.servers = { [] } }
    let term = terminal(["me@x.invalid", "me@x.invalid"]), row = term.strip
    func shown(_ i: Int) -> String { tab(row, i).attributedTitle.string.filter { $0 != "\u{FFFC}" }.trimmingCharacters(in: .whitespaces) }
    func chips(_ i: Int) -> [String] {
        var said: [String] = []
        let t = tab(row, i).attributedTitle
        t.enumerateAttribute(.attachment, in: NSRange(location: 0, length: t.length)) { a, _, _ in (a as? NSTextAttachment)?.image?.accessibilityDescription.map { said.append($0) } }
        return said
    }
    #expect(shown(0) == "web-01" && shown(1) == "web-01 (2)")
    func name(_ i: Int, _ s: String?) throws {
        mousePress(tab(row, i), clicks: 2)
        let field = try #require(row.renaming?.field)
        term.setTerminalTitle(source: term.tabs[0].view, title: "t\(Int.random(in: 0...1 << 30))")
        #expect(row.renaming?.field === field && field.superview != nil, "a title meanwhile")
        #expect(!term.handleKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                 characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!), "⎋ is the field's, it closes no tab")
        row.endRename(s)
    }
    try name(1, " API\u{7} logs ")
    #expect(shown(1) == "API logs" && chips(1).contains("production") && chips(1).contains("disconnected") && term.groups[1].title == "API logs")
    #expect(term.tabs[1].label == "web-01", "what questions name is the server still")
    try name(1, nil)
    #expect(shown(1) == "API logs")
    try name(1, "  ")
    #expect(term.groups[1].name == nil && shown(1) == "web-01")
}
}

/// A panel's server tabs say the folder first, then the server by its saved name.
@MainActor @Test func aPanelsServerTabIsNamedByItsFolder() {
    let d = NSTemporaryDirectory(), t = SFTPTarget(host: "me@dfm-25.invalid")
    let panel = PanelViewController(session: [Session.Tab(path: d), Session.Tab(path: d, server: t, dir: "/etc/nginx"), Session.Tab(path: d, server: t, dir: "/")], index: 0, showHidden: false)
    panel.loadViewIfNeeded()
    defer { panel.shutdown() }
    let said = panel.tabBar.arrangedSubviews.map { ($0 as! NSButton).attributedTitle.string.filter { $0 != "\u{FFFC}" }.trimmingCharacters(in: .whitespaces) }
    #expect(Array(said.dropFirst()) == ["nginx · me@dfm-25.invalid", "/ · me@dfm-25.invalid"])
}

// MARK: - Reopen, and a restart

@MainActor private func empty(_ width: CGFloat = 900) -> EmbeddedTerminal {
    _ = NSApplication.shared
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    let panels = NSView(frame: w.contentView!.bounds)
    w.contentView!.addSubview(panels)
    windows.append(w)
    return EmbeddedTerminal(covering: panels)
}
private func folders(_ names: String...) throws -> [String] {
    let dir = EmbeddedTerminal.real(NSTemporaryDirectory()) + "/dfm-25-" + UUID().uuidString
    return try names.map { n in
        try FileManager.default.createDirectory(atPath: "\(dir)/\(n)", withIntermediateDirectories: true)
        return "\(dir)/\(n)"
    }
}
private typealias Saved = EmbeddedTerminal.SavedTab

@MainActor private func local(_ dirs: [String], ssh: [String] = [], shown: Int = 0) -> EmbeddedTerminal.SavedTabs {
    let term = empty()
    term.restore(ssh.map { SFTPTarget(host: $0) })
    var s = term.savedTabs
    for d in dirs {
        var t = Saved(EmbeddedTerminal.SavedGroup(vertical: true, panes: []))
        t.panes = [.init(server: nil, folder: d)]
        s.tabs.append(t)
    }
    s.shown = shown
    return s
}

/// Local tabs back from a restart: nothing runs till a tab shows; ⌃O takes one of them — the panel's folder's first —
/// instead of adding another; saved again they're the same.
@MainActor @Test func restoredShellsStartWhenShown() async throws {
    let d = try folders("a", "b", "c"), term = empty()
    defer { term.tabs.forEach { $0.view.process?.terminate() } }
    var saved = local(d, ssh: ["me@x.invalid"], shown: 1)
    saved.tabs[1].name = "logs"
    term.restore(saved)
    #expect(term.savedTabs == saved && term.savedTabs.ssh == [.init(vertical: true, panes: [SFTPTarget(host: "me@x.invalid")])])
    #expect(term.tabs.allSatisfy { !$0.isRunning && $0.busyWith == nil && !$0.takesText })
    _ = term.show(cwd: d[2])
    #expect(term.tabs.count == 4 && term.current === term.tabs[3] && term.tabs.filter(\.isRunning).count == 1, "c's own, the others wait")
    await until { term.current?.shellCwd == d[2] }
    #expect(term.current?.shellCwd == d[2])
    term.tabChosen(term.groups[1].id)
    await until { term.tabs[1].shellCwd == d[0] }
    #expect(term.tabs[1].shellCwd == d[0] && term.tabs[2].waiting == d[1], "chosen: in its own folder; b still waits")
    #expect(term.savedTabs.tabs == saved.tabs, "where they were")
}

/// Several restored tabs in the panel's folder: ⌃O shows the one that was current at Quit, not the first.
@MainActor @Test func theCurrentTabIsBackAmongThoseOfOneFolder() throws {
    let d = try folders("a"), term = empty()
    defer { term.tabs.forEach { $0.view.process?.terminate() } }
    term.restore(local([d[0], d[0], d[0]], shown: 2))
    _ = term.show(cwd: d[0])
    #expect(term.tabs.count == 3 && term.current === term.tabs[2] && term.tabs.filter(\.isRunning).count == 1)
    // Split: its focus isn't saved, so the pane of the folder counts too.
    let split = empty()
    defer { split.tabs.forEach { $0.view.process?.terminate() } }
    var saved = local([d[0], "/tmp"], shown: 1)
    saved.tabs[1].panes.append(saved.tabs[0].panes[0])
    split.restore(saved)
    _ = split.show(cwd: d[0])
    #expect(split.tabs.count == 3 && split.current === split.tabs[2], "\(split.tabs.map(\.isRunning))")
}

/// ⌃O in another folder: the restored tab starts there. A folder gone meanwhile: the nearest above it, said.
@MainActor @Test func aRestoredShellGoesToThePanelsFolderOrTheNearestThere() async throws {
    let d = try folders("a", "b"), term = empty()
    defer { term.tabs.forEach { $0.view.process?.terminate() } }
    term.restore(local([d[0], d[0] + "/gone/deeper"]))
    _ = term.show(cwd: d[1])
    await until { term.current?.shellCwd == d[1] }
    #expect(term.tabs.count == 2 && term.current === term.tabs[0] && term.current?.shellCwd == d[1])
    term.tabChosen(term.groups[1].id)
    await until { term.current?.shellCwd == d[0] }
    #expect(term.current?.shellCwd == d[0])
    #expect(term.current?.view.contents()?.text.contains("is gone") == true)
}

/// Older Kermos read and write `terminalGroups`: the new state's SSH part is just that, and one written since by an
/// older Kermo doesn't match it.
@MainActor @Test func theSavedTabsKeepAnOlderKermosFormat() throws {
    let s = local(["/tmp"], ssh: ["a@x.invalid", "b@x.invalid"])
    let old = try JSONDecoder().decode([EmbeddedTerminal.SavedGroup].self, from: JSONEncoder().encode(s.ssh))
    #expect(old == s.ssh && old.count == 2)
    #expect(try JSONDecoder().decode(EmbeddedTerminal.SavedTabs.self, from: JSONEncoder().encode(s)) == s)
    let term = empty()
    term.restore(Array(old.prefix(1)))
    #expect(term.savedTabs.ssh != s.ssh && term.tabs.map(\.host) == ["a@x.invalid"])
}

/// Reopen Closed Tab: back at its place with its name, in its folder, a new shell; several closed at once come back as
/// they stood; a shell that ended by itself doesn't.
@MainActor @Test func reopenAClosedTerminalTab() async throws {
    let d = try folders("a", "b", "c", "d"), term = empty()
    defer { term.tabs.forEach { $0.view.process?.terminate() } }
    term.restore(local(d))
    term.groups[1].name = "logs"
    _ = term.show()
    func at() -> [String] { term.savedTabs.tabs.map { ($0.panes[0].folder! as NSString).lastPathComponent } }
    term.closeTabs(Array(term.tabIDs[1...2]))
    #expect(at() == ["a", "d"])
    term.reopenClosed()
    term.reopenClosed()
    await until { term.current?.shellCwd == d[1] }
    #expect(term.current?.shellCwd == d[1] && term.groups[1].name == "logs" && term.current?.command == nil)
    await until { at() == ["a", "b", "c", "d"] }
    #expect(at() == ["a", "b", "c", "d"] && term.closed.isEmpty)
    await until { term.current?.isAtPrompt == true }
    term.current?.view.type("exit\r")
    await until { term.groups.count == 3 }
    #expect(term.groups.count == 3 && term.closed.isEmpty, "`exit` isn't a close")
}

/// A panel's closed tab comes back at its place with its cursor; a server's not connected.
@MainActor @Test func reopenAClosedPanelTab() async throws {
    let d = try folders("a", "b"), t = SFTPTarget(host: "me@dfm-25.invalid")
    let panel = PanelViewController(session: [Session.Tab(path: d[0]), Session.Tab(path: d[0], server: t, dir: "/srv"), Session.Tab(path: d[1])], index: 2, showHidden: false)
    panel.loadViewIfNeeded()
    defer { panel.shutdown() }
    panel.closeTab(at: 1)
    panel.closeTab()
    await until { panel.path == d[0] }
    #expect(panel.sessionTabs.map(\.path) == [d[0]])
    panel.reopenClosed()
    await until { panel.path == d[1] }
    #expect(panel.path == d[1] && panel.tabIndex == 1)
    panel.reopenClosed()
    #expect(panel.tabIndex == 1 && panel.parked?.dir == "/srv" && panel.remote == nil && panel.closed.isEmpty)
    #expect(panel.sessionTabs.map(\.dir) == [nil, "/srv", nil])
}

// MARK: - What the review found

extension ServerLockTests {
/// Closing several: PROD and ROOT of any of them, every server named — not the first one's alone, whose question ↩ answers.
@MainActor @Test func closingSeveralSaysProduction() {
    var prod = SavedServer(address: "me@web-25.invalid")!
    (prod.name, prod.prod) = ("web-01", true)
    ServerLock.servers = { [prod] }
    defer { ServerLock.servers = { [] } }
    let term = terminal(["root@test-25.invalid", "me@web-25.invalid", "me@web-25.invalid"])
    let q = EmbeddedTerminal.closeQuestion(term.tabs, busy: ["a", "b"])
    #expect(q.chips == [.prod, .root] && q.place == "root@test-25.invalid, web-01")
}

/// Another login's title stays whole: a second `ssh` typed in a session whose own shell sets no title.
@MainActor @Test func anotherServerInATabShows() {
    let term = terminal(["me@web-25.invalid"]), t = term.tabs[0]
    t.titles(plain: true)
    t.loggedIn = true
    t.view.type("ssh db-01\r")
    t.titled("root@db-01: ~")
    #expect(t.label == "me@web-25.invalid · root@db-01: ~")
}

/// A split of one locked server: Touch ID once for all its panes, the same answer for each.
@MainActor @Test func oneTouchIDForSeveralPanes() async {
    var s = SavedServer(address: "me@locked-25b.invalid")!
    s.locked = true
    ServerLock.servers = { [s] }
    let authenticate = ServerLock.authenticate
    defer { (ServerLock.servers, ServerLock.authenticate) = ({ [] }, authenticate); ServerLock.relock() }
    ServerLock.relock()
    var asked = 0, yes = false
    let t = s.target
    await ServerLock.learn([t])
    ServerLock.authenticate = { _ in asked += 1; try? await Task.sleep(for: .milliseconds(50)); return yes }
    func all() async -> [Bool] {
        let panes = (0..<3).map { _ in Task { await ServerLock.authorize(t) } }
        return await [panes[0].value, panes[1].value, panes[2].value]
    }
    let no = await all()
    #expect(no == [false, false, false] && asked == 1 && ServerLock.needsUnlock(s.target))
    yes = true
    let ok = await all()
    #expect(ok == [true, true, true] && asked == 2)
}
}

/// ⌘E's line isn't run where the panel's folder is gone; tabs closed with others aren't started on the way; a login that
/// failed keeps its folder for the next; ↩ on an unchanged name isn't a name.
@MainActor @Test func aTabsSessionStaysWhereItWas() async throws {
    let d = try folders("a", "b", "c")
    var term = empty()
    defer { term.tabs.forEach { $0.view.process?.terminate() } }
    _ = term.run("touch ../ran", cwd: d[0] + "/gone")
    await until { text(term.current).contains("not run") }
    #expect(text(term.current).contains("is gone: not run"))
    term.close(confirm: false)
    try await Task.sleep(for: .milliseconds(300))
    #expect(!FileManager.default.fileExists(atPath: (d[0] as NSString).deletingLastPathComponent + "/ran") && !FileManager.default.fileExists(atPath: d[0] + "/ran"))

    term = empty()
    term.restore(local(d))
    let all = term.tabs
    term.closeTabs(Array(term.tabIDs))
    try await Task.sleep(for: .milliseconds(100))
    #expect(all.allSatisfy { !$0.isRunning && $0.waiting == nil } && term.closed.count == 3)

    term = terminal(["me@dfm-25.invalid"])
    let t = term.tabs[0]
    t.exitStatus = nil
    term.start(t, cwd: "/etc/nginx")
    await until { t.exitStatus != nil }
    #expect(t.cwd == "/etc/nginx" && t.label == "me@dfm-25.invalid · nginx" && term.savedTabs.tabs[0].panes[0].folder == "/etc/nginx")

    term.rename()
    term.strip.endRename(t.label)
    #expect(term.groups[0].name == nil)
}
@MainActor private func text(_ t: EmbeddedTerminal.Tab?) -> String { t?.view.contents()?.text ?? "" }

/// A tab whose listing isn't in yet keeps its folder: duplicated from behind, switched past, closed.
@MainActor @Test func aTabStillLoadingKeepsItsFolder() async throws {
    let d = try folders("a", "b", "c")
    let panel = PanelViewController(session: d.map { Session.Tab(path: $0) }, index: 0, showHidden: false)
    panel.loadViewIfNeeded()
    defer { panel.shutdown() }
    await until { panel.path == d[0] && !panel.statusText.isEmpty }
    let duplicate = try #require(panel.tabMenu(panel.tabIDs[1]).first { $0.title == "Duplicate Tab" })
    _ = duplicate.target?.perform(duplicate.action, with: duplicate)
    #expect(panel.tabIndex == 2)
    panel.switchTab(by: 1)   // before its listing is in
    panel.switchTab(by: 1)
    await until { panel.path == d[0] }
    #expect(panel.sessionTabs.map(\.path) == [d[0], d[1], d[1], d[2]])
}
