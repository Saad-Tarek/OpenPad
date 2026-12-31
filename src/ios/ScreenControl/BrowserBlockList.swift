import Foundation

/// Which websites the shell may not reach, and for how long. Plain rules, no network: the part that can be checked on a Mac.
struct BrowserBlockEntries {
    struct Entry: Equatable {
        var touched: Date
        /// OpenPad asked the owner about a form there, or gave it a file: blocked until the app restarts.
        var form: Bool
        var addresses: Set<String> = []
        var resolved = Date.distantPast
    }
    /// A site the browser only looked at is free again this long after the browser last touched it.
    static let keepFor: TimeInterval = 30 * 60
    private(set) var entries: [String: Entry] = [:]

    /// "Jobs.Example.com:8443" → "jobs.example.com". nil for this device itself and for anything that is not a host.
    static func host(_ raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !text.isEmpty else { return nil }
        if text.hasPrefix("[") {                                   // [v6]:port
            guard let end = text.firstIndex(of: "]") else { return nil }
            text = String(text[text.index(after: text.startIndex)..<end])
        } else if text.filter({ $0 == ":" }).count == 1, let colon = text.firstIndex(of: ":") {
            text = String(text[..<colon])
        }
        while text.hasSuffix(".") { text.removeLast() }
        guard !text.isEmpty, text.count <= 253, !text.contains(where: { $0 == "/" || $0 == "@" || $0.isWhitespace }) else { return nil }
        if text == "localhost" || text.hasSuffix(".localhost") || text == "::1" || text.hasPrefix("127.") { return nil }
        return text
    }

    /// The browser is on this site. Returns true when the list changed.
    @discardableResult
    mutating func open(_ raw: String?, form: Bool, now: Date = Date()) -> Bool {
        guard let host = Self.host(raw) else { return false }
        if var entry = entries[host] {
            let changed = form && !entry.form
            entry.touched = now
            entry.form = entry.form || form
            entries[host] = entry
            return changed
        }
        var entry = Entry(touched: now, form: form)
        // A site given as an address is its own address.
        if host.contains(":") || host.allSatisfy({ $0.isNumber || $0 == "." }) { entry.addresses = [host] }
        entries[host] = entry
        return true
    }

    /// Forgets sites the browser only looked at and left long ago. Returns true when the list changed.
    @discardableResult
    mutating func prune(now: Date = Date()) -> Bool {
        let before = entries.count
        entries = entries.filter { $0.value.form || now.timeIntervalSince($0.value.touched) < Self.keepFor }
        return entries.count != before
    }

    /// Hosts whose addresses should be looked up (again): names change addresses.
    mutating func needingLookup(now: Date = Date()) -> [String] {
        let due = entries.filter { now.timeIntervalSince($0.value.resolved) > 60 }.map(\.key)
        for host in due { entries[host]?.resolved = now }
        return due
    }

    /// Addresses are only ever added: an old address of a site stays blocked as long as the site is.
    mutating func found(_ addresses: [String], for host: String) -> Bool {
        guard let old = entries[host]?.addresses else { return false }
        entries[host]?.addresses = old.union(addresses)
        return entries[host]?.addresses != old
    }

    var names: [String] { entries.keys.sorted() }
    var addresses: [String] { Set(entries.values.flatMap(\.addresses)).sorted() }
}

#if canImport(UIKit) && !BLOCKLIST_TEST
/// The owner's block list for the shell: while the browser is on a website, and for good once OpenPad asks the owner
/// about a form there, programs in the shell cannot connect to it. So a form can only be sent by the browser, where the owner is
/// asked. The Linux layer enforces it (deps/ish fs/netblock.h); this class keeps the list and hands it over.
/// It covers every chat at once: the Linux layer cannot tell chats apart.
final class BrowserBlockList: @unchecked Sendable {
    static let shared = BrowserBlockList()
    private let queue = DispatchQueue(label: "com.openpad.browser-block-list")
    private var list = BrowserBlockEntries()

    /// The browser opened, redirected to or acted on a page of this site. `form`: it asked the owner or attached a file.
    func opened(_ host: String?, form: Bool = false) {
        queue.async { [self] in
            let changed = list.open(host, form: form)
            let pruned = list.prune()
            if changed || pruned { push() }
            lookUp()
        }
    }

    /// Before a shell command: bring the list up to date. Returns the refusals so far, to tell new ones apart afterwards.
    func refusedSoFar() -> UInt64 {
        queue.sync {
            if list.prune() { push() }
            lookUp()
            return ISHKernel.netblockRefused()
        }
    }

    /// What to tell the AI when a shell command ran into the list.
    func note(since before: UInt64) -> String {
        let now = ISHKernel.netblockRefused()
        guard now > before else { return "" }
        return "\n\n[Blocked] The shell may not connect to \(ISHKernel.netblockLastRefused()): the browser is working on that site, and only the owner's approval in the browser_use tool sends anything there. Do not try another route (another address, a proxy, another tool). Use browser_use, or stop and tell the owner what is left to do."
    }

    private func push() {
        let kept = ISHKernel.netblockSetNames(list.names, addresses: list.addresses)
        AppLogger(category: "BrowserLock").info("[BlockList] \(list.names.count) site(s), \(list.addresses.count) address(es), kept \(kept)")
    }

    private func lookUp() {
        for host in list.needingLookup() {
            DispatchQueue.global(qos: .utility).async { [self] in
                let found = Self.addresses(of: host)
                queue.async { [self] in if list.found(found, for: host) { push() } }
            }
        }
    }

    private static func addresses(of host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var first: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &first) == 0 else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var next = first
        while let info = next {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(info.pointee.ai_addr, info.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                // "fe80::1%en0" → "fe80::1"
                out.append(String(cString: text).split(separator: "%").first.map(String.init) ?? "")
            }
            next = info.pointee.ai_next
        }
        return out.filter { !$0.isEmpty }
    }
}
#endif
