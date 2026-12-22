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

    /// Tests: the events after a press, the last one first. AppKit's event thread, once `nextEvent` starts it, stops the
    /// main run loop at any event from the window server, and a test process ends with that loop: with 0, midway.
    static var queued: [NSEvent]?

    /// Follows the press `e` in `window` till the button is up. Past 4 pt it's a drag: `moved` gets each place in the
    /// window — held still too: at the row's edge it goes on scrolling. The release that ended a drag; nil: a click.
    static func track(_ e: NSEvent, in window: NSWindow, moved: (NSPoint) -> Void) -> NSEvent? {
        var dragged = false, last = e
        if queued == nil { NSEvent.startPeriodicEvents(afterDelay: 0.15, withPeriod: 0.05) }
        defer { if queued == nil { NSEvent.stopPeriodicEvents() } }
        while let next = queued == nil ? window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic]) : queued?.popLast() {
            guard next.type != .leftMouseUp else { last = next; break }
            let p = next.type == .periodic ? window.mouseLocationOutsideOfEventStream : next.locationInWindow
            dragged = dragged || abs(p.x - e.locationInWindow.x) > 4 || abs(p.y - e.locationInWindow.y) > 4
            if dragged { moved(p) }
        }
        return dragged ? last : nil
    }
}

/// Whose tabs a `TabStrip` shows. A tab is known by its id: the row is made anew at any title or output, an index kept
/// over that (a menu open, a drag) may be another tab's.
@MainActor protocol TabStripHost: AnyObject {
    var tabIDs: [UUID] { get }
    var tabShown: UUID? { get }
    func tabChosen(_ id: UUID)
    /// Closes them, asking once for all that would end something.
    func closeTabs(_ ids: [UUID])
    func moveTab(_ id: UUID, to i: Int)
    func tabDoubleClicked(_ id: UUID)
    /// Its menu's own items, after the closing ones.
    func tabMenu(_ id: UUID) -> [NSMenuItem]
}

extension TabStripHost {
    func tabs(besides id: UUID) -> [UUID] { tabIDs.filter { $0 != id } }
    func tabs(rightOf id: UUID) -> [UUID] { Array(tabIDs.drop { $0 != id }.dropFirst()) }
    /// Move Tab Left / Right, the shown one: past an end, a beep.
    func moveTab(by d: Int) {
        guard let id = tabShown, let i = tabIDs.firstIndex(of: id), tabIDs.indices.contains(i + d) else { return NSSound.beep() }
        moveTab(id, to: i + d)
    }
    func closeOtherTabs() { tabShown.map { closeOrBeep(tabs(besides: $0)) } }
    func closeTabsRight() { tabShown.map { closeOrBeep(tabs(rightOf: $0)) } }
    private func closeOrBeep(_ ids: [UUID]) { ids.isEmpty ? NSSound.beep() : closeTabs(ids) }
    /// A tab's whole menu, made as it opens.
    func menu(for id: UUID) -> [NSMenuItem] {
        let others = tabs(besides: id), right = tabs(rightOf: id)
        return [MenuAction.item("Close Tab") { [weak self] in self?.closeTabs([id]) },
                MenuAction.item("Close Other Tabs", on: !others.isEmpty) { [weak self] in self?.closeTabs(others) },
                MenuAction.item("Close Tabs to the Right", on: !right.isEmpty) { [weak self] in self?.closeTabs(right) },
                .separator()] + tabMenu(id)
    }
}

@MainActor extension MenuAction {
    static func item(_ title: String, on: Bool, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let it = item(title, run)
        it.isEnabled = on
        return it
    }
}

/// The terminal's and a panel's row of tabs: they share its width, down to `least` each; past that the row scrolls, the
/// current tab in view, and "+3" at its end says how many are out of sight and lists all. A drag moves a tab without
/// choosing it — a server's would connect —, the middle button closes it.
@MainActor final class TabStrip: NSStackView, NSTextFieldDelegate {
    struct Item {
        let id: UUID
        /// A name after its marks; several: a terminal tab's panes.
        var parts: [(NSAttributedString?, String)]
        var tint: NSColor?
        var tip: String
        var name: String { parts.map(\.1).joined(separator: " │ ") }
    }
    weak var host: TabStripHost?
    let tabs = NSStackView()
    let scroll = TabScroll()
    let more = NSButton(title: "", target: nil, action: nil)
    private let least: CGFloat
    var numbered = false
    private var items: [Item] = [], current: UUID?
    /// The tab last scrolled into view, and the width then: a row made anew for a title leaves it where the wheel put it.
    private var revealed: (id: UUID?, width: CGFloat) = (nil, 0)

    init(least: CGFloat) {
        self.least = least
        super.init(frame: .zero)
        spacing = 4
        distribution = .fill
        tabs.distribution = .fillEqually
        tabs.spacing = 2
        tabs.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.documentView = tabs
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(count), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        (more.target, more.action) = (self, #selector(listTabs))
        (more.bezelStyle, more.controlSize, more.font) = (.accessoryBarAction, .small, .systemFont(ofSize: NSFont.smallSystemFontSize))
        (more.refusesFirstResponder, more.toolTip, more.isHidden) = (true, "All Tabs", true)
        more.widthAnchor.constraint(equalToConstant: Self.moreWidth).isActive = true
        addArrangedSubview(scroll)
        addArrangedSubview(more)
        let clip = scroll.contentView, fits = tabs.widthAnchor.constraint(equalTo: clip.widthAnchor)
        fits.priority = .defaultHigh   // over a long title's wish, under `least`
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: clip.leadingAnchor), tabs.topAnchor.constraint(equalTo: clip.topAnchor),
            scroll.heightAnchor.constraint(equalTo: tabs.heightAnchor), fits,
        ])
    }
    required init(coder: NSCoder) { fatalError("not from a nib") }

    /// Two tabs of one name are told apart by a number: "web-01", "web-01 (2)".
    func show(_ all: [Item], current: UUID?) {
        var count: [String: Int] = [:]
        let items = all.map { item in
            var item = item
            let n = count[item.name, default: 0] + 1
            count[item.name] = n
            if numbered, n > 1 { item.parts[item.parts.count - 1].1 += " (\(n))" }
            return item
        }
        // The same tabs, as for each title a program sets: their words only (20 made anew took 32 ms).
        let same = current == self.current && items.count == self.items.count && zip(items, self.items).allSatisfy { $0.id == $1.id && $0.tint == $1.tint }
        (self.items, self.current) = (items, current)
        if same {
            for (item, b) in zip(items, tabs.arrangedSubviews.compactMap { $0 as? SessionTab }) {
                let title = PanelViewController.tabTitle(item.parts, current: item.id == current)
                if b.attributedTitle != title { b.attributedTitle = title }
                b.toolTip = item.tip
                b.menu?.title = item.name
            }
            return
        }
        tabs.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, item) in items.enumerated() {
            let b = PanelViewController.tabButton(item.parts, tint: item.tint, tip: item.tip, index: i, current: item.id == current, target: self,
                                                  action: #selector(clicked(_:)), close: #selector(closeClicked(_:)), button: SessionTab(item.id, in: self))
            let menu = LiveMenu(title: item.name) { [weak self] in self?.host?.menu(for: item.id) ?? [] }
            menu.autoenablesItems = false
            b.menu = menu
            b.widthAnchor.constraint(greaterThanOrEqualToConstant: least).isActive = true
            tabs.addArrangedSubview(b)
        }
        fit()
    }

    override func layout() {
        super.layout()
        fit()
    }

    /// "+N" while the tabs don't fit, and the current one into view if it's another one or the row's width changed. By
    /// arithmetic: past the row's width each tab is `least` wide, and here the new ones aren't laid out yet.
    private func fit() {
        let n = CGFloat(items.count), over = n * step - tabs.spacing > bounds.width + 0.5
        if more.isHidden == over { (more.isHidden, revealed.width) = (!over, -1) }   // laid out again for it: into view then
        else if bounds.width > 0, revealed.id != current || revealed.width != bounds.width {
            revealed = (current, bounds.width)
            let clip = scroll.contentView, i = CGFloat(items.firstIndex { $0.id == current } ?? 0)
            let x = over ? min(max(clip.bounds.minX, i * step + least - room), i * step) : 0
            clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
            scroll.reflectScrolledClipView(clip)
        }
        count()
    }
    private var step: CGFloat { least + tabs.spacing }
    /// What the tabs have beside "+N".
    private var room: CGFloat { bounds.width - spacing - Self.moreWidth }
    private static let moreWidth: CGFloat = 40   // "+99": the same for any number, or a tab's edge would come and go with it

    @objc private func count() {
        guard !more.isHidden else { return }
        let x = scroll.contentView.bounds.minX
        let out = items.indices.filter { CGFloat($0) * step < x - 2 || CGFloat($0) * step + least > x + room + 2 }.count
        let title = "+\(max(out, 1))"
        if more.title != title { more.title = title }
        more.setAccessibilityLabel("All Tabs, \(out) out of sight")
    }

    private func button(_ id: UUID?) -> SessionTab? { tabs.arrangedSubviews.lazy.compactMap { $0 as? SessionTab }.first { $0.id == id } }

    @objc private func listTabs() {
        let menu = NSMenu()
        for item in items {
            let it = MenuAction.item("") { [weak self] in self?.host?.tabChosen(item.id) }
            let text = NSMutableAttributedString()
            for (n, (lead, title)) in item.parts.enumerated() {
                if n > 0 { text.append(NSAttributedString(string: "  │  ")) }
                if let lead { text.append(lead); text.append(NSAttributedString(string: " ")) }
                text.append(NSAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)]))
            }
            (it.attributedTitle, it.state) = (text, item.id == current ? .on : .off)
            menu.addItem(it)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.isFlipped ? more.bounds.maxY + 4 : -4), in: more)
    }

    // MARK: Rename

    /// The name field over a tab (tests answer it), and who waits for its end: the name, nil — as it was. Over the row,
    /// not in it: titles make the row anew meanwhile.
    private(set) var renaming: (field: NSTextField, done: (String?) -> Void)?
    var isRenaming: Bool { renaming != nil }

    func rename(_ id: UUID, from name: String, then done: @escaping (String?) -> Void) {
        endRename(nil)
        layoutSubtreeIfNeeded()
        guard let tab = button(id) else { return }
        tab.scrollToVisible(tab.bounds)
        let field = NSTextField(string: name), r = convert(tab.bounds, from: tab)
        (field.font, field.delegate) = (.systemFont(ofSize: NSFont.smallSystemFontSize), self)
        field.setAccessibilityLabel("Tab Name")
        let width = min(max(r.width, 160), bounds.width)
        field.frame = NSRect(x: max(0, min(r.minX, bounds.width - width)), y: r.midY - 11, width: width, height: 22)
        addSubview(field)
        renaming = (field, done)
        window?.makeFirstResponder(field)
    }

    func endRename(_ name: String?) {
        guard let (field, done) = renaming else { return }
        renaming = nil
        field.removeFromSuperview()
        done(name)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): endRename(renaming?.field.stringValue)
        case #selector(NSResponder.cancelOperation(_:)): endRename(nil)
        default: return false
        }
        return true
    }
    /// A click elsewhere, Tab: as it was.
    func controlTextDidEndEditing(_ n: Notification) { if n.object as? NSTextField === renaming?.field { endRename(nil) } }

    @objc private func clicked(_ b: NSButton) { if let t = b as? SessionTab { host?.tabChosen(t.id) } }   // VoiceOver's press
    @objc private func closeClicked(_ b: NSButton) { if let t = b.superview as? SessionTab { host?.closeTabs([t.id]) } }

    /// A tab dragged to `point` (in the window): it moves once the pointer is past a neighbour's middle. The frames read
    /// are laid out first: a title may have made the row anew since the last move.
    func drag(_ id: UUID, to point: NSPoint) {
        scroll.edgeScroll(point)
        layoutSubtreeIfNeeded()
        let all = tabs.arrangedSubviews, x = tabs.convert(point, from: nil).x
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }   // closed meanwhile
        let j = all.indices.filter { $0 != i && all[$0].frame.midX < x }.count
        if j != i { host?.moveTab(id, to: j) }
    }
}

/// A tab of a `TabStrip`: chosen on the release, unless it was dragged.
final class SessionTab: StripTab {
    let id: UUID
    private weak var strip: TabStrip?
    init(_ id: UUID, in strip: TabStrip) {
        (self.id, self.strip) = (id, strip)
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func mouseDown(with e: NSEvent) {
        guard let strip, let window else { return super.mouseDown(with: e) }
        if e.clickCount == 2 { strip.host?.tabDoubleClicked(id) }   // the first click chose it
        else if Self.track(e, in: window, moved: { strip.drag(self.id, to: $0) }) == nil { strip.host?.tabChosen(id) }
    }
    override func middleClicked() { strip?.host?.closeTabs([id]) }
}
