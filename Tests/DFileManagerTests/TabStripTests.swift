import AppKit
import DFMCore
import Testing
@testable import DFileManager

// Task 25: rows of tabs — the mouse on them, in the editor window, the terminal and the panels.

/// A press on `tab`, dragged through `to` (places in the window) and let go there.
@MainActor func press(_ tab: NSView, dragTo to: [NSPoint] = [], clicks: Int = 1) {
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
        press(tab(docs[0]))
        #expect(h.active === docs[0] && order() == [0, 1, 2], "a click chooses")
        let end = middle(tab(docs[2]))
        press(tab(docs[0]), dragTo: [middle(tab(docs[1])), NSPoint(x: end.x + 20, y: end.y)])
        #expect(order() == [1, 2, 0] && h.active === docs[0], "dragged to the end: \(order())")
        press(tab(docs[1]), dragTo: [NSPoint(x: middle(tab(docs[1])).x + 2, y: end.y)])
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

/// The terminal's tabs under the mouse: a click chooses, a drag moves without choosing — the row made anew in the middle
/// of it (a title) or not —, the middle button closes the tab it's on.
@MainActor @Test func theMouseOnATerminalTab() {
    let term = terminal(["a@x.invalid", "b@x.invalid", "c@x.invalid", "d@x.invalid"]), row = term.strip
    #expect(hosts(term).map(\.first) == ["a", "b", "c", "d"] && term.current?.host == "a@x.invalid")
    press(tab(row, 2))
    #expect(term.current?.host == "c@x.invalid", "a click chooses")
    let far = middle(tab(row, 3))
    press(tab(row, 0), dragTo: [middle(tab(row, 1)), NSPoint(x: far.x + 30, y: far.y)])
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
    press(tab(row, 1), dragTo: [NSPoint(x: far.x + 10, y: far.y)])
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
