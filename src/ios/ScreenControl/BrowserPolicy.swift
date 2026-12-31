import Foundation

/// The rules of the built-in browser's lock: the AI fills a form in, the owner approves the button that sends it.
/// The app applies them wherever a browser action comes from (chat, shell command, sub agent).
enum BrowserPolicy {
    typealias Target = BrowserLockTarget

    /// Must the owner approve this click first?
    /// - isFinal: the AI's own word that it sends, buys, changes or deletes. It can only add a question, never remove one.
    static func needsApproval(_ target: Target, isFinal: Bool) -> Bool {
        if target.kind != .button || isFinal { return true }
        // The words beside a tick box ("I confirm...") are not a button's name.
        if !target.choice, target.labels.contains(where: ControlPolicy.isFinal) { return true }
        // A form's own button sends the form. A lone search box is the one everyday exception.
        let searchBox = !target.posts && target.fillable <= 1 && !target.sensitive
        return target.submits && !searchBox
    }

    /// The card is written from what the app read, not from what the AI says.
    static func card(_ target: Target) -> (question: String, impact: String) {
        let host = ControlPolicy.cardLine(target.host.isEmpty ? "this page" : target.host, max: 60)
        if target.kind == .cookies {
            return ("Let OpenPad read your sign-in cookies for \(host)?",
                    "With these the AI could act as you on this site, also outside the browser. Say no unless you asked for this.")
        }
        if target.kind == .attach {
            let file = ControlPolicy.cardLine(target.labels.first ?? "a file", max: 50), size = target.fields.first?.value ?? ""
            return ("Let OpenPad give the file \"\(file)\" to \(host)?",
                    "Size: \(size). The site can read the whole file as soon as it is attached, and may send it before you approve a button. Open the file first if you are not sure what is in it.")
        }
        let name = target.labels.first.map { "\"\(ControlPolicy.cardLine($0, max: 40))\"" } ?? "a button without words"
        var lines: [String] = []
        if !target.fields.isEmpty {
            lines.append("Filled in:")
            lines += target.fields.prefix(12).map { "• \(ControlPolicy.cardLine($0.label, max: 30)): \(ControlPolicy.cardLine($0.value, max: 60))" }
            let hidden = target.more + max(0, target.fields.count - 12)
            if hidden > 0 { lines.append("and \(hidden) more") }
        }
        lines.append("This may send, buy, change or delete something, and may not be undoable.")
        return ("Let OpenPad press \(name) on \(host)?", lines.joined(separator: "\n"))
    }

    static let pendingMessage = "Not done: this needs the owner's approval, and only the browser_use tool in the owner's own chat can ask for it. Nothing was clicked or sent."
    static let deniedMessage = "The owner said no. Nothing was clicked or sent. Stop here: do not send it another way (shell, script, another tool or address), and ask them what they want instead."
    static let attachOnlyInChat = "Not done: attach_file only works in the owner's own chat, with the path of a file in this chat's folders. Nothing was attached. Do not send the file another way: tell the owner."
    static let attachTooBig = "Not done: the file is larger than 15 MB, which is too big to attach here. Tell the owner."
    static let changedMessage = "The page changed after it was checked, so nothing was clicked. Look at the page and try again."
    static let blockedSendNote = "\n[Blocked] The page tried to send a form, which the owner had not approved, so it was not sent. Use the click action on the form's own button with is_final=true so the owner is asked."

    /// Only a plain page load passes without the owner's approval.
    static func isSend(method: String?) -> Bool {
        guard let method, !method.isEmpty else { return false }
        return !["GET", "HEAD"].contains(method.uppercased())
    }

    /// Scripts may read the page and fill fields in. Pressing and sending go through `click`, where the owner is asked.
    /// A screen, not a wall: a script can be written to get past it, so the page-load check behind it matters too.
    /// - localPage: one of the owner's own files (minis://), where a script may press buttons.
    static func scriptProblem(_ script: String, localPage: Bool) -> String? {
        func has(_ pattern: String) -> Bool { script.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        let sends = has("XMLHttpRequest|sendBeacon|WebSocket") || (has("fetch") && has("method|body\\s*:|\\bpost\\b"))
        // `Function(` with a capital builds code from text; `function(` is everyday JavaScript.
        let builds = script.range(of: "\\bFunction\\b|\\bReflect\\b", options: .regularExpression) != nil
        let hides = builds || has("\\beval\\b|\\bimport\\s*\\(|atob|fromCharCode|\\]\\s*\\(|\\\\u00|\\\\x|setTimeout|setInterval")
        // Telling a field that it changed (input, change) is part of filling in. Clicks, touches and Enter are presses.
        let presses = has("submit|\\.click|fireEvent|MouseEvent|PointerEvent|TouchEvent|['\"`](click|dblclick|mousedown|mouseup|pointerdown|pointerup|touchstart|touchend|enter)['\"`]")
        guard sends || hides || (presses && !localPage) else { return nil }
        return "This script was not run: execute_js may read the page and fill fields in, but not press buttons, submit forms or send data. Use the click action for buttons, so the owner can be asked, and the type action for fields and dropdowns."
    }
}

extension BrowserActionResult {
    /// Nothing was done: the owner must approve this first.
    static func needsApproval(_ target: BrowserPolicy.Target) -> BrowserActionResult {
        var result = BrowserActionResult(text: BrowserPolicy.pendingMessage, success: false)
        result.pendingApproval = target
        return result
    }
}
