import Foundation
import LeafyAssistantKit
import LeafyCore

// Outward actions: calls, texts, other apps, links and sharing. Every one asks the person first,
// showing exactly who, which number, what message or which link.
extension AssistantToolExecutor {
    func callContact(_ input: JSONValue) async -> AssistantToolOutcome {
        let spoken = text(input["name"], limit: 80)
        let match: AssistantContactLookup.Match
        switch await findContact(spoken) {
        case .success(let found): match = found
        case .failure(let problem): return failure("call_contact", problem.message, reply: problem.message)
        }
        let number = AssistantContactLookup.dialable(match.number)
        guard !number.isEmpty, let url = URL(string: "tel://\(number)") else {
            return failure("call_contact", "Invalid number.", reply: "That number doesn't look right.")
        }
        let label = match.label.map { " (\($0.lowercased()))" } ?? ""
        let request = AssistantConfirmationRequest(
            title: "Call \(match.name)?",
            summary: match.name == match.number ? "Leafy will call \(match.number)." : "Leafy will call \(match.name) at \(match.number)\(label).",
            confirmTitle: "Call", systemImage: "phone.fill")
        guard await ask(request) else { return declined("call_contact", title: "Call \(match.name)") }
        guard await openURL(url) else {
            return failure("call_contact", "The phone app didn't open.", reply: "I couldn't start the call. You can call \(match.name) from the Phone app.")
        }
        return success("call_contact", title: "Called \(match.name)", content: ["called": .string(match.name)], reply: "Calling \(match.name).")
    }

    func textContact(_ input: JSONValue) async -> AssistantToolOutcome {
        let spoken = text(input["name"], limit: 80)
        let message = text(input["message"], limit: 1_000)
        guard !message.isEmpty else { return failure("text_contact", "Missing message.", reply: "What should the text say?") }
        let match: AssistantContactLookup.Match
        switch await findContact(spoken) {
        case .success(let found): match = found
        case .failure(let problem): return failure("text_contact", problem.message, reply: problem.message)
        }
        let number = AssistantContactLookup.dialable(match.number)
        guard !number.isEmpty, let url = Self.smsURL(number: number, body: message) else {
            return failure("text_contact", "Invalid number.", reply: "That number doesn't look right.")
        }
        let request = AssistantConfirmationRequest(
            title: "Text \(match.name)?",
            summary: "Leafy will open Messages with this text to \(match.name == match.number ? match.number : "\(match.name) at \(match.number)"). You'll tap Send yourself.",
            detail: message, confirmTitle: "Write text", systemImage: "message.fill")
        guard await ask(request) else { return declined("text_contact", title: "Text \(match.name)") }
        guard await openURL(url) else {
            return failure("text_contact", "Messages didn't open.", reply: "I couldn't open Messages. You can text \(match.name) from the Messages app.")
        }
        return success("text_contact", title: "Wrote a text to \(match.name)", content: ["openedMessagesFor": .string(match.name)],
                       reply: "Your text to \(match.name) is ready in Messages. Tap Send when you're ready.")
    }

    /// `sms:+15551234567&body=…` (the form Messages on iPhone understands).
    static func smsURL(number: String, body: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let encoded = body.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "sms:\(number)&body=\(encoded)")
    }

    func openApp(_ input: JSONValue) async -> AssistantToolOutcome {
        let key = text(input["app"], limit: 40)
        guard let app = AssistantKnownApps.app(key: key), let url = URL(string: app.url) else {
            return failure("open_app", "Unknown app \(key).", reply: "I can only open a few apps, like Calendar, Maps, Music and MyChart.")
        }
        guard canOpenURL(url) else {
            return failure("open_app", "\(app.name) isn't installed.", reply: "\(app.name) doesn't seem to be on this iPhone.")
        }
        let request = AssistantConfirmationRequest(title: "Open \(app.name)?", summary: "Leafy will open \(app.name). You can come back any time.",
                                                   confirmTitle: "Open", systemImage: "arrow.up.forward.app")
        guard await ask(request) else { return declined("open_app", title: "Open \(app.name)") }
        guard await openURL(url) else {
            return failure("open_app", "\(app.name) didn't open.", reply: "I couldn't open \(app.name).")
        }
        return success("open_app", title: "Opened \(app.name)", content: ["opened": .string(app.name)], reply: "Opening \(app.name).")
    }

    func openLink(_ input: JSONValue) async -> AssistantToolOutcome {
        let raw = text(input["url"], limit: 2_000)
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            return failure("open_url", "Only https links are allowed.", reply: "I only open secure links that start with https.")
        }
        let request = AssistantConfirmationRequest(title: "Open this link?", summary: "Leafy will open \(host) in Safari.",
                                                   detail: url.absoluteString, confirmTitle: "Open", systemImage: "safari")
        guard await ask(request) else { return declined("open_url", title: "Open \(host)") }
        guard await openURL(url) else {
            return failure("open_url", "Safari didn't open.", reply: "I couldn't open that link.")
        }
        return success("open_url", title: "Opened \(host)", content: ["opened": .string(url.absoluteString)], reply: "Opening \(host).")
    }

    func shareVisitSummary() async -> AssistantToolOutcome {
        let request = AssistantConfirmationRequest(
            title: "Share your visit summary?",
            summary: "Leafy will make a PDF of the last 2 weeks (symptoms, doses and questions) and open the share sheet. You choose who gets it.",
            confirmTitle: "Make PDF", systemImage: "doc.richtext")
        guard await ask(request) else { return declined("share_visit_summary", title: "Share visit summary") }
        do {
            let url = try VisitSummaryBuilder.makePDF(store: store, now: now())
            onShare(url)
            return success("share_visit_summary", title: "Made a visit summary", content: ["file": .string(url.lastPathComponent)],
                           reply: "Your visit summary is ready. Choose where to send it.")
        } catch {
            return failure("share_visit_summary", "The PDF couldn't be made: \(error.localizedDescription)",
                           reply: "I couldn't make the summary. You can try again from the Journal.")
        }
    }
}
