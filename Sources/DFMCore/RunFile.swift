import Foundation

/// Run On (task 24): whether a file is one to run, what its first bytes say it is, and the line that runs it in its
/// folder. Never changes the file: one without its x bit runs through an interpreter, never after a `chmod`.
public struct RunFile: Equatable, Sendable, Codable {
    /// A compiled program, by its first bytes: an ELF one runs on Linux only, a Mach-O one on a Mac only.
    public enum Program: String, Equatable, Sendable, Codable { case linux, mac }

    public let program: Program?
    /// The words before the name: nil — the file runs itself (`./name`); else its `#!` line's or its extension's interpreter.
    public let interpreter: [String]?

    /// How much of the file `of` looks at: as much of a `#!` line as Linux reads (BINPRM_BUF_SIZE), in one read.
    public static let headSize = 256

    /// A script's interpreter by its extension, for one without its x bit.
    static let interpreters = ["sh": "bash", "bash": "bash", "zsh": "zsh", "py": "python3", "pl": "perl", "rb": "ruby", "js": "node", "php": "php"]

    /// What may run, before a byte is read: the x bit, or a script's extension.
    public static func mayRun(name: String, mode: UInt32) -> Bool {
        mode & 0o111 != 0 || interpreters[(name as NSString).pathExtension.lowercased()] != nil
    }

    /// A plain file `name` with permission bits `mode` and first bytes `head` (nil: not read — a server's file, a network
    /// volume's, one still in the cloud). nil: nothing to run. The x bit runs it as itself — unless its bytes were read
    /// and name no program and no `#!` (every file on a FAT disk has the bit): then only a script's extension does, as
    /// does a file without the bit, whose `#!` line, when read, names its interpreter.
    public static func of(name: String, mode: UInt32, head: Data?) -> RunFile? {
        guard mayRun(name: name, mode: mode) else { return nil }
        let program = head.flatMap(program(of:)), shebang = head.flatMap(shebang(of:))
        if mode & 0o111 != 0, head == nil || program != nil || shebang != nil { return RunFile(program: program, interpreter: nil) }
        guard program == nil, let ext = interpreters[(name as NSString).pathExtension.lowercased()] else { return nil }
        return RunFile(program: nil, interpreter: shebang ?? [ext])
    }

    /// The line that runs `name` in its folder: every word quoted (spaces, `$`, `;`, `'`, a leading `-`).
    public func line(_ name: String) -> String {
        guard let interpreter else { return ShellContext.quote("./" + name) }
        return (interpreter.map(ShellContext.quote) + [ShellContext.quoteName(name)]).joined(separator: " ")
    }

    static func program(of head: Data) -> Program? {
        guard head.count >= 4 else { return nil }
        let magic = head.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        if magic == 0x7f454c46 { return .linux }
        return [0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe, 0xcafebabe, 0xcafebabf].contains(magic) ? .mac : nil
    }

    /// A `#!` line's words, split as macOS splits them — this Mac's files are the ones read (`/usr/bin/env python3 -u` →
    /// three words; Linux would pass `python3 -u` as one). nil: none, cut off by `headSize`, not UTF-8, or a control
    /// character in it.
    static func shebang(of head: Data) -> [String]? {
        guard head.starts(with: [0x23, 0x21]), let end = head.firstIndex(of: 0x0a),
              var line = String(data: head[head.startIndex + 2..<end], encoding: .utf8) else { return nil }
        if line.hasSuffix("\r") { line.removeLast() }
        guard !line.unicodeScalars.contains(where: { $0.value < 0x20 && $0 != "\t" || (0x7f...0x9f).contains($0.value) }) else { return nil }
        let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        return words.isEmpty ? nil : words
    }
}

extension RunFile {
    /// The first `headSize` bytes of this Mac's `path`; nil where a read could wait or cost: not a plain file, on a
    /// network volume, or still in the cloud (a read would download it whole first).
    public static func head(_ path: String) -> Data? {
        var fs = statfs(), st = stat()
        guard statfs(path, &fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0,   // a network share's: not even its stat
              lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var buf = [UInt8](repeating: 0, count: headSize)
        let n = read(fd, &buf, headSize)
        return n < 0 ? nil : Data(buf[0..<n])
    }
}

// A file run on another machine runs from a copy there, in a folder of its own under `base`.
extension RunFile {
    /// Where a server keeps them: its login's cache, not /tmp (often `noexec`).
    public static let serverBase = "\"$HOME\"/.cache/kermo/run"

    /// The command that makes a copy's folder under `base` (a shell word, quoted) and its name: owner-only, after the
    /// folders of Kermo's own name there from more than a day ago are gone — nothing else; it prints the new folder's
    /// path. Through `sh -c`, whatever the login shell is (csh, fish).
    public static func folderCommand(base: String) -> (command: String, name: String) {
        let id = String(format: "k-%016llx", UInt64.random(in: 0...UInt64.max))
        let script = "umask 077; mkdir -p -- \(base) || exit 1; cd -- \(base) || exit 1; chmod 700 . || exit 1; "
            + "find . -mindepth 1 -maxdepth 1 -type d -name '\(namePattern)' -mtime +0 -exec rm -rf -- {} + 2>/dev/null; mkdir \(id) && cd \(id) && pwd -P"
        return ("sh -c " + ShellContext.quote(script), id)
    }
    static let namePattern = "k-" + String(repeating: "?", count: 16)

    /// `folderCommand`'s answer, taken only as one: its last line (a login may print a banner first), an absolute
    /// path without a control character, ending in the folder it made, `name`. nil: anything else.
    public static func folder(from output: String, name: String) -> String? {
        let line = output.split(separator: "\n", omittingEmptySubsequences: false).dropLast(output.hasSuffix("\n") ? 1 : 0).last.map(String.init) ?? ""
        guard line.hasPrefix("/"), line.hasSuffix("/" + name), !line.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7f...0x9f).contains($0.value) })
        else { return nil }
        return line
    }
}
