import Foundation

extension AIChatViewModel {
    /// Runs a browser action for the chat. When the app finds that it would press a button that sends something,
    /// the owner is asked on a card first; nothing is clicked until they approve inside the app.
    func executeBrowserLocked(_ input: BrowserActionInput, toolUseId: String, msgIdx: Int, blockIdx: Int) async throws -> BrowserActionResult {
        var input = input
        if input.action == .attachFile {
            // The app reads the file itself, from this chat's own folders.
            guard let path = input.path, let url = await resolvePathForDirectRead(path),
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                return .error("Not done: no file was found at that path. Give attach_file the path of a file in this chat's folders, for example /var/minis/attachments/cv.pdf.")
            }
            guard data.count <= 15_000_000 else { return .error(BrowserPolicy.attachTooBig) }
            input.file = (url.lastPathComponent, data)
        }
        let first = try await browserTabPool.execute(action: input, owner: sessionId)
        guard let target = first.pendingApproval else { return first }
        // Sub agents, Shortcuts and scheduled runs have nobody there to approve.
        guard !isHelper, programmaticTurnOrigin == nil, !programmaticSilentTurn, !userAskDeferred else { return first }
        let card = BrowserPolicy.card(target)
        _ = await executeUserAsk(
            args: ["questions": [["type": "confirm", "question": card.question, "impact": card.impact, "risk": "high"]]],
            toolUseId: toolUseId, msgIdx: msgIdx, blockIdx: blockIdx
        )
        // Only a tap on the card inside the app counts, as for screen control.
        let ask = UserAskCenter.shared.ask(forToolUseId: toolUseId)
        guard ask?.source == .app, ask?.resultStatuses == [.approved] else { return .error(BrowserPolicy.deniedMessage) }
        var approved = input
        approved.approvedDigest = target.digest
        approved.tabId = first.tabId ?? input.tabId
        return try await browserTabPool.execute(action: approved, owner: sessionId)
    }
}
