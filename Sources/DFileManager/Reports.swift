import AppKit
import DFMCore

/// A Report On run (task 24) as Activity keeps it, in reports/reports.json: the file as it was picked, the machine it
/// ran on, how it ended and its last line. Its output — the last 256 KB, stderr's lines in ANSI red — is a file of its
/// own next to it (`Reports.output`). Kept from its start: a quit before its end leaves it "stopped at quit".
struct Report: Codable, Equatable {
    var id = UUID()
    /// The file as it was picked: its machine (nil: this Mac; a server's panel's target), path, how it runs, size.
    let file: SFTPTarget?, path: String, run: RunFile, size: Int64
    /// Where it ran (nil: this Mac; a server as its user), by name; `copied`: from a copy there — Run Again copies again.
    let on: SFTPTarget?, place: String, copied: Bool
    let started: Date
    var ended: Date?
    /// nil once ended: stopped (`stopped`) or by a quit.
    var exit: Int32?
    var stopped: Bool?
    var last: String?, lastError: Bool?
    /// Its output's start wasn't kept.
    var cut: Bool?
    var seen = true

    var name: String { (path as NSString).lastPathComponent }
    var running: Bool { ended == nil }
    var ok: Bool { exit == 0 }
    /// "exit 2 · took 0:41 · 12:21", "stopped · took 0:03 · 12:20", "stopped at quit · 12:19".
    var summary: String {
        let end = ended ?? started, at = DateFormatter.localizedString(from: end, dateStyle: Calendar.current.isDateInToday(end) ? .none : .short, timeStyle: .short)
        guard exit != nil || stopped == true else { return "stopped at quit · \(at)" }
        return "\(exit.map { "exit \($0)" } ?? "stopped") · took \(Activity.duration(end.timeIntervalSince(started))) · \(at)"
    }
}

/// The reports: running ones (their windows, maybe hidden — `OutputWindow.report`) and the last `limit` finished, with
/// their outputs. In a folder of their own, owner-only, written in `Config.writes`' order.
@MainActor final class Reports {
    static let file = "reports.json", limit = 50, kept = 256 << 10
    let dir: String
    private(set) var all: [Report]
    unowned let app: AppDelegate
    /// Activity: told as they change, and each second while one runs (its card's clock).
    weak var ops: OpsController?
    private var timer: Timer?

    init(_ app: AppDelegate, dir: String = Config.path("reports")) {
        (self.app, self.dir) = (app, dir)
        let loaded = Config.loadEach(Self.file, as: Report.self, in: dir)
        all = Config.noting(loaded)
        if all.contains(where: \.running) {   // Kermo quit (or crashed) while they ran
            for i in all.indices where all[i].running { all[i].ended = all[i].started }
            save()
        }
        let ids = Set(all.map { $0.id.uuidString + ".txt" })
        guard loaded.problem == nil else { return }   // an entry it couldn't read may be some output's
        Config.writes.async {   // an output whose entry is gone (a crash between the two writes) isn't kept either
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".txt") && !ids.contains(f) {
                unlink((dir as NSString).appendingPathComponent(f))
            }
        }
    }

    func output(_ id: UUID) -> String { (dir as NSString).appendingPathComponent(id.uuidString + ".txt") }
    func report(_ id: UUID) -> Report? { all.first { $0.id == id } }
    var running: [Report] { all.filter(\.running) }
    var unseen: Int { all.filter { !$0.seen }.count }

    func markSeen() {
        guard unseen > 0 else { return }
        for i in all.indices { all[i].seen = true }
        save()
    }

    /// A report starting; past `limit` the oldest finished go, outputs too.
    func start(_ r: Report) {
        all.insert(r, at: 0)
        forget(all.filter { !$0.running }.dropFirst(max(0, Self.limit - running.count)).map(\.id))
        save()
        if timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            RunLoop.main.add(t, forMode: .common)   // on through a menu
            timer = t
        }
        ops?.changed()
    }

    private func tick() {
        if running.isEmpty { timer?.invalidate(); timer = nil }
        ops?.changed()
    }

    /// Its window's run is over: how it ended, its output kept. A failure not seen in its window, in front: a red ◆ and
    /// the Dock's badge; over a minute and Kermo not in front: a notification (its body says no output: secrets).
    func ended(_ id: UUID, _ w: OutputWindow, status: Int32) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        let (text, cut) = w.reportOutput(Self.kept), last = w.lastLine, front = ToolJobs.front()
        var r = all[i]
        (r.ended, r.stopped, r.cut) = (Date(), w.stopped ? true : nil, cut ? true : nil)
        r.exit = w.stopped ? nil : status
        (r.last, r.lastError) = (last?.text, last?.error == true ? true : nil)
        r.seen = r.ok || ops?.activityShown == true || (front && !w.hidden && w.window?.isVisible == true)
        all[i] = r
        save()
        let path = output(id), dir = dir
        Config.writes.async {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            chmod(dir, 0o700)
            FileManager.default.createFile(atPath: path, contents: text, attributes: [.posixPermissions: 0o600])   // new: its id is
        }
        let took = r.ended!.timeIntervalSince(r.started)
        Task {   // notifications off: a failure is marked anyway, a success isn't (the ◆ says "errors")
            guard ToolJobs.notice(took: took, front: front, allowed: await ToolJobs.notices.allowed()) == .notification else { return }
            ToolJobs.notices.post("report-" + id.uuidString, "Report on \(r.place): \(r.name)", (r.ok ? "✓ " : "✕ ") + r.summary, ["report": id.uuidString])
        }
        ops?.changed()
    }

    /// ✕ (`id`), or Clear (nil: all finished ones): off the list, their outputs deleted.
    func remove(_ id: UUID?) {
        forget(all.filter { !$0.running && (id == nil || $0.id == id) }.map(\.id))
        ops?.changed()
    }

    private func forget(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        all.removeAll { ids.contains($0.id) }
        save()
        let paths = ids.map(output)
        Config.writes.async { paths.forEach { unlink($0) } }
    }

    private func save() { Config.save(Self.file, all, in: dir) }

    /// Show / Show Report: its window, if it's there (running, hidden or not); else its output as it was kept, read-only.
    func show(_ id: UUID) {
        if let w = OutputWindow.report(id) {
            w.showWindow(nil)
            return w.window?.listInWindowsMenu() ?? ()
        }
        guard let r = report(id) else { return }
        Config.flush()   // just ended: its output may be on its way
        guard let text = FileManager.default.contents(atPath: output(id)) else { return app.active.flash("The output of “\(r.name.bidiVisible)” isn't kept any more", error: true) }
        let w = OutputWindow.show("", errors: "", title: "Report — \(r.name)", status: r.exit ?? -1, ok: r.ok, target: r.on,
                                  command: r.exit == nil ? nil : r.run.line(r.name))   // ✨ not for a stopped one
        w.reportID = id   // shown again, not twice
        w.window?.subtitle = r.place
        w.add(text)
        w.said(r.summary + (r.cut == true ? " · only the last 256 KB kept" : ""))
    }

    /// Stop…: asked, then stopped as ⎋ stops it.
    func stop(_ id: UUID) {
        guard let r = report(id), r.running else { return }
        Task {
            var c = Confirm("Stop “\(r.name.bidiVisible)” on \(r.place)?", on: r.on, action: "Stop")
            c.note = "What it started stops too; what it did so far stays."
            guard await app.confirm(c, on: nil) == 0, report(id)?.running == true, let w = OutputWindow.report(id), !w.stopped else { return }
            w.cancelOperation(nil)
        }
    }

    /// Run Again (and ⌘R in its window): the same file on the same machine — production asks again, a copy copies
    /// again (the file as it is now).
    @discardableResult
    func again(_ r: Report, askOn: NSWindow?) async -> Bool {
        let f = AppDelegate.RunPlace(target: r.file, path: r.path, run: r.run, size: r.size)
        guard r.copied else { return await app.reportFile(f, askOn: askOn) }
        await app.runCopy(f, on: r.on, .report)
        return true
    }

    /// For the quit question: the reports quitting stops.
    var quitNote: String? {
        let going = running
        guard !going.isEmpty else { return nil }
        return "\(going.count) report\(going.count == 1 ? "" : "s") running: " + going.map { "“\($0.name)” on \($0.place)" }.joined(separator: ", ")
    }
}
