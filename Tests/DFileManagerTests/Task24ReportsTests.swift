import AppKit
@testable import DFMCore
import Testing
@testable import DFileManager

// Task 24 PR 4: Report On in Activity — a hidden report runs on, its card, its history (reports.json and outputs).

private func tempDir() throws -> String {
    let dir = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/dfm-rep-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
}
private func mode(_ path: String) -> Int { (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? -1 }

extension ServerLockTests {
    /// In Activity, or closing the window: hidden, it runs on — Activity's ring counts it, the quit question names it
    /// (not as an output window's command); Show brings it back; Stop… asks, stops it, and its window — hidden again —
    /// closes once it's over. Its history entry says "stopped", a red ◆ and the Dock's badge till Activity is seen;
    /// Show Report opens what was kept. On production, a stopped report's log line says "stopped", not an exit.
    @Test func aHiddenReportRunsOnInActivity() async throws {
        _ = NSApplication.shared
        let dir = try tempDir()
        let a = AppDelegate()
        a.window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        a.panels = [PanelViewController(tabs: [dir], index: 0, showHidden: false)]
        a.panels.forEach { $0.loadViewIfNeeded() }
        a.ops = OpsController(window: a.window) { _ in }
        a.reports = Reports(a, dir: dir + "/reports")
        a.ops.reports = a.reports
        let log = AuditLog.path, front = ToolJobs.front
        (AuditLog.path, ToolJobs.front) = (dir + "/audit.jsonl", { true })
        defer {
            (AuditLog.path, ToolJobs.front) = (log, front)
            (AppDelegate.answering, ServerLock.servers) = (nil, { [] })
            NSApp.windows.filter { $0.title.hasPrefix("Report — ") }.forEach { $0.close() }
            a.panels.forEach { $0.shutdown() }
            try? FileManager.default.removeItem(atPath: dir)
        }
        try Data("#!/bin/sh\necho started\nsleep 30\n".utf8).write(to: URL(fileURLWithPath: dir + "/slow"))
        chmod(dir + "/slow", 0o755)
        let f = AppDelegate.RunPlace(target: nil, path: dir + "/slow", run: RunFile(program: nil, interpreter: nil), size: 0)

        #expect(await a.reportFile(f))
        let r = try #require(a.reports.running.first), w = try #require(OutputWindow.report(r.id)?.window)
        #expect(w.isVisible && r.place == "This Mac" && !r.copied)
        Config.flush()
        #expect(FileManager.default.contents(atPath: dir + "/reports/reports.json").map { String(decoding: $0, as: UTF8.self).contains(r.id.uuidString) } == true,
                "kept as it starts: a quit leaves it there")
        await until("its first line") { OutputWindow.report(r.id)?.lastLine?.text == "started" }

        w.performClose(nil)   // as In Activity
        #expect(!w.isVisible && OutputWindow.report(r.id) != nil && a.reports.running.count == 1, "hidden, running on")
        #expect(a.ops.toolbarItem.toolTip?.contains("1 running") == true)
        #expect(Shell.busy == nil && a.reports.quitNote == "1 report running: “slow” on This Mac")
        a.reports.show(r.id)
        #expect(w.isVisible, "Show: its window again")
        w.performClose(nil)

        AppDelegate.answering = { q, _, _ in #expect(q == "Stop “slow” on This Mac?"); return 0 }
        a.reports.stop(r.id)
        await until("stopped") { a.reports.report(r.id)?.running == false }
        let done = try #require(a.reports.report(r.id))
        #expect(done.stopped == true && done.exit == nil && done.summary.hasPrefix("stopped · took") && done.last == "started")
        await until("its window closed") { OutputWindow.report(r.id) == nil }
        #expect(a.reports.unseen == 1 && a.ops.toolbarItem.toolTip?.hasSuffix("finished with errors") == true && NSApp.dockTile.badgeLabel == "1")
        a.reports.markSeen()
        a.ops.changed()
        #expect(a.ops.toolbarItem.toolTip?.hasSuffix("finished with errors") == false && NSApp.dockTile.badgeLabel == nil)

        a.reports.show(r.id)   // Show Report: what was kept, read-only
        let shown = try #require(NSApp.windows.first { $0.title == "Report — slow" && $0.isVisible })
        let tv = try #require(shown.docFrame?.scroll.documentView as? NSTextView)
        #expect(tv.string == "started\n" && !tv.isEditable && shown.docFrame?.text.hasPrefix("stopped · took") == true)
        #expect(shown.docFrame?.actions.isEmpty == true, "no ✨ for a stopped one")
        a.reports.show(r.id)
        #expect(NSApp.windows.filter { $0.title == "Report — slow" && $0.isVisible }.count == 1, "shown again, not twice")
        shown.close()

        // Production: stopped while ssh still knocks (TEST-NET: nothing answers) — the log says "stopped".
        var prod = SavedServer(address: "pr24@192.0.2.1")!
        prod.prod = true
        ServerLock.servers = { [prod] }
        AppDelegate.answering = { _, _, _ in 0 }
        let there = AppDelegate.RunPlace(target: prod.target, path: "/srv/x.sh", run: RunFile(program: nil, interpreter: ["bash"]), size: 0)
        #expect(await a.reportFile(there))
        let p = try #require(a.reports.running.first)
        OutputWindow.report(p.id)?.cancelOperation(nil)   // ⎋
        await until("over") { a.reports.report(p.id)?.running == false }
        await until("logged") { Config.flush(); return (FileManager.default.contents(atPath: dir + "/audit.jsonl").map { String(decoding: $0, as: UTF8.self) } ?? "").contains("stopped") }
        let lines = String(decoding: FileManager.default.contents(atPath: dir + "/audit.jsonl") ?? Data(), as: UTF8.self).split(separator: "\n")
        #expect(lines.count == 2 && lines[1].contains("\"error\":\"stopped\"") && !lines[1].contains("\"exit\""), "\(lines)")
    }

    /// The history: the last 50, each output its last 256 KB (stderr's line in red, kept as ANSI) in an owner-only file
    /// in an owner-only folder; ✕ and Clear delete the outputs; read again after a relaunch — one running then is
    /// "stopped at quit"; a broken reports.json is kept aside. A report over a minute, ended while Kermo isn't in front:
    /// a notification that names no output. Run Again on production asks again.
    @Test func reportsKeepTheLastFiftyAndTheirOutputs() async throws {
        _ = NSApplication.shared
        let dir = try tempDir(), store = dir + "/reports"
        let a = AppDelegate()
        a.window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        a.panels = [PanelViewController(tabs: [dir], index: 0, showHidden: false)]
        a.panels.forEach { $0.loadViewIfNeeded() }
        a.reports = Reports(a, dir: store)
        let front = ToolJobs.front, notices = ToolJobs.notices
        var posted: [(title: String, body: String, info: [String: String])] = []
        ToolJobs.front = { false }
        ToolJobs.notices = .init(allowed: { true }, ask: {}, post: { _, t, b, i in posted.append((t, b, i)) })
        defer {
            (ToolJobs.front, ToolJobs.notices) = (front, notices)
            (AppDelegate.answering, ServerLock.servers) = (nil, { [] })
            Config.unreadable = []
            NSApp.windows.filter { $0.title.hasPrefix("Report — ") }.forEach { $0.close() }
            a.panels.forEach { $0.shutdown() }
            try? FileManager.default.removeItem(atPath: dir)
        }
        // One window's output, 300 KB and a red line, kept by each of 52 reports.
        var ran: (OutputWindow, Int32)?
        OutputWindow.runReport("head -c 300000 /dev/zero | tr '\\0' a; echo; sleep 0.3; echo bad >&2; exit 2", in: dir, on: nil, title: "Report — big",
                               again: { _ in false }, inTerminal: {}) { w, s in ran = (w, s) }
        await until("over") { ran != nil }
        let w = try #require(ran?.0)
        let run = RunFile(program: nil, interpreter: nil)
        func report(_ name: String, ago: Double = 0) -> Report {
            Report(file: nil, path: dir + "/" + name, run: run, size: 0, on: nil, place: "This Mac", copied: false, started: Date().addingTimeInterval(-ago))
        }
        let first = report("old", ago: 120)
        a.reports.start(first)
        a.reports.ended(first.id, w, status: 2)
        for i in 1..<52 {
            let r = report("r\(i)")
            a.reports.start(r)
            a.reports.ended(r.id, w, status: 2)
        }
        await until("notified") { !posted.isEmpty }
        Config.flush()
        let outputs = { (try? FileManager.default.contentsOfDirectory(atPath: store))?.filter { $0.hasSuffix(".txt") } ?? [] }
        #expect(a.reports.all.count == 50 && outputs().count == 50 && a.reports.report(first.id) == nil, "the oldest go, their outputs too")
        let newest = try #require(a.reports.all.first)
        let kept = try #require(FileManager.default.contents(atPath: a.reports.output(newest.id)))
        #expect(kept.count <= Reports.kept && String(decoding: kept, as: UTF8.self).hasSuffix("\u{1B}[31mbad\n\u{1B}[39m") && newest.cut == true)
        #expect(newest.last == "bad" && newest.lastError == true && newest.exit == 2 && !newest.ok)
        #expect(mode(store) == 0o700 && mode(a.reports.output(newest.id)) == 0o600 && mode(store + "/reports.json") == 0o600)
        #expect(posted.count == 1 && posted[0].title == "Report on This Mac: old" && posted[0].body.hasPrefix("✕ exit 2 · took 2:0")
                && !posted[0].body.contains("bad") && posted[0].info == ["report": first.id.uuidString], "over a minute, not in front: \(posted)")

        a.reports.remove(newest.id)
        Config.flush()
        #expect(a.reports.all.count == 49 && !FileManager.default.fileExists(atPath: a.reports.output(newest.id)))

        // A relaunch: read again; one running then is stopped at quit; a stray output goes.
        let going = report("going")
        a.reports.start(going)
        FileManager.default.createFile(atPath: store + "/stray.txt", contents: Data("x".utf8))
        Config.flush()
        let again = Reports(a, dir: store)
        Config.flush()
        #expect(again.all.count == 50 && again.running.isEmpty && again.report(going.id)?.summary.hasPrefix("stopped at quit") == true)
        #expect(!FileManager.default.fileExists(atPath: store + "/stray.txt"))
        again.remove(nil)   // Clear
        Config.flush()
        #expect(again.all.isEmpty && outputs().isEmpty)

        // Broken: kept aside, started afresh.
        try Data("{".utf8).write(to: URL(fileURLWithPath: store + "/reports.json"))
        #expect(Reports(a, dir: store).all.isEmpty && FileManager.default.fileExists(atPath: store + "/reports.json.broken"))

        // Run Again on production: asked again (↩ = Cancel: nothing runs).
        var prod = SavedServer(address: "pr24@dfm-pr24a.invalid")!
        prod.prod = true
        ServerLock.servers = { [prod] }
        var asked: [String] = []
        AppDelegate.answering = { q, b, _ in asked.append(q); return b.count - 1 }
        let p = Report(file: prod.target, path: "/srv/x.sh", run: RunFile(program: nil, interpreter: ["bash"]), size: 0, on: prod.target.asUser,
                       place: "pr24@dfm-pr24a.invalid", copied: false, started: Date())
        #expect(await a.reports.again(p, askOn: nil) == false && asked == ["Run “x.sh” on pr24@dfm-pr24a.invalid for a report?"])
    }
}
