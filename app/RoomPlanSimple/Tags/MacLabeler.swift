/*
Scan-to-Plan addition.

Smart labels from a real AI: sends the scan photo of each object to Qwen on your own Mac (tools/identify/start_server.sh),
over the same Wi-Fi. No photo goes to the internet, and the Mac doesn't keep them.
Training is different: what you say to the team goes through the Mac to an AI on the internet (`talk`).

MacLink    = where the Mac is, and the 6-digit code it printed. Typed in once, in Settings.
MacLabeler = asks it, 4 photos at a time (about 3 seconds per object). The rest of the app only sees an ObjectLabeler.

Pure Foundation so the Mac self-test can run it.
*/

import Foundation

/// What the Mac answers about one photo. The names have to match the server's JSON (tools/identify/qwen_server.py)
struct MacReply: Decodable {
    let name: String
    let hazard: Bool
    let kind: String                    // "gas_cylinder", "drum", "ordinary", ...
    let reason: String
    var unsure: Bool?                   // it can't see what this is; the name is only the scanner's guess
}

/// What the Mac makes of an order (training, "Lead the team")
struct MacOrders: Decodable {
    struct Order: Decodable { let who: String?, `do`: String, place: String? }
    let orders: [Order]
    let unclear: String?                // its question back to you
}

/// Training: everything the team knows, for the AI that thinks and talks for them. Where the source is hidden is not in here
struct TeamTalk: Encodable {
    let said: String                    // "" = the leader is quiet, someone may speak up
    let goal, limit, plan: String
    let talk, places, facts: [String]
    let mustCall: Bool                  // the round ends when the leader says where it is
}

/// What they do and say
struct TeamReply: Decodable {
    struct Order: Decodable {
        let who, `do`: String, place: String?
        let group: Int?                 // the same number = any order will do, so our code picks the shortest walk. nil = the leader's order
    }
    struct Say: Decodable { let who, text: String }
    let orders: [Order], say: [Say], plan: String
    let remember: String?               // optional short note saved for future rounds
    let by: String?                     // which AI answered
}

enum MacError: LocalizedError, Equatable {
    case notReached, wrongCode, photoFailed, photoRefused, oddAnswer

    var errorDescription: String? {
        switch self {
        case .notReached: return "Couldn't reach your Mac. Check that the server is running and that both are on the same Wi-Fi. If the phone asked about devices on your local network, it needs Allow."
        case .wrongCode: return "The Mac says the code is wrong. Type the code it shows into Settings."
        case .photoFailed: return "The AI failed on that. Try again."
        case .photoRefused: return "The Mac couldn't read this photo."
        case .oddAnswer: return "Something answered, but it isn't the smart labels server. Check the address in Settings."
        }
    }
}

struct MacLink: Equatable {
    static let port = 8791
    let base: URL
    let code: String

    /// Takes what a person types: "MacBook.local:8791", "http://MacBook.local", "192.168.1.5". nil if it can't be an address or a code.
    init?(address: String, code: String) {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("http://") { text = String(text.dropFirst(7)) }
        while text.hasSuffix("/") { text.removeLast() }
        let digits = code.filter { !$0.isWhitespace }
        guard !text.isEmpty, text.rangeOfCharacter(from: CharacterSet(charactersIn: "/@?# ")) == nil, digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              var parts = URLComponents(string: "http://" + text), let host = parts.host, !host.isEmpty else { return nil }
        if parts.port == nil { parts.port = Self.port }
        guard let url = parts.url else { return nil }
        base = url
        self.code = digits
    }

    var address: String { "\(base.host ?? ""):\(base.port ?? Self.port)" }

    // Only on this phone. The code only works on the same Wi-Fi, and only to name photos and match questions.
    static var saved: MacLink? {
        get {
            let d = UserDefaults.standard
            return MacLink(address: d.string(forKey: "macLabelerAddress") ?? "", code: d.string(forKey: "macLabelerCode") ?? "")
        }
        set {
            UserDefaults.standard.set(newValue?.address, forKey: "macLabelerAddress")
            UserDefaults.standard.set(newValue?.code, forKey: "macLabelerCode")
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral          // leaves no copy of the photos or answers on the phone
        config.allowsCellularAccess = false                     // Wi-Fi only
        return URLSession(configuration: config)
    }()

    /// Is it there, and is the code right? Throws the reason if not.
    func check() async throws {
        let (status, data) = try await send("health", photo: nil, seconds: 15)
        if status == 401 { throw MacError.wrongCode }
        guard status == 200, (try? JSONDecoder().decode([String: Bool].self, from: data)) == ["ok": true] else { throw MacError.oddAnswer }
    }

    /// `guess`: the scan only knows furniture and appliances, but it helps the AI pick the table and not the bag lying on it
    func identify(_ jpeg: Data, scannerSays guess: String) async throws -> MacReply {
        let (status, data) = try await send("identify", photo: jpeg, guess: guess, seconds: 60)        // another phone's photos may go first
        switch status {
        case 200: break
        case 401: throw MacError.wrongCode
        case 400, 413: throw MacError.photoRefused
        case 500: throw MacError.photoFailed
        default: throw MacError.oddAnswer
        }
        guard let reply = try? JSONDecoder().decode(MacReply.self, from: data) else { throw MacError.oddAnswer }
        return reply
    }

    /// If the Mac is naming photos, the question goes next, after the group it's working on (up to 15 s)
    func choose(for question: String) async throws -> MacChoice {
        let (status, data) = try await send("ask", photo: JSONEncoder().encode(["question": question]), type: "application/json", seconds: 40)
        switch status {
        case 200: break
        case 401: throw MacError.wrongCode
        case 500: throw MacError.photoFailed
        default: throw MacError.oddAnswer
        }
        guard let choice = try? JSONDecoder().decode(MacChoice.self, from: data) else { throw MacError.oddAnswer }
        return choice
    }

    /// Training: what you told a teammate, when plain word matching couldn't work it out
    func order(said: String, talk: [String], places: [String]) async throws -> MacOrders {
        struct Job: Encodable { let said: String, talk: [String], places: [String] }
        let (status, data) = try await send("order", photo: JSONEncoder().encode(Job(said: said, talk: talk, places: places)), type: "application/json", seconds: 12)
        if status == 401 { throw MacError.wrongCode }
        guard status == 200 else { throw status == 500 ? MacError.photoFailed : MacError.oddAnswer }
        guard let orders = try? JSONDecoder().decode(MacOrders.self, from: data) else { throw MacError.oddAnswer }
        return orders
    }

    /// Training: the team hears you, with everything they know. The Mac passes it on to an AI on the internet: words and names of things, no photos
    func talk(_ job: TeamTalk) async throws -> TeamReply {
        let (status, data) = try await send("talk", photo: JSONEncoder().encode(job), type: "application/json", seconds: 12)
        if status == 401 { throw MacError.wrongCode }
        guard status == 200 else { throw status == 503 ? MacError.photoFailed : MacError.oddAnswer }
        guard let reply = try? JSONDecoder().decode(TeamReply.self, from: data) else { throw MacError.oddAnswer }
        return reply
    }

    private func send(_ path: String, photo: Data?, type: String = "image/jpeg", guess: String? = nil, seconds: TimeInterval) async throws -> (Int, Data) {
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: seconds)
        request.setValue(code, forHTTPHeaderField: "X-Code")
        request.setValue(guess, forHTTPHeaderField: "X-Guess")
        if let photo {
            request.httpMethod = "POST"
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.httpBody = photo
        }
        do {
            let (data, response) = try await Self.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw MacError.oddAnswer }
            return (http.statusCode, data)
        } catch let error as MacError { throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }       // the room was closed
            print("⚠️ Mac: \(error.localizedDescription)")
            throw MacError.notReached
        }
    }
}

struct MacLabeler: ObjectLabeler {
    let link: MacLink
    let name = "Qwen on your Mac"
    let groupSize = 4                   // what the Mac does together (TOGETHER in the server). Much faster than one by one

    func suggest(for objects: [ObjectToLabel]) async throws -> [String: LabelSuggestion] {
        try await withThrowingTaskGroup(of: (String, LabelSuggestion?).self) { group in
            for object in objects {
                let id = object.id, category = object.category, jpeg = object.photo()        // the crops one by one: they're big
                group.addTask { (id, try await answer(jpeg, category)) }
            }
            var answers: [String: LabelSuggestion] = [:]
            for try await (id, answer) in group { answers[id] = answer }
            return answers
        }
    }

    /// nil = the AI failed on this photo. That doesn't stop the rest; it's asked about again next time
    private func answer(_ jpeg: Data?, _ category: String) async throws -> LabelSuggestion? {
        guard let jpeg else { return LabelSuggestion(label: StandInLabeler.unknown, reason: "No clear photo of this object. Check it in person.") }
        do { return Self.suggestion(from: try await link.identify(jpeg, scannerSays: category)) }
        catch MacError.photoFailed { return nil }
        catch MacError.photoRefused { return LabelSuggestion(label: StandInLabeler.unknown, reason: "The AI couldn't read the photo. Check it in person.") }
    }

    static func suggestion(from reply: MacReply) -> LabelSuggestion {
        let kind = reply.kind.replacingOccurrences(of: "_", with: " ")
        // It has no name for it but it might be a hazard: say that, not "Unknown object"
        let unnamed = reply.name.isEmpty || reply.name == StandInLabeler.unknown
        let label = unnamed ? (reply.hazard ? "Possible \(kind)" : StandInLabeler.unknown) : reply.name
        return LabelSuggestion(label: String(label.prefix(Tag.longestLabel)), reason: reply.reason, flaggedAs: reply.hazard ? kind : nil, isUnsure: reply.unsure == true && !reply.hazard)
    }
}
