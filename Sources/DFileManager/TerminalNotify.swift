import AppKit
import DFMCore
import SwiftTerm

// Notify When Done (task 25): one command, asked for while it runs; its end told by macOS — the tab, how long, the exit
// code if its shell says it (OSC 133). Never the command line: there may be a password in it, and a notification shows
// on a locked screen.

extension EmbeddedTerminal {
    /// A command waited for in a pane: from its ↩, a local one's program.
    @MainActor final class Awaited {
        let since: Date, program: String?
        fileprivate var exits: TerminalOscObservation?
        init(since: Date, program: String?) { (self.since, self.program) = (since, program) }
    }

    /// On for what runs in `t` now, or off again. Why it can't, for the status line; nil: done.
    func toggleNotify(_ t: Tab) -> String? {
        defer { render() }
        guard t.awaited == nil else { t.awaited = nil; return nil }
        guard t.isRunning, !t.takesText else { return "Nothing is running in this tab" }
        if t.showsAnotherMachine { return "What runs in “\(t.foreground ?? "ssh")” can't be seen from here: use an SSH tab on that server" }
        if t.host != nil, !t.view.promptSaysSo { return "\(SavedServer.name(for: t.target!))'s shell doesn't say when it's done (no bracketed paste)" }
        let a = Awaited(since: t.view.lastReturn ?? Date(), program: t.foreground)
        t.awaited = a
        a.exits = t.view.observeOscEvents { [weak self, weak t, weak a] e in
            guard e.code == 133, let code = DropTerminalView.exitCode(e.payload) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let t, let a, t.awaited === a { self.done(t, exit: code) } } }
        }
        Task { [weak self, weak t] in   // looked at only while it's waited for
            var seen = 0
            while let self, let t, t.awaited === a, t.isRunning {
                seen = t.takesText ? seen + 1 : 0
                // Between the jobs of `a && b` or a loop the shell has the terminal a moment: its line editor isn't up then.
                // One that never says so, though a program in it did (a REPL in macOS's own bash): longer.
                if seen == (t.host == nil && t.view.promptSaysSo && !t.bracketed ? 10 : 2) { return self.done(t, exit: nil) }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        return nil
    }

    private func done(_ t: Tab, exit code: Int32?) {
        guard let a = t.awaited else { return }
        t.awaited = nil
        // On a server, without the shell's word, a program's own prompt (a question, a REPL) looks the same.
        say(t, t.host != nil && code == nil ? "ready for input" : "command finished", [a.program, code.map { "exit \($0)" }, Activity.duration(Date().timeIntervalSince(a.since))])
        render()
    }

    /// Its session ended under a command waited for: how the command did isn't known.
    func lost(_ t: Tab, dropped: Bool) {
        guard t.awaited != nil else { return }
        t.awaited = nil
        say(t, dropped ? "connection lost" : "session ended", ["not known whether the command finished"])
    }

    /// Not while you see it. The name is the tab's or its server's, never the title: a shell may put the command line there.
    private func say(_ t: Tab, _ what: String, _ about: [String?]) {
        let g = groups.first { $0.panes.contains { $0 === t } }
        let name = g?.name ?? t.target.map(SavedServer.name(for:)) ?? t.folder.map(Self.folderName) ?? "Shell"
        guard !(isShown && shows(t) && inFront()) else { return }
        let body = about.compactMap { $0 }.joined(separator: " · "), id = t.id.uuidString
        Task {
            if await ToolJobs.notices.allowed() == true { ToolJobs.notices.post("terminal-" + id, "\(name.bidiVisible): \(what)", body, ["terminal": id]) }
        }
    }
}

extension AppDelegate {
    /// Notify When Done, for `t` or the current pane.
    func notifyWhenDone(_ t: EmbeddedTerminal.Tab? = nil) {
        guard let t = t ?? terminal.current else { return NSSound.beep() }
        if let why = terminal.toggleNotify(t) { NSSound.beep(); return active.flash(why) }
        guard t.awaited != nil else { return }
        Task {
            switch await ToolJobs.notices.allowed() {
            case nil: ToolJobs.notices.ask()
            case false: active.flash("Notifications are off for Kermo: System Settings ▸ Notifications ▸ Kermo", error: true)
            default: break
            }
        }
    }

    /// Its notification clicked: that pane; gone — Kermo only.
    func showTerminal(_ id: UUID) {
        bringBack(window)
        guard terminal.tabs.contains(where: { $0.id == id }) else { return }
        terminal.select(id)
        window.makeFirstResponder(terminal.show())
    }
}
