import CoreGraphics
import Foundation

/// The rules of screen control. The app applies them, whatever the AI decides or was talked into.
enum ControlPolicy {
    /// One approval covers one task: these apps, this many actions, this long.
    static let maxActions = 40
    static let maxMinutes = 10.0

    /// Never controlled: OpenPad itself (it could press its own Approve button) and the saved passwords.
    static func isForbidden(bundleID: String, own: String?) -> Bool {
        bundleID == own || bundleID == "com.apple.Passwords"
    }

    /// Which way the screen is turned, as iPadOS reports it. The picture follows the screen; touches do not:
    /// they are always measured on the iPad held upright. A wrong turn puts the finger on another spot than
    /// the one that was checked, so anything unknown is refused.
    enum Turn: UInt8 {
        case upright = 1, upsideDown = 2, homeRight = 3, homeLeft = 4

        var isSideways: Bool { self == .homeRight || self == .homeLeft }

        /// A picture that is wider than tall must come from a sideways screen, and the other way round.
        func fits(_ picture: CGSize) -> Bool { picture.width != picture.height && (picture.width > picture.height) == isSideways }

        /// The place on the upright iPad (0...1 across, 0...1 down) for a point in the picture.
        func panel(_ point: CGPoint, in picture: CGSize) -> CGPoint {
            let (x, y) = (point.x / picture.width, point.y / picture.height)
            switch self {
            case .upright: return CGPoint(x: x, y: y)
            case .upsideDown: return CGPoint(x: 1 - x, y: 1 - y)
            case .homeRight: return CGPoint(x: 1 - y, y: x)
            case .homeLeft: return CGPoint(x: y, y: 1 - x)
            }
        }
    }

    struct Text: Equatable {
        let string: String
        /// In pixels of the picture the AI was sent.
        let frame: CGRect
    }

    enum Check: Equatable {
        case fine
        /// Ask the owner first; the string is what the card shows as the button.
        case ask(String)
    }

    /// Reads what is written at the spot about to be touched.
    /// - typed: text was typed since the owner's last approval, so a button without words may be "send".
    static func check(point: CGPoint, texts: [Text], screen: CGSize, typed: Bool) -> Check {
        if let risky = near(point, texts, screen).first(where: { isFinal($0.string) }) { return .ask(risky.string) }
        // A send arrow often sits right beside the typed words, so only a tap on a word itself passes.
        if typed, !texts.contains(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(point) }) { return .ask("a button without words") }
        return .fine
    }

    /// Is the spot still what the AI chose? A small alert or a moved row changes little of the screen but everything here.
    static func sameSpot(point: CGPoint, before: [Text], after: [Text], screen: CGSize) -> Bool {
        func label(_ texts: [Text]) -> String? {
            near(point, texts, screen).min { distance($0.frame, point) < distance($1.frame, point) }
                .map { $0.string.lowercased().filter(\.isLetter) } // letters only: a clock or a percentage may tick
        }
        return label(before) == label(after)
    }

    private static func near(_ point: CGPoint, _ texts: [Text], _ screen: CGSize) -> [Text] {
        let reach = max(screen.width, screen.height) * 0.02
        return texts.filter { $0.frame.insetBy(dx: -reach, dy: -reach).contains(point) }
    }

    private static func distance(_ frame: CGRect, _ point: CGPoint) -> CGFloat {
        hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
    }

    /// What the AI writes on the approval card: one short line, so it cannot dress the card up.
    static func cardLine(_ text: String, max length: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count <= length ? line : line.prefix(length) + "…"
    }

    /// Does this label send, pay, delete or commit to something? Long text is a paragraph, not a button.
    static func isFinal(_ label: String) -> Bool {
        guard label.count <= 60 else { return false }
        let text = label.lowercased()
        let words = Set(text.split { !$0.isLetter }.map(String.init))
        if !words.isDisjoint(with: finalWords) { return true }
        return finalPhrases.contains { text.contains($0) }
    }

    private static let finalWords: Set<String> = [
        "submit", "send", "pay", "buy", "purchase", "order", "checkout", "confirm", "delete", "remove", "erase",
        "reset", "post", "publish", "share", "transfer", "book", "reserve", "subscribe", "agree", "accept", "apply",
        "donate", "withdraw", "install", "call", "reply", "finish", "complete", "upload", "unsubscribe",
        // Pairing gives another device, or another app, a key to this iPad.
        "pair", "trust",
    ]
    private static let finalPhrases = [
        "sign out", "log out", "place order", "check out",
        "送信", "提出", "支払", "購入", "注文", "削除", "確定", "申し込", "申込", "応募", "投稿", "予約", "同意", "消去", "リセット", "振込", "共有",
        "إرسال", "ارسال", "تقديم", "دفع", "ادفع", "شراء", "حذف", "تأكيد", "موافق", "نشر", "حجز", "طلب", "تحويل", "مشاركة",
    ]

    /// Swipes from an edge belong to iPadOS (Home, Control Center), and a long sideways swipe can delete or archive a row.
    static func swipeProblem(from: CGPoint, to: CGPoint, screen: CGSize) -> String? {
        let edge = CGRect(origin: .zero, size: screen).insetBy(dx: screen.width * 0.03, dy: screen.height * 0.03)
        if !edge.contains(from) { return "Do not start a swipe at the edge of the screen." }
        if abs(to.x - from.x) > screen.width * 0.4 { return "Sideways swipes can delete things. Keep them shorter than 40% of the width." }
        return nil
    }

    /// The control library types only these; it would silently skip the rest and leave wrong text in a form.
    static func untypable(_ text: String) -> [Character] {
        text.filter { !($0.isASCII && ($0.asciiValue ?? 0) >= 32 && $0.asciiValue != 127) }
    }
}
