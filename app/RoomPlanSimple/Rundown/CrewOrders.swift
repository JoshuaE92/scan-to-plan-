/*
Scan-to-Plan addition: turns what you say to a teammate into an order they can carry out. Training, "Lead the team".

    "go to the sink and measure it"  ->  [go(sink), measure(sink)]
    "stop"                           ->  [stop]
    "do the thing"                   ->  not understood, so the teammate asks

Plain word matching, no AI, so it answers at once. The AI for messier sentences comes later and has to give back the same `CrewOrder`s.
*/

import Foundation
import simd

struct CrewPlace {
    let kind: String, number: Int?          // "Chair", 2. No number when the room has only one
    let spot: SIMD2<Float>
    var name: String { number.map { "\(kind) \($0)" } ?? kind }
    /// How he says it: "the sofa", "chair 2"
    var said: String { (number == nil ? "the " : "") + name.lowercased() }
}

enum CrewOrder: Equatable {
    case go(String), measure(String?)       // nil = right where they are
    case stop, leave, report
    case follow                             // the path you drew
    case take(String?)                      // get the source and bring it to the container. nil = you didn't say from where
    case call(String)                       // "it's in the oven": your answer
    case bring(String)                      // push the container somewhere
    case ideas                              // "what do you think?"
}

enum CrewUnderstood {
    case orders([CrewOrder])
    case noSuchPlace(String), noPlace       // "the kitchen" isn't here; "go" without saying where
    case which(String)                      // "go to the chair", and there are three
    case nothing
}

enum CrewWords {
    /// Other words for the same thing
    private static let same = ["fridge": "refrigerator", "couch": "sofa", "tv": "television", "exit": "door", "entrance": "door", "doorway": "door", "cupboard": "storage", "cabinet": "storage", "shelf": "storage"]
    /// Whole orders that always work, whatever else is said around them
    private static let out = ["get out", "come back", "come out", "leave", "evacuate", "pull out", "head out", "back out", "back away", "back up", "back off"]
    private static let stop = ["stop", "wait", "hold", "freeze", "stay", "pause"]
    private static let measure = ["measure", "reading", "readings", "check", "scan", "test", "how hot", "how high", "meter"]
    private static let report = ["status", "report", "your dose", "what do you see", "how are you", "doing", "where are you", "you okay", "you ok"]
    private static let go = ["go", "walk", "head", "move", "get to", "over to", "come to", "swing by", "approach"]
    private static let small: Set<String> = ["the", "a", "an", "to", "of", "at", "in", "by", "near", "next", "over", "there", "it", "that", "this", "here", "please", "now", "and", "then", "me", "on", "up", "for", "room"]

    /// `last` = the place you talked about before, for "measure it"
    /// "Enrico go to the sofa and Leona wait" -> [(Enrico, "go to the sofa"), (Leona, "wait")]. No name = nil
    static func split(_ said: String, crew: [String]) -> [(who: [String], words: String)] {
        var parts: [(who: [String], words: [String])] = [([], [])]
        for word in said.split(whereSeparator: { $0.isWhitespace }).map(String.init) {
            let bare = word.lowercased().filter(\.isLetter)
            if let name = crew.first(where: { $0.lowercased() == (heardAs[bare] ?? bare) }) {
                let soFar = parts[parts.count - 1], said = soFar.words.map { $0.lowercased().filter(\.isLetter) }
                // "I don't want Enrico to go": the "don't" stays with his part, so it never turns into "go"
                if soFar.who.isEmpty, said.contains(where: { ["dont", "not", "never"].contains($0) }) { parts[parts.count - 1].who = [name]; continue }
                if said.allSatisfy(leadIn.contains) { parts[parts.count - 1] = (soFar.who + [name], []) } else { parts.append(([name], [])) }
            } else { parts[parts.count - 1].words.append(word) }
        }
        // "go to the sofa, Enrico"
        if parts.count == 2, parts[0].who.isEmpty, parts[1].words.isEmpty { parts = [(parts[1].who, parts[0].words)] }
        return parts.filter { !$0.who.isEmpty || !$0.words.isEmpty }.map { part in
            let words = part.words.joined(separator: " ")
            return (part.who.isEmpty && has(plain(words), ["everyone", "everybody", "both", "you two", "all of you", "all three", "guys", "team"]) ? crew : part.who, words)
        }
    }

    /// "I want Enrico to…", "Can you have Leona…": polite words before the name, not an order of their own
    private static let leadIn: Set<String> = ["and", "then", "hey", "ok", "okay", "so", "alright", "i", "id", "want", "need", "like", "would", "can", "could", "you", "we", "have", "let", "lets", "get", "tell", "ask", "send", "please", "maybe", "think", "now", "first"]

    /// What the phone tends to hear for their names
    private static let heardAs = ["enrique": "enrico", "henrico": "enrico", "erico": "enrico", "leonna": "leona", "liona": "leona", "iona": "leona", "leonas": "leona", "enricos": "enrico", "ricardo": "richard", "rich": "richard", "richards": "richard", "richerd": "richard"]

    private static let commands: Set<String> = ["go", "walk", "head", "move", "measure", "check", "scan", "test", "take", "get", "grab", "pick", "follow", "stop", "wait", "hold", "stay", "come", "bring", "push", "leave", "look", "stick"]
    /// "Go to the oven" is an order. "Enrico goes to the oven first" is you explaining the plan
    static func isCommand(_ words: String) -> Bool {
        plain(words).split(separator: " ").map(String.init).first { !["please", "ok", "okay", "now", "then", "just", "you", "to", "should", "can", "could"].contains($0) }.map(commands.contains) ?? false
    }

    /// An order anywhere in what you said, also the way people really talk: "I want Enrico to walk to the table and…"
    static func hasOrder(_ said: String, crew: [String]) -> Bool { split(said, crew: crew).contains { isCommand($0.words) } }
    /// "I want you to check the sofa", "Let's go to the oven": the same without a name
    static func asksPolitely(_ said: String) -> Bool {
        let words = plain(said).split(separator: " ").map(String.init)
        return isCommand(words.drop { leadIn.contains($0) && !commands.contains($0) || ["s", "d", "us", "to"].contains($0) }.joined(separator: " "))
    }
    static func isQuestion(_ said: String) -> Bool {
        said.contains("?") || plain(said).split(separator: " ").first { !["hey", "so", "ok", "okay", "wait", "and", "but", "well"].contains($0) }.map { ["what", "why", "how", "where", "who", "when", "which", "is", "are", "do", "does", "did"].contains($0) } ?? false
    }

    static func isYes(_ said: String) -> Bool { let t = plain(said); return has(t, ["yes", "yeah", "yep", "sure", "go ahead", "do it", "go anyway", "affirmative", "copy", "correct"]) && !has(t, ["no", "don t", "not"]) }
    static func isNo(_ said: String) -> Bool { has(plain(said), ["no", "nope", "negative", "don t", "do not"]) }

    private static let answer = ["it s in", "it is in", "source is", "source s in", "it must be", "i think it s", "it s by", "it s at", "it s the", "it s inside"]

    private static func wantsSource(_ part: String) -> Bool {
        if has(part, ["pick it up", "grab it", "extract it", "take it out", "get it out", "bring it out", "bring it back", "retrieve it", "remove it"]) { return true }
        return has(part, ["source"]) && has(part, ["get", "grab", "pick", "take", "extract", "remove", "collect", "retrieve", "bring", "fetch", "carry", "move"])
    }

    static func understand(_ said: String, places: [CrewPlace], last: String?) -> CrewUnderstood {
        let text = plain(said)
        if sticksToPath(text) { return .orders([.follow]) }
        // "don't go to the bed" must never become "go to the bed"
        if has(text, ["don t", "do not", "dont", "never", "not to"]) { return has(text, stop) ? .orders([.stop]) : .nothing }
        var orders: [CrewOrder] = [], place = last
        for part in text.replacingOccurrences(of: " and then ", with: " then ").replacingOccurrences(of: " and ", with: " then ").components(separatedBy: " then ") {
            if has(part, ["what do you think", "any ideas", "any idea", "thoughts", "where do you think", "what should we do", "your opinion"]) { orders.append(.ideas); continue }
            // "bring the container to the oven": the container is the thing, the oven is the place
            let aboutContainer = has(part, ["container", "cart"]) && has(part, ["bring", "push", "wheel", "move", "take", "roll", "get", "put"]) && !has(part, ["source", "it"])
            let match = find(in: part, aboutContainer || wantsSource(part) ? places.filter { $0.kind != "Container" } : places)
            var found: String?
            if case .one(let name) = match { found = name; place = name }
            if aboutContainer {
                if case .several(let kind) = match { return .which(kind) }
                guard let found else { return .noPlace }
                orders.append(.bring(found)); continue
            }
            if wantsSource(part) {
                if case .several(let kind) = match { return .which(kind) }
                orders.append(.take(found)); continue
            }
            if has(part, ["path", "line i drew", "route"]), has(part, go + ["follow", "take", "use", "stick to"]) { orders.append(.follow); continue }
            if let found, has(part, answer), !has(part, go + measure) { orders.append(.call(found)); continue }
            if has(part, out), found == nil || found == "Door" { orders.append(.leave); continue }
            if case .several(let kind) = match, !has(part, report) { return .which(kind) }
            if has(part, stop) {
                if let found { orders.append(.go(found)) }          // "wait at the door" = go there
                orders.append(.stop); continue
            }
            if has(part, report) { orders.append(.report); continue }
            let wantsReading = has(part, measure), wantsWalk = has(part, go)
            guard wantsReading || wantsWalk || found != nil else { continue }
            if found == nil, let unknown = unknownPlace(in: part) { return .noSuchPlace(unknown) }
            if wantsReading {
                if found == nil, has(part, ["here", "where you are"]) { orders.append(.measure(nil)) } else { orders.append(.measure(found ?? place)) }
            } else {
                let points = has(part, ["there", "it", "that"])
                guard let to = found ?? (points ? place : nil) else { return .noPlace }
                orders.append(.go(to))
            }
        }
        return orders.isEmpty ? .nothing : .orders(orders)
    }

    /// "No, keep going": the "no" isn't about the order. Only when that's all you say
    static func isKeepGoing(_ said: String) -> Bool {
        let text = plain(said)
        return text.split(separator: " ").count <= 6 && has(text, ["keep going", "carry on", "continue", "go on", "keep moving"]) && !has(text, ["don t", "dont", "not", "stop"])
    }

    /// "storage 3, no, storage 7" or "don't go there": matching single words gets these wrong, so the AI looks at them.
    /// A short "no, stop" is never held up
    static func isTricky(_ said: String) -> Bool {
        // "Tell me if it's high" isn't a condition, it's just asking for the reading
        let text = [" know if ", " me if ", " see if ", " check if "].reduce(plain(said)) { $0.replacingOccurrences(of: $1, with: $1.replacingOccurrences(of: " if ", with: " ")) }
        let words = text.split(separator: " ").count
        if sticksToPath(text) || words <= 4 && has(text, stop + out) { return false }
        return has(text, ["no", "actually", "instead", "i mean", "sorry", "scratch that", "never mind", "rather", "not", "don t", "dont", "avoid", "except", "unless", "until", "before", "if"])
    }

    /// "Just stick to the line I drew, don't cut through"
    private static func sticksToPath(_ text: String) -> Bool { has(text, ["path", "line i drew", "the line"]) && has(text, ["stick to", "stay on", "keep to"]) }

    /// The AI's answer as orders. nil = something in it isn't a real order or place
    static func orders(_ answer: [(what: String, place: String?)], places: [CrewPlace]) -> [CrewOrder]? {
        var orders: [CrewOrder] = []
        for (what, place) in answer {
            let known = place.flatMap { p in places.first { $0.name.lowercased() == p.lowercased() }?.name }
            if place != nil, known == nil { return nil }
            switch what {
            case "go": guard let known else { return nil }; orders.append(.go(known))
            case "measure": orders.append(.measure(known))
            case "wait": orders.append(.stop)
            case "leave": orders.append(.leave)
            case "report": orders.append(.report)
            case "follow": orders.append(.follow)
            case "take": orders.append(.take(known))
            case "bring": guard let known else { return nil }; orders.append(.bring(known))
            case "call": guard let known else { return nil }; orders.append(.call(known))
            default: return nil
            }
        }
        return orders.isEmpty ? nil : orders
    }

    /// The phone hears "storage two" as "storage to" and "storage four" as "storage for"
    static func fixNumbers(_ said: String, places: [CrewPlace]) -> String {
        var text = said
        for kind in Set(places.filter { $0.number != nil }.map(\.kind)) {
            for (wrong, right) in [("to|too", "2"), ("for", "4"), ("ate", "8"), ("won", "1")] {
                text = text.replacingOccurrences(of: "\\b(\(NSRegularExpression.escapedPattern(for: kind)))\\s+(\(wrong))(?=\\s*([.,!?]|$|and\\b|then\\b))", with: "$1 \(right)", options: [.regularExpression, .caseInsensitive])
            }
        }
        return text
    }

    static func wantsReading(_ said: String) -> Bool { has(plain(said), measure) }

    /// lower case, only letters and numbers, a space at both ends, so whole words can be found
    private static func plain(_ s: String) -> String {
        " " + digits(s.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined()) + " "
    }

    private static func has(_ text: String, _ words: [String]) -> Bool {
        let t = " " + text.trimmingCharacters(in: .whitespaces) + " "
        return words.contains { t.contains(" \($0) ") }
    }

    private enum Match { case one(String), several(String), none }

    /// The longest name wins, so "bathroom sink" beats "sink". Plurals and other words for it count too
    private static func find(in part: String, _ places: [CrewPlace]) -> Match {
        let exact = " " + part.trimmingCharacters(in: .whitespaces) + " "
        let other = " " + part.split(separator: " ").map { same[String($0)] ?? String($0) }.joined(separator: " ") + " "
        func key(_ s: String) -> String { plain(s).trimmingCharacters(in: .whitespaces) }
        func swapped(_ s: String) -> String { key(s).split(separator: " ").map { same[String($0)] ?? String($0) }.joined(separator: " ") }
        func said(_ name: String, _ text: String) -> Bool { text.contains(" \(name) ") || text.contains(" \(name)s ") }
        let byLength = places.sorted { $0.name.count > $1.name.count }
        func answer(_ kind: String) -> Match { let all = places.filter { $0.kind == kind }; return all.count == 1 ? .one(all[0].name) : .several(kind) }

        // The real name first ("chair 2", then "chair"), then other words for it ("couch")
        if let p = byLength.first(where: { said(key($0.name), exact) }) { return .one(p.name) }
        if let p = byLength.first(where: { said(key($0.kind), exact) }) { return answer(p.kind) }
        if let p = byLength.first(where: { said(swapped($0.name), other) }) { return .one(p.name) }
        if let p = byLength.first(where: { said(swapped($0.kind), other) }) { return answer(p.kind) }
        // "the cabinet" for "Kitchen cabinet": its last word, if only one kind of thing has it
        let short = Set(places.filter { p in swapped(p.kind).split(separator: " ").last.map { said(String($0), other) } ?? false }.map(\.kind))
        return short.count == 1 ? answer(short.first!) : .none
    }

    private static let numbers = ["two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]

    /// The number in a short answer to "Which one?": "4", "number four"
    static func number(in said: String) -> Int? {
        let words = plain(said).split(separator: " ").map(String.init)
        return words.count > 4 ? nil : words.compactMap { Int($0) }.first ?? (words == ["one"] ? 1 : nil)
    }

    /// "chair number two" -> "chair 2". "that one" stays as it is
    private static func digits(_ text: String) -> String {
        var out: [String] = []
        for word in text.split(separator: " ").map(String.init) where word != "number" {
            if let n = numbers[word] { out.append(String(n)) }
            else if word == "one", let before = out.last, !["that", "this", "the", "which", "other", "closest", "nearest", "a"].contains(before) { out.append("1") }
            else { out.append(word) }
        }
        return out.joined(separator: " ")
    }

    /// "go to the kitchen": what comes after "the", when we don't know it
    private static func unknownPlace(in part: String) -> String? {
        let words = part.split(separator: " ").map(String.init)
        guard let k = words.lastIndex(of: "the") ?? words.lastIndex(of: "to"), k + 1 < words.count else { return nil }
        let name = words[(k + 1)...].prefix(3).filter { !small.contains($0) }.joined(separator: " ")
        return name.isEmpty || has(name, measure + report) ? nil : name
    }
}
