import AppKit
import DFMCore
import Testing
@testable import DFileManager

// Task 25: rows of tabs — the mouse on them, in the editor window, the terminal and the panels.

/// A press on `tab`, dragged through `to` (places in the window) and let go there: the whole run is queued before the
/// press, so the tab's own loop finds its end.
@MainActor func press(_ tab: NSView, dragTo to: [NSPoint] = [], clicks: Int = 1, button: NSEvent.EventType = .leftMouseDown) {
    let w = tab.window!, at = tab.convert(NSPoint(x: tab.bounds.midX, y: tab.bounds.midY), to: nil)
    func event(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                           context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    for p in to { w.postEvent(event(.leftMouseDragged, p), atStart: false) }
    w.postEvent(event(.leftMouseUp, to.last ?? at), atStart: false)
    tab.mouseDown(with: event(.leftMouseDown, at))
    w.discardEvents(matching: [.leftMouseDragged, .leftMouseUp], before: nil)   // a double-click's release, left in the queue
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
