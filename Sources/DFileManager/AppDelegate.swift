import AppKit
import UserNotifications
import DFMCore
import SwiftTerm

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSTextFieldDelegate, NSWindowDelegate, NSToolbarDelegate {
    var window: NSWindow!   // set in tests
    var panels: [PanelViewController] = []   // set at launch (tests: their own)
    /// Servers a look (Services…, Containers…, Forward Port…, Run on Servers) logged in to, by key, until when their
    /// connection is kept for the next look though nothing shows them: its ControlPersist, as plain ssh keeps it.
    var looked: [String: Date] = [:]
    /// Services… (ServerServices.swift): what runs on a service now ("Restarting…"), by `serviceID` — its row says so,
    /// and its other changes wait — and what each server's list had typed and highlighted when it closed.
    var serviceRuns: [String: String] = [:]
    var servicesKept: [String: (query: String, id: String?)] = [:]
    /// What a server's lists counted when last read ("<key> services" → 10 units, 1 failed): its place shows them while
    /// a connection is up.
    var listCounts: [String: (n: Int, problems: Int)] = [:]
    var agents: AIAgents?   // outside agents over MCP: only while Settings ▸ AI allows them
    lazy var tools = ToolRunner(self)   // Tools: the library, what servers have, actions' runs
    var ops: OpsController!   // set once at launch (tests: their own)
    /// Report On's runs and history (Activity shows them). Tests: one with a folder of their own.
    lazy var reports = Reports(self)
    /// Move jobs an undo/redo started (across volumes): their own undo is registered already.
    var replayJobs: [FileJob] = []
    /// Synchronize's jobs not finished yet: the production log calls them "sync". Weak: one cancelled while queued never
    /// finishes, and its address may be another job's later.
    let syncJobs = NSHashTable<FileJob>.weakObjects()
    /// Copies the assistant started (a tool call the user let through): the production log says by whom.
    let aiJobs = NSHashTable<FileJob>.weakObjects()
    /// The last undo/redo's disk work: each waits for the one before (`afterUndoWork`).
    var undoWork: Task<Void, Never>?
    private var askpass: Askpass.Server?   // ssh's questions, asked in a sheet (`AskpassSheet`)
    var terminal: EmbeddedTerminal!   // set in tests
    /// A terminal link that opens nothing (`openLink`), and a web address's app after SwiftTerm's check (http(s) with
    /// a host, mailto). Tests: their own, on their own app.
    var linkRefused: @MainActor () -> Void = { TerminalGate.refused() }
    var openWeb: @MainActor (TerminalLinkRequest, String) -> Void = { r, link in r.openDefault(link) }
    private var split: NSSplitView!
    private var sidebarItem: NSSplitViewItem!
    /// The AI chat right of everything (⌃⌘I); its views are made the first time it shows.
    private(set) var aiPanel: AIPanel!
    private var aiItem: NSSplitViewItem!
    private var sidebarWidth: CGFloat = 200   // last width while shown, for the auto-hide rule
    private var sidebarAnimating = false   // the toggle's own window growth is no resize for the rule (B1)
    let sidebar = SidebarController()
    let search = HeaderSearch()
    private var splitController: NSSplitViewController!
    private var volumes: [Volume] = []
    var disks: [Disk] = []   // DiskArbitration's that Kermo may mount
    var diskWatch: DiskWatch?
    var volumeBusy: Set<String> = []   // mounting, unmounting, ejecting: mount points, and BSD names of those not mounted
    var configHosts: [String] = []   // ~/.ssh/config aliases
    private var sftpErrors: [String: String] = [:]   // ServerRow.key → its last failure, until any panel gets through
    private var sidebarRefresh: Task<Void, Never>?
    private var activeIndex = 0
    private var restoredDividers: [Double] = []   // the session's, till the panels are first laid out
    /// Where F5/F6 go: the panel that was active before this one (with 2 panels, simply the other one).
    private weak var target: PanelViewController?
    var quickViewOn = false
    /// Quick View next to a list follows the cursor row's log (⌘L there), not its status.
    var quickLog = false
    private let promptLabel = NSTextField(labelWithString: "")
    let cmdField = NSTextField(string: "")   // internal: tests
    /// ⌘E at the command line's right end, at rest: a click is the key.
    let cmdKey = NSButton(title: "", target: nil, action: nil)
    private var historyIndex = 0
    var commands: [Command] = []   // set in tests
    private(set) var keymap: [Shortcut: Command] = [:]
    let keyBar = KeyBarView()
    /// Narrowest main window: two 360 pt panels, and the key bar's six file actions plus "+N" (U4).
    static let minWidth: CGFloat = 720
    private var responderObservation: NSKeyValueObservation?
    let defaults = UserDefaults.standard
    var bookmarks: [String] = Config.noting(Config.loadEach("bookmarks.json", as: String.self))
    let tunnels = Tunnels()
    /// The editor's drafts, taken in main.swift before anything else (`HandOff`); nil: take them at the launch (tests).
    var drafts: Result<DraftStore.Opened, Error>?
    var savedServers: [SavedServer] = Config.noting(SavedServer.load()) {
        didSet {
            tunnels.sync(savedServers)   // a tunnel gone or changed: its port follows
            Task { await ServerLock.learn(again: true) }
            tools.monitor.reconcile()   // watching follows: Sites' addresses, a new title
        }
    }
    var serverPins: [String] = Config.noting(Config.loadEach("server-pins.json", as: String.self))   // addresses, in pin order
    var frecency: Frecency = Config.noting(Config.loadKeeping("frecency.json", as: Frecency.self)) ?? Frecency()
    var editorRecent: RecentFiles = Config.noting(Config.loadKeeping("editor-recent.json", as: RecentFiles.self)) ?? RecentFiles()   // Quick Open's
    lazy var searchFrecency = Self.searchFrecency(defaults)   // what the search's Recent lists
    private var visitsSinceSave = 0

    var active: PanelViewController { panels[activeIndex] }
    /// `active`, before the window has panels (a menu's ✓ asked at launch or in tests).
    var activePanel: PanelViewController? { panels.indices.contains(activeIndex) ? active : nil }
    var sidebarShown: Bool { sidebarItem?.isCollapsed == false }
    var aiChatShown: Bool { aiItem?.isCollapsed == false }
    var other: PanelViewController {
        panels[Self.targetIndex(active: activeIndex, previous: target.flatMap { t in panels.firstIndex { $0 === t } }, count: panels.count)]
    }
    /// Where F5/F6 go: the panel active before (`previous`) while it's there and isn't the active one, else the next to
    /// the right — with 2 panels, simply the other.
    static func targetIndex(active: Int, previous: Int?, count: Int) -> Int {
        if let p = previous, p != active { return p }
        return (active + 1) % count
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false   // AppKit's Show Tab Bar in View read as Kermo's tabs (D-125)
        applyConfig(reportProblems: false)
        GlobalKey.start(self)
        SFTP.password = { SSHPasswords.get($0) }
        SFTP.hasPassword = { SSHPasswords.has($0) }
        SFTP.sudoPassword = { SudoPasswords.password($0, wrong: $1) }
        SFTP.sudoPasswordKept = { SudoPasswords.known($0) }
        SFTP.sudoPasswordTaken = { SudoPasswords.taken($0, $1) }
        PanelViewController.toolsItem = { [unowned self] in toolsItem(for: $0) }
        PanelViewController.runItems = { [unowned self] in runItems($1, in: $0) }
        askpass = SSHAskpass.serve()
        AIAgents.apply(self)
        ServerLock.servers = { [unowned self] in savedServers }
        ServerCopies.upload = { [unowned self] c in await upload(c.url, to: c.path, on: c.target, c.state) }
        AuditLog.failed = { [unowned self] in active.flash($0, error: true) }
        Config.failed = { [unowned self] in active.flash($0, error: true) }
        ServerLock.relockOnScreenLockAndSleep()
        ServerLock.onRelock = { [unowned self] in
            tunnels.relock(savedServers)
            for s in savedServers where s.locked { looked[ServerRow.key(s.target)] = nil }   // a locked server's look ends with the lock
            if let terminal { terminal.giveUp(terminal.tabs) }   // the tries under way; a session that drops as the Mac wakes does come back
            releaseIdleServers()
        }
        tunnels.changed = { [unowned self] in
            refreshSidebar()
            refreshPortLists()
        }
        tunnels.say = { [unowned self] in active.flash($0, error: $1) }
        // Back from a locked screen or sleep: the tunnels that went off with it are named once (`relock`).
        let back: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated { if NSApp.isActive { (NSApp.delegate as? AppDelegate)?.tunnels.sayHeldNote() } }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: back)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: back)
        Masters.stopOnWake()
        Masters.stopOnNetworkChange()
        tools.monitor.ready = true   // watched servers log in now, the Keychain hooks set
        tools.monitor.reconcile()
        Task { _ = await Blocking.run { GitStatus.available } }   // runs xcode-select: not on the main thread at first use
        DispatchQueue.global(qos: .utility).async { TempCopies.sweep() }

        // Session: each panel's tabs (a server's parked: no connection without a click), the active one, the dividers.
        let session = Session.load(defaults)
        let showHidden = defaults.bool(forKey: "showHidden")
        panels = (0..<min(max(session.panels.count, 2), 4)).map { i in
            let p = session.panels.indices.contains(i) ? session.panels[i] : Session.Panel(tabs: [Session.Tab(path: "/")], index: 0)
            return PanelViewController(session: p.tabs, index: p.index, showHidden: showHidden)
        }
        panels.forEach(wire)
        activeIndex = min(max(session.active, 0), panels.count - 1)
        restoredDividers = session.dividers

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false   // closed while a viewer keeps the app alive: `window` must not dangle
        window.undoManager?.levelsOfUndo = 100   // each step holds its paths (and a move's jobs): not a whole day's worth
        window.title = "Kermo"
        ops = OpsController(window: window, historyDir: Config.dir) { [unowned self] in jobFinished($0) }
        ops.compare = { [unowned self] new, existing in await diff(new, existing, in: active, plain: true) }   // the copy's question waits meanwhile
        ops.onRetry = { [unowned self] in retryFailed($0, $1) }
        ops.onShow = { [unowned self] in showItem(on: $0, in: $1, select: $2) }
        ops.toolJobs = tools.jobs   // a long job still running since the last launch: followed again once its server is connected
        ops.reports = reports
        if ToolJobs.Notices.bundled {
            UNUserNotificationCenter.current().delegate = ToolJobs.clicks
            UNUserNotificationCenter.current().setNotificationCategories(ToolJobs.Notices.categories)
        }
        tools.monitor.menuBar = ToolsMenuBar(self)   // shown while something is watched
        DockTile.changed = { [unowned self] in tools.monitor.menuBar?.update(rows: false) }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.windowClosed() }
        }
        let toolbar = NSToolbar(identifier: "Main")   // after `ops`: it asks for the Activity button at once
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact   // one row: the title bar's height, plus room for the controls
        window.contentView = makeContent()
        applyTheme()
        window.setContentSize(NSSize(width: 1200, height: 750))
        window.center()
        window.contentMinSize.width = Self.minWidth
        window.setFrameAutosaveName("MainWindow")
        window.delegate = self
        applySidebarRule()
        setUpSidebar()
        setUpSearch()
        ToolsWindow.restore(self, session.tools ?? [])   // behind the main window, nothing connected for them
        // Open at Login with something watched: straight to the menu bar, no window (D-168); its menu brings the window.
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let quiet = atLogin && !tools.monitor.watched.isEmpty
        if !quiet { window.makeKeyAndOrderFront(nil) }
        window.makeFirstResponder(active.table)
        EditorHost.restore(drafts ?? Result { try DraftStore.open(Config.drafts) }, onServer: remoteEditing)   // its tabs and drafts; the window, if it was up
        updatePanelStates()
        updatePrompt()
        Task {   // a locked server's alias saved too must not listen unasked
            await ServerLock.learn()
            tunnels.startSaved(savedServers)
        }
        startUpdateChecks()
        if quiet { windowClosed() } else { NSApp.activate() }   // the menu bar alone, unless the editor or Tools came back up
        // The terminal eats control keys, so its commands (⌃O, ⌘T, ⌘W, ⌃⇥ …) are picked off here first.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] e in
            let handled = MainActor.assumeIsolated { () -> Bool in
                if let c = keymap[Shortcut(event: e)], let id = Self.editorPickOff(c.id, in: e.window) {   // ⌥⌘ / ⌃⌘ arrows, ⌃↩ / ⌃⇧↩, ⌥⇧⌘← →
                    if !(e.isARepeat && Self.editorTerminalKeys.values.contains(id)) { run(id) }   // a held ⌃⇧↩ runs one line, not each
                    return true
                }
                guard e.window === window else { return false }
                if terminal.hasFocus {
                    if terminal.handleKey(e) { return true }
                    if e.isARepeat, let c = keymap[Shortcut(event: e)], Self.editorTerminalKeys[c.id] != nil { return true }   // a held ⌃↩ from the editor, now here: once
                    if let c = keymap[Shortcut(event: e)], Self.takesFromTerminal(c.id, command: e.modifierFlags.contains(.command), inText: window.firstResponder is NSText) {   // ⌘1–4 too: back to a panel
                        run(Self.terminalBranches[c.id] ?? c.id)
                        return true
                    }
                }
                // ⌘↩ in the ⌘E field: with ⌘ it's a key equivalent, which the field editor never turns into insertNewline:.
                if commandLineFocused, Shortcut(event: e) == Shortcut("cmd+return") {
                    commandLineKey("cmdline.terminal")
                    return true
                }
                return e.keyCode == 53 && keyBar.unpin()   // ⎋ releases a layer a chip pinned
            }
            return handled ? nil : e
        }
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [unowned self] e in
            MainActor.assumeIsolated {
                keyBar.modifiersChanged(NSApp.keyWindow === window ? e.modifierFlags.intersection([.command, .option, .control, .shift]) : [])
            }
            return e
        }
        watchFocus()
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.updateMenuKeys() }   // a viewer in front: F3 is its key
        }
        if !configProblems.isEmpty { showError(JobErrorMessage(configProblems.joined(separator: "\n"))) }
        sayCutShortSaves()
        openPending()
    }

    /// At the end of the launch, after the editor's restore (no second "Untitled 1" beside it): what `kermo`, Finder or
    /// kermo:// asked for before.
    func openPending() {
        show(pendingOpen)
        pendingKermo.forEach { editorFromOutside(new: $0) }
        pendingKermo = []
    }

    /// Focus moving into a text field, the terminal or a panel enables / disables the bar's slots and the menu's keys.
    func watchFocus() {
        responderObservation = window.observe(\.firstResponder) { w, _ in
            MainActor.assumeIsolated { ((NSApp.delegate as? AppDelegate) ?? Self.watching.first { $0.window === w })?.focusMoved() }
        }
        Self.watching.removeAll { $0.window == nil }
        Self.watching.append(self)
    }
    /// Tests: an app delegate that isn't NSApp's, watched all the same.
    private static var watching: [AppDelegate] = []

    func focusMoved() {
        if terminal.hasFocus { terminalFocusedLast = true }
        else if let v = window.firstResponder as? NSView, v.isDescendant(of: cmdField) || panels.contains(where: { v.isDescendant(of: $0.view) }) {
            terminalFocusedLast = false   // the sidebar or the search field in between change nothing
        }
        keyBar.list = focusedKeys   // a text field's keys while it has the focus
        keyBar.render()
        cmdKey.isHidden = commandLineFocused || terminal.isFull   // there already, or none
        updateMenuKeys()
    }

    /// Where keys go: the terminal — while it covers the panels (⌃⇧O), or it had the focus last, as the active panel is
    /// the one that had it — else the panels, with the drawer open under them too.
    var terminalActive: Bool { terminal?.isShown == true && (terminal.isFull || terminalFocusedLast) }
    private var terminalFocusedLast = false

    // MARK: - Opening paths (`kermo`, Finder's Open With)

    private var pendingOpen: [URL] = []
    private var pendingKermo: [Bool] = []   // kermo://new (true) and kermo://show at launch

    /// Paths (`kermo`, Finder) to the panels; kermo:// to the editor, never to the panels or the main window.
    func application(_ application: NSApplication, open urls: [URL]) {
        let kermo = urls.filter { $0.scheme?.lowercased() == "kermo" }, files = urls.filter { $0.scheme?.lowercased() != "kermo" }
        let actions = kermo.compactMap(Self.kermoAction)
        if panels.isEmpty {   // at launch this comes before didFinishLaunching
            if !files.isEmpty { pendingOpen = files }
            pendingKermo += actions
            return
        }
        if !files.isEmpty { show(files) }
        actions.forEach { editorFromOutside(new: $0) }
    }

    /// First path in the active panel, second in the other one; a file opens its folder with the cursor on it.
    /// The main window comes forward with them, also when a viewer kept the app alive after it was closed.
    private func show(_ urls: [URL]) {
        let places = Array(zip(urls.filter(\.isFileURL).map(\.standardizedFileURL), [active, other]))
        pendingOpen = []
        bringBack(window)   // from the menu bar alone too
        Task {
            // Off the main thread: a path on a share that doesn't answer.
            let kinds = await Blocking.run(.userInitiated) { () -> [Bool?] in   // folder or not; nil: nothing there
                places.map { url, _ in
                    var isDir: ObjCBool = false
                    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) ? isDir.boolValue : nil
                }
            }
            for ((url, panel), isDir) in zip(places, kinds) {
                guard let isDir else { continue }
                if isDir { panel.navigate(to: url.path) }
                else { panel.navigate(to: url.deletingLastPathComponent().path, select: url.lastPathComponent) }
            }
        }
    }

    /// A save written into a file in place that a crash or a power cut stopped midway left the file's text from before
    /// it in `Editor.keptDir`: said at each launch until the copy is deleted.
    private func sayCutShortSaves() {
        let cut = Editor.cutShortSaves()
        guard !cut.isEmpty else { return }
        let names = cut.map { "“" + (Editor.keptOriginal($0) as NSString).abbreviatingWithTildeInPath + "”" }.joined(separator: ", ")
        let a = NSAlert()
        a.messageText = cut.count == 1 ? "A save was cut short" : "\(cut.count) saves were cut short"
        a.informativeText = "A save into \(names) didn't finish, so " + (cut.count == 1 ? "that file" : "those files") + " may be cut short. The text from "
            + "before that save is kept in " + (Editor.keptDir as NSString).abbreviatingWithTildeInPath + ". Delete a copy once you no longer need it."
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Show in Finder")
        Self.sheet(a, on: window) { if $0 == 1 { NSWorkspace.shared.activateFileViewerSelecting(cut.map { URL(fileURLWithPath: $0) }) } }
    }

    /// Window ▸ Main Window (⌘0) and `kermo`: back to the panels from a viewer or editor, or after closing them.
    @objc func showMainWindow(_ sender: Any?) { window.makeKeyAndOrderFront(nil) }

    func applicationDidResignActive(_ notification: Notification) { keyBar.reset() }
    func applicationDidBecomeActive(_ notification: Notification) { tunnels.sayHeldNote() }

    func applicationWillTerminate(_ notification: Notification) {
        saveSession()   // the cursors, the active panel, the dividers: none of them saves it as it changes
        saveTerminal()   // the shells' folders: most don't tell a `cd`
        Config.save("frecency.json", frecency)
        tools.monitor.closing()   // the history's last slots
        tunnels.stopAll()   // first: a client connecting now would start a login
        askpass?.stop()   // a login still asking falls back to the dialog
        agents?.stop()
        terminal?.retries.values.forEach { $0.cancel() }   // a login under way would outlive the app
        // No logged-in connection outlives the app. All at once: each may take up to `SFTP.stopWait`.
        let masters = Array(SFTP.masterTargets)
        DispatchQueue.concurrentPerform(iterations: masters.count) { SFTP.stopMaster(masters[$0], now: true) }
        Shell.terminateAll()   // nor does a `tail -f` in an output window
        ArchiveIndex.discardLiveStaging()   // after tar is gone: an extract cut short leaves no hidden copy behind
        ServerCopies.quit()   // the server files' copies on the server go; the others are kept
        TempCopies.remove(TextCopies.dir)
        Editor.comparisons.forEach(TempCopies.remove)   // Compare's copies of drafts
        SFTP.removeControlDir()   // after the masters and tunnels: their sockets and the askpass script are in it
        Config.flush()   // the session, frecency and the last production lines are on disk before the app goes
    }

    /// What quitting would lose — unsaved editors, running copies, SSH sessions, programs in shells: one
    /// confirmation for all of it (⌘Q and closing the last window). Then the editor's drafts go on the disk itself
    /// before Kermo does (off the main thread: `.terminateLater`, answered on every way out).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitting {   // a second ⌘Q while the drafts are written: the first one goes on, and says so
            if let h = EditorHost.shared, let a = h.active { h.reveal(a); a.flash("Writing the drafts before Kermo quits…") }
            return .terminateCancel
        }
        guard confirmQuit() else { return .terminateCancel }
        guard EditorHost.shared?.drafts != nil else { return .terminateNow }
        quitting = true
        Task {
            let go = await finishQuit()
            quitting = false
            if !go { quitConfirmed = false }
            Self.replyToQuit(go)
        }
        return .terminateLater
    }
    private(set) var quitting = false
    /// Tests answer for AppKit, which waits for it after `.terminateLater`.
    static var replyToQuit: @MainActor (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }

    /// The editor's last drafts, on the disk itself. One that can't be written asks: Show Editor, Quit Anyway (its
    /// changes lost) or Cancel — no quiet timeout. False: Kermo stays.
    func finishQuit() async -> Bool {
        guard let host = EditorHost.shared else { return true }
        guard let why = await host.commit(durable: true) else {
            // A server draft's copy kept after a failed upload: its text is in the draft now, so the launch sweep may take it.
            for e in host.docs where e.server != nil { e.url.map { TempCopies.unkeep($0.deletingLastPathComponent().path) } }
            return true
        }
        let lost = host.docs.filter { $0.isEdited && $0.draftFailed != nil }
        guard !lost.isEmpty else { return true }
        var c = Confirm("Quit Kermo?", action: "Quit Anyway")
        c.items = lost.map { Confirm.Item(name: "“\($0.name)” — its draft couldn't be saved (\(why)): quitting loses its changes") }
        (c.others, c.irreversible) = (["Show Editor"], true)
        switch Self.answering.map({ $0(c.title, c.buttons, c.buttons.count - 1) }) ?? Self.modal(c.alert()) {
        case 0: return true
        case 1: host.reveal(lost[0]); return false
        default: return false
        }
    }

    /// Another window (viewer, editor) keeps the app alive: the main window just hides and sessions go on. So does the
    /// global shortcut, before the quit question (an answer here for nothing would let ⌘Q later go unasked).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.windows.contains { Self.keepsAlive($0, besides: sender) } || !tools.monitor.watched.isEmpty   // watching: to the menu bar
            || GlobalKey.current != nil || confirmQuit()
    }
    /// One in the Dock counts too: it isn't visible, the app lives on with it — and the quit question, answered here
    /// for nothing, was never asked again: ⌘Q later lost its unsaved text unasked.
    static func keepsAlive(_ w: NSWindow, besides sender: NSWindow) -> Bool {
        w !== sender && (w.isVisible || w.isMiniaturized) && w.canBecomeMain
    }

    private var quitConfirmed = false
    private func confirmQuit() -> Bool {
        guard !quitConfirmed else { return true }
        var lost: [String] = []
        let unsaved = Editor.unsaved
        if !unsaved.isEmpty { lost.append("Unsaved changes: " + unsaved.joined(separator: ", ")) }
        if let n = ops?.pending, n > 0 {
            lost.append("\(n) file operation\(n == 1 ? "" : "s") running or queued (a copy to a server stops part way)")
        }
        if RemoteEdit.uploading > 0 { lost.append("Edited server text still uploading (its text is kept on this Mac)") }
        let notUp = ServerCopies.unsynced.filter { $0.pending == 0 }   // still uploading: said above
        if !notUp.isEmpty { lost.append("Saved in another app, not on the server: " + notUp.map { "“\($0.url.lastPathComponent)” (kept in \($0.dir))" }.joined(separator: ", ")) }
        let editing = ServerCopies.editing
        if !editing.isEmpty {
            lost.append("Edited in another app: " + editing.map { "“\($0.url.lastPathComponent)”" }.joined(separator: ", ") + " — saves after quitting don't reach the server")
        }
        lost += Config.unsaved.map { "Settings not saved: \($0)" }
        if let busy = Shell.busy { lost.append(busy) }
        if let note = reports.quitNote { lost.append(note) }
        if let note = tunnels.quitNote() { lost.append(note) }
        for b in terminal.tabs.compactMap(\.busyWith) where !lost.contains(b) { lost.append(b) }   // two panes on one server: one line
        guard !lost.isEmpty else { return true }
        // App-modal: it's about the whole app, and there may be no main window to put a sheet on (closing it asks).
        var c = Confirm("Quit Kermo?", action: "Quit")
        (c.items, c.note, c.irreversible) = (lost.map { Confirm.Item(name: $0) }, "All of this ends.", true)
        quitConfirmed = (Self.answering.map { $0(c.title, c.buttons, c.buttons.count - 1) } ?? Self.modal(c.alert())) == 0
        return quitConfirmed
    }

    /// A server nothing shows any more (no panel tab, no running SSH tab, not connecting) keeps no logged-in
    /// connection: closing its last session closes that too, instead of ControlPersist's 10 minutes — unless a look
    /// used it lately (`looked`): the next look, a minute later, needn't log in again (a password asked again).
    func releaseIdleServers() {
        let idle = idleServers(SFTP.masterTargets)
        guard !idle.isEmpty else { return }
        DispatchQueue.global().async { for t in idle { SFTP.stopMaster(t, now: false) } }
    }

    /// Of `masters`, the connections `releaseIdleServers` ends.
    func idleServers(_ masters: Set<SFTPTarget>, now: Date = Date()) -> [SFTPTarget] {
        looked = looked.filter { $0.value > now }
        let inUse = Set(panels.flatMap { $0.heldServers + [$0.connecting].compactMap { $0 } }.map(ServerRow.key)
                        + (terminal?.tabs ?? []).filter { $0.exitStatus == nil || $0.retrying }.compactMap(\.target).map(ServerRow.key))   // starting or running
            .union(tunnels.inUse)   // else the next client would log in again
            .union(tools.monitor.inUse)   // a watched server stays connected, locked or not (decision 23); a live tab's too
            .union(looked.keys)
        return masters.filter { !inUse.contains(ServerRow.key($0)) }
    }

    /// A look logged in to `t`'s server (or rode its connection): kept for its ControlPersist from now.
    func noteLook(_ t: SFTPTarget) { looked[ServerRow.key(t)] = Date().addingTimeInterval(TimeInterval(t.persist ?? 600)) }

    private func recordVisit(_ path: String) {
        frecency.visit(path)
        visitsSinceSave += 1
        if visitsSinceSave >= 20 {
            visitsSinceSave = 0
            Config.save("frecency.json", frecency)
        }
    }

    private(set) var configProblems: [String] = []

    /// Where keymap.json is (tests: a folder of their own).
    static var keymapDir = Config.dir
    static var keymapPath: String { (keymapDir as NSString).appendingPathComponent("keymap.json") }

    /// keymap.json: a command's id → its keys; empty when there's none. Throws when it's there and can't be read.
    static func readKeymap() throws -> [String: [String]] {
        try Config.contents(keymapPath).map { try JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
    }

    /// The registry's commands with keymap.json's keys: an entry replaces all of a command's keys, and a key it gives
    /// away leaves the command it was a default of. Also every key's command, the entries (with the keys they
    /// replaced) and what's wrong in them. Reload Config and Settings ▸ Keys both go through here.
    static func bind(_ defaults: [Command], _ file: [String: [String]])
        -> (commands: [Command], keymap: [Shortcut: Command], overrides: [(id: String, keys: [Shortcut], was: [Shortcut])], problems: [String]) {
        var cmds = defaults
        var problems: [String] = []
        var overrides: [(id: String, keys: [Shortcut], was: [Shortcut])] = []
        for (id, specs) in file.sorted(by: { $0.key < $1.key }) {
            guard let i = cmds.firstIndex(where: { $0.id == id }) else { problems.append("keymap.json: unknown command “\(id)”"); continue }
            let was = cmds[i].keys
            cmds[i].keys = specs.compactMap { spec in
                guard let k = Shortcut(spec) else { problems.append("keymap.json: \(id): bad key “\(spec)”"); return nil }
                return k
            }
            overrides.append((id, cmds[i].keys, was))
        }
        let overridden = Set(overrides.map(\.id))
        var map: [Shortcut: Command] = [:]
        for c in cmds where !overridden.contains(c.id) {
            for k in c.keys {
                precondition(map[k] == nil, "default \(k.display) bound to both \(map[k]!.id) and \(c.id)")
                map[k] = c
            }
        }
        for c in cmds where overridden.contains(c.id) { for k in c.keys { map[k] = c } }
        for i in cmds.indices { cmds[i].keys = cmds[i].keys.filter { map[$0]?.id == cmds[i].id } }
        return (cmds, map, overrides, problems)
    }

    /// Builds commands with keymap.json overrides applied (user bindings win over defaults) and rebuilds menus.
    func applyConfig(reportProblems: Bool) {
        var file: [String: [String]] = [:], problems: [String] = []
        do { file = try Self.readKeymap() } catch { problems.append("keymap.json: \(error.localizedDescription)") }
        let bound = Self.bind(makeCommands(), file)
        problems += bound.problems + tools.reload()
        let (cmds, overrides) = (bound.commands, bound.overrides)
        commands = cmds
        keymap = bound.keymap
        keyBar.reload(cmds)
        window?.toolbar?.items.first { $0.itemIdentifier == Self.editorButtonID }?.toolTip = editorTip
        showCmdKey()
        refreshSidebar()   // section headers show keys
        let menu = installMenu()
        let fixed = Self.fixedKeys(menu)
        problems += overrides.flatMap { Self.keymapProblems($0.id, $0.keys, was: $0.was, fixed: fixed) }
        if let g = GlobalKey.current, let c = keymap[g], !overrides.contains(where: { $0.id == c.id }) {   // its own key back (an entry deleted)
            problems += GlobalKey.clash([g]).map { ["keymap.json: \(c.id): " + $0] } ?? []
        }
        if reportProblems, let p = reloadServers() { problems.append(p) }   // a hand edit (D-044)
        configProblems = Config.unreadable + problems   // the state files' once, at launch
        Config.unreadable = []
        if reportProblems {
            if problems.isEmpty { active.flash("Config reloaded") } else { showError(JobErrorMessage(problems.joined(separator: "\n"))) }
        }
    }

    /// What's wrong with keymap.json's keys for one command (`was`: its defaults). Edit Keymap… once wrote every default
    /// into the file, ⌘⌥D and ⌘M among them: those never fire. Nor does a key of the menu bar's own items (`fixed`): the
    /// menu takes it first, also where the item is disabled (AppKit then runs nothing). ⌘A and ⌘F there do Mark All and
    /// Search Files in a panel, so taking them from those two doesn't move them either.
    static func keymapProblems(_ id: String, _ keys: [Shortcut], was: [Shortcut], fixed: [Shortcut: String]) -> [String] {
        keys.compactMap { k in k.takenByMacOS.map { "keymap.json: \(id): \(k.display) never arrives — macOS takes it first (\($0))" } }
            + (GlobalKey.clash(keys).map { ["keymap.json: \(id): " + $0] } ?? [])
            + fixed.filter { keys.contains($0.key) != was.contains($0.key) }.map { "keymap.json: \(id): \($0.key.display) stays \($0.value)" }.sorted()
    }

    /// The menu bar's own keys (Edit ▸ Copy ⌘C, Window ▸ Main Window ⌘0 …), not the registry's or those macOS takes, as
    /// keymapProblems words them: "Edit ▸ Select All's, which in a panel does Mark All".
    static func fixedKeys(_ menu: NSMenu) -> [Shortcut: String] {
        let inPanel = [#selector(NSResponder.selectAll(_:)): "Mark All", #selector(NSResponder.performTextFinderAction(_:)): "Search Files"]
        var out: [Shortcut: String] = [:]
        for m in menu.items.compactMap(\.submenu) {
            for it in m.allItems where it.action != #selector(menuCommand(_:)) {
                guard let k = Shortcut(menuItem: it), k.takenByMacOS == nil else { continue }
                out[k] = "\(m.title) ▸ \(it.title)'s" + (it.action.flatMap { inPanel[$0] }.map { ", which in a panel does \($0)" } ?? "")
            }
        }
        return out
    }

    /// A key of a document window's, with what pressing it does: F1 over the window lists them, its key bar shows and
    /// runs them.
    struct KeyRow {
        let section: String, title: String, key: String
        let run: @MainActor () -> Void
        var label: String { title.replacingOccurrences(of: "…", with: "") }   // the bar's word: the menu's, without "…"
    }

    /// Over a viewer, an editor or an output window: its own keys, then the menu bar's that work there (Edit ▸ Copy ⌘C,
    /// Close Window ⌘W …), menu by menu, the app's last.
    func keyRows(over w: NSWindow, menu: NSMenu) -> [KeyRow] {
        var out = Viewer.keys(of: w) ?? Editor.keys(of: w) ?? OutputWindow.keys(of: w) ?? SyncWindow.keys(of: w) ?? []
        let menus = menu.items.compactMap(\.submenu)
        for m in menus.dropFirst() + menus.prefix(1) {
            for it in m.allItems {
                guard it.action == #selector(menuCommand(_:)) else {
                    // Not the system's fn ones (Start Dictation, Emoji & Symbols): a key here is one Shortcut can say.
                    if !it.keyEquivalentModifierMask.contains(.function), let k = Shortcut(menuItem: it), let action = it.action, Self.works(it, in: w) {
                        out.append(KeyRow(section: m.title, title: it.title, key: k.display) { NSApp.sendAction(action, to: it.target, from: it) })
                    }
                    continue
                }
                guard validateMenuItem(it), let id = it.representedObject as? String, let k = commands.first(where: { $0.id == id })?.keys.first else { continue }
                out.append(KeyRow(section: m.title, title: it.title, key: k.display) { [unowned self] in run(id) })   // the one key the menu has
            }
        }
        return out
    }

    /// Whether a menu bar item of AppKit's (Save, Copy, Minimize…) does something in `w`: someone along the window's
    /// responder chain — then the window, its delegate, the app, the app's delegate — takes it, and doesn't grey it out.
    /// Save is the editor's, not the viewer's; Paste needs a text that can be typed in.
    static func works(_ it: NSMenuItem, in w: NSWindow) -> Bool {
        guard let target = target(of: it, in: w) else { return false }
        if let v = target as? NSMenuItemValidation { return v.validateMenuItem(it) }
        if let v = target as? NSUserInterfaceValidations { return v.validateUserInterfaceItem(it) }
        return true
    }

    /// Who takes `it`'s action in `w` (`works`): its target, else the first along that chain.
    static func target(of it: NSMenuItem, in w: NSWindow) -> AnyObject? {
        guard let action = it.action else { return nil }
        if let t = it.target { return t.responds(to: action) ? t : nil }
        var chain: [AnyObject] = []
        var r: NSResponder? = w.firstResponder
        while let x = r { chain.append(x); r = x.nextResponder }
        chain += [w, w.delegate, NSApp, NSApp.delegate].compactMap { $0 as AnyObject? }
        return chain.first { $0.responds(to: action) }
    }

    /// F1 over a document window: `keyRows`, by section.
    func keySections(over w: NSWindow, menu: NSMenu) -> [KeyHelp.Section] {
        keyRows(over: w, menu: menu).reduce(into: []) { out, r in
            if out.last?.title == r.section { out[out.count - 1].rows.append((r.title, r.key)) } else { out.append((r.section, [(r.title, r.key)])) }
        }
    }

    private func saveSession() { session.save(defaults) }
    private var savedTerminal: EmbeddedTerminal.SavedTabs?
    /// The terminal's tabs; for a Kermo before 2.6 its SSH ones alone, before 1.4 one a tab.
    private func saveTerminal() {
        guard let saved = terminal?.savedTabs, saved != savedTerminal else { return }   // asked at each new title
        savedTerminal = saved
        defaults.set(try? JSONEncoder().encode(saved), forKey: "terminalTabs")
        defaults.set(try? JSONEncoder().encode(saved.ssh), forKey: "terminalGroups")
        defaults.set(try? JSONEncoder().encode(saved.ssh.flatMap(\.panes)), forKey: "sshTabs")
    }

    /// What a restart brings back.
    var session: Session {
        let w = split?.bounds.width ?? 0
        return Session(panels: panels.map { Session.Panel(tabs: $0.sessionTabs, index: $0.tabIndex) }, active: activeIndex,
                       dividers: w > 0 ? panels.dropLast().map { Double($0.view.frame.maxX / w) } : [], tools: ToolsWindow.saved(self))
    }

    /// Something watched: Kermo stays in the menu bar (decision 2); the global shortcut on: in the Dock (decision 8).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { tools.monitor.watched.isEmpty && GlobalKey.current == nil }

    /// Dock click with the main window closed (a viewer kept the app alive), or Kermo opened again from the menu bar
    /// alone: bring it back — a moment later, and not for a notification's click, which brings a reopen too (S1) and
    /// shows its own window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in
            if !window.isVisible, Date().timeIntervalSince(ToolJobs.Clicks.at) > 1 { bringBack(window) }
        }
        return true
    }

    // MARK: - Panels (2–4)

    func wire(_ panel: PanelViewController) {   // internal: tests wire their panels as the app does
        panel.hiddenColumns = hiddenColumns
        panel.onHiddenColumns = { [unowned self] in hiddenColumns = $0 }
        panel.keyFor = { [unowned self] id in commands.first { $0.id == id }?.keys.first?.display }
        panel.onOpenInOther = { [unowned self, unowned panel] dir, server in   // the active panel's other; from another panel, the active one
            let to = panel === active ? other : active
            if let server { to.loadRemote(server, dir: dir, select: nil) } else { to.navigate(to: dir) }
        }
        panel.onFocus = { [unowned self, unowned panel] in activate(panel) }
        panel.onCommandKey = { [unowned self] in runKey($0) }
        panel.onCommand = { [unowned self] in run($0) }
        panel.onCursorChange = { [unowned self, unowned panel] in
            if quickViewOn && panel === active { showQuickView() }
            if panel.list != nil && panel === active { keyBar.list = focusedKeys }   // the row's keys
        }
        panel.onListKey = { [unowned self, unowned panel] in listKey($0, in: panel) }
        panel.onPlace = { [unowned self, unowned panel] t, row in showPlace(t, in: panel, select: row) }
        panel.onListMenu = { [unowned self, unowned panel] menu in panel.list.map { fillListMenu(menu, $0) } }
        panel.onListChange = { [unowned self, unowned panel] in
            guard panel === active else { return }
            updateMenuKeys()   // the keys its rows take leave the menu
            keyBar.list = focusedKeys
        }
        panel.onQuickTab = { [unowned self, unowned panel] in if quickViewOn && panel === other { showQuickView() } }
        panel.onTransfer = { [unowned self] items, side, dir, move in
            enqueueTransfer(items.paths, from: items.from, to: dir, on: side, name: nil, move: move)
        }
        panel.onSessionsChange = { [unowned self] in
            refreshSidebar()
            releaseIdleServers()
        }
        panel.onGone = { [unowned self] in forgetGone([$0]) }
        panel.onGitChange = { [unowned self, unowned panel] in if panel === active { updateGitRow() } }
        panel.onAddress = { [unowned self, unowned panel] in connect($0, panel: panel) }
        panel.onRemoteResult = { [unowned self] target, error in
            guard sftpErrors[ServerRow.key(target)] != error else { return }
            sftpErrors[ServerRow.key(target)] = error
            refreshSidebar()
        }
        panel.onPathChange = { [unowned self, unowned panel] in
            saveSession()
            updatePrompt()
            updateMenuKeys()   // a list's row keys taken off the menu, or given back
            if let l = panel.list, !(l.source is PlaceSource) {   // its server's overview opens on it next time
                var last = defaults.dictionary(forKey: "placeLastList") ?? [:]
                last[ServerRow.key(l.source.target.asUser)] = l.source.title
                defaults.set(last, forKey: "placeLastList")
            }
            if panel.remote == nil && panel.parked == nil && panel.list == nil { recordVisit(panel.path) }   // a parked tab's folder isn't on screen, nor a list's
            // Frequent re-ranks a moment later, so the list doesn't jump while you're browsing.
            sidebarRefresh?.cancel()
            sidebarRefresh = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { self?.refreshSidebar() }
            }
        }
    }

    func activate(_ panel: PanelViewController) {
        guard let i = panels.firstIndex(where: { $0 === panel }), i != activeIndex else { return }
        if quickViewOn {   // the preview panel can't become the active one
            (quickViewOn, quickLog) = (false, false)
            panels.forEach { $0.setQuickView(false) }
        }
        target = active
        activeIndex = i
        updatePanelStates()
        updatePrompt()
        updateMenuKeys()
    }

    private func updatePanelStates() {
        for p in panels {
            p.isActive = p === active
            p.isTarget = panels.count > 2 && p === other
        }
    }

    /// Tab: next panel, left to right.
    func focusNext() { window.makeFirstResponder(panels[(activeIndex + 1) % panels.count].table) }

    func focusPanel(_ i: Int) {
        guard panels.indices.contains(i) else { return NSSound.beep() }
        showPanels()   // from the terminal over them (⌃⇧O): back into its drawer
        window.makeFirstResponder(panels[i].table)
    }

    /// New panel right of the active one, on the same folder.
    func addPanel() {
        guard panels.count < 4 else { return active.flash("Four panels at most") }
        let p = PanelViewController(tabs: [active.path], index: 0, showHidden: defaults.bool(forKey: "showHidden"))
        wire(p)
        panels.insert(p, at: activeIndex + 1)
        split.insertArrangedSubview(p.view, at: activeIndex + 1)
        equalizePanels()
        window.makeFirstResponder(p.table)
        saveSession()
        applySidebarRule()
    }

    func closePanel() {
        guard panels.count > 2 else { return active.flash("Two panels at least") }
        if quickViewOn { toggleQuickView() }
        let closing = active, next = other
        panels.removeAll { $0 === closing }
        closing.shutdown()
        closing.view.removeFromSuperview()
        activeIndex = panels.firstIndex { $0 === next }!
        target = nil
        equalizePanels()
        window.makeFirstResponder(next.table)
        updatePanelStates()
        updatePrompt()
        saveSession()
        applySidebarRule()
        refreshSidebar()        // its server tabs are gone: not shown open any more,
        releaseIdleServers()    // nor their connections kept 10 minutes for nobody
    }

    /// Even widths; at launch, the dividers where they were (`restoredDividers`).
    private func equalizePanels() {
        let saved = restoredDividers
        restoredDividers = []
        DispatchQueue.main.async { [self] in
            for (i, f) in Session.dividers(saved, panels: panels.count).enumerated() { split.setPosition(split.bounds.width * f, ofDividerAt: i) }
        }
    }

    // MARK: - Sidebar

    /// ⌃⌘S / toolbar button: the user's choice, remembered. Shown on a cramped window, it stays until the next resize.
    func toggleSidebar() {
        let show = sidebarItem.isCollapsed
        defaults.set(show, forKey: "sidebarVisible")
        collapseSidebar(!show, animated: true)
    }

    /// Hidden while it has the keys, the outline resigns to the window and they go nowhere: back to the panel first.
    private func collapseSidebar(_ hide: Bool, animated: Bool) {
        if hide, sidebar.hasFocus { sidebar.onLeave?() }
        if hide { sidebar.card.hide() }
        guard animated else { sidebarItem.isCollapsed = hide; return }
        sidebarAnimating = true
        NSAnimationContext.runAnimationGroup { _ in sidebarItem.animator().isCollapsed = hide } completionHandler: { [self] in
            MainActor.assumeIsolated { sidebarAnimating = false }
        }
    }

    /// ⌃⇧S: the keys go to the sidebar (shown if hidden); ⎋ there brings them back.
    func focusSidebar() {
        if sidebarItem.isCollapsed { toggleSidebar() }
        sidebar.focus()
    }

    /// Not while the toggle animates: showing the sidebar grows the window frame by frame, and collapsing it midway
    /// leaves the split view's size pin on the panels — the window then can't change its width (B1).
    private func applySidebarRule() {
        guard !sidebarAnimating, defaults.object(forKey: "sidebarVisible") as? Bool ?? true else { return }
        if !sidebarItem.isCollapsed { sidebarWidth = sidebar.view.frame.width }
        let ai = aiChatShown ? aiPanel.view.frame.width : 0   // the chat takes its width from the panels' too
        let hide = SidebarRule.autoHidden(windowWidth: window.frame.width - ai, sidebarWidth: sidebarWidth, panels: panels.count,
                                          hidden: sidebarItem.isCollapsed)
        if hide != sidebarItem.isCollapsed { collapseSidebar(hide, animated: false) }
    }

    func windowDidResize(_ notification: Notification) { applySidebarRule() }

    /// ⌃⌘I: shown and focused; from the chat itself, hidden. From the editor: the main window with the chat. The
    /// toolbar's ✨ (`focusFirst` false) only shows and hides it.
    func toggleAIChat(focusFirst: Bool = true) {
        if focusFirst, aiChatShown, !aiPanel.hasFocus || NSApp.keyWindow !== window {
            window.makeKeyAndOrderFront(nil)
            return aiPanel.focus()
        }
        if aiChatShown {
            if aiPanel.hasFocus { window.makeFirstResponder(active.table) }
            return setAIChat(shown: false)
        }
        window.makeKeyAndOrderFront(nil)
        setAIChat(shown: true)
        aiPanel.focus()
    }

    /// The chat shown or hidden, and remembered — the keys stay where they are.
    func setAIChat(shown: Bool) {
        if shown { aiPanel.build() }
        aiItem.isCollapsed = !shown
        defaults.set(shown, forKey: "aiChatShown")
        applySidebarRule()
    }

    /// ⇧⌘I: what is selected where the keys are, as a chip in the chat — an output window's selection (else its
    /// text); the editor window's selection (else its document); the terminal's (else the command ⌘↑ went to, or the last, with its output); from the chat's field,
    /// where the user selected last; a panel's marked items (else its cursor's). Taken before the chat shows: showing
    /// it narrows the terminal, which drops its selection and marks.
    func addToChat() {
        var found: [() async -> AIPanel.Context] = []
        if let o = OutputWindow.keyed {
            found = [o.toChat()].compactMap { $0 }
        } else if let h = editorKey, let e = h.active {
            let c = AIPanel.selection(e) ?? AIPanel.document(e)
            found = [{ c }]
        } else if aiPanel.hasFocus {
            found = [aiPanel.selectionNow()].compactMap { $0 }
        } else if terminalActive, let tab = terminal.current {
            let text = tab.view.getSelection().flatMap { $0.isEmpty ? nil : ($0, "Selection") } ?? tab.view.commandWithOutput().map { ($0, "Command") }
            found = [text.map { t in { await AIPanel.terminal(tab, t.0, what: t.1) } }].compactMap { $0 }
        } else if !(window.firstResponder is NSText) {
            found = aiPanel.marked(active).map { c in { c } }
        }
        guard AISettings.ready(defaults) else { return aiPanel.add([]) }   // "Use your own AI": nothing taken further, no `ssh -G`
        guard !found.isEmpty else { return NSSound.beep() }
        Task {
            var made: [AIPanel.Context] = []
            for f in found { made.append(await f()) }
            aiPanel.add(made)
        }
    }

    /// A terminal's text, taken now, into the chat once where it's from is known (`learnedOrigin`) — with the question
    /// (`explain`).
    private func toChat(_ tab: EmbeddedTerminal.Tab, _ text: String, what: String, explain: Bool = false) {
        guard AISettings.ready(defaults) else { return aiPanel.add([]) }   // "Use your own AI": no `ssh -G`
        Task {
            let c = await AIPanel.terminal(tab, text, what: what)
            if explain { self.explain([c]) } else { aiPanel.add([c]) }
        }
    }

    /// «⋯» Add Command and Output to Chat: the command ⌘↑ went to, else the last that printed, with its output.
    func addCommandToChat() {
        guard terminal.isShown, let tab = terminal.current, let text = tab.view.commandWithOutput() else { return NSSound.beep() }
        toChat(tab, text, what: "Command")
    }

    // MARK: ✨ Explain (task 23 PR 6b)

    /// ✨ shows where something failed (`AISettings.explains`).
    var explains: Bool { AISettings.explains(defaults) }

    /// ✨ Explain clicked — by a terminal's failed command, a config check, an output window, a service, a Monitor
    /// alert: Kermo in front with the chat, what failed attached, "Why did this fail?" in the field. Nothing goes until ↩.
    func explain(_ found: [AIPanel.Context]) {
        if let seen = Self.explaining { return seen(found) }
        bringBack(window)
        if !aiChatShown { setAIChat(shown: true) }
        aiPanel.explain(found)
    }
    /// Tests: what a ✨ would attach (their app has no chat).
    static var explaining: (@MainActor ([AIPanel.Context]) -> Void)?

    /// Make with AI… (New Tool…): the chat with Kermo's tool format attached and "Make a Kermo tool …" in its field,
    /// for the user to say what it's for — nothing goes until ↩. The answer's tool opens as a draft (`ToolEditor.draft`).
    func makeTool(named name: String) {
        bringBack(window)
        if !aiChatShown { setAIChat(shown: true) }
        aiPanel.explain([AIPanel.toolFormat], asking: "Make a Kermo tool “\(name)” that ")
        aiPanel.focus()
    }

    /// «⋯» Explain Last Command: as Add Command and Output to Chat, with the question — whatever its exit, which a
    /// shell seldom tells. Without the AI: the chat's "Use your own AI".
    func explainLastCommand() {
        guard terminal.isShown, let tab = terminal.current, let text = tab.view.commandWithOutput() else { return NSSound.beep() }
        toChat(tab, text, what: "Command", explain: true)
    }

    /// A command its shell said failed: ✨ by it, its chip from where it ran as known now — an `ssh` there may be gone by
    /// the click.
    private func commandFailed(_ tab: EmbeddedTerminal.Tab, _ text: String, show: @escaping DropTerminalView.ShowExplain) {
        Task {
            let c = await AIPanel.terminal(tab, text, what: "Command")
            show { [weak self] in self?.explain([c]) }
        }
    }

    /// Settings › AI changed (a key, the provider, the ✨ row): the terminal watches its commands' ends only while ✨ shows.
    func aiChanged() { terminal?.watchesExits = explains }

    /// A terminal tab's selection made (or gone): "✨ Add to Chat" by it while the AI is set up; the chat's Follow.
    private func terminalSelected(_ tab: EmbeddedTerminal.Tab) {
        aiPanel.selected(tab)
        let shows = tab.view.selectionActive && AISettings.ready(defaults)   // the Keychain's word only for a selection
        let key = shows ? commands.first { $0.id == "ai.add" }?.keys.first.map { "  " + $0.display } ?? "" : ""
        tab.view.showChatButton(shows ? "Add to Chat" + key : nil) { [weak self, weak tab] in
            guard let self, let tab, let text = tab.view.getSelection(), !text.isEmpty else { return }
            toChat(tab, text, what: "Selection")
        }
    }

    /// The search (⇧⌘P, F9, the toolbar's button), over the main window.
    @discardableResult
    func palette() -> Picker {
        search.focus(over: window) { [unowned self] source, q, id, rows in openInOther(source, query: q, select: id, rows: rows) }
    }

    func setUpSearch() {   // internal: tests
        search.onClick = { [unowned self] in run("app.palette") }
        search.results = { [unowned self] q, flag in
            let fav = bookmarks.map { SearchHit(title: Bookmark.title($0), subtitle: ($0 as NSString).abbreviatingWithTildeInPath, detail: "favorite", target: .folder($0)) }
            let freq = frecency.ranked().filter { !bookmarks.contains($0) }.prefix(300).map {
                SearchHit(title: Self.folderName($0), subtitle: ($0 as NSString).abbreviatingWithTildeInPath, target: .folder($0))
            }
            let vols = volumes.map { SearchHit(title: $0.name, subtitle: $0.path, detail: "volume", target: .folder($0.path)) }
            // Every server the sidebar knows — saved, ~/.ssh/config's, typed lately — and each saved one's place: its
            // rows as known here (nothing is sent), "Services — web-01".
            let rows = SidebarModel.serverRows(serverList, places: .max)
            let servers = rows.map { r in
                SearchHit(title: r.title, subtitle: r.saved == nil && configHosts.contains(r.target.host) ? "~/.ssh/config" : ServerRow.address(r.target),
                          target: .server(r.address))
            }
            var found: [SearchHit] = [], placeRows: [String: (Picker.Item, SavedServer)] = [:]
            for s in savedServers {
                for row in PlaceSource(self, s, s.target.asUser).content?.rows ?? [] {
                    let h = SearchHit(title: "\(row.title) — \(s.title)", subtitle: row.detail, target: .place(server: ServerRow.address(s.target), row: row.title))
                    found.append(h)
                    placeRows[h.target.key!] = (row, s)
                }
            }
            let commands = commands, folders = fav + freq + vols, places = found, files = active.listedItems.map(\.name), recent = searchFrecency.ranked()
            let groups = await Blocking.run(.userInitiated) {
                HeaderSearchModel.results(q, commands: commands, folders: folders, servers: servers, places: places, files: files, recent: recent, cancel: flag)
            }
            return groups.flatMap { g in
                g.hits.map { h in searchItem(h, group: g.group, server: rows.first { h.target == .server($0.address) }, place: h.target.key.flatMap { placeRows[$0] }) }
            }
        }
    }

    /// A search hit as the palette shows it: its kind's symbol (a production server's purple, a failed one's red), its
    /// one key or its server's chips on the right; ↩ runs or opens it, ⌘↩ opens a folder, a server's files or a place's
    /// row in the other panel. A Recent row goes with ✕ or ⌘⌫.
    private func searchItem(_ h: SearchHit, group: String, server: ServerRow?, place: (row: Picker.Item, server: SavedServer)?) -> Picker.Item {
        var it = Picker.Item(title: h.title, subtitle: h.subtitle) { [unowned self] in chose(h, otherPanel: false, server: server, place: place?.row) }
        it.group = group
        it.id = h.target.key ?? h.title
        let symbol: (Symbol, NSColor)
        switch h.target {
        case .command: (symbol, it.cap, it.verb) = ((.command, .secondaryLabelColor), h.detail, "Run")
        case .folder: symbol = (h.detail == "favorite" ? .star : h.detail == "volume" ? .internalDisk : .folder, .secondaryLabelColor)
        case .server:
            let chips = server.map { Chip.of($0.target) } ?? []
            it.chips = chips
            if let r = server { it.into = { [unowned self] in PlaceSource(self, r.saved ?? SavedServer(target: r.target), r.target.asUser) } }
            if case .failed? = server?.status { symbol = (.server, Palette.fail) } else { symbol = (.server, Chip.tint(chips) ?? .secondaryLabelColor) }
        case .place:
            it.chips = place.map { Chip.of($0.server.target) } ?? []
            it.into = place?.row.into
            symbol = (.list, place?.row.state == .failed ? Palette.fail : .secondaryLabelColor)
        case .file: (symbol, it.verb) = ((.doc, .secondaryLabelColor), "Show")
        case .disk: (symbol, it.cap, it.verb) = ((.search, .secondaryLabelColor), h.detail, "Search")
        }
        it.badges = [symbol.0.image(nil, color: symbol.1, size: 13)]
        switch h.target {
        case .folder, .server, .place:
            it.actions = [.init(key: Shortcut("cmd+return")!, label: "Other Panel") { [unowned self] in chose(h, otherPanel: true, server: server, place: place?.row) }]
        default: break
        }
        if h.removable, let key = h.target.key {
            it.remove = { [unowned self] in
                searchFrecency.remove(key)
                saveSearchFrecency()
            }
        }
        return it
    }

    /// What a search hit does, and the history counting it once more.
    private func chose(_ h: SearchHit, otherPanel: Bool, server: ServerRow?, place: Picker.Item?) {
        if let key = h.target.key {
            searchFrecency.visit(key)
            saveSearchFrecency()
        }
        switch h.target {
        case .command(let id): run(id)
        case .folder(let p):
            if let r = Bookmark.remote(p) { openBookmark(r, panel: otherPanel ? other : nil) } else { (otherPanel ? other : active).navigate(to: p) }
        case .server(let s):   // as a double-click on its sidebar row: its session, else its files
            if let server { serverAction(server, .row, otherPanel ? .option : []) } else { connect(s) }
        case .place:
            guard let place else { return NSSound.beep() }
            if otherPanel, let a = place.listActions?().first(where: { $0.key == Shortcut("cmd+return") }) { _ = a.run(false) } else { place.run() }
        case .file(let name): active.moveCursor(toName: name)
        case .disk(let q): searchDialog(name: q)
        }
    }

    /// The search's history (`searchFrecency`): how often and how lately each row was chosen. The list it kept before
    /// (`searchRecent`, the last ten) comes in once, in its order.
    static func searchFrecency(_ d: UserDefaults, now: Double = Date().timeIntervalSince1970) -> Frecency {
        if let data = d.data(forKey: "searchFrecency"), let f = try? JSONDecoder().decode(Frecency.self, from: data) { return f }
        var f = Frecency()
        guard let old = d.stringArray(forKey: "searchRecent") else { return f }
        for (i, key) in old.enumerated().reversed() {
            SearchHit.Target(key: key).key.map { f.visit($0, now: now - Double(i)) }   // a bare id is a command's
        }
        d.set(try? JSONEncoder().encode(f), forKey: "searchFrecency")   // kept before the old list goes
        d.removeObject(forKey: "searchRecent")
        return f
    }

    func saveSearchFrecency() { defaults.set(try? JSONEncoder().encode(searchFrecency), forKey: "searchFrecency") }

    private static func folderName(_ p: String) -> String { p == "/" ? "/" : (p as NSString).lastPathComponent }

    private func setUpSidebar() {
        sidebar.keyFor = { [unowned self] id in commands.first { $0.id == id }?.keys.first?.display ?? "" }
        sidebar.onOpen = { [unowned self] in openPlace($0, $1) }
        sidebar.onTag = { [unowned self] in openPlace(.tag($0), []) }
        sidebar.onFavorites = { [unowned self] in
            bookmarks = $0
            Config.save("bookmarks.json", bookmarks)
            refreshSidebar()
        }
        sidebar.onTransfer = { [unowned self] items, dir, move in enqueueTransfer(items.paths, from: items.from, to: dir, name: nil, move: move) }
        sidebar.onVolume = { [unowned self] v, action in
            switch action {
            case .mount: if let d = v.disk { mountVolume(d) }
            case .unmount: ejectVolume(v.path, unmount: true)
            case .eject: ejectVolume(v.path)
            }
        }
        sidebar.onLeave = { [unowned self] in window.makeFirstResponder(active.table) }
        sidebar.onCommandKey = { [unowned self] in runKey($0) }
        sidebar.onServer = { [unowned self] in serverAction($0, $1, $2) }
        sidebar.onServerPlace = { [unowned self] r, mods in showPlace(r.target, in: mods.contains(.option) ? other : active) }
        sidebar.serverMenu = { [unowned self] in serverMenu($0) }
        sidebar.onGitCommand = { [unowned self] in run($0) }
        sidebar.gitMenu = { [unowned self] in gitMenu() }
        sidebar.sectionMenu = { [unowned self] id in
            id != "servers" ? [] : [MenuAction.item("New Server…") { [unowned self] in editServer(SavedServer(), title: "New Server") },
                                    MenuAction.item("Connect…") { [unowned self] in showConnect(ssh: true) },
                                    MenuAction.item("Run on Servers…") { [unowned self] in runOnServers() },
                                    MenuAction.item("Edit SSH Config…") { [unowned self] in editSSHConfig() }]
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reloadVolumes), name: NSWindow.didBecomeKeyNotification, object: window)
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            ws.addObserver(self, selector: #selector(reloadVolumes), name: n, object: nil)
        }
        ws.addObserver(self, selector: #selector(volumeGone(_:)), name: NSWorkspace.didUnmountNotification, object: nil)
        refreshSidebar()
        reloadVolumes()
        diskWatch = DiskWatch { [weak self] in
            self?.disks = $0
            self?.refreshSidebar()
        }
        let tick = Timer.scheduledTimer(timeInterval: 30, target: self, selector: #selector(volumeTick), userInfo: nil, repeats: true)
        tick.tolerance = 5
    }

    /// Free space moves without a notice: read again every 30 s while Kermo is the app in front.
    @objc private func volumeTick() { if NSApp.isActive { reloadVolumes() } }

    /// Off the main thread: a hung network mount must not freeze the window. ~/.ssh/config comes along
    /// (also when the window becomes key), so edits to it show up without a restart.
    @objc func reloadVolumes() { volumeRuns.request(key: "") }

    /// A panel on a disk that went away leaves it now (up to /Volumes), not at its next re-list.
    @objc private func volumeGone(_ n: Notification) {
        guard let vol = (n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path else { return }
        for p in panels where p.remote == nil && (p.path == vol || p.path.hasPrefix(vol + "/")) { p.reload() }
    }

    /// One at a time: on a dead mount each read hangs for good, and every focus of the window would add another.
    private lazy var volumeRuns = SingleFlight(interval: .zero) { [weak self] in await self?.loadVolumes() }

    private func loadVolumes() async {
        let (new, hosts) = await Blocking.run { (SidebarModel.volumes(), SSHConfig.hosts().map(\.alias)) }
        // Free space differs by some bytes at every read: the sidebar is rebuilt only when what it shows has changed.
        let same = new.map { SidebarModel.row($0) } == volumes.map { SidebarModel.row($0) } && new.map(\.device) == volumes.map(\.device) && hosts == configHosts
        (volumes, configHosts) = (new, hosts)
        if !same { refreshSidebar() }
    }

    /// The sidebar row of where you are: the terminal's tab, the active panel's server tab, or its folder.
    private var sidebarKey: String? {
        if terminalActive { return terminal.current?.id.uuidString }
        return active.remoteTabs.first(where: \.isCurrent)?.id.uuidString ?? (active.parked == nil && active.list == nil ? active.path : nil)   // parked, a place: no row is it
    }

    /// What the sidebar's Servers and the search list: saved servers, ~/.ssh/config's, typed lately, with their sessions,
    /// connections and tunnels.
    var serverList: ServerList {
        var servers = ServerList(saved: savedServers, recents: defaults.stringArray(forKey: "recentServers") ?? [], config: configHosts,
                                 pins: serverPins)
        servers.sessions = terminal.tabs.compactMap { t in
            if case .ssh(let target) = t.kind { ServerSession(id: t.id, kind: .ssh, target: target, running: t.isRunning) } else { nil }
        } + panels.flatMap(\.remoteTabs).map { ServerSession(id: $0.id, kind: .sftp, target: $0.target, dir: $0.dir) }
        servers.connecting = Set(panels.compactMap { $0.connecting.map(ServerRow.key) })
        servers.errors = sftpErrors
        for s in savedServers {
            let key = ServerRow.key(s.target), on = tunnels.listening(s).map(\.title)
            let failed = s.tunnels.compactMap { t in tunnels.state(t, of: s)?.error.map { "\(t.title): \($0)" } }
            if !on.isEmpty { servers.tunnels[key, default: []] += on }
            if !failed.isEmpty { servers.failedTunnels[key, default: []] += failed }
        }
        for st in tunnels.temporaries() {   // Forward Port's: on any server, an unsaved one's row stays while they do
            let key = ServerRow.key(st.server.target)
            servers.tunnels[key, default: []].append(st.tunnel.title + " (temporary)")   // the row's card
            if let e = st.error { servers.failedTunnels[key, default: []].append("\(st.tunnel.title): \(e)") }
            if !servers.forwarded.contains(where: { ServerRow.key($0) == key }) { servers.forwarded.append(st.server.target) }
        }
        return servers
    }

    func refreshSidebar() {
        guard window != nil else { return }
        let servers = serverList
        sidebar.show(SidebarModel.sections(bookmarks: bookmarks, frecent: frecency.ranked(), volumes: volumes, disks: disks, busy: volumeBusy, servers: servers,
                                           tags: defaults.stringArray(forKey: "recentTags") ?? []))
        sidebar.highlight(sidebarKey)
        refreshPortLists()   // a tunnel added, edited, turned on or off: its list in a panel says so
    }

    /// While ⌃O's shell is up, local places `cd` it instead; servers and tags need the panels.
    private func openPlace(_ place: Place, _ mods: NSEvent.ModifierFlags) {
        if let p = place.path {
            if terminalActive { return terminal.cd(p) ? () : NSSound.beep() }
            if mods.contains(.option) { other.navigate(to: p); return }
            if mods.contains(.command), active.remote == nil { active.newTab() }   // from a server tab it gets one anyway
            active.navigate(to: p)
            return
        }
        switch place {
        case .volume(let v): if let d = v.disk, !v.mounted { mountVolume(d) { [unowned self] in openPlace(.folder($0), mods) } }   // then as any place
        case .serverFolder(let e):
            guard let r = Bookmark.remote(e) else { return NSSound.beep() }
            openBookmark(r, newTab: mods.contains(.command), panel: mods.contains(.option) ? other : nil)
        case .server(let r): serverAction(r, .row, mods)
        case .connect: showConnect(ssh: true)
        case .tag(let name):
            showPanels()
            searchTag(name)
        default: break
        }
    }

    // MARK: - Server sessions (sidebar rows)

    private func panel(with id: UUID) -> PanelViewController? { panels.first { $0.remoteTabs.contains { $0.id == id } } }

    /// Goes to the session's terminal tab, or to its panel and file tab.
    private func showSession(_ s: ServerSession) {
        if s.kind == .ssh {
            terminal.select(s.id)
            if !terminal.isShown { window.makeFirstResponder(terminal.show()) }
            return
        }
        guard let p = panel(with: s.id) else { return }
        showPanels()
        window.makeFirstResponder(p.table)
        p.showTab(s.id)
    }

    private func closeSession(_ s: ServerSession) {
        if s.kind == .ssh { terminal.close(s.id) } else { panel(with: s.id)?.closeRemote(s.id) }
    }

    /// Disconnect: the server's shared connection ends now (`ssh -O exit`), its SSH sessions with it (their tabs stay,
    /// to reconnect), its file tabs go back to their folders, and its tunnels turn off (else the next client would
    /// connect again). Asks first while an SSH session runs there or a tunnel listens.
    func disconnect(_ t: SFTPTarget) {
        let key = ServerRow.key(t)
        let live = (terminal?.tabs ?? []).filter { $0.isRunning && $0.target.map(ServerRow.key) == key }
        let listening = tunnels.described(server: key)
        let info = [live.isEmpty ? nil : live.count == 1 ? "Its SSH session ends." : "Its \(live.count) SSH sessions end.",
                    listening.isEmpty ? nil : "Its tunnels turn off: \(listening)."].compactMap { $0 }
        Task {
            if !info.isEmpty {
                var c = Confirm("Disconnect from \(SavedServer.name(for: t))?", on: t.asUser, action: "Disconnect")
                c.note = info.joined(separator: " ")
                guard await confirm(c) == 0 else { return }
            }
            await disconnectNow(key)
        }
    }

    func disconnectNow(_ key: String) async {
        SudoPasswords.forget(key)
        looked[key] = nil
        // Their ports close first, so no client logs in again meanwhile; not through `turnOffNow`, whose
        // releaseIdleServers would end the connection only gently.
        for s in savedServers where ServerRow.key(s.target) == key {
            for t in tunnels.listening(s) {
                tunnels.stop(t, of: s)
                saveTunnel(t, of: s, on: false)
            }
        }
        tunnels.stopTemporaries(server: key)   // Forward Port's
        tunnels.endHeld(key)   // connections kept from before the screen locked, or from before an edit
        // First: an SSH tab ending or the last file tab closing lets releaseIdleServers end it only gently (`-O stop`).
        let written = SFTP.masterTargets.union(savedServers.map(\.target)).union((terminal?.tabs ?? []).compactMap(\.target)).filter { ServerRow.key($0) == key }
        let isIt = { (t: SFTPTarget) in ServerRow.key(t) == key || written.contains { ServerLock.same($0, t) } }   // the same connection by another name
        terminal?.letGo(where: isIt)   // before: their ends aren't drops to reconnect from
        await Masters.stop(now: true) { ServerRow.key($0) == key }
        // Its SSH tabs' ssh too: a master stopped after a wake or a network change is no longer known, nor reachable by
        // `-O exit` (its socket is gone), and keeps a session that ran on it.
        terminal?.hangUp(where: isIt)
        for p in panels { p.serverTabs.filter { ServerRow.key($0.target) == key }.forEach { p.closeRemote($0.id) } }   // its lists and overviews too
    }

    /// A server row's click or button. SSH / SFTP go to an open session if there is one; ⌘ opens another
    /// (SFTP: in a new tab), ⌥ SFTP in the other panel. The row itself (a double-click, ↩): any open session, else its files.
    func serverAction(_ r: ServerRow, _ action: ServerAction, _ mods: NSEvent.ModifierFlags) {   // internal: tests
        let plain = mods.isDisjoint(with: [.command, .option])
        switch action {
        case .row: if let s = r.sessions.first { showSession(s) } else { openServer(r, .sftp, panel: mods.contains(.option) ? other : nil) }   // its files: the overview's first row
        case .ssh: if let s = r.ssh.first, plain { showSession(s) } else { openServer(r, .ssh) }
        case .sftp:
            if let s = r.sftp.first, plain { showSession(s) }
            else { openServer(r, .sftp, newTab: mods.contains(.command), panel: mods.contains(.option) ? other : nil) }
        }
    }

    /// Connects, and keeps the server among the latest (a locked one isn't remembered; see `remember`).
    /// `dir`: SFTP in that folder instead of the saved server's start folder. `root`: SFTP through its sudo.
    func openServer(_ r: ServerRow, _ kind: ServerSession.Kind, newTab: Bool = false, panel: PanelViewController? = nil, dir: String? = nil,
                    root: Bool = false) {
        remember(r.address)
        refreshSidebar()
        if kind == .ssh { return openSSH(r.target) }
        openSFTP(r.target.asRoot(root), dir: dir ?? r.saved?.startDir, title: r.title, newTab: newTab, panel: panel)
    }

    func serverMenu(_ place: Place) -> [NSMenuItem] {
        guard case .server(let r) = place else { return [] }
        let copy: @MainActor () -> Void = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(SSHCommand.line(r.target), forType: .string)
        }
        let recent = (defaults.stringArray(forKey: "recentServers") ?? []).contains { a in
            if case let .sftp(t, _)? = ServerAddress.parse(a) { ServerRow.key(t) == r.key } else { false }
        }
        var items: [NSMenuItem?] = [
            MenuAction.item("Open SSH Session") { [unowned self] in openServer(r, .ssh) },
            MenuAction.item("Open SFTP") { [unowned self] in openServer(r, .sftp) },
            MenuAction.item("Open SFTP in New Tab") { [unowned self] in openServer(r, .sftp, newTab: true) },
            MenuAction.item("Open SFTP in Other Panel") { [unowned self] in openServer(r, .sftp, panel: other) },
            MenuAction.item("Open SFTP as Root") { [unowned self] in openServer(r, .sftp, root: true) },
            r.sessions.isEmpty ? nil : MenuAction.item("Close All Sessions") { [unowned self] in r.sessions.forEach(closeSession) },
            r.sessions.isEmpty && !SFTP.masterTargets.contains { ServerRow.key($0) == r.key } ? nil
                : MenuAction.item("Disconnect") { [unowned self] in disconnect(r.target) },
            r.saved.map { unlocked("Copy SSH Command", $0, "copy the command of", copy) } ?? MenuAction.item("Copy SSH Command", copy),
            MenuAction.item("Copy SSH Key to Server…") { [unowned self] in copyKey(to: r.target) },
            MenuAction.item("Show File History") { [unowned self] in showFileHistory(r.target) },
            MenuAction.item("Forward Port…") { [unowned self] in forwardPort(on: r.target) },
            tunnelsItem(for: r.saved, at: r.target),
            MenuAction.item("Services…") { [unowned self] in showServices(on: r.target) },
            MenuAction.item("Containers…") { [unowned self] in showContainers(on: r.target) },
            toolsItem(for: r.target),
            watchItem(for: r.saved, at: r.target),
            .separator(),
            MenuAction.item(r.pinned ? "Unpin" : "Pin") { [unowned self] in
                unpin(r.key)
                if !r.pinned {
                    serverPins.append(r.address)
                    Config.save("server-pins.json", serverPins)
                }
                refreshSidebar()
            },
            recent ? MenuAction.item("Remove from Recents") { [unowned self] in
                defaults.set((defaults.stringArray(forKey: "recentServers") ?? []).filter { a in
                    if case let .sftp(t, _)? = ServerAddress.parse(a) { ServerRow.key(t) != r.key } else { true }
                }, forKey: "recentServers")
                refreshSidebar()
            } : nil,
        ]
        if let s = r.saved {
            items += [.separator(),
                      unlocked(s.prod ? "Unmark Production" : "Mark as Production", s, "change") { [unowned self] in setProd(s, !s.prod) },
                      MenuAction.item("Edit…") { [unowned self] in editServer(s, title: "Edit Server") },
                      MenuAction.item("Duplicate…") { [unowned self] in
                          var copy = s
                          copy.id = UUID()
                          copy.name = s.title + " copy"
                          copy.tunnels = s.tunnels.map { var t = $0; t.on = false; return t }   // their ports are the original's
                          editServer(copy, title: "Duplicate “\(s.title)”")
                      },
                      MenuAction.item("Delete…") { [unowned self] in deleteServer(s) }]
        } else {
            items += saveItems(r.address)
        }
        return items.compactMap { $0 }
    }

    /// Production: its color in the sidebar and the panel headers; delete, overwrite and move there ask first.
    private func setProd(_ s: SavedServer, _ on: Bool) {
        editServers { all in all.indices.filter { all[$0].id == s.id }.forEach { all[$0].prod = on } }
        refreshSidebar()
        prodChanged()
    }

    /// Every change Kermo makes to servers.json: the file as it is now first — edited by hand while Kermo runs, it's
    /// read again (D-044) — then the change, then the save. false: the file can't be read — said, nothing changed in
    /// Kermo or on disk, and the caller does nothing more (a delete doesn't forget the password, a tunnel doesn't listen).
    @discardableResult func editServers(_ change: (inout [SavedServer]) -> Void) -> Bool {
        var all = savedServers
        if Config.changedOutside("servers.json") {
            guard let read = readServers() else {
                activePanel?.flash("servers.json has an error: this change isn't made, and Kermo doesn't save over the file. Fix it, then Reload Config.", error: true)
                return false
            }
            all = read
        }
        change(&all)
        take(all)
        SavedServer.save(all)
        return true
    }

    /// Reload Config: servers.json as it is on disk now, if it changed; why it can't be read, else nil.
    func reloadServers() -> String? {
        guard Config.changedOutside("servers.json") else { return nil }
        guard let read = readServers() else { return "servers.json has an error: Kermo doesn't save over it until it's fixed" }
        take(read)
        return nil
    }

    /// The file's servers; nil: it can't be read, and stays the user's — not saved over until it reads again.
    private func readServers() -> [SavedServer]? {
        let (kept, problem) = Config.loadEach("servers.json", as: KeptServer.self)
        if problem != nil { Config.distrust("servers.json"); return nil }
        return SavedServer.take(kept)
    }

    /// The servers as they are now, in one go (one `sync` of the tunnels). Locked ones, or their addresses, changed by
    /// hand: every unlock ends, as when the screen locks — Touch ID again, and locked servers' tunnels stop.
    private func take(_ all: [SavedServer]) {
        let locks = { (l: [SavedServer]) in Set(l.filter(\.locked).map { "\($0.id) \(ServerRow.key($0.target))" }) }
        let relock = locks(all) != locks(savedServers)
        savedServers = all
        if relock { ServerLock.relock() }
        refreshSidebar()
        prodChanged()
    }

    /// A server's production mark changed (the menu, the server sheet): the panels' headers say it.
    func prodChanged() {
        panels.filter { $0.server != nil }.forEach { $0.showPath() }   // a server's files, a list of it, a parked tab: not an archive's or search's header
    }

    /// A menu item that asks for Touch ID first if the server is locked.
    private func unlocked(_ title: String, _ s: SavedServer, _ action: String, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
        MenuAction.item(title) {
            Task { if await ServerLock.authorize(s, action) { run() } }
        }
    }

    /// A recent address or ~/.ssh/config host: keep it as a saved server (an alias keeps its config settings).
    private func saveItems(_ address: String) -> [NSMenuItem?] {
        let isConfig = configHosts.contains(address)
        return [.separator(),
                SavedServer(address: address).map { s in MenuAction.item("Save…") { [unowned self] in editServer(s, title: "Save “\(address)”") } },
                isConfig ? MenuAction.item("Edit SSH Config…") { [unowned self] in editSSHConfig() } : nil]
    }

    private static let sidebarButtonID = NSToolbarItem.Identifier("sidebar"), editorButtonID = NSToolbarItem.Identifier("editor"),
                       aiButtonID = NSToolbarItem.Identifier("ai")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.sidebarButtonID, .flexibleSpace, Self.editorButtonID, OpsController.toolbarID, search.item.itemIdentifier, Self.aiButtonID]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        if id == search.item.itemIdentifier { return search.item }
        if id == OpsController.toolbarID { return ops.toolbarItem }
        if id == Self.editorButtonID { return editorItem() }
        guard id == Self.sidebarButtonID || id == Self.aiButtonID else { return nil }
        let ai = id == Self.aiButtonID
        let item = NSToolbarItem(itemIdentifier: id)
        item.image = ai ? Symbol.ai.image("AI Chat") : Symbol.sidebar.image("Sidebar")
        item.label = ai ? "AI" : "Sidebar"
        item.toolTip = ai ? "AI Chat  ⌃⌘I" : "Show/Hide Sidebar  ⌃⌘S"
        item.isBordered = true
        item.target = self
        item.action = ai ? #selector(aiButton) : #selector(sidebarButton)
        return item
    }

    @objc private func sidebarButton() { run("view.sidebar") }
    @objc private func aiButton() { toggleAIChat(focusFirst: false) }

    /// Editor: a click shows it (Show Editor: as it was, else a new Untitled); held, its menu — a new document, Quick Open.
    private func editorItem() -> NSToolbarItem {
        let item = NSMenuToolbarItem(itemIdentifier: Self.editorButtonID)
        item.image = Symbol.document.image("Show Editor")
        item.label = "Editor"
        item.showsIndicator = false   // a click is the button's; the menu waits for a press held
        item.isBordered = true
        item.target = self
        item.action = #selector(editorButton)
        item.menu.items = [MenuAction.item("New Editor Document") { [unowned self] in run("editor.new") },
                           MenuAction.item("Quick Open…") { [unowned self] in
                               EditorHost.tabs.showEditor()
                               DispatchQueue.main.async { MainActor.assumeIsolated { self.quickOpen() } }   // once the editor is the key window
                           }]
        item.toolTip = editorTip
        return item
    }
    /// "Show Editor  ⇧⌘E", with the key keymap.json gives it.
    private var editorTip: String { "Show Editor" + (commands.first { $0.id == "editor.show" }?.keys.first.map { "  " + $0.display } ?? "") }

    @objc private func editorButton() { run("editor.show") }

    /// Join Tab…: which tab's panes go beside the current tab's.
    func joinTerminalTab() {
        let tabs = terminal.joinable
        guard terminal.isShown, !tabs.isEmpty else { return NSSound.beep() }
        Picker.show(over: window, placeholder: "Tab", header: "Show which tab beside this one?", items: tabs.map { g in
            Picker.Item(title: g.title, subtitle: g.panes.count > 1 ? "\(g.panes.count) panes" : "", verb: "Join") { [unowned self] in
                terminal.join(g)
                terminal.current.map { window.makeFirstResponder($0.view) }
            }
        })
    }

    /// What works while the keys go to the terminal (`terminalActive`), in the key bar's order there; `tab.*` act on
    /// its tabs then. ⌘1–4 go back to a panel.
    /// From the terminal on their ⌘ keys only (⇧⌘P, the marks' `terminalBranches`): those never reach the shell — F9,
    /// ⌥9 and ⌫ (Enclosing Folder's other key) do (mc's, the shell's).
    static let terminalCmdKeys = Set(terminalBranches.keys).union(["app.palette"])
    /// A key the app takes from the terminal before its program: a terminal command's, any; a `terminalCmdKeys` one's
    /// with ⌘ only — the marks' not from a text field (the find bar's: ⌘↑ moves its caret).
    static func takesFromTerminal(_ id: String, command: Bool, inText: Bool) -> Bool {
        terminalCommands.contains(id) || terminalCmdKeys.contains(id) && command && !(inText && terminalBranches[id] != nil)
    }
    /// Panel commands whose ⌘ keys in the terminal run its marks' commands (its key monitor, their menu items there) —
    /// named so in the menus and the key bar there. The palette runs what it lists.
    static let terminalBranches = ["go.tree": "tab.reopen", "go.up": "term.mark.prev", "open.inside": "term.mark.next", "mark.none": "term.output.copy"]
    /// A mark's command → the panel command whose key it has in the terminal.
    static let terminalBranchKeys = Dictionary(uniqueKeysWithValues: terminalBranches.map { ($1, $0) })
    /// What acts on the terminal's current pane: while it's shown — from «⋯», or the menu, with a panel's keys too.
    static let terminalPane: Set<String> = ["term.editor", "term.output.editor", "term.output.copy", "term.output.chat", "term.output.explain", "term.mark.prev",
                                            "term.mark.next", "term.zoom", "term.notify"]
    static let terminalCommands = ["view.terminal", "view.terminalFull", "tab.new", "tab.close", "term.split.right", "term.split.down", "term.mark.prev",
                                   "term.mark.next", "term.output.copy", "term.output.chat", "term.output.explain", "term.editor", "term.output.editor",
                                   "tab.next", "tab.prev", "tab.reopen", "editor.tab.left", "editor.tab.right", "editor.closeOthers", "editor.closeRight", "ssh.new", "go.connect", "cmdline.insert", "cmdline.insertPaths", "term.bigger", "term.smaller",
                                   "view.sidebar", "ssh.reconnect", "ssh.reconnectAll", "term.notify", "server.disconnect", "term.rename", "term.join", "term.unsplit", "term.pane.left",
                                   "term.pane.right", "term.pane.up", "term.pane.down", "term.resize.left", "term.resize.right", "term.resize.up",
                                   "term.resize.down", "term.zoom", "ai.chat", "ai.add"] + (1...4).map { "panel.focus\($0)" }

    /// ⌃O: the drawer under the panels; open with the keys in a panel, the keys go to it (as ⌃` in VS Code); with the
    /// keys in it (or over the panels, ⌃⇧O), it hides.
    func toggleTerminal() {
        if terminal.isShown, !terminalActive, let v = terminal.current?.view { window.makeFirstResponder(v); return }
        if terminal.isShown {
            // The active panel follows the shell's folder; the others reload for what ⌘E ↩ or the shell did to theirs (sizes,
            // mtimes; the watchers saw the names). Not both on one panel: a reload right after navigate(to:) supersedes it
            // (`loadGen`), and the panel would stay where it was.
            let cwd = terminal.hide(NSApp.currentEvent)
            for p in panels {
                if p === active, let to = EmbeddedTerminal.follow(cwd, from: p.path) { p.navigate(to: to) } else { p.reload() }
            }
            window.makeFirstResponder(active.table)
            updatePrompt()
            focusMoved()
        } else {
            if let v = terminal.showPassingCtrlO(NSApp.currentEvent) { window.makeFirstResponder(v); return }
            // A server panel: its SSH session (or a new one in this folder), never a local shell.
            guard let t = active.server else { window.makeFirstResponder(terminal.show(cwd: active.path)); return }   // a list's too
            if let tab = terminal.tabs.first(where: { $0.kind == .ssh(t.asUser) && $0.isRunning }) { terminal.select(tab.id) }
            else { terminal.newSSH(t, in: active.remote?.dir) }
            window.makeFirstResponder(terminal.show())
        }
    }

    /// ⌃⇧O: the terminal over the panels' room too (as ⌃O was before the drawer), again: back into its drawer.
    func toggleTerminalFull() {
        if !terminal.isShown { toggleTerminal() }
        guard terminal.isShown else { return }
        terminal.setFull(!terminal.isFull)
        terminal.current.map { window.makeFirstResponder($0.view) }
        updatePrompt()
        focusMoved()
    }

    /// The drawer's Hide: as ⌃O with the keys in the terminal, wherever they are.
    func hideTerminal() {
        guard terminal.isShown else { return }
        terminal.current.map { window.makeFirstResponder($0.view) }
        terminalFocusedLast = true
        toggleTerminal()
    }

    /// Commands that need the panels (Connect's SFTP, a tag, Show in Activity…): with the terminal over them (⌃⇧O),
    /// back into its drawer; the drawer itself stays.
    func showPanels() {
        guard terminal.isFull else { return }
        terminal.setFull(false)
        window.makeFirstResponder(active.table)
        updatePrompt()
        focusMoved()
    }

    /// `cd` in the terminal's current tab (its shell told its folder): a local shell takes the active panel along; an
    /// SSH tab, a panel already showing that server — never a new connection.
    func follow(_ tab: EmbeddedTerminal.Tab) {   // internal: tests
        updatePrompt()
        guard let dir = tab.cwd else { return }
        if let t = tab.target {
            guard let p = panels.first(where: { $0.remote.map { ServerRow.key($0.target) } == ServerRow.key(t) }),
                  let r = p.remote, r.dir != dir else { return }
            p.loadRemote(r.target, dir: dir, select: nil) { _ in }   // a folder it can't list: the panel stays, quietly
        } else if active.remote == nil, active.list == nil, dir != active.path {   // a list isn't a folder to follow
            active.navigate(to: dir)
        }
    }

    // MARK: - Command dispatch

    /// A key the menu didn't take (the panel's, the sidebar's): its command, the key known — a list acts on that key only.
    /// A list's own `?` and `:` are type-select's anywhere else.
    func runKey(_ event: NSEvent) -> Bool {
        let key = Shortcut(event: event)
        guard let c = keymap[key], !Self.listOnly.contains(c.id) || !terminalActive && activePanel?.list != nil,
              !c.id.hasPrefix("text.") else { return false }   // an editor's (⌥↑): the panel's own key here
        perform(c, key: key)
        return true
    }

    /// `key`: the one pressed, if it was (a list's row acts on its own keys only); nil: a click, a menu item, a slot.
    func run(_ id: String, key: Shortcut? = nil) {
        guard let c = commands.first(where: { $0.id == id }) else { return }
        perform(c, key: key)
    }

    /// Commands that would act on the local folder hidden behind a server panel (its `path`). Until they learn
    /// servers, they refuse there instead of quietly working on this Mac.
    static let localOnly: Set<String> = ["go.tree", "panel.swap", "file.reveal", "file.share", "file.symlink",
                                         "file.hardlink", "file.split", "file.combine", "git.diff", "file.eject", "file.unmount",
                                         "git.log", "git.blame", "git.stage", "git.unstage", "admin.copy", "admin.move", "admin.mkdir", "admin.delete", "admin.shell",
                                         "git.switch", "git.newBranch", "git.commit", "git.sync", "git.publish", "git.pull", "git.push", "git.fetch", "git.init"]

    /// What runs on a parked server tab (`PanelViewController.parked`): going elsewhere, tabs, panels, the view, the
    /// app's windows; ↩ connects. The rest would act on the local folder behind it.
    static func runsParked(_ id: String) -> Bool {
        parkedRuns.contains(id) || id.hasPrefix("panel.focus")
            || !parkedRefuses.contains(id) && ["go", "tab", "view", "app", "help", "ssh", "server", "tunnel", "term", "editor", "text"].contains(String(id.prefix { $0 != "." }))
    }
    static let parkedRuns: Set<String> = ["open", "open.inside", "panel.switch", "panel.add", "panel.close", "admin.rootPanel", "admin.userPanel",
                                          "admin.auditLog", "admin.sudoTouchID", "usermenu.edit", "validators.edit"]
    static let parkedRefuses: Set<String> = ["go.tree", "go.linktarget", "view.terminal", "view.dirsizes", "server.history"]

    /// Commands that put files into the other panel (or suggest it), or compare with it: not into a parked one's local folder.
    static let toOther: Set<String> = ["file.copy", "file.move", "panel.compare", "panel.sync", "panel.swap", "panel.same", "admin.copy",
                                       "admin.move", "file.extract", "file.compress", "file.symlink", "file.hardlink"]

    private func perform(_ c: Command, key: Shortcut? = nil) {
        // The app's own from another window (⌘N in an editor) run as they are, not as a list's row.
        // From an editor (⌘L its Go to Line): not a list's row's or a parked tab's in the main window.
        if !terminalActive, textEditor == nil, !Self.appWide.contains(c.id) || Self.windowToClose(key: NSApp.keyWindow, main: window) == nil {
            if let list = active.list, listRun(c, key: key, in: list) { return keyBar.commandRan(c.id) }
            if let hint = active.parkedHint, !Self.runsParked(c.id) { return active.flash(hint) }
            if let hint = other.parkedHint ?? other.listHint, Self.toOther.contains(c.id) { return active.flash("The other panel: " + hint) }
        }
        if active.remote != nil, !terminalActive, Self.localOnly.contains(c.id), !inEditor(c.id) { return active.flash("Not available on a server panel") }
        c.run(self)
        keyBar.commandRan(c.id)
    }

    /// A menu item: clicked, or its key — then a list's row may take that key (`listRun`).
    @objc private func menuCommand(_ sender: NSMenuItem) {
        var id = sender.representedObject as! String
        if terminalActive, let t = Self.terminalBranches[id] { id = t }   // Go's and Mark's items in the terminal: its marks' (`terminalBranches`)
        let key = NSApp.currentEvent.flatMap { $0.type == .keyDown ? Shortcut(event: $0) : nil }
        run(id, key: key.flatMap { k in commands.first { $0.id == id }?.keys.contains(k) == true ? k : nil })   // ↩ in an open menu isn't the item's key
    }

    /// Commands act on the main window's panels only. While a text field is being edited
    /// (path bar, dialogs) or another window is key (viewer), they're disabled so that keys
    /// like ⌘↑ or ⌫ keep their normal text-editing meaning.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(menuCommand(_:)), let id = item.representedObject as? String else { return true }
        let c = commands.first { $0.id == id }
        if let on = c?.on { item.state = on(self) ? .on : .off }
        if id == "app.update" { item.title = updateOffered.map { "Kermo \($0) Available…" } ?? "Check for Updates…" }
        if id == "text.moreTools" { item.title = MoreTools.shown ? "Hide More Tools" : "Show More Tools" }
        if ["file.view", "file.edit", "go.path"].contains(id) { item.title = c?.title ?? item.title }   // a list names them for its rows (below)
        if id == "file.trash" { item.title = (activePanel.map { ($0.remote ?? $0.parked) != nil } ?? false) ? "Delete…" : c?.title ?? item.title }   // no Trash on a server
        if id == "file.copy" { item.title = activePanel?.archive != nil ? "Extract To…" : c?.title ?? item.title }   // F5 in an archive
        if let t = Self.terminalBranches[id] {   // a panel command's ⌘ key in the terminal: its mark's command there
            item.title = (terminalActive && Self.keyWindow() === window ? commands.first { $0.id == t } : c)?.title ?? item.title
        }
        if id == "ssh.reconnectAll" { return terminal?.disconnected.isEmpty == false && Self.keyWindow() === window }
        if Self.terminalPane.contains(id) { return terminal?.isShown == true && Self.keyWindow() === window }
        if let t = Self.editorTitles[id] {   // a panel command's key in an editor: its branch there
            item.title = inEditor(id) ? t : c?.title ?? item.title
            if inEditor(id) { return true }   // keys stay put as tabs change: Copy Path beeps for an Untitled or a locked draft
        }
        if id.hasPrefix("text.") { return textEditor != nil }
        if ["editor.compare.next", "editor.compare.prev", "editor.compare.stop"].contains(id) { return editorKey?.comparison != nil }   // while it compares
        if Self.editorCompareKeys.contains(id) { return editorKey?.comparison?.paused == false }   // a copy's target says why it can't
        if id.hasPrefix("tab.") || Self.rowTabs.contains(id) || Self.editorTabs.contains(id) {   // the editor window's tabs: its own (D-101: none from another)
            if editorKey != nil { item.title = c?.title ?? item.title; return true }
            if Self.editorTabs.contains(id) { return false }
        }
        if id == "tab.close" {
            let closes = Self.windowToClose(key: NSApp.keyWindow, main: window) != nil
            item.title = closes ? "Close Window" : c?.title ?? item.title
            if closes { return true }
        }
        if id == "server.history", Editor.server(of: NSApp.keyWindow) != nil { return true }   // its editor's file
        if id == "help.keys", Self.windowToClose(key: NSApp.keyWindow, main: window) != nil { return true }   // that window's keys
        if let list = activePanel?.list, let c, !terminalActive, !Self.appWide.contains(id) {   // a list: its rows' words, no file's commands
            if let a = Self.titled(c, list.actions) { item.title = a.title }
            else if !Self.runsInList(id) { return false }
        }
        if id == "file.share", activePanel?.targetURLs.isEmpty != false { return false }   // a server's, an archive's
        return Self.appWide.contains(id) || NSApp.keyWindow === window && canRun(id)
    }

    /// The app's own items, not the panels': from a viewer, an editor or over the terminal too.
    static let appWide: Set<String> = ["app.about", "app.update", "app.update.auto", "app.support", "app.settings", "app.tools", "app.monitor", "help.docs", "help.issue",
                                       "editor.new", "editor.show", "ai.chat", "ai.add"]
    /// The tabs' commands besides `tab.*`: the editor window's, the terminal's or the panel's (`tabRow`) — where the keys go.
    static let rowTabs: Set<String> = ["editor.tab.left", "editor.tab.right", "editor.closeOthers", "editor.closeRight"]
    var tabRow: TabStripHost { terminalActive ? terminal : active }

    /// Reopen Closed Tab: the editor window's, the terminal's or the panel's. Closing the terminal's last tab hid it, the
    /// keys are in a panel: the terminal's then, unless a panel's tab was closed since.
    func reopenClosedTab() {
        if let h = editorKey { return h.reopenClosed() }
        if terminalActive { return terminal.reopenClosed() }
        guard !terminal.isShown, let t = terminal.closed.last, t.when > active.closed.last?.when ?? .distantPast else { return active.reopenClosed() }
        terminal.reopenClosed()
        window.makeFirstResponder(terminal.show())
    }
    /// What works only in the editor window: its tabs, hiding it.
    static let editorTabs: Set<String> = ["editor.close", "editor.tabs",
                                          "editor.moveToPane", "editor.cloneToPane", "editor.joinPanes",
                                          "editor.compare.with", "editor.compare.next", "editor.compare.prev", "editor.compare.stop",
                                          "editor.compare.copyLeft", "editor.compare.copyRight", "editor.send", "editor.execute"]
    /// Panel commands whose keys an editor takes for its text or its tab, and what they're called there (D-101: one key,
    /// one command).
    static let editorTitles = ["go.path": "Go to Line…", "view.filterPresets": "Toggle Comment", "term.bigger": "Bigger Text", "term.smaller": "Smaller Text",
                               "file.rename": "Rename…", "edit.copyPath": "Copy Path", "go.tree": "Reopen Closed Tab",
                               "term.split.right": "Split Editor Right", "term.split.down": "Split Editor Down", "file.diff": "Compare With…",
                               "go.jump": "Quick Open…"]
    /// The editor window's own branches (its tabs, its panes; `editorPaneKeys` too), not a tool's editor's.
    static let editorWindowOnly: Set<String> = ["go.tree", "term.split.right", "term.split.down", "file.diff", "go.jump"]
    /// The terminal's pane keys that, in the editor window, move between its panes and their divider: keys only, no menu
    /// items — picked off as the terminal's are.
    static let editorPaneKeys: Set<String> = ["term.pane.left", "term.pane.right", "term.pane.up", "term.pane.down",
                                              "term.resize.left", "term.resize.right", "term.resize.up", "term.resize.down"]
    /// Panel keys that, in the editor window's text, are Send / Execute in Terminal: keys only, no menu items — picked off
    /// before the text takes them.
    static let editorTerminalKeys = ["cmdline.insert": "editor.send", "cmdline.insertPaths": "editor.execute"]
    /// Copy Change's keys: only while it compares.
    static let editorCompareKeys: Set<String> = ["editor.compare.copyLeft", "editor.compare.copyRight"]
    /// What a key (`id`: its command) runs in the editor window before its text gets it: the pane keys; Copy Change's
    /// while it compares; ⌃↩ / ⌃⇧↩ as Send / Execute in Terminal while the text has the keys (not the find bar). nil:
    /// the key goes on as it is.
    static func editorPickOff(_ id: String, in w: NSWindow?) -> String? {
        guard let h = editor(key: w) else { return nil }
        if editorPaneKeys.contains(id) { return id }
        if editorCompareKeys.contains(id) { return h.comparison?.paused == false ? id : nil }   // a menu key set before the comparison began isn't there
        return w?.firstResponder is EditorTextView ? editorTerminalKeys[id] : nil
    }
    /// An editor has that command's branch now (`editorTitles`): the editor window's own only there, the rest a tool's
    /// editor too.
    func inEditor(_ id: String) -> Bool { Self.editorTitles[id] != nil && (Self.editorWindowOnly.contains(id) ? editorKey != nil : textEditor != nil) }
    /// An editor while it's key — the editor window's shown tab, or a tool's: what `text.*` and `editorTitles` act on.
    var textEditor: Editor? { EditorHost.shown(in: Self.keyWindow()) }
    /// The editor window, while it's key (its tabs take ⌘T, ⌘W, ⌃Tab).
    var editorKey: EditorHost? { Self.editor(key: Self.keyWindow()) }
    /// The window keys go to (tests: an editor's, which isn't key in a test run).
    static var keyWindow: () -> NSWindow? = { NSApp.keyWindow }
    static func editor(key: NSWindow?) -> EditorHost? { (key?.windowController as? EditorHost).flatMap { $0.tabbed ? $0 : nil } }

    /// A disabled menu item still takes its key: AppKit says it handled it and runs nothing, so F3 never reached a viewer
    /// (D-101); by the same path ⌘↑ or ⌃B could miss an editor or a text field. A command's item keeps its key only while
    /// it works where keys go now: on every change of the key window and of the main window's focus. Not before the
    /// window's content (launch).
    func updateMenuKeys(_ menu: NSMenu? = NSApp.mainMenu) {
        guard terminal != nil, let menu else { return }
        let byID = Dictionary(commands.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rowKeys = listRowKeys
        for it in menu.allItems where it.action == #selector(menuCommand(_:)) {
            let id = it.representedObject as? String, keys = id.flatMap { byID[$0]?.keys } ?? []
            // Reopen Closed Tab has Folder Tree's ⇧⌘T only: F10 and ⌥0 stay the text's, as before.
            let key = id == "go.tree" && (terminalActive || inEditor("go.tree")) ? keys.first { $0.flags.contains(.command) } : keys.first
            let on = key != nil && !rowKeys.contains(key!) && validateMenuItem(it)
            it.keyEquivalent = on ? key!.menuKey : ""
            it.keyEquivalentModifierMask = on ? key!.flags : []
        }
    }

    /// A list's row keys (⌘R Restart, F8 Stop…): off the menu, they go to the panel, which knows the key — not through
    /// View ▸ Refresh's ⌘R.
    /// Not while another window (an editor) is key: there ⌘N is New Editor Document, not a list's row's.
    var listRowKeys: Set<Shortcut> {
        Set((terminalActive || Self.windowToClose(key: NSApp.keyWindow, main: window) != nil ? nil : activePanel?.list?.actions)?.compactMap(\.panelKey) ?? [])
    }

    /// ⌘W (Close Tab) in a viewer, editor or other document window closes that window, through its delegate, so
    /// the editor still asks about unsaved changes. In the main window, or a sheet / picker over it, it closes a tab.
    static func windowToClose(key: NSWindow?, main: NSWindow?) -> NSWindow? {
        guard let key, key !== main, !(key is NSPanel), key.styleMask.contains(.closable) else { return nil }   // panels: alerts, pickers
        return key
    }

    /// Also the key bar's: a click there makes the window key, so only focus and the terminal matter.
    func canRun(_ id: String) -> Bool {
        if terminalActive {   // the panels' commands: from a panel; the marks' keys not in a text field
            return Self.terminalCommands.contains(id) || Self.terminalCmdKeys.contains(id) && !(Self.terminalBranches[id] != nil && window?.firstResponder is NSText)
        }
        return !(window?.firstResponder is NSText)
    }

    // MARK: - Window content

    private func makeContent() -> NSView {
        split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        for p in panels { split.addArrangedSubview(p.view) }
        // The terminal (⌃O) is a drawer under the panels, not a pane beside the sidebar: it wraps them in a split of its own.
        let panelsHost = NSViewController()
        panelsHost.view = NSView()
        split.autoresizingMask = [.width, .height]
        panelsHost.view.addSubview(split)
        terminal = EmbeddedTerminal(covering: split, heightKey: "terminalDrawerHeight")
        terminal.onExit = { [unowned self] in
            window.makeFirstResponder(active.table)
            updatePrompt()
            focusMoved()
        }
        terminal.onCommand = { [unowned self] in run($0) }
        terminal.onHide = { [unowned self] in hideTerminal() }
        terminal.keyFor = { [unowned self] id in commands.first { $0.id == id }?.keys.first?.display }
        terminal.moreMenu = { [unowned self] in terminalMenu() }
        // SSH tabs come back after a restart as disconnected placeholders, in their tabs: no connection without a click;
        // local shells start as their tab is shown. An older Kermo ran since (its SSH tabs are others): what it kept.
        let old = defaults.data(forKey: "terminalGroups").flatMap { try? JSONDecoder().decode([EmbeddedTerminal.SavedGroup].self, from: $0) }
        if let saved = defaults.data(forKey: "terminalTabs").flatMap({ try? JSONDecoder().decode(EmbeddedTerminal.SavedTabs.self, from: $0) }), saved.ssh == old ?? [] {
            terminal.restore(saved)
        } else if let old {
            terminal.restore(old)
        } else if let data = defaults.data(forKey: "sshTabs"), let saved = try? JSONDecoder().decode([SFTPTarget].self, from: data) {
            terminal.restore(saved)   // 1.3's, one session a tab
        }
        terminal.onChange = { [unowned self] in
            saveTerminal()
            refreshSidebar()
            releaseIdleServers()
            updatePrompt()
        }
        terminal.onNotify = { [unowned self] in notifyWhenDone($0) }
        terminal.onDirectory = { [unowned self] in follow($0) }
        terminal.onLink = { [unowned self] in openLink($1, flags: $2, in: $0) }
        terminal.onSelect = { [unowned self] in terminalSelected($0) }
        terminal.onCommandClick = { [unowned self] tab, text in toChat(tab, text, what: "Command") }
        terminal.chatReady = { [unowned self] in AISettings.ready(defaults) }
        terminal.onFailed = { [unowned self] tab, _, text, show in commandFailed(tab, text, show: show) }
        aiChanged()

        splitController = NSSplitViewController()
        splitController.splitView.autosaveName = "Sidebar"
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 180
        sidebarItem.maximumThickness = 320
        sidebarItem.canCollapseFromWindowResize = false   // SidebarRule decides, per panel
        sidebarItem.isCollapsed = !(defaults.object(forKey: "sidebarVisible") as? Bool ?? true)
        splitController.addSplitViewItem(sidebarItem)
        splitController.addSplitViewItem(NSSplitViewItem(viewController: panelsHost))
        aiPanel = AIPanel(app: self)
        aiItem = NSSplitViewItem(inspectorWithViewController: aiPanel)
        (aiItem.minimumThickness, aiItem.maximumThickness) = (300, 600)
        aiItem.canCollapseFromWindowResize = false   // shown or hidden: the user's ⌃⌘I
        aiItem.holdingPriority = .init(NSLayoutConstraint.Priority.defaultLow.rawValue + 20)   // the panels give way first
        aiItem.isCollapsed = !defaults.bool(forKey: "aiChatShown")
        splitController.addSplitViewItem(aiItem)
        if !aiItem.isCollapsed { aiPanel.build() }
        let main = splitController.view

        wireKeyBar()
        let bar = keyBar
        let cmdBar = makeCommandLine()

        let root = NSView()
        for v in [main, cmdBar, ops.view, bar] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: root.topAnchor),
            cmdBar.topAnchor.constraint(equalTo: main.bottomAnchor),
            ops.view.topAnchor.constraint(equalTo: cmdBar.bottomAnchor),
            bar.topAnchor.constraint(equalTo: ops.view.bottomAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        equalizePanels()
        return root
    }

    /// The key bar's clicks, its "+N", what it may run, and whose layers it shows: the terminal's while it has the keys.
    func wireKeyBar() {
        let bar = keyBar
        bar.onRun = { [unowned self] id in
            if id.hasPrefix("list:") { return runListSlot(id) }
            if keyBar.list == nil { return run(id) }
            if let p = panels.first(where: { $0.filterFocused || $0.pathFocused }) { p.fieldKey(id) } else { commandLineKey(id) }
        }
        bar.onMore = { [unowned self] m in   // the terminal's keys, at rest all of them: none there is a bare F-key
            let shown = terminalActive ? Self.terminalCommands.compactMap { id in commands.first { $0.id == id } } : commands
            KeyHelp.show(over: window, commands: shown, layer: terminalActive && m.isEmpty ? nil : m)
        }
        bar.canRun = { [unowned self] in canRun($0) }
        bar.terminalShown = { [unowned self] in terminalActive }
    }

    /// The command line at rest (R-30, Р5): where it runs (`~/Projects/site $`), what to type, ⌘E. Its keys are the key
    /// bar's while it has the focus.
    func makeCommandLine() -> NSStackView {
        promptLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        promptLabel.lineBreakMode = .byTruncatingHead
        promptLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        promptLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true
        cmdField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        cmdField.placeholderString = "Type a command"   // its keys: the key bar's while it has the focus (`commandLineKeys`)
        cmdField.isBordered = false
        cmdField.drawsBackground = false
        cmdField.focusRingType = .none
        cmdField.delegate = self
        cmdKey.isBordered = false
        cmdKey.refusesFirstResponder = true
        cmdKey.target = self
        cmdKey.action = #selector(cmdKeyClicked)
        cmdKey.toolTip = "Command Line"
        showCmdKey()
        let cmdBar = NSStackView(views: [promptLabel, cmdField, cmdKey])
        cmdBar.spacing = 6
        cmdBar.setHuggingPriority(.defaultHigh, for: .vertical)   // as tall as its line: the panels take the rest (N21)
        cmdBar.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 2, right: 8)
        return cmdBar
    }

    /// The window (title bar, command line, key bar) and every part that draws its own colors.
    func applyTheme() {
        let t = Theme.current
        window.appearance = t.appearance
        window.backgroundColor = t.background ?? .windowBackgroundColor
        window.titlebarAppearsTransparent = t.background != nil   // the toolbar shows the background too
        promptLabel.textColor = t.hidden
        cmdField.textColor = t.text
        panels.forEach { $0.applyTheme() }
        sidebar.applyTheme()
        terminal.applyTheme()
    }

    /// The registry's menus (`Command.menu`), in menu bar order; Window goes before Help. F1 lists them too (`KeyHelp.groups`).
    static let menus = ["Kermo", "File", "Edit", "Mark", "View", "Go", "Server", "Git", "Window", "Help"]

    enum MenuNode {
        case command(Command), submenu(String, [MenuNode]), separator
    }

    /// The items of the menu at `path` ("View", "View/Sort By"): its commands and its submenus, by `group`, then in the
    /// registry's order; a submenu stands where its first item would, a separator goes between groups.
    static func menuItems(_ commands: [Command], in path: String) -> [MenuNode] {
        let under = commands.enumerated().filter { !$0.element.hidden && $0.element.menu.map { $0 == path || $0.hasPrefix(path + "/") } == true }
        var slots: [(group: Int, index: Int, node: MenuNode)] = []
        var subs: [String] = []
        for (i, c) in under {
            if c.menu == path { slots.append((c.group, i, .command(c))); continue }
            let name = String(c.menu!.dropFirst(path.count + 1).prefix { $0 != "/" })
            if subs.contains(name) { continue }
            subs.append(name)
            let sub = path + "/" + name
            let first = under.filter { $0.element.menu == sub || $0.element.menu!.hasPrefix(sub + "/") }.map { ($0.element.group, $0.offset) }.min { $0 < $1 }!
            slots.append((first.0, first.1, .submenu(name, menuItems(commands, in: sub))))
        }
        slots.sort { ($0.group, $0.index) < ($1.group, $1.index) }
        return slots.indices.flatMap { i in i > 0 && slots[i - 1].group != slots[i].group ? [.separator, slots[i].node] : [slots[i].node] }
    }

    /// The registry's commands in the menu bar's order, menu by menu, a submenu's where it stands (F1's order).
    static func menuOrder(_ commands: [Command]) -> [Command] {
        func walk(_ nodes: [MenuNode]) -> [Command] {
            nodes.flatMap { n -> [Command] in
                switch n {
                case .command(let c): [c]
                case .submenu(_, let items): walk(items)
                case .separator: []
                }
            }
        }
        return menus.flatMap { walk(menuItems(commands, in: $0)) }
    }

    /// «⋯» in the terminal's top row: View ▸ Terminal Pane's items, the marks' with their keys there (`terminalBranches`).
    func terminalMenu() -> NSMenu {
        let menu = NSMenu()
        for n in Self.menuItems(commands, in: "View/Terminal Pane") {
            guard case .command(let c) = n else { menu.addItem(.separator()); continue }
            let key = (Self.terminalBranchKeys[c.id].flatMap { b in commands.first { $0.id == b } } ?? c).keys.first
            let it = NSMenuItem(title: c.title, action: #selector(menuCommand(_:)), keyEquivalent: key?.menuKey ?? "")
            it.keyEquivalentModifierMask = key?.flags ?? []
            it.target = self
            it.representedObject = c.id
            menu.addItem(it)
        }
        return menu
    }

    /// The menu bar made again: the keymap changed, or what is live in it came or went (Window ▸ AI Scope).
    @discardableResult func installMenu() -> NSMenu {
        let menu = makeMenu()
        NSApp.mainMenu = menu
        updateMenuKeys(menu)
        return menu
    }

    func makeMenu() -> NSMenu {
        let main = NSMenu()
        // Not commands: what's live in a menu, after the registry's items there.
        let live: [String: () -> [NSMenuItem]] = ["Server/Ports & Tunnels": { [unowned self] in tunnelMenuItems() }]
        func fill(_ menu: NSMenu, _ nodes: [MenuNode], path: String) {
            for n in nodes {
                switch n {
                case .separator: menu.addItem(.separator())
                case .command(let c):
                    let it = NSMenuItem(title: c.title, action: #selector(menuCommand(_:)), keyEquivalent: c.keys.first?.menuKey ?? "")
                    it.keyEquivalentModifierMask = c.keys.first?.flags ?? []
                    it.target = self
                    it.representedObject = c.id
                    menu.addItem(it)
                case .submenu(let title, let items):
                    let p = path + "/" + title, sub = live[p].map { LiveMenu(title: title, $0) } ?? NSMenu(title: title)
                    fill(sub, items, path: p)
                    (sub as? LiveMenu)?.fixed = sub.items
                    menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
                }
            }
        }
        @discardableResult func submenu(_ title: String, _ items: [NSMenuItem], trailing: [NSMenuItem] = []) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            fill(menu, Self.menuItems(commands, in: title), path: title)
            trailing.forEach(menu.addItem)
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
            return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
            it.keyEquivalentModifierMask = mods
            it.tag = tag
            return it
        }
        let head: [String: [NSMenuItem]] = [
            "File": [item("Save", #selector(Editor.saveDocument(_:)), "s"), item("Save As…", #selector(Editor.saveDocumentAs(_:)), "s", [.command, .shift]),
                     item("Ensure Final Newline", #selector(Editor.toggleFinalNewline(_:)), ""), .separator()],
            // Standard responder-chain items: text fields handle them as text; panels as files.
            "Window": [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)), ""),
                       .separator(), item("Main Window", #selector(showMainWindow(_:)), "0")] + (agents.map { [$0.menuItem()] } ?? []),
            "Edit": [
                item("Undo", Selector(("undo:")), "z"),
                item("Redo", Selector(("redo:")), "z", [.command, .shift]),
                .separator(),
                item("Cut", #selector(NSText.cut(_:)), "x"),   // text only: a panel moves files with ⌥⌘V
                item("Copy", #selector(NSText.copy(_:)), "c"),
                item("Paste", #selector(NSText.paste(_:)), "v"),
                item("Select All", #selector(NSResponder.selectAll(_:)), "a"),
                item("Find…", #selector(NSResponder.performTextFinderAction(_:)), "f", tag: NSTextFinder.Action.showFindInterface.rawValue),
                item("Find Next", #selector(NSResponder.performTextFinderAction(_:)), "g", tag: NSTextFinder.Action.nextMatch.rawValue),
                .separator(),
            ],
        ]
        let tail: [String: [NSMenuItem]] = [
            "Kermo": [.separator(), item("Hide Kermo", #selector(NSApplication.hide(_:)), "h"), item("Quit Kermo", #selector(NSApplication.terminate(_:)), "q")],
            "Server": [.separator(), toolsMenuItem()],
            "Window": [.separator(), item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), "")],
        ]
        for title in Self.menus {
            let menu = submenu(title, head[title] ?? [], trailing: tail[title] ?? [])
            if title == "Window" { NSApp.windowsMenu = menu }   // AppKit lists the open windows below
            if title == "Help" { NSApp.helpMenu = menu }   // macOS puts its search there: it finds every menu item
        }
        return main
    }

    // MARK: - Command line

    /// One check per folder at a time: on a share that stopped answering, each Tab or tab switch would hold one more thread.
    private static let folderChecks = Coalesced<Bool>()

    @objc private func cmdKeyClicked() { run("cmdline.focus") }

    /// The command line's key, as the keymap has it now.
    private func showCmdKey() {
        let key = commands.first { $0.id == "cmdline.focus" }?.keys.first?.display ?? "⌘E"
        cmdKey.attributedTitle = KeyCap.text(key, font: .systemFont(ofSize: 12))
        cmdKey.setAccessibilityLabel("Command Line, " + key)
    }

    /// The sidebar's Git section follows the active panel: its work tree, or none.
    private func updateGitRow() {
        sidebar.showGit(active.git.map { GitRow(status: $0, server: active.remote?.target.host) })
    }

    private func updatePrompt() {
        guard panels.indices.contains(activeIndex) else { return }
        cmdField.isHidden = terminal?.isFull == true   // ⌘E doesn't work under the terminal; the prompt label stays (host:cwd of an SSH tab)
        // A tab up front: its shell's folder (an SSH tab's: its server and what the shell told, OSC 7), not the panel's under it.
        let remote: (host: String, dir: String?)?
        var local = active.path
        if terminal?.isFull == true, let t = terminal.current { remote = t.host.map { ($0, t.cwd) }; local = t.folder ?? local }
        else { remote = (active.remote ?? active.parked).map { (SavedServer.name(for: $0.target.asUser), $0.dir) }   // ⌘E's user, not root
            ?? active.list.map { (SavedServer.name(for: $0.source.target.asUser), nil) } }
        let path = remote.map { r in r.dir.map { "\(r.host):\($0)" } ?? r.host } ?? (local as NSString).abbreviatingWithTildeInPath   // a place's name, no emoji
        promptLabel.stringValue = path + " $"   // ⌘E runs as the user, on a root panel too (`commandLineKeys(root:)` says so)
        let root = terminal?.isFull == true ? nil : (active.remote ?? active.parked).flatMap { $0.target.sudo ? $0 : nil }
        keyBar.list = focusedKeys   // the command line's, a list's, or nil: the registry's layers
        sidebar.highlight(sidebarKey)
        keyBar.server = (active.remote ?? active.parked) != nil
        keyBar.archive = active.archive != nil
        let to = other.remote ?? other.parked
        keyBar.target = other.list != nil ? nil : KeyBarModel.target(server: to.map { (SavedServer.name(for: $0.target), SavedServer.isProd($0.target)) },
                                                                       folder: other.path, panels: panels.count)   // a list: no F5 into it
        updateGitRow()
        window?.title = root.map { "\($0.target.shown):\($0.dir)" }?.bidiVisible ?? path.bidiVisible   // what the panel's header says
        guard remote == nil else { window?.representedURL = nil; return }
        let dir = active.path   // proxy icon, once the folder is known to be there (asked off the main thread)
        Task {
            let exists = await Self.folderChecks.run(dir) { FileManager.default.fileExists(atPath: dir) }
            if panels.indices.contains(activeIndex), active.remote == nil, terminal?.isFull != true, active.path == dir { window?.representedURL = exists ? URL(fileURLWithPath: dir) : nil }
        }
    }

    func focusCommandLine() {
        historyIndex = history.count   // this host's history may be another length than the one ↑ last walked
        window.makeFirstResponder(cmdField)
    }

    /// ⌃↩ / ⌃⇧↩ (MC): the cursor item's name / the marked items' full paths (quoted as for ⌘E) into the command line —
    /// the ⌘E field, or, while the terminal is up, the shell in its current tab (one on the panel's machine). Focus stays.
    func insertIntoCommandLine(paths: Bool) {
        guard let text = shellContext.expand(paths ? "%S" : "%f"), !text.isEmpty else { return NSSound.beep() }
        if terminalActive {
            if !terminal.insert(text + " ", on: active.remote?.target) { NSSound.beep() }
        } else {
            let cur = cmdField.stringValue
            cmdField.stringValue = cur + (cur.isEmpty || cur.hasSuffix(" ") ? "" : " ") + text + " "
        }
    }

    /// ⌘E history is per host — the local one and each server's — so `rm …` typed on a server isn't offered here (R1).
    private var history: [String] {
        get { defaults.stringArray(forKey: Self.historyKey(active.remote?.target ?? active.list?.source.target)) ?? [] }
        set { defaults.set(newValue, forKey: Self.historyKey(active.remote?.target ?? active.list?.source.target)) }
    }
    /// "cmdHistory" locally (as before), "cmdHistory.deploy@web:22" on a server.
    nonisolated static func historyKey(_ server: SFTPTarget?) -> String { server.map { "cmdHistory.\($0.host):\($0.port ?? 22)" } ?? "cmdHistory" }

    /// The command line's keys, as `control(_:textView:doCommandBy:)` and the keyDown monitor (⌘↩) take them: the key
    /// bar while it has the focus — the line itself only says "Type a command". A slot's click runs `commandLineKey`, as
    /// the key. Not ⌃↩ (Insert Name): in a text field macOS takes it for the field's context menu.
    static let commandLineKeys = [
        KeySlot(key: "↩", label: "Run in Shell", id: "cmdline.shell"), KeySlot(key: "⇧↩", label: "Output Window", id: "cmdline.window"),
        KeySlot(key: "⌘↩", label: "Run in Terminal", id: "cmdline.terminal"), KeySlot(key: "↑↓", label: "History", id: nil),
        KeySlot(key: "⎋", label: "Back to Panel", id: "cmdline.back"), KeySlot(key: "%f %s %d %D", label: "Name, Marked, Here, Other", id: nil),
    ]

    /// On a root panel, one more: whose shell ⌘E runs in — the server user's, not root's (R-31).
    static func commandLineKeys(root: SFTPTarget?) -> [KeySlot] {
        guard let t = root else { return commandLineKeys }
        let user = t.host.lastIndex(of: "@").map { String(t.host[..<$0]) } ?? "your user"
        return commandLineKeys + [KeySlot(key: "", label: "Runs as \(user), not root".bidiVisible, id: nil)]
    }

    var commandLineFocused: Bool { cmdField.currentEditor().map { $0 === window.firstResponder } ?? false }

    /// The keys of the text field that has the focus — the command line's, a panel's quick filter's — for the key bar;
    /// nil: the panels' (or the terminal's).
    var focusedKeys: [KeySlot]? {
        if commandLineFocused { return Self.commandLineKeys(root: (active.remote ?? active.parked).flatMap { $0.target.sudo ? $0.target : nil }) }
        if panels.contains(where: \.pathFocused) { return PanelViewController.pathKeys }
        if panels.contains(where: \.filterFocused) { return PanelViewController.filterKeys }
        return terminalActive ? nil : activePanel?.list.map(listKeys)   // a list's: its row's keys in its words
    }

    /// What a key of the command line does — pressed there, or its slot clicked.
    func commandLineKey(_ id: String) {
        switch id {
        case "cmdline.shell": runCommandLine(in: .shell)
        case "cmdline.window": runCommandLine(in: .window)
        case "cmdline.terminal": runCommandLine(in: .terminalApp)
        case "cmdline.back": window.makeFirstResponder(active.table)
        default: break
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard control === cmdField else { return false }
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):   // ↩ and ⇧↩; ⌘↩ is a key equivalent (the keyDown monitor), ⌃↩ / ⌥↩ other selectors
            commandLineKey(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? "cmdline.window" : "cmdline.shell")
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            guard !history.isEmpty else { return true }
            historyIndex = min(max(historyIndex + (sel == #selector(NSResponder.moveUp(_:)) ? -1 : 1), 0), history.count)
            textView.string = historyIndex < history.count ? history[historyIndex] : ""
            textView.selectedRange = NSRange(location: textView.string.utf16.count, length: 0)
        case #selector(NSResponder.cancelOperation(_:)):
            commandLineKey("cmdline.back")
        default:
            return false
        }
        return true
    }

    /// ↩ / ⇧↩ / ⌘↩ in the ⌘E field: the line goes to its history and runs where `dest` says; the focus returns to the panel.
    private func runCommandLine(in dest: ShellWhere) {
        let command = cmdField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !command.isEmpty else { return }
        if let hint = active.parkedHint { return active.flash(hint) }   // it'd run in the local folder behind it; a list's: on its server
        var h = history
        h.removeAll { $0 == command }
        h.append(command)
        history = Array(h.suffix(200))
        historyIndex = history.count
        cmdField.stringValue = ""
        window.makeFirstResponder(active.table)
        runShell(command, in: dest)
    }

    func controlTextDidBeginEditing(_ obj: Notification) { historyIndex = history.count }

    // MARK: - Dialogs (sheets on the main window)

    /// `select`: what's selected in `value` (else all of it, or its base name with `selectBaseName`). `strip`: the
    /// server it's about — production or root says so over the field, as a `Confirm` does; `items`: what it's about.
    func prompt(_ message: String, value: String, ok: String, info: String = "", selectBaseName: Bool = false, select: NSRange? = nil,
                strip: SFTPTarget? = nil, items: [Confirm.Item] = []) async -> String? {
        if let answer = Self.prompting { return await answer(message) }
        let alert = NSAlert()
        alert.messageText = message.bidiVisible
        alert.informativeText = info.bidiVisible
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
        let above = [strip.flatMap { Confirm.strip(Chip.of($0), SavedServer.name(for: $0.asUser)) }, items.count > 1 ? Confirm.list(items) : nil].compactMap { $0 }
        alert.accessoryView = above.isEmpty ? field : Confirm.stack(above + [field], width: 420)
        alert.window.initialFirstResponder = field
        let response: NSApplication.ModalResponse = await withCheckedContinuation { cont in
            alert.beginSheetModal(for: window) { cont.resume(returning: $0) }
            if selectBaseName {   // "report.txt" → select "report", like Finder
                let base = (value as NSString).deletingPathExtension
                field.currentEditor()?.selectedRange = NSRange(location: 0, length: (base.isEmpty ? value : base).utf16.count)
            }
            if let select { field.currentEditor()?.selectedRange = select }
        }
        window.makeFirstResponder(active.table)
        return response == .alertFirstButtonReturn ? field.stringValue : nil
    }

    /// A root panel's sudo password for `t`'s server: a sheet on the window in front (an editor saving, say), never shown
    /// again or kept anywhere but `SudoPasswords` (and the Keychain, if ticked). `wrong`: sudo refused the one before.
    func askSudoPassword(_ t: SFTPTarget, wrong: Bool) async -> (password: String, save: Bool)? {
        let q = AskpassSheet.sudo(t, wrong: wrong), alert = q.confirm.alert()
        alert.window.initialFirstResponder = q.field
        return await Self.sheet(alert, on: AskpassSheet.window()) == 0 ? (q.field.stringValue, q.save.state == .on) : nil
    }

    /// A sheet with `buttons` (the last one is Cancel / ⎋) on `sheetWindow` (default: the main one); returns the index pressed.
    /// `default`: the button ↩ answers (else the first). Esc still answers Cancel when ↩ took its key.
    func choose(_ message: String, info: String, _ buttons: [String], default: Int? = nil, on sheetWindow: NSWindow? = nil) async -> Int {
        if let answer = Self.answering { Self.answeredInfo = info; return answer(message, buttons, `default`) }
        let on = sheetHost(sheetWindow)
        if !NSApp.isActive { NSApp.requestUserAttention(.criticalRequest) }   // asked by a save in another app: the Dock icon bounces
        return await Self.sheet(Self.alert(message, info: info, buttons, default: `default`), on: on)
    }

    /// Where a sheet goes: `w`, else the main window — back first if it's out of sight (closed, in the Dock, Kermo in
    /// the menu bar alone): a sheet there would wait unseen, and an upload behind it (D-179). Asked while another app is
    /// in front (a save there): shown, and the Dock icon back to bounce, but not in front — keys typed there stay there.
    private func sheetHost(_ w: NSWindow?) -> NSWindow {
        if let w { return w }
        guard !window.isVisible else { return window }
        if NSApp.isActive { bringBack(window) } else {
            if NSApp.isHidden { NSApp.unhideWithoutActivation() }   // ⌘H: else nothing of Kermo shows
            Self.activation(.regular, nil)
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.orderFront(nil)
        }
        return window
    }

    /// Tests: answers `choose` and `confirm` instead of a sheet (the message, the buttons, the one ↩ presses);
    /// `answeredInfo` is what the last one said under its title.
    static var answering: (@MainActor (String, [String], Int?) -> Int)?
    /// Tests: answers `prompt` instead of a sheet (its message; nil is Cancel).
    static var prompting: (@MainActor (String) async -> String?)?
    static var answeredInfo = ""

    /// `alert` as a sheet on `window`; the button's index.
    /// `goesWithTask`: whoever asked may go away (an agent that hung up) — the question goes with its cancelled
    /// task, answered as ⎋ would: the button that has it, else the last.
    static func sheet(_ alert: NSAlert, on window: NSWindow, goesWithTask: Bool = false) async -> Int {
        guard goesWithTask else { return await withCheckedContinuation { cont in sheet(alert, on: window) { cont.resume(returning: $0) } } }
        let cancel = alert.buttons.firstIndex { $0.keyEquivalent == "\u{1b}" } ?? alert.buttons.count - 1
        guard !Task.isCancelled else { return cancel }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in sheet(alert, on: window) { cont.resume(returning: $0 < 0 ? cancel : $0) } }
        } onCancel: { Task { @MainActor in if alert.window.sheetParent != nil { window.endSheet(alert.window) } } }
    }

    /// The same, the sheet up before this returns (a window's close asks while it stays); `then` gets the index.
    static func sheet(_ alert: NSAlert, on window: NSWindow, then: @escaping @MainActor (Int) -> Void) {
        let keys = safeKeys(alert)
        alert.beginSheetModal(for: window) { r in
            MainActor.assumeIsolated {
                keys.map(NSEvent.removeMonitor)
                then(r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
            }
        }
    }

    /// `alert` app-modal, where there's no window to put it on or it's about the whole app (Quit); the button's index.
    static func modal(_ alert: NSAlert) -> Int {
        let keys = safeKeys(alert)
        defer { keys.map(NSEvent.removeMonitor) }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    /// A Cancel that took ↩ (`alert(default:)`, `Confirm.safe`: the last button, "Keep Mine" too) answers ⎋ too, and
    /// an action on ⌘↩ answers that: caught before AppKit matches keys, so no button's plain ↩ can take it.
    private static func safeKeys(_ alert: NSAlert) -> Any? {
        let (cancel, action) = keyRoles(alert)
        guard cancel != nil || action != nil else { return nil }
        return NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.window === alert.window else { return e }
            let command = e.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
            if e.keyCode == 53, let cancel { cancel.performClick(nil) }   // ⎋
            else if let action, command, e.keyCode == 36 || e.keyCode == 76 { action.performClick(nil) }   // ⌘↩
            else { return e }
            return nil
        }
    }

    /// Who answers ⎋ and ⌘↩ in `safeKeys`: the Cancel that took ↩ — titled Cancel, or the last button (Keep Mine)
    /// where an action takes ⌘↩ — and that action (`Confirm.commandReturn`). A plain ↩ elsewhere (the server sheet's
    /// Save) is no Cancel: ⎋ stays AppKit's there.
    static func keyRoles(_ alert: NSAlert) -> (cancel: NSButton?, action: NSButton?) {
        let action = alert.buttons.first { $0.identifier == Confirm.commandReturn }
        let cancel = alert.buttons.first {
            $0.keyEquivalent == "\r" && $0.keyEquivalentModifierMask.isEmpty && ($0.title == "Cancel" || ($0 === alert.buttons.last && action != nil))
        }
        return (cancel, action)
    }

    static func alert(_ message: String, info: String, _ buttons: [String], default: Int? = nil) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = message.bidiVisible
        alert.informativeText = info.bidiVisible
        alert.alertStyle = .warning
        buttons.forEach { alert.addButton(withTitle: $0) }
        if let d = `default` {   // a button has one key: ↩ moves to it, off the rest
            alert.buttons.forEach { $0.keyEquivalent = $0.title == "Cancel" ? "\u{1b}" : "" }   // a Cancel keeps ⎋
            alert.buttons[d].keyEquivalent = "\r"
        }
        return alert
    }

    /// Every question before something that changes things (`Confirm`): a sheet on `sheetWindow` (default: the main
    /// one); the index in `c.buttons` — the action 0, Cancel the last. Tests answer it through `answering`, ↩ being
    /// Cancel's index where `c.safe`.
    func confirm(_ c: Confirm, on sheetWindow: NSWindow? = nil, goesWithTask: Bool = false) async -> Int {
        if let answer = Self.answering {
            Self.answeredInfo = [c.runs, c.command, c.note].compactMap { $0 }.joined(separator: "\n")
            return answer(c.title, c.buttons, c.safe ? c.buttons.count - 1 : nil)
        }
        let on = sheetHost(sheetWindow)
        if !NSApp.isActive { NSApp.requestUserAttention(.criticalRequest) }
        return await Self.sheet(c.alert(), on: on, goesWithTask: goesWithTask)
    }

    /// On `sheetWindow` (an editor's, about its document), else the main window.
    func showError(_ error: Error, on sheetWindow: NSWindow? = nil) {
        let alert = NSAlert(error: error)
        alert.messageText = alert.messageText.bidiVisible
        alert.beginSheetModal(for: sheetHost(sheetWindow))
    }
}

extension NSMenu {
    /// Its items and its submenus' items, all the way down (File ▸ As Administrator ▸ …).
    var allItems: [NSMenuItem] { items.flatMap { [$0] + ($0.submenu?.allItems ?? []) } }
}
