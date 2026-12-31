// macOS: swiftc -parse-as-library ScreenControl/BrowserBlockList.swift MinisTests/Standalone/BrowserBlockListTests.swift
import Foundation

@main struct BrowserBlockListTests {
    static var failures = 0
    static func expect(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; print(ok ? "ok   \(what)" : "FAIL \(what)") }

    static func main() {
        typealias E = BrowserBlockEntries
        expect(E.host("Jobs.Example.com:8443") == "jobs.example.com" && E.host("192.0.2.15:8765") == "192.0.2.15" && E.host("[2001:db8::7]:443") == "2001:db8::7", "a site is known by its name, without the port")
        expect(E.host("localhost:3000") == nil && E.host("127.0.0.1:8080") == nil && E.host("[::1]") == nil && E.host("") == nil && E.host(nil) == nil && E.host("a b") == nil, "this iPad itself is never on the list")

        var list = E()
        let start = Date(timeIntervalSince1970: 1_000_000)
        expect(list.open("news.example.org", form: false, now: start) && list.open("jobs.example.com:443", form: false, now: start), "opening a site adds it")
        expect(!list.open("jobs.example.com", form: false, now: start) && list.names == ["jobs.example.com", "news.example.org"], "once")
        expect(list.open("jobs.example.com", form: true, now: start) && !list.open("jobs.example.com", form: false, now: start), "filling a form in marks the site, and looking again does not unmark it")
        expect(list.open("192.0.2.15:8765", form: false, now: start) && list.addresses == ["192.0.2.15"], "a site given as an address is blocked by that address at once")

        expect(Set(list.needingLookup(now: start)) == ["jobs.example.com", "news.example.org", "192.0.2.15"] && list.needingLookup(now: start + 30).isEmpty && list.needingLookup(now: start + 90).count == 3, "addresses are looked up, and again after a minute")
        expect(list.found(["203.0.113.5", "2001:db8::7"], for: "jobs.example.com") && !list.found(["203.0.113.5"], for: "jobs.example.com"), "new addresses change the list")
        expect(list.found(["203.0.113.9"], for: "jobs.example.com") && list.addresses.contains("203.0.113.5"), "an old address stays blocked when the site moves")
        expect(!list.found(["198.51.100.1"], for: "never.opened"), "addresses of a site that is not listed are ignored")

        expect(!list.prune(now: start + 29 * 60), "nothing is forgotten within half an hour")
        list.open("news.example.org", form: false, now: start + 29 * 60)
        expect(list.prune(now: start + 31 * 60) && list.names == ["jobs.example.com", "news.example.org"], "a site only looked at is freed half an hour after the last look")
        expect(list.prune(now: start + 3600) && list.names == ["jobs.example.com"], "then it is freed too")
        expect(!list.prune(now: start + 86_400 * 30) && list.addresses.count == 3, "a site with a filled-in form stays blocked")
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
