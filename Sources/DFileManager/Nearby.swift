import AppKit
import DFMCore
import dnssd
import SystemConfiguration

/// A service a computer on this network announces (Bonjour). Its name and address are that computer's word: shown as
/// data, connected to only by a ↩, and taken for no saved server's — neither its password nor its PROD.
struct NearbyFind {
    var name: String
    var host: String   // "mint.local"
    var port: Int
    var mount = false   // file sharing (SMB), else SSH or SFTP
    var ip = ""   // one of the host's addresses: a server saved by it is this one too

    /// What Connect takes for it; nil: nothing it could safely be given. Only a plain `.local` name: an announcement
    /// naming another domain's host would send ssh there.
    var address: String? {
        guard (1...65535).contains(port), host.lowercased().hasSuffix(".local"),
              host.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }) else { return nil }
        let s = mount ? "smb://" + host + (port == 445 ? "" : ":\(port)") : ServerRow.address(SFTPTarget(host: host, port: port == 22 ? nil : port))
        return ServerAddress.parse("sftp://\(host):\(port)") == nil || ServerAddress.parse(s) == nil ? nil : s   // "-…": an ssh option
    }
}

/// The Nearby rows of Connect's list (⌃⌘K, ⌘K), last in it: looked for while the list is open and once the user asked to
/// (`findNearby`) — macOS asks about the local network then, not at the first ⌘K.
@MainActor
final class Nearby {
    enum Event { case found(NearbyFind), failed(Int32) }
    /// Looks for SSH and SFTP — `mounts`: file sharing as well — till what it gives back is called. Replaced in tests.
    static var browse: @MainActor (_ mounts: Bool, _ got: @escaping @MainActor (Event) -> Void) -> () -> Void = { mounts, got in
        guard !Config.isTestRun else { return {} }
        let b = Bonjour(got)
        b.start(["_ssh._tcp", "_sftp-ssh._tcp"] + (mounts ? ["_smb._tcp"] : []))
        return { b.stop() }
    }
    static let group = "Nearby"

    private enum State { case unasked, looking, failed(Int32) }
    private var state = State.unasked
    private var asked = false   // in this list: it says it's looking
    private var finds: [String: NearbyFind] = [:]   // by address: a computer announcing both SSH and SFTP is one row
    private var ips: [String: Set<String>] = [:]
    private var stopper: (() -> Void)?
    private var hold: AsyncStream<Never>.Continuation?
    private var active: NSObjectProtocol?
    private let ssh: Bool
    private let known: () -> Set<String>
    private let go: (String) -> Void
    private let save: (String) -> Void
    var changed: () -> Void = {}
    weak var picker: Picker?

    /// `known`: "host:port" of what the list has already, by name and by address, and its mounts' addresses.
    init(ssh: Bool, known: @escaping () -> Set<String>, go: @escaping (String) -> Void, save: @escaping (String) -> Void) {
        (self.ssh, self.known, self.go, self.save) = (ssh, known, go, save)
        if UserDefaults.standard.bool(forKey: "findNearby") { look() }
    }

    /// The list closed, however it did.
    func close() {
        stop()
        hold?.finish()
        active.map(NotificationCenter.default.removeObserver)
        active = nil
    }

    private func stop() {
        stopper?()
        stopper = nil
    }

    private func look() {
        stop()
        state = .looking
        stopper = Self.browse(!ssh) { [weak self] in self?.got($0) }
        // A search refused while macOS asked isn't resumed once allowed: again as the app comes back from the question.
        if active == nil {
            active = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, case .failed(Int32(kDNSServiceErr_PolicyDenied)) = self.state else { return }
                    self.look()
                    self.changed()
                }
            }
        }
        changed()
    }

    /// ↩ on Find Computers Nearby…: the list stays, macOS's question over it too.
    private func ask() {
        UserDefaults.standard.set(true, forKey: "findNearby")
        asked = true
        if hold == nil, let picker {
            let (open, end) = AsyncStream<Never>.makeStream()
            hold = end
            Task { await picker.holding { for await _ in open {} } }
        }
        look()
    }

    private func got(_ e: Event) {
        switch e {
        case .failed(let error):
            stop()
            state = .failed(error)
        case .found(let f):
            // ponytail: 100 are enough for a list, and a flood of announcements can't grow it; one that went to sleep
            // stays till the list closes, so rows never jump under the highlight.
            guard let a = f.address, finds[a] != nil || finds.count < 100 else { return }
            if finds[a] == nil { finds[a] = f }
            guard !f.ip.isEmpty, ips[a, default: []].count < 20 else { break }
            ips[a, default: []].insert(f.ip.lowercased())
        }
        changed()
    }

    var rows: [Picker.Item] {
        let known = known()
        let found = finds.filter { a, f in
            f.mount ? !known.contains(a.lowercased())
                : !ips[a, default: []].union([f.host.lowercased()]).contains { known.contains("\($0):\(f.port)") }
        }.sorted { ($0.value.name.lowercased(), $0.key) < ($1.value.name.lowercased(), $1.key) }
        return found.map { a, f in
            Picker.Item(title: f.name.listed, subtitle: a, detail: f.mount ? "mount" : ssh ? "SSH" : "SFTP",
                        actions: f.mount ? [] : [.init(key: Shortcut("cmd+e")!, label: "Save") { [save] in save(a) }],
                        verb: f.mount ? "Mount" : "Connect", id: "nearby " + a, group: Self.group) { [go] in go(a) }
        } + [note].compactMap { $0 }
    }

    /// The last row: what ↩ starts, that it's looking, or why it can't.
    private var note: Picker.Item? {
        func item(_ title: String, _ subtitle: String, _ verb: String, busy: Bool = false, stays: Bool = true, _ run: @escaping @MainActor () -> Void) -> Picker.Item {
            Picker.Item(title: title, subtitle: subtitle, verb: verb, id: "nearby", busy: busy, group: Self.group, keepsOpen: stays, run: run)
        }
        switch state {
        case .unasked: return item("Find Computers Nearby…", ssh ? "with SSH, on this network" : "with SSH or file sharing, on this network", "Find") { [weak self] in self?.ask() }
        case .looking: return asked ? item("Looking for computers nearby…", "", "Find", busy: true) {} : nil
        case .failed(Int32(kDNSServiceErr_PolicyDenied)):
            return item("Local Network is off for Kermo", "System Settings ▸ Privacy & Security ▸ Local Network", "Open Settings", stays: false) {
                // No address of its own opens the Local Network list (macOS 27): the row says where it is.
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!)
            }
        case .failed(let e): return item("Couldn't look for computers nearby", "error \(e)", "Try Again") { [weak self] in self?.ask() }
        }
    }
}

/// Bonjour by the system's dnssd: browse, then each service's host and port, then that host's addresses — this link
/// only (`local.`), nothing sent to an address. Everything on the main queue: none of its callbacks comes after `stop`.
@MainActor
private final class Bonjour {
    @MainActor
    final class Op {
        weak var owner: Bonjour?
        var find: NearbyFind
        init(_ owner: Bonjour, _ find: NearbyFind) { (self.owner, self.find) = (owner, find) }
    }
    /// One socket for all of it, whatever announces itself: each operation is on it, and ends with it.
    private var connection: DNSServiceRef?
    private var ops: [Op] = []
    private var stopped = false
    private var seen = Set<String>()
    private let got: @MainActor (Nearby.Event) -> Void
    private let own = (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0.lowercased() + ".local" }

    init(_ got: @escaping @MainActor (Nearby.Event) -> Void) { self.got = got }

    func stop() {
        connection.map(DNSServiceRefDeallocate)
        (connection, ops, stopped) = (nil, [], true)
    }

    func start(_ types: [String]) {
        var err = DNSServiceCreateConnection(&connection)
        if err == 0 { err = DNSServiceSetDispatchQueue(connection, .main) }
        for t in types where err == 0 {
            err = begin(Op(self, NearbyFind(name: "", host: "", port: 0, mount: t == "_smb._tcp"))) { ref, op in
                DNSServiceBrowse(ref, Self.shared, 0, t, "local.", { _, flags, _, err, name, type, domain, op in
                    guard let op, err != 0 || flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0 else { return }
                    let me = Unmanaged<Op>.fromOpaque(op).takeUnretainedValue()
                    let (name, type, domain) = (name.map { String(cString: $0) } ?? "", type.map { String(cString: $0) } ?? "", domain.map { String(cString: $0) } ?? "")
                    MainActor.assumeIsolated { err != 0 ? me.owner?.fail(err) : me.owner?.resolve(name, type, domain, me.find.mount) }
                }, op)
            }
        }
        if err != 0 { fail(err) }
    }

    /// Said once `browse` has returned, or dnssd's callback has: hearing it stops everything here.
    private func fail(_ err: Int32) { DispatchQueue.main.async { [weak self] in if let self, !stopped { got(.failed(err)) } } }
    private static let shared = DNSServiceFlags(kDNSServiceFlagsShareConnection)

    private func begin(_ op: Op, _ call: (UnsafeMutablePointer<DNSServiceRef?>, UnsafeMutableRawPointer) -> DNSServiceErrorType) -> DNSServiceErrorType {
        guard ops.count < 500, var ref = connection.map(Optional.some) else { return 0 }   // a flood of announcements; stopped
        ops.append(op)
        return call(&ref, Unmanaged.passUnretained(op).toOpaque())
    }

    private func resolve(_ name: String, _ type: String, _ domain: String, _ mount: Bool) {
        guard seen.insert(type + name).inserted else { return }   // the same on Wi-Fi and Ethernet
        _ = begin(Op(self, NearbyFind(name: name, host: "", port: 0, mount: mount))) { ref, op in
            DNSServiceResolve(ref, Self.shared, 0, name, type, domain, { _, _, _, err, _, host, port, _, _, op in
                guard let op, err == 0, let host else { return }
                let me = Unmanaged<Op>.fromOpaque(op).takeUnretainedValue()
                let h = String(cString: host), port = Int(UInt16(bigEndian: port))
                MainActor.assumeIsolated { me.owner?.addresses(of: me, h.hasSuffix(".") ? String(h.dropLast()) : h, port) }
            }, op)
        }
    }

    private func addresses(of op: Op, _ host: String, _ port: Int) {
        guard op.find.host.isEmpty, host.lowercased() != own else { return }   // answered already; this Mac itself
        (op.find.host, op.find.port) = (host, port)
        guard op.find.address != nil else { return }
        _ = begin(Op(self, op.find)) { ref, op in
            DNSServiceGetAddrInfo(ref, Self.shared, 0, DNSServiceProtocol(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6), host, { _, flags, _, err, _, sa, _, op in
                guard let op, err == 0, let sa, flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0 else { return }
                var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 else { return }
                let ip = String(decoding: buf.prefix { $0 != 0 && $0 != 37 }.map(UInt8.init(bitPattern:)), as: UTF8.self)   // not "%en0"
                let me = Unmanaged<Op>.fromOpaque(op).takeUnretainedValue()
                MainActor.assumeIsolated {
                    me.find.ip = ip
                    me.owner?.got(.found(me.find))
                }
            }, op)
        }
    }
}
