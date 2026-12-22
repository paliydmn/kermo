import AppKit
import DFMCore

// SSH sessions that ended (task 25): Reconnect All…, and one that dropped while in use logged in again by itself —
// quietly, to a server that isn't production, root's or locked, a few times. It's a new shell in the same folder: what
// ran in the old one is gone, and the tab says so.

extension EmbeddedTerminal {
    /// What is known of an SSH session as its `ssh` ends. The exit code alone doesn't tell a drop: Disconnect, a SIGHUP
    /// and an `exit 255` all give 255 (measured 2026-12-22, OpenSSH 10).
    struct Drop {
        var status: Int32
        /// Its login was seen through: a password prompt cut short is no session.
        var loggedIn = false
        /// Disconnect, a tab closed.
        var byKermo = false
        var prod = false, root = false, locked = false
        /// Seconds since something was typed there: an `exit`, or a line whose rest would go into the new shell.
        var quiet: TimeInterval = .infinity
        /// It was itself brought back so, this many seconds ago: not over and over.
        var again: TimeInterval?
        var on = true

        var reconnects: Bool {
            on && status == 255 << 8 && loggedIn && !byKermo && !prod && !root && !locked && quiet >= EmbeddedTerminal.quietBefore && again ?? .infinity >= 60
        }
    }
    nonisolated static let quietBefore: TimeInterval = 3

    /// The login by itself: a key or a saved password, never a question. Tests: theirs, and their waits.
    nonisolated(unsafe) static var quietLogin: @Sendable (SFTPTarget, CancelFlag) throws -> Void = { try SFTP.startMaster($0, env: SSHAskpass.quietEnv, cancel: $1) }
    nonisolated(unsafe) static var waits = Array(ToolMonitor.backoff.prefix(5))

    /// Now, too: a server marked production or locked meanwhile isn't gone to.
    private static func mayRetry(_ t: SFTPTarget) -> Bool {
        DropTerminalView.on("terminalAutoReconnect") && !SavedServer.isProd(t) && !ServerLock.logsInAsRoot(t) && !ServerLock.needsUnlock(t)
    }

    func drop(_ tab: Tab, status: Int32) -> Drop {
        guard let t = tab.target else { return Drop(status: status) }
        let now = ProcessInfo.processInfo.systemUptime
        return Drop(status: status, loggedIn: tab.loggedIn, byKermo: tab.byKermo, prod: SavedServer.isProd(t), root: ServerLock.logsInAsRoot(t),
                    locked: ServerLock.needsUnlock(t), quiet: now - tab.view.lastInput, again: tab.auto ? now - tab.began : nil,
                    on: DropTerminalView.on("terminalAutoReconnect"))
    }

    /// One login a server, whatever number of its tabs waits: four tabs each trying would look like an attack to it.
    func retry(_ t: SFTPTarget) {
        let key = ServerRow.key(t)
        guard retries[key] == nil else { return }
        let cancel = CancelFlag(), login = Self.quietLogin
        retries[key] = cancel
        Task { [weak self] in
            var why = "Not connected"
            await ServerLock.learn([t])   // root's by ~/.ssh/config, production's by another name
            for wait in Self.waits {
                try? await Task.sleep(for: .seconds(wait))
                while !Masters.online(), !cancel.isCancelled { try? await Task.sleep(for: .seconds(2)) }   // no network: no try spent
                guard !cancel.isCancelled, Self.mayRetry(t) else { break }
                let r = await Blocking.run { Result { try login(t, cancel) } }
                guard !cancel.isCancelled else { break }
                if case .failure(let e) = r {
                    why = e.localizedDescription.split(whereSeparator: \.isNewline).last.map(String.init) ?? why
                    if ToolMonitor.wouldAsk(e.localizedDescription) { break }   // refused, not unreachable: again is no use, and fail2ban counts
                    continue
                }
                guard let self else { return }
                retries[key] = nil
                for tab in waiting(for: key) { comeBack(tab) }
                onChange?()   // nobody waits any more: the connection goes (`releaseIdleServers`)
                return
            }
            guard let self else { return }
            guard retries[key] === cancel else { onChange?(); return }   // stopped: a login that got through meanwhile goes too
            retries[key] = nil
            for tab in waiting(for: key) { settle(tab, why: why) }
        }
    }

    private func waiting(for key: String) -> [Tab] { tabs.filter { $0.retrying && $0.target.map(ServerRow.key) == key } }

    /// Its server's connection is up: a new shell in the folder the old one was in — once nothing has been typed in the
    /// tab for a while: a line half typed must not go on in it.
    private func comeBack(_ tab: Tab) {
        Task {
            while tab.retrying, ProcessInfo.processInfo.systemUptime - tab.view.lastInput < Self.quietBefore { try? await Task.sleep(for: .milliseconds(200)) }
            guard tab.retrying, tabs.contains(where: { $0 === tab }), let t = tab.target else { return }
            guard Self.mayRetry(t) else { return settle(tab, why: "Not connected") }
            tab.retrying = false
            tab.view.say("\r\n\u{1b}[33m[new session on \(SavedServer.name(for: t).listed) in \(tab.cwd?.listed ?? "its home folder")]\u{1b}[0m\r\n")
            start(tab, cwd: tab.cwd, auto: true)
            render()
        }
    }

    /// It waits for ↩ from now on, and says why.
    private func settle(_ tab: Tab, why: String) {
        tab.retrying = false
        offer(tab, why: why)
        render()
    }

    /// ⎋ in a tab that reconnects, Disconnect, ↩: `tab` waits no more — with the last one of its server the tries end.
    func stopRetrying(_ tab: Tab) {
        guard tab.retrying else { return }
        tab.retrying = false
        guard let key = tab.target.map(ServerRow.key), waiting(for: key).isEmpty else { return }
        retries.removeValue(forKey: key)?.cancel()
    }

    /// Disconnect, before its connection ends: its sessions' ends aren't drops, and nothing goes on trying.
    func letGo(where match: (SFTPTarget) -> Bool) {
        for tab in tabs where tab.target.map(match) == true {
            tab.byKermo = true
            if tab.retrying { stopRetrying(tab); settle(tab, why: "Not connected") }
        }
    }

    var disconnected: [Tab] { tabs.filter { $0.host != nil && $0.exitStatus != nil } }

    /// Reconnect All SSH Sessions: every one that ended, in every tab — production's and root's too, it's asked for.
    /// A server's first session logs in, the others ride its connection; a locked server asks for Touch ID once, a
    /// refusal leaves its own sessions as they are.
    func reconnectAll() {
        guard !disconnected.isEmpty else { return NSSound.beep() }
        var servers: [(key: String, tabs: [Tab])] = []
        for tab in disconnected {
            let key = ServerRow.key(tab.target!)
            if let i = servers.firstIndex(where: { $0.key == key }) { servers[i].tabs.append(tab) } else { servers.append((key, [tab])) }
        }
        Task {
            for (_, tabs) in servers {
                if ServerLock.needsUnlock(tabs[0].target!), await !ServerLock.authorize(tabs[0].target!) { continue }
                let still = tabs.filter { t in t.exitStatus != nil && self.tabs.contains { $0 === t } }   // closed, or ↩ meanwhile
                still.forEach(stopRetrying)
                guard let first = still.first else { continue }
                first.followers = Array(still.dropFirst())
                again(first)
            }
            render()
        }
    }

    func again(_ tab: Tab) {
        tab.view.say("\r\n")
        start(tab, cwd: tab.cwd)
    }

    /// The `ssh` just started in `tab` is logged in: the sessions waiting for it start.
    func loggedIn(_ tab: Tab) {
        tab.loggedIn = true
        let next = tab.followers.filter { t in t.exitStatus != nil && tabs.contains { $0 === t } }
        tab.followers = []
        next.forEach(again)
        if !next.isEmpty { render() }
    }
}
