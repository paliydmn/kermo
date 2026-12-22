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
        guard !retries.keys.contains(where: { ServerLock.same($0, t) }) else { return }
        let cancel = CancelFlag(), login = Self.quietLogin
        retries[t] = cancel
        Task { [weak self] in
            var why = "Not connected"
            await ServerLock.learn([t])   // root's by ~/.ssh/config, production's by another name
            if let self, retries.keys.contains(where: { $0 != t && ServerLock.same($0, t) }) || waiting(for: t).isEmpty {   // one server written two ways
                if retries[t] === cancel { retries[t] = nil }
                return
            }
            for wait in Self.waits {
                try? await Task.sleep(for: .seconds(wait))
                while !Masters.online(), !cancel.isCancelled { try? await Task.sleep(for: .seconds(2)) }   // no network: no try spent
                guard !cancel.isCancelled, Self.mayRetry(t) else { break }
                let r = await Blocking.run { Result { try login(t, cancel) } }
                guard !cancel.isCancelled else { break }
                if case .failure(let e) = r {
                    let lines = e.localizedDescription.split(whereSeparator: \.isNewline).map(String.init)
                    why = ((e as? SFTPError)?.hostKey == nil ? lines.last : lines.first) ?? why
                    if ToolMonitor.wouldAsk(e.localizedDescription) { break }   // refused, not unreachable: again is no use, and fail2ban counts
                    continue
                }
                guard let self else { return }
                retries[t] = nil
                for tab in waiting(for: t) { comeBack(tab) }
                onChange?()   // nobody waits any more: the connection goes (`releaseIdleServers`)
                return
            }
            guard let self else { return }
            guard retries[t] === cancel else { onChange?(); return }   // stopped: a login that got through meanwhile goes too
            retries[t] = nil
            for tab in waiting(for: t) { settle(tab, why: why) }
        }
    }

    private func waiting(for t: SFTPTarget) -> [Tab] { tabs.filter { $0.retrying && $0.target.map { ServerLock.same($0, t) } == true } }

    /// Its server's connection is up: a new shell in the folder the old one was in — once nothing has been typed in the
    /// tab for a while: a line half typed must not go on in it.
    private func comeBack(_ tab: Tab) {
        Task {
            while tab.retrying, ProcessInfo.processInfo.systemUptime - tab.view.lastInput < Self.quietBefore { try? await Task.sleep(for: .milliseconds(200)) }
            guard tab.retrying, tabs.contains(where: { $0 === tab }), let t = tab.target else { return }
            guard Self.mayRetry(t) else { return settle(tab, why: "Not connected") }
            tab.retrying = false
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

    /// Those of `these` that reconnect don't any more, and wait for ↩: ⎋, Disconnect, the screen locked.
    func giveUp(_ these: [Tab]) {
        for tab in these where tab.retrying {
            stopRetrying(tab)
            settle(tab, why: "Not connected")
        }
    }

    /// `tab` waits no more — with the last one of its server the tries end.
    func stopRetrying(_ tab: Tab) {
        guard tab.retrying else { return }
        tab.retrying = false
        guard let t = tab.target, waiting(for: t).isEmpty else { return }
        for k in retries.keys where ServerLock.same(k, t) { retries.removeValue(forKey: k)?.cancel() }
    }

    /// Disconnect, before its connection ends: its sessions' ends aren't drops, and nothing goes on trying.
    func letGo(where match: (SFTPTarget) -> Bool) {
        let its = tabs.filter { $0.target.map(match) == true }
        its.forEach { $0.byKermo = true }
        giveUp(its)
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
                giveUp(still)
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
