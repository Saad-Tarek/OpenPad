// macOS, with a real WebKit page:
// swiftc -parse-as-library Agent/BrowserUse/BrowserUseActions.swift Agent/BrowserUse/BrowserUseJavaScript.swift ScreenControl/ControlPolicy.swift ScreenControl/BrowserPolicy.swift ScreenControl/BrowserLockJS.swift MinisTests/Standalone/BrowserLockTests.swift -o /tmp/t && /tmp/t
import AppKit
import WebKit

@main @MainActor struct BrowserLockTests {
    static var failures = 0
    static func expect(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; print(ok ? "ok   \(what)" : "FAIL \(what)") }

    static let page = """
    <html><body>
    <form id="job" method="post" action="https://example.com/apply" onsubmit="window.sent = (window.sent || 0) + 1; return false">
      <label for="n">Full name</label><input id="n" name="name" value="Sam">
      <input name="email" type="email" placeholder="E-mail" value="s@example.com">
      <input name="pw" type="password" value="hunter2">
      <input type="hidden" name="token" value="abc">
      <label>Visa needed <select name="visa"><option>No</option><option selected>Yes, I need one</option></select></label>
      <input type="checkbox" name="terms" checked aria-label="I agree to the terms">
      <input type="file" name="cv" id="cv" aria-label="Your CV">
      <fieldset><legend>Years of experience</legend><label><input type="radio" name="years" value="0-1"> 0-1</label><label id="y25"><input type="radio" name="years" value="2-5" checked> 2-5</label></fieldset>
      <label id="sure"><input type="checkbox" name="sure" id="surebox"> I confirm and submit this information</label>
      <button id="go"><span id="inner">Continue</span></button>
      <button id="plain" type="button">Show more</button>
    </form>
    <form id="search" action="/search"><input name="q" value="shoes"><button id="find">Go</button></form>
    <form id="react"><input name="a" value="1"><input name="b" value="2"><button id="next">Next</button></form>
    <button id="icon" aria-label="Send message" onclick="window.sent = (window.sent || 0) + 1"><img alt=""></button>
    <a id="link" href="#about">About us</a>
    <label id="lone"><input type="checkbox" id="lonebox" onchange="window.sent = 9"> Delete my account</label>
    <input type="date" id="day">
    <a id="del" href="#x">Delete account</a>
    </body></html>
    """

    static func main() async {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 900))
        let loaded = Loaded()
        web.navigationDelegate = loaded
        web.loadHTMLString(page, baseURL: URL(string: "https://jobs.example.com/form"))
        await loaded.wait()

        func run(_ js: String) async -> [String: Any] {
            guard let text = try? await web.evaluateJavaScript(js) as? String, let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return json
        }
        func target(_ selector: String) async -> BrowserPolicy.Target? {
            (await run(BrowserLockJS.inspect(.selector(selector)))["lock"] as? [String: Any]).flatMap(BrowserPolicy.Target.init(json:))
        }
        func asks(_ selector: String, isFinal: Bool = false) async -> Bool {
            guard let t = await target(selector) else { expect(false, "reads \(selector)"); return false }
            return BrowserPolicy.needsApproval(t, isFinal: isFinal)
        }
        func sent() async -> Int { (try? await web.evaluateJavaScript("window.sent || 0") as? Int) ?? -1 }

        expect(await asks("#go"), "a form's own button asks, whatever it is called")
        expect(await asks("#inner"), "so does a tap on the words inside it")
        expect(await asks("#next"), "a form without a method (a script sends it) asks")
        expect(await asks("#icon"), "an icon button named Send asks")
        expect(await asks("#del"), "a link called Delete asks")
        expect(await !asks("#find"), "a lone search box does not ask")
        expect(await !asks("#plain"), "a plain button inside a form does not ask")
        expect(await !asks("#link"), "an ordinary link does not ask")
        expect(await asks("#link", isFinal: true), "the AI can add a question")
        expect(BrowserPolicy.needsApproval(.init(cookiesFor: "example.com"), isFinal: false), "reading cookies asks")

        let job = await target("#go")!
        let card = BrowserPolicy.card(job)
        print(card.question + "\n" + card.impact)
        expect(card.question == "Let OpenPad press \"Continue\" on jobs.example.com?", "the card names the button and the site")
        expect(job.actionHost == "example.com", "and the app knows where the form really sends its answers")
        expect(card.impact.contains("• Full name: Sam") && card.impact.contains("• E-mail: s@example.com"), "the card shows the answers")
        expect(card.impact.contains("• Visa needed: Yes, I need one") && card.impact.contains("I agree to the terms: yes"), "also choices and ticks")
        expect(!card.impact.contains("hunter2") && !card.impact.contains("abc"), "never a password or a hidden value")

        var result = await run(BrowserLockJS.click(.selector("#go"), digest: "wrong"))
        expect(result["error"] as? String == BrowserPolicy.changedMessage, "a click without the right check is refused")
        expect(await sent() == 0, "and nothing is sent")
        _ = try? await web.evaluateJavaScript("document.querySelector('[name=email]').value = 'other@example.com'; 0")
        result = await run(BrowserLockJS.click(.selector("#go"), digest: job.digest))
        expect(result["error"] != nil, "an approval does not cover answers changed afterwards")
        expect(await sent() == 0, "and nothing is sent then either")
        _ = try? await web.evaluateJavaScript("document.querySelector('[name=email]').value = 's@example.com'; 0")
        result = await run(BrowserLockJS.click(.selector("#go"), digest: job.digest))
        expect(result["clicked"] as? Bool == true, "the approved button is clicked")
        expect(await sent() == 1, "and the form is sent once")
        let rect = try? await web.evaluateJavaScript("var r = document.querySelector('#icon').getBoundingClientRect(); [r.x + r.width / 2, r.y + r.height / 2]") as? [Double]
        if let rect, let byPoint = (await run(BrowserLockJS.inspect(.point(x: Int(rect[0]), y: Int(rect[1]))))["lock"] as? [String: Any]).flatMap(BrowserPolicy.Target.init(json:)) {
            expect(BrowserPolicy.needsApproval(byPoint, isFinal: false), "a click by position is checked the same way")
        } else { expect(false, "reads a point") }
        expect((await run(BrowserLockJS.inspect(.selector("#no'\"pe"))))["error"] != nil, "odd selectors are handled")

        let chosen = await run(BrowserUseJS.type(selector: "[name=visa]", text: "no"))
        let visa = try? await web.evaluateJavaScript("document.querySelector('[name=visa]').value") as? String
        expect(chosen["selected"] as? String == "No" && visa == "No", "typing into a dropdown chooses the option")
        expect(((await run(BrowserUseJS.type(selector: "[name=visa]", text: "maybe")))["error"] as? String)?.contains("No | Yes, I need one") == true, "and names the options when none matches")

        for script in ["document.forms[0].submit()", "document.querySelector('#go').click()", "form.requestSubmit()",
                       "await fetch('/api', {method: 'POST', body: '{}'})", "new XMLHttpRequest()", "navigator.sendBeacon('/x')",
                       "document.forms[0]['sub' + 'mit']()", "eval(atob('Zm9v'))", "new Function('return 1')()", "Reflect.apply(f[k], f, [])",
                       "setTimeout(() => go(), 8000)", "b.dispatchEvent(new Event('click'))", "b.dispatchEvent(new MouseEvent('mousedown'))",
                       "i.dispatchEvent(new KeyboardEvent('keydown', {key: 'Enter'}))"] {
            expect(BrowserPolicy.scriptProblem(script, localPage: false) != nil, "script refused: \(script)")
        }
        for script in ["return document.title", "return [...document.querySelectorAll('a')].map(a => a.href)",
                       "document.querySelector('#n').value = 'Sam'; return 1", "var r = await fetch('/data.json'); return await r.json()",
                       "return items[0].innerText", "el.value = 'x'; el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change'))",
                       "const s = document.querySelector('form select'); return {idx: s.selectedIndex, text: s.options[s.selectedIndex]?.text, fields: Array.from(document.querySelectorAll('form input')).map(e => e.value)}",
                       "const s = document.querySelector('[name=position]'); s.keyDown && s.keyDown; return 1", "(function(){ return document.title })()",
                       "return [].slice.call(document.links).map(function(a){ return a.href })"] {
            expect(BrowserPolicy.scriptProblem(script, localPage: false) == nil, "script allowed: \(script)")
        }
        expect(BrowserPolicy.scriptProblem("document.querySelector('#start').click()", localPage: true) == nil, "the owner's own page may be clicked by script")
        expect(BrowserPolicy.scriptProblem("fetch('https://x.com', {method: 'POST'})", localPage: true) != nil, "but not send data")
        expect(BrowserPolicy.isSend(method: "POST") && BrowserPolicy.isSend(method: "put") && !BrowserPolicy.isSend(method: "GET") && !BrowserPolicy.isSend(method: nil), "only plain page loads pass unasked")
        let (sure, sureBox, years) = (await asks("#sure"), await asks("#surebox"), await asks("#y25"))
        expect(!sure && !sureBox && !years, "ticking a box or a choice does not ask, whatever its words")
        expect(await asks("#sure", isFinal: true), "unless the AI says it is final")
        let (lone, loneBox) = (await asks("#lone"), await asks("#lonebox"))
        expect(lone && loneBox, "a box on its own, outside a form, still asks by its words")
        expect(((await run(BrowserUseJS.type(selector: "#day", text: "19 Jan 2027")))["error"] as? String)?.contains("yyyy-mm-dd") == true, "a date in the wrong form is refused with the right form named")
        _ = await run(BrowserUseJS.type(selector: "#day", text: "2027-01-19"))
        expect(((try? await web.evaluateJavaScript("document.querySelector('#day').value") as? String) ?? "") == "2027-01-19", "and the right form is taken")
        expect(BrowserPolicy.card(job).impact.contains("• Years of experience: 2-5"), "a choice is shown with its question")

        // Attaching a file.
        let before = await target("#go")
        let pdf = Data("%PDF-1.4 practice".utf8) + Data(count: 3000)
        var attached = await run(BrowserLockJS.attach(selector: "[name=email]", name: "cv.pdf", data: pdf))
        expect(attached["error"] != nil, "a file goes only into a file field")
        attached = await run(BrowserLockJS.attach(selector: "#cv", name: "Sam's \"CV\".pdf", data: pdf))
        expect(attached["attached"] as? Bool == true && attached["size"] as? Int == pdf.count, "the file field takes the whole file")
        let read = (try? await web.evaluateJavaScript("document.querySelector('#cv').files[0].name + '|' + document.querySelector('#cv').files[0].type") as? String) ?? ""
        expect(read == "Sam's \"CV\".pdf|application/pdf", "with its own name and kind")
        if let after = await target("#go"), let before {
            expect(after.digest != before.digest, "an approval from before the file does not cover it")
            expect(BrowserPolicy.card(after).impact.contains("• Your CV: Sam's \"CV\".pdf (3 KB)"), "the send card names the file")
        } else { expect(false, "reads the form with a file") }
        let give = BrowserPolicy.Target(attaching: "cv.pdf", bytes: 48_000, to: "jobs.example.com", field: "#cv")
        expect(BrowserPolicy.needsApproval(give, isFinal: false), "giving a file to a site asks")
        expect(BrowserPolicy.card(give).question == "Let OpenPad give the file \"cv.pdf\" to jobs.example.com?", "the card names the file and the site")
        expect(give != BrowserPolicy.Target(attaching: "cv.pdf", bytes: 48_001, to: "jobs.example.com", field: "#cv")
               && give != BrowserPolicy.Target(attaching: "cv.pdf", bytes: 48_000, to: "evil.example", field: "#cv"), "one approval is for one file on one site")
        print(BrowserPolicy.card(give).impact)

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}

final class Loaded: NSObject, WKNavigationDelegate {
    private var done = false
    private var waiting: CheckedContinuation<Void, Never>?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true; waiting?.resume(); waiting = nil }
    @MainActor func wait() async { if !done { await withCheckedContinuation { waiting = $0 } } }
}
