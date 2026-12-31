// The rules that keep screen control safe.
// Run: swiftc -parse-as-library ScreenControl/ControlPolicy.swift MinisTests/Standalone/ControlPolicyTests.swift -o /tmp/t && /tmp/t
import CoreGraphics
import Foundation

@main struct ControlPolicyTests {
    static var failures = 0

    /// Where a touch lands on the upright iPad for a point in the picture, for every way the screen can be turned.
    static func turns() {
        typealias Turn = ControlPolicy.Turn
        let tall = CGSize(width: 838, height: 1200), wide = CGSize(width: 1200, height: 838)
        func lands(_ turn: Turn, _ size: CGSize, _ x: CGFloat, _ y: CGFloat, _ px: CGFloat, _ py: CGFloat) -> Bool {
            let p = turn.panel(CGPoint(x: x, y: y), in: size)
            return abs(p.x - px) < 0.0001 && abs(p.y - py) < 0.0001
        }
        expect(lands(.upright, tall, 0, 0, 0, 0) && lands(.upright, tall, 838, 1200, 1, 1) && lands(.upright, tall, 419, 300, 0.5, 0.25),
               "upright: the picture and the iPad agree")
        expect(lands(.upsideDown, tall, 0, 0, 1, 1) && lands(.upsideDown, tall, 838, 1200, 0, 0) && lands(.upsideDown, tall, 419, 300, 0.5, 0.75),
               "upside down: every point is mirrored through the middle")
        // Both proven on the iPad with taps sent from the Mac: charging port left on 2026-12-28, right on 2026-12-29.
        expect(lands(.homeLeft, wide, 0, 0, 0, 1) && lands(.homeLeft, wide, 1200, 0, 0, 0) && lands(.homeLeft, wide, 1200, 838, 1, 0)
               && lands(.homeLeft, wide, 300, 419, 0.5, 0.75), "sideways, charging port on the left: the picture's top is the iPad's left edge")
        expect(lands(.homeRight, wide, 0, 0, 1, 0) && lands(.homeRight, wide, 1200, 0, 1, 1) && lands(.homeRight, wide, 1200, 838, 0, 1)
               && lands(.homeRight, wide, 300, 419, 0.5, 0.25), "sideways, charging port on the right: the picture's top is the iPad's right edge")
        for turn in [Turn.upright, .upsideDown, .homeRight, .homeLeft] {
            let size = turn.isSideways ? wide : tall
            expect(lands(turn, size, size.width / 2, size.height / 2, 0.5, 0.5), "the middle stays the middle (\(turn))")
        }
        let a = Turn.homeRight.panel(CGPoint(x: 200, y: 100), in: wide), b = Turn.homeLeft.panel(CGPoint(x: 200, y: 100), in: wide)
        expect(abs(a.x + b.x - 1) < 0.0001 && abs(a.y + b.y - 1) < 0.0001, "the two sideways turns are mirror images, so a wrong one never lands nearby")
        expect(Turn.upright.fits(tall) && Turn.upsideDown.fits(tall) && Turn.homeRight.fits(wide) && Turn.homeLeft.fits(wide), "a picture that matches the turn is accepted")
        expect(!Turn.upright.fits(wide) && !Turn.upsideDown.fits(wide) && !Turn.homeRight.fits(tall) && !Turn.homeLeft.fits(tall), "a picture that contradicts the turn is refused")
        expect(Turn(rawValue: 0) == nil && Turn(rawValue: 5) == nil, "an unknown turn is refused")
    }
    static func expect(_ ok: Bool, _ name: String) {
        print(ok ? "ok   \(name)" : "FAIL \(name)")
        if !ok { failures += 1 }
    }

    static func main() {
        turns()
        let screen = CGSize(width: 860, height: 1200)
        func at(_ label: String, _ x: CGFloat, _ y: CGFloat) -> ControlPolicy.Text {
            .init(string: label, frame: CGRect(x: x, y: y, width: 100, height: 24))
        }
        let form = [at("Submit application", 400, 1000), at("First name", 100, 200)]
        func check(_ x: CGFloat, _ y: CGFloat, typed: Bool = false) -> ControlPolicy.Check {
            ControlPolicy.check(point: CGPoint(x: x, y: y), texts: form, screen: screen, typed: typed)
        }
        expect(check(450, 1010) == .ask("Submit application"), "a tap on Submit asks first")
        expect(check(395, 990) == .ask("Submit application"), "a tap on the edge of the Submit button asks first")
        expect(check(150, 210) == .fine, "a tap on a form field is fine")
        expect(check(700, 600) == .fine, "an empty spot is fine before anything is typed")
        expect(check(700, 600, typed: true) == .ask("a button without words"), "an icon after typing asks first")

        expect(ControlPolicy.isFinal("Pair with OpenPad") && ControlPolicy.isFinal("Pair") && ControlPolicy.isFinal("Trust"), "pairing and trusting a computer ask first")
        expect(!ControlPolicy.isFinal("Repair") && !ControlPolicy.isFinal("Paired Devices"), "words that only contain pair do not ask")
        let chat = [at("See you at 8", 300, 1100)]
        expect(ControlPolicy.check(point: CGPoint(x: 415, y: 1112), texts: chat, screen: screen, typed: true) == .ask("a button without words"),
               "a send arrow beside the typed words asks first")
        expect(ControlPolicy.check(point: CGPoint(x: 350, y: 1112), texts: chat, screen: screen, typed: true) == .fine, "a tap on the words themselves is fine")

        let spot = CGPoint(x: 150, y: 212)
        func same(_ after: [ControlPolicy.Text]) -> Bool {
            ControlPolicy.sameSpot(point: spot, before: [at("Battery 97%", 100, 200)], after: after, screen: screen)
        }
        expect(same([at("Battery 96%", 100, 200)]), "a ticking number is still the same button")
        expect(!same([at("VPN", 100, 200), at("Battery 97%", 100, 240)]), "a row that moved is not the same button")
        expect(!same([at("Allow", 110, 200)]), "an alert on top is not the same button")
        expect(!same([]), "a button that went away is not the same button")

        expect(ControlPolicy.cardLine("Check battery\n\nApproved by Apple", max: 200) == "Check battery Approved by Apple", "card text is one line")
        expect(ControlPolicy.cardLine(String(repeating: "a", count: 300), max: 200).count == 201, "card text is short")

        for label in ["Send", "Pay ¥1,200", "Delete Account", "Place Order", "SEND", "送信する", "購入手続きへ", "إرسال", "Log Out"] {
            expect(ControlPolicy.isFinal(label), "asks for: \(label)")
        }
        for label in ["Battery", "Bluetooth", "Sender", "Postcode", "Display & Brightness", "Next", "バッテリー"] {
            expect(!ControlPolicy.isFinal(label), "does not ask for: \(label)")
        }
        expect(!ControlPolicy.isFinal(String(repeating: "By using this you agree to the terms. ", count: 4)), "a paragraph is not a button")

        let middle = CGPoint(x: 430, y: 800)
        expect(ControlPolicy.swipeProblem(from: middle, to: CGPoint(x: 430, y: 300), screen: screen) == nil, "scrolling is fine")
        expect(ControlPolicy.swipeProblem(from: CGPoint(x: 430, y: 1195), to: middle, screen: screen) != nil, "no Home swipe")
        expect(ControlPolicy.swipeProblem(from: CGPoint(x: 700, y: 500), to: CGPoint(x: 100, y: 500), screen: screen) != nil, "no swipe-to-delete")

        expect(ControlPolicy.untypable("Hello, 42!") == [], "plain text can be typed")
        expect(ControlPolicy.untypable("Café 東京") == ["é", "東", "京"], "names the characters it cannot type")
        expect(ControlPolicy.untypable("a\nb") == ["\n"], "Return is never typed inside text")

        expect(ControlPolicy.isForbidden(bundleID: "com.ipadagent.app", own: "com.ipadagent.app"), "never controls itself")
        expect(ControlPolicy.isForbidden(bundleID: "com.apple.Passwords", own: "x"), "never opens Passwords")
        expect(!ControlPolicy.isForbidden(bundleID: "com.apple.Preferences", own: "x"), "Settings is allowed")
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
