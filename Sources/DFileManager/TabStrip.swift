import AppKit

// What rows of tabs share: the editor window's (`EditorHost`), the terminal's and a panel's (`TabStrip`).

/// The scroll view of a row of tabs: a mouse wheel's up and down scroll it left and right (a trackpad's swipes as ever).
final class TabScroll: NSScrollView {
    override func scrollWheel(with e: NSEvent) {
        guard !e.hasPreciseScrollingDeltas, abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX), let doc = documentView else { return super.scrollWheel(with: e) }
        let clip = contentView, step = e.scrollingDeltaY * 16   // a notch: lines, not points
        let x = min(max(0, doc.frame.width - clip.bounds.width), max(0, clip.bounds.minX - step))
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
        reflectScrolledClipView(clip)
    }

    /// A tab dragged near the row's edge (`point` in the window) scrolls it that way — inside the edge: a full-screen
    /// window's left edge is the screen's, a right pane's the other pane.
    func edgeScroll(_ point: NSPoint) {
        guard let doc = documentView else { return }
        let clip = contentView, x = clip.convert(point, from: nil).x
        let step: CGFloat = x < clip.bounds.minX + 24 ? -14 : x > clip.bounds.maxX - 24 ? 14 : 0
        guard step != 0 else { return }
        clip.scroll(to: NSPoint(x: min(max(0, doc.frame.width - clip.bounds.width), max(0, clip.bounds.minX + step)), y: clip.bounds.minY))
        reflectScrolledClipView(clip)
    }
}

/// A tab in a row: the middle button closes it (`middleClicked`).
class StripTab: NSButton {
    func middleClicked() {}
    override func otherMouseDown(with e: NSEvent) { if e.buttonNumber != 2 { super.otherMouseDown(with: e) } }
    override func otherMouseUp(with e: NSEvent) {
        guard e.buttonNumber == 2, bounds.contains(convert(e.locationInWindow, from: nil)) else { return super.otherMouseUp(with: e) }
        middleClicked()
    }

    /// Follows the press `e` in `window` till the button is up. Past 4 pt it's a drag: `moved` gets each place in the
    /// window — held still too: at the row's edge it goes on scrolling. The release that ended a drag; nil: a click.
    static func track(_ e: NSEvent, in window: NSWindow, moved: (NSPoint) -> Void) -> NSEvent? {
        var dragged = false, last = e
        NSEvent.startPeriodicEvents(afterDelay: 0.15, withPeriod: 0.05)
        defer { NSEvent.stopPeriodicEvents() }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic]) {
            guard next.type != .leftMouseUp else { last = next; break }
            let p = next.type == .periodic ? window.mouseLocationOutsideOfEventStream : next.locationInWindow
            dragged = dragged || abs(p.x - e.locationInWindow.x) > 4 || abs(p.y - e.locationInWindow.y) > 4
            if dragged { moved(p) }
        }
        return dragged ? last : nil
    }
}
