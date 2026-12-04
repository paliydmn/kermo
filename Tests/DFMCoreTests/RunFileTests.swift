import Foundation
import Testing
@testable import DFMCore

// Task 24: Run On's model — what runs, as what, and the line.

@Test func runFileKindAndInterpreter() {
    let elf = Data([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1]), macho = Data([0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1]), text = Data("echo hi\n".utf8)
    // The x bit runs it as itself; its bytes say what it is.
    #expect(RunFile.of(name: "netprobe", mode: 0o755, head: elf) == RunFile(program: .linux, interpreter: nil))
    #expect(RunFile.of(name: "tool", mode: 0o700, head: macho) == RunFile(program: .mac, interpreter: nil))
    #expect(RunFile.of(name: "fat", mode: 0o100, head: Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2]))?.program == .mac)
    #expect(RunFile.of(name: "s", mode: 0o744, head: Data("#!/bin/sh\necho\n".utf8)) == RunFile(program: nil, interpreter: nil))
    #expect(RunFile.of(name: "remote", mode: 0o711, head: nil) == RunFile(program: nil, interpreter: nil), "not read: the bit is all there is")
    // Read, and nothing in it runs: the bit alone doesn't make it a program (a FAT disk's files); a script's extension does.
    #expect(RunFile.of(name: "photo.jpg", mode: 0o777, head: Data([0xff, 0xd8, 0xff, 0xe0])) == nil)
    #expect(RunFile.of(name: "empty", mode: 0o755, head: Data()) == nil)
    #expect(RunFile.of(name: "x.py", mode: 0o755, head: text)?.interpreter == ["python3"], "no #!: ./x.py would be read by sh")
    // Without the bit: the extension's interpreter, or its #! line's when read; never a program, never a file without one.
    for (ext, i) in ["sh": "bash", "bash": "bash", "zsh": "zsh", "py": "python3", "pl": "perl", "rb": "ruby", "js": "node", "php": "php", "PY": "python3"] {
        #expect(RunFile.of(name: "a." + ext, mode: 0o644, head: nil)?.interpreter == [i], "\(ext)")
    }
    #expect(RunFile.of(name: "notes.txt", mode: 0o644, head: text) == nil)
    #expect(RunFile.of(name: "deploy", mode: 0o644, head: Data("#!/bin/bash\n".utf8)) == nil, "a #! alone, as a server's file would be")
    #expect(RunFile.of(name: "probe.sh", mode: 0o644, head: elf) == nil, "a program without its bit can't run")
    #expect(RunFile.of(name: "b.py", mode: 0o644, head: Data("#!/usr/bin/env python2\nprint 1\n".utf8))?.interpreter == ["/usr/bin/env", "python2"])
    #expect(RunFile.of(name: "c.py", mode: 0o600, head: Data("#!  /usr/bin/env python3 -u  \r\n".utf8))?.interpreter == ["/usr/bin/env", "python3", "-u"], "word by word, as macOS splits it")
    #expect(RunFile.of(name: "d.sh", mode: 0o644, head: Data("#!/bin/bash -e\t-x\n".utf8))?.interpreter == ["/bin/bash", "-e", "-x"])
    #expect(RunFile.mayRun(name: "a.PHP", mode: 0o600) && RunFile.mayRun(name: "x", mode: 0o001) && !RunFile.mayRun(name: "a.txt", mode: 0o644), "what's worth reading")
}

@Test func runFileShebangIsTakenOnlyWhole() {
    let long = Data(("#!/" + String(repeating: "x", count: RunFile.headSize)).utf8.prefix(RunFile.headSize))
    #expect(RunFile.shebang(of: long) == nil, "cut off: the extension's interpreter instead")
    #expect(RunFile.of(name: "a.sh", mode: 0o644, head: long)?.interpreter == ["bash"])
    #expect(RunFile.shebang(of: Data("#!/bin/sh\u{1b}[2J\n".utf8)) == nil)
    #expect(RunFile.shebang(of: Data([0x23, 0x21, 0x2f, 0xff, 0xfe, 0x0a])) == nil, "not UTF-8")
    #expect(RunFile.shebang(of: Data("#!\n".utf8)) == nil && RunFile.shebang(of: Data("#! \t \n".utf8)) == nil)
    #expect(RunFile.shebang(of: Data("#!/bin/sh".utf8)) == nil, "no line end")
    #expect(RunFile.shebang(of: Data("x#!/bin/sh\n".utf8)) == nil)
    #expect(RunFile.program(of: Data([0x7f, 0x45, 0x4c])) == nil)
}

@Test func runFileLineQuotesEveryWord() {
    let me = RunFile(program: nil, interpreter: nil), sh = RunFile(program: nil, interpreter: ["bash"])
    #expect(me.line("netprobe") == "./netprobe")
    #expect(me.line("a b.sh") == "'./a b.sh'")
    #expect(me.line("-rf") == "./-rf")
    #expect(sh.line("-x.sh") == "bash ./-x.sh", "not read as the interpreter's options")
    #expect(sh.line("@a.sh") == "bash ./@a.sh")
    #expect(RunFile(program: nil, interpreter: ["/opt/my tools/py", "-u"]).line("ї.py") == "'/opt/my tools/py' -u ї.py")
}

/// The line through real shells, in the file's folder: the file runs, nothing else does, and it stays as it was.
@Test func runFileLineRunsOnlyTheFile() throws {
    let dir = NSTemporaryDirectory() + "runfile-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: dir) }
    let name = "a b$(touch x);'c `touch y`.sh", path = dir + "/" + name
    try Data("#!/bin/sh\necho ran \"$0\"\n".utf8).write(to: URL(fileURLWithPath: path))
    for mode in [0o755, 0o644] as [mode_t] {
        chmod(path, mode)
        let run = try #require(RunFile.of(name: name, mode: UInt32(mode), head: try Data(contentsOf: URL(fileURLWithPath: path)).prefix(RunFile.headSize)))
        for shell in ["/bin/sh", "/bin/bash", "/bin/zsh"] {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = ["-c", run.line(name)]
            p.currentDirectoryURL = URL(fileURLWithPath: dir)
            p.standardOutput = out
            try p.run()
            p.waitUntilExit()
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(p.terminationStatus == 0 && said.hasPrefix("ran ") && said.hasSuffix(name + "\n"), "\(shell) \(run.line(name)): \(said)")
        }
        var st = stat()
        #expect(stat(path, &st) == 0 && st.st_mode & 0o7777 == mode, "never chmod-ed")
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir) == [name], "no x, no y: only the file ran")
}

/// Production's log hash of a server's file: hashed there, the one its bytes give (the hash matching is the quoting
/// holding); nil for one that isn't there.
@Test(.timeLimit(.minutes(1))) func sha256OfAServersFile() throws { try withTestSSHD { t, d, _ in
    let data = Data("echo hi\n".utf8)
    for name in ["a b$(touch x);'c.sh", "back\\slash.sh"] {   // GNU's line for a `\` name starts with one
        try data.write(to: URL(fileURLWithPath: d + "/" + name))
        #expect(SSHCommand.sha256(t, d + "/" + name, timeout: 20) == ToolCatalog.sum(data), "\(name)")
    }
    #expect(SSHCommand.sha256(t, d + "/missing", timeout: 20) == nil)
} }

/// A copy's folder: made owner-only under its base, printed whole; only Kermo's own folders from more than a day ago
/// go — not a folder of another name, not a link to one (nor what it points to), not today's.
@Test func runFolderClearsOnlyItsOwnOldFolders() throws {
    let fm = FileManager.default, root = NSTemporaryDirectory() + "runfolder-\(UUID().uuidString)", base = root + "/run"
    defer { try? fm.removeItem(atPath: root) }
    for d in ["run/k-00000000000000aa", "run/k-00000000000000bb", "run/old-other", "victim", "run/keep"] {
        try fm.createDirectory(atPath: root + "/" + d, withIntermediateDirectories: true)
    }
    try Data("x".utf8).write(to: URL(fileURLWithPath: root + "/victim/v"))
    try fm.createSymbolicLink(atPath: base + "/k-00000000000000cc", withDestinationPath: root + "/victim")
    let old = Date().addingTimeInterval(-2 * 86400)
    for d in ["run/k-00000000000000aa", "run/old-other", "victim"] { try fm.setAttributes([.modificationDate: old], ofItemAtPath: root + "/" + d) }
    var lt = timeval(tv_sec: Int(old.timeIntervalSince1970), tv_usec: 0)
    _ = withUnsafePointer(to: &lt) { p in [p.pointee, p.pointee].withUnsafeBufferPointer { lutimes(base + "/k-00000000000000cc", $0.baseAddress) } }

    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    let (command, name) = RunFile.folderCommand(base: ShellContext.quote(base))
    p.arguments = ["-c", command]
    p.standardOutput = out
    try p.run()
    p.waitUntilExit()
    let made = try #require(RunFile.folder(from: String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), name: name))
    #expect((made as NSString).deletingLastPathComponent == (base as NSString).resolvingSymlinksInPath)
    let left = Set(try fm.contentsOfDirectory(atPath: base))
    #expect(left == ["k-00000000000000bb", "k-00000000000000cc", "old-other", "keep", (made as NSString).lastPathComponent], "only the old k- folder went")
    #expect(fm.fileExists(atPath: root + "/victim/v"))
    for d in [base, made] { #expect(((try? fm.attributesOfItem(atPath: d)[.posixPermissions]) as? Int) == 0o700, "\(d)") }
}

@Test func runFolderAnswerIsTakenOnlyWhole() {
    let name = "k-0123456789abcdef", path = "/home/u/.cache/kermo/run/" + name
    #expect(RunFile.folder(from: path + "\n", name: name) == path)
    #expect(RunFile.folder(from: "Welcome!\n" + path + "\n", name: name) == path, "a banner before it")
    for bad in ["", name, "/a/k-0123456789abcdee", "/a/b", path + "\njunk", "/a\u{1b}[2J/" + name, "rel/" + name] {
        #expect(RunFile.folder(from: bad, name: name) == nil, "\(bad)")
    }
    let (a, n1) = RunFile.folderCommand(base: "b"), (b, n2) = RunFile.folderCommand(base: "b")
    #expect(a != b && n1 != n2 && a.hasPrefix("sh -c '") && n1.count == 18, "a new name each time, through sh")
}
