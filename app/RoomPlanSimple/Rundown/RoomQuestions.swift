/*
Scan-to-Plan addition: questions you can ask about the room (PRD S2).

    a question  ->  RoomAnswers.answer  ->  the same steps the Rundown is made of  ->  card, voice, glow and robot

The list of questions is fixed, and plain code answers each one from the saved scan, so the same scan always gives the same answer.
You tap a question, type it or say it. Qwen on the Mac matches typed and spoken words to one of these (or to `find` and `whatIs`).
That matching is the only part an AI does: it picks a question from the list, it never writes the answer or works out a number.
Radiation is SIMULATED. An answer never says "safe" and never says which object is the source.
Pure Foundation + simd, so the Mac self-test runs it.
*/

import Foundation
import simd

enum RoomQuestion: String, CaseIterable, Codable {
    // The first ones are shown right away. The ones about the room itself need no radiation at all
    case whatsHere, wayOut, highest, checkFirst, watchOut, nearestHazard, unidentified, bestRoute, howLong, waysIn, howBig, cannotTell

    var words: String {
        switch self {
        case .whatsHere: return "What did the scan find?"
        case .wayOut: return "Where's the nearest way out?"
        case .howBig: return "How big is this room?"
        case .highest: return "Where is the radiation highest?"
        case .watchOut: return "What should we watch out for?"
        case .nearestHazard: return "Where's the nearest hazard?"
        case .unidentified: return "What hasn't been identified?"
        case .checkFirst: return "What should we check first?"
        case .bestRoute: return "What's the best way in?"
        case .waysIn: return "Which doors are there?"
        case .howLong: return "How long can we stay?"
        case .cannotTell: return "What can't the scan tell us?"
        }
    }
}

/// Which of the app's answers fits a question someone typed or said. The Mac never writes the answer itself
struct MacChoice: Decodable, Equatable {
    let tool: String                    // a RoomQuestion, or "findThing", "whatIsThis", "nothing"
    let thing: String?                  // what to find, in the person's own word
}

enum RoomAnswers {
    static let mostObjects = 3                      // told one by one; the rest are only counted

    /// Always at least one step. When the scan can't answer, it says so.
    static func answer(_ q: RoomQuestion, _ f: FactInputs) -> [RundownStep] {
        switch q {
        case .whatsHere: return whatsHere(f)
        case .wayOut: return [wayOut(f)]
        case .howBig: return [howBig(f)]
        case .highest: return highest(f)
        case .watchOut: return watchOut(f)
        case .nearestHazard: return nearestHazard(f)
        case .unidentified: return unidentified(f)
        case .checkFirst: return [checkFirst(f)]
        case .bestRoute: return bestRoute(f)
        case .waysIn: return waysIn(f)
        case .howLong: return [howLong(f)]
        case .cannotTell: return cannotTell(f)
        }
    }

    private static let noReadings = RundownStep(text: "The scan doesn't tell us. It has no radiation readings, so treat the radiation as unknown.", target: .none, act: .dontKnow)

    private static func highest(_ f: FactInputs) -> [RundownStep] {
        guard let peak = RoomFacts.highestEstimate(f) else { return [noReadings] }
        var steps = [RundownStep(text: "Here. The highest estimate is \(RoomFacts.number(peak.rate)) µSv/h, \(DoseWords.level(Double(peak.rate))), SIMULATED."
                                    + (peak.rate > RoomFacts.radiationAreaRate ? " That's above DOE's radiation area level." : "")
                                    + " It's worked out from readings around it, so the real highest spot can be a bit off, and the real rate there can be higher.", target: .spot(peak.spot), act: .keepAway)]
        if let near = RoomFacts.nearHighest(f).first {
            let who = RoomFacts.identity(of: near.object, tags: f.tags)
            steps.append(RundownStep(text: "The closest object is this one, \(RoomFacts.meters(near.distance)) away: \(who.shown). That doesn't make it the source.",
                                     target: .objects([near.object.id]), act: who.confirmed ? .show : .unidentified))
        }
        return steps
    }

    private static func watchOut(_ f: FactInputs) -> [RundownStep] {
        let hazards = Hazards.find(f), open = notConfirmed(f).count
        guard !hazards.isEmpty else {
            return [RundownStep(text: "Nothing here has been named as a hazard. That doesn't mean there isn't one"
                                    + (open > 0 ? ": \(open) \(open == 1 ? "object has" : "objects have") no confirmed name." : "."), target: .none, act: .dontKnow)]
        }
        return hazards.prefix(mostObjects).enumerated().map { i, h in
            let more = i == mostObjects - 1 && hazards.count > mostObjects ? " There are \(hazards.count - mostObjects) more, under All details." : ""
            return RundownStep(text: (h.confirmed ? "\(h.title). " : "This may be \(h.title), but nobody has confirmed it. ") + h.advice + more,
                               target: place(h), asksAbout: h.confirmed ? nil : h.objectId, act: .hazard)
        }
    }

    /// Measured from where people come in. A straight line, so walking there can be further
    private static func nearestHazard(_ f: FactInputs) -> [RundownStep] {
        var from = "the middle of the room", start = middle(f)
        if let r = f.route, r.entry.count == 2 { (from, start) = ("the start of your route", SIMD2(r.entry[0], r.entry[1])) }
        else if let s = f.start { (from, start) = ("where the scan started", s) }
        guard let start else { return watchOut(f) }
        func away(_ h: Hazard) -> Float { simd_distance(SIMD2(h.position.x, h.position.z), start) }
        guard let h = Hazards.find(f).min(by: { away($0) < away($1) }) else { return watchOut(f) }
        return [RundownStep(text: (h.confirmed ? "This one: \(h.title)." : "This one. It may be \(h.title), but nobody has confirmed it.")
                                + " It's \(RoomFacts.meters(away(h))) from \(from), in a straight line. \(h.advice) There can be others the scan missed.",
                            target: place(h), asksAbout: h.confirmed ? nil : h.objectId, act: .hazard)]
    }

    // MARK: - Asked in your own words

    static let noAnswer = [RundownStep(text: "I don't know. This scan can't answer that. Check it in person, or ask someone who knows the site.", target: .none, act: .dontKnow)]

    /// Words for the same thing. The first is what the scanner or the AI calls it
    private static let same = [["refrigerator", "fridge"], ["sofa", "couch"], ["television", "tv", "telly"], ["drum", "barrel"], ["cylinder", "tank"], ["shelf", "bookshelf", "shelves"], ["stove", "cooker"]]

    private static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map { w in
            var w = String(w)
            if let group = same.first(where: { $0.contains(w) }) { return group[0] }
            if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss") { w.removeLast() }
            return same.first { $0.contains(w) }?[0] ?? w
        })
    }

    static func isCalled(_ name: String, _ thing: String) -> Bool {
        let wanted = words(thing)
        func joined(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        return !wanted.isEmpty && (wanted.isSubset(of: words(name)) || joined(name) == joined(thing))      // "glove box" is a glovebox
    }

    /// "Where's the drum?" Found, maybe found, or not found, and never "there is none"
    static func find(_ thing: String, _ f: FactInputs) -> [RundownStep] {
        let thing = String(thing.prefix(40))
        let hits = f.objects.compactMap { o -> (id: String, name: String, confirmed: Bool)? in
            let who = RoomFacts.identity(of: o, tags: f.tags), name = who.name ?? o.category
            return isCalled(name, thing) ? (o.id, name, who.confirmed) : nil
        }
        if hits.count == 1, let hit = hits.first {
            let advice = Hazards.advice(for: hit.name, on: f.tags).map { " " + $0 } ?? ""
            return [RundownStep(text: (hit.confirmed ? "Here: \(hit.name). A person confirmed it." : "This may be it: \(hit.name). Nobody has confirmed it.") + advice,
                                target: .objects([hit.id]), asksAbout: hit.confirmed ? nil : hit.id, act: advice.isEmpty ? .show : .hazard)]
        }
        if hits.count > 1 {
            let open = hits.filter { !$0.confirmed }.count
            return [RundownStep(text: "The scan has \(hits.count) that match \"\(thing)\"." + (open == 0 ? " A person confirmed all of them." : " Nobody has confirmed \(open == hits.count ? "them" : "\(open) of them").") + " There can be more it missed.",
                                target: .objects(hits.map(\.id)), act: .show)]
        }
        if let tag = f.tags.first(where: { $0.anchorObjectId == nil && !$0.isRejected && isCalled($0.label, thing) }) {      // a pin on the floor or a wall
            return [RundownStep(text: "Here: someone put a pin called \(tag.label).", target: .spot(SIMD2(tag.position.x, tag.position.z)), act: .show)]
        }
        let unknown = f.objects.filter { RoomFacts.identity(of: $0, tags: f.tags).name == nil }
        return [RundownStep(text: "I didn't find \"\(thing)\" in this scan. That doesn't mean it isn't there: the scan misses small things"
                                + (unknown.isEmpty ? "." : ", and \(unknown.count) \(unknown.count == 1 ? "object has" : "objects have") no name yet. Those are lit up, so check them first."),
                            target: unknown.isEmpty ? .none : .objects(unknown.map(\.id)), act: .dontKnow)]
    }

    /// "What's this?" `id` = the object in the middle of the screen
    static func whatIs(_ id: String?, _ f: FactInputs) -> [RundownStep] {
        guard let o = f.objects.first(where: { $0.id == id }) else {
            return [RundownStep(text: "I can't tell which one you mean. Put it in the middle of the screen, then ask again.", target: .none, act: .dontKnow)]
        }
        let who = RoomFacts.identity(of: o, tags: f.tags)
        var text = "I don't know what this is. The scanner guessed \(o.category) from its shape. Check it in person."
        if let name = who.name { text = who.confirmed ? "This is \(name). A person confirmed it." : "This looks like \(name), but nobody has confirmed it." }
        let advice = who.name.flatMap { Hazards.advice(for: $0, on: f.tags.filter { $0.anchorObjectId == o.id }) }
        return [RundownStep(text: text + (advice.map { " " + $0 } ?? ""), target: .objects([o.id]), asksAbout: who.confirmed ? nil : o.id,
                            act: advice != nil ? .hazard : who.confirmed ? .show : .unidentified)]
    }

    /// What Qwen picked -> the app's own answer
    static func answer(_ choice: MacChoice, pointingAt id: String?, _ f: FactInputs) -> [RundownStep] {
        if choice.tool == "findThing", let thing = choice.thing { return find(thing, f) }
        if choice.tool == "whatIsThis" { return whatIs(id, f) }
        return RoomQuestion(rawValue: choice.tool).map { answer($0, f) } ?? noAnswer
    }

    /// Counted first, then the ones closest to the highest estimate one by one, with what the scan does know about each
    private static func unidentified(_ f: FactInputs) -> [RundownStep] {
        guard !f.objects.isEmpty else { return [RundownStep(text: "The scan found no objects.", target: .none, act: .dontKnow)] }
        let peak = RoomFacts.highestEstimate(f)?.spot
        let open = notConfirmed(f).map { (object: $0, distance: peak.map($0.distance(to:))) }.sorted { ($0.distance ?? 0) < ($1.distance ?? 0) }
        guard !open.isEmpty else {
            return [RundownStep(text: "Nothing: a person has confirmed a name for all \(f.objects.count) scanned objects. The scan can still have missed something.", target: .none)]
        }
        let told = open.prefix(mostObjects)
        var steps = [RundownStep(text: "\(open.count) of \(f.objects.count) scanned objects \(open.count == 1 ? "has" : "have") no name that a person confirmed."
                                    + (open.count > told.count ? " Here are \(told.count)" + (peak == nil ? "." : ", starting with the closest to the highest estimate.") : ""),
                                 target: .objects(open.map(\.object.id)), act: .dontKnow)]
        for u in told {
            let o = u.object, name = RoomFacts.identity(of: o, tags: f.tags).name
            steps.append(RundownStep(text: (name.map { "The suggested name for this is \($0), but nobody has confirmed it." } ?? "Nobody has identified this. The scanner guessed \(o.category) from its shape.")
                                        + " It's \(RoomFacts.meters(max(o.size.x, o.size.z))) wide and \(RoomFacts.meters(o.size.y)) tall"
                                        + (u.distance.map { ", \(RoomFacts.meters($0)) from the highest estimate." } ?? "."),
                                     target: .objects([o.id]), asksAbout: o.id, act: .unidentified))
        }
        return steps
    }

    /// One thing, and why that one. First a possible hazard nobody confirmed, then what's unidentified near the highest estimate or the route, then the rest
    private static func checkFirst(_ f: FactInputs) -> RundownStep {
        if let h = Hazards.find(f).first(where: { !$0.confirmed }) {
            return RundownStep(text: "Check this first. It may be \(h.title), and nobody has confirmed it. \(h.advice)", target: place(h), asksAbout: h.objectId, act: .hazard)
        }
        let hazards = Set(Hazards.find(f).compactMap(\.objectId))
        if let u = RoomFacts.urgentObjects(f).first(where: { !hazards.contains($0.object.id) }) {
            return RundownStep(text: "Check what this is first. Nobody has confirmed it, and it's \(RoomFacts.meters(u.distance)) from "
                                + (u.nearEstimate ? "the highest radiation estimate, SIMULATED. That doesn't make it the source." : "your route."),
                               target: .objects([u.object.id]), asksAbout: u.object.id, act: .unidentified)
        }
        if f.heat == nil { return RundownStep(text: "Take radiation readings first. This scan has none.", target: .none, act: .dontKnow) }
        let open = notConfirmed(f)
        if !open.isEmpty {
            return RundownStep(text: "Nothing unidentified is close to the highest estimate" + (f.route == nil ? "." : " or your route.") + " \(open.count) other \(open.count == 1 ? "object still needs" : "objects still need") a confirmed name.",
                               target: .objects(open.map(\.id)), act: .dontKnow)
        }
        return RundownStep(text: "Every scanned object has a confirmed name. What's left is what the scan can't see, like contamination and gas.", target: .none, act: .dontKnow)
    }

    /// Your route against the one the app would pick between the same two points, around the same areas to avoid
    private static func bestRoute(_ f: FactInputs) -> [RundownStep] {
        guard let heat = f.heat else { return [noReadings] }
        let grid = RouteGrid(heat: heat, room: f.layout.avoiding(f.tags))
        guard let r = f.route, r.entry.count == 2, r.objective.count == 2 else {
            // Nothing planned yet: the app's own pick
            guard let p = suggestion(f, grid) else { return [noWay] }
            return [RundownStep(text: "The app would go this way: \(RoomFacts.number(Float(p.plan.totalDose))) µSv in and out, SIMULATED. It's the least dose it found from the \(p.fromDoor ? "nearest way in" : "place where the scan started") to the highest estimate. To make your own, tap Plan, then Route.",
                                target: .none, act: .walk, way: Array(p.plan.points[...p.plan.objectiveIndex]))]
        }
        let other = grid.planMission(entry: SIMD2(r.entry[0], r.entry[1]), objective: SIMD2(r.objective[0], r.objective[1]))
        func dose(_ v: Double) -> String { "\(RoomFacts.number(Float(v))) µSv" }
        var text = "This is your route: \(dose(r.totalDose)) in and out, SIMULATED. "
        if RoomFacts.routeIsStale(f) { text += "The areas to avoid changed since it was planned, so plan it again first." }
        else if let other, other.totalDose < r.totalDose * 0.95 { text += "The app finds one with less: \(dose(other.totalDose)). To see it, tap Plan, Route, and pick the same start and end." }
        else if other != nil { text += "The app tried the other ways between the same start and end, and found none with clearly less." }
        else { text += "The app can't find another way between the same two points." }
        return [RundownStep(text: text, target: .route, part: .plan, act: .walk)]
    }

    private static func waysIn(_ f: FactInputs) -> [RundownStep] {
        let ways = f.layout.passages.sorted { simd_distance($0.a, $0.b) < simd_distance($1.a, $1.b) }
        guard let narrow = ways.first, let wide = ways.last else {
            return [RundownStep(text: "The scan found no doors or openings. Confirm the way in and out in person.", target: .none, act: .dontKnow)]
        }
        func show(_ s: Segment2D, _ text: String) -> RundownStep { RundownStep(text: text, target: .spot((s.a + s.b) / 2), act: .show) }
        func width(_ s: Segment2D) -> String { String(format: "%.2f m", simd_distance(s.a, s.b)) }
        let outside = " The scan can't tell which ones lead outside."
        if ways.count == 1 { return [show(narrow, "One, and it's \(width(narrow)) wide. The scan can't tell if it leads outside.")] }
        return [show(narrow, "\(ways.count) doors and openings. This is the narrowest, \(width(narrow)). Anything you bring through here has to fit."),
                show(wide, "This is the widest, \(width(wide)).\(outside)")]
    }

    private static func howLong(_ f: FactInputs) -> RundownStep {
        var limit = RouterSettings().doseLimitMicroSv, minutes: Double?, at = SIMD2<Float>(0, 0), place = "At the end of the route"
        if let r = f.route, r.objective.count == 2 { (limit, minutes, at) = (r.doseLimit, r.stayLimitMin, SIMD2(r.objective[0], r.objective[1])) }
        else {                                                              // nothing planned yet: as close to the highest estimate as you can stand
            guard let heat = f.heat else { return noReadings }
            guard let p = suggestion(f, RouteGrid(heat: heat, room: f.layout.avoiding(f.tags))) else { return noWay }
            (minutes, at, place) = (p.plan.stayLimitMinutes.isFinite ? p.plan.stayLimitMinutes : nil, p.plan.objective, "As close to the highest estimate as you can stand")
        }
        let budget = "example limit of \(DoseWords.limit(limit))", spot = RundownStep.Target.spot(at)
        let others = " That's only about dose. Air supply, heat or your permit can end it sooner."
        guard let stay = minutes else { return RundownStep(text: "The estimate there is zero, SIMULATED, so dose sets no limit there." + others, target: spot, act: .keepAway) }
        if stay <= 0 { return RundownStep(text: "No time at all. Walking in and out already reaches the \(budget), SIMULATED.", target: spot, act: .keepAway) }
        return RundownStep(text: "\(place), about \(RoomFacts.duration(stay)) before one person reaches the \(budget), walking included. SIMULATED." + others, target: spot, act: .keepAway)
    }

    private static let noWay = RundownStep(text: "The app can't find a way to the highest estimate from the way in. Something is in the way.", target: .none, act: .dontKnow)

    private static func suggestion(_ f: FactInputs, _ grid: RouteGrid) -> (plan: RoutePlan, fromDoor: Bool)? {
        guard let start = f.start ?? middle(f) else { return nil }
        let door = grid.doorIn(f.layout, near: start)
        return grid.planMission(entry: door ?? start).map { ($0, door != nil) }
    }

    // MARK: - About the room itself: no radiation needed

    private static func whatsHere(_ f: FactInputs) -> [RundownStep] {
        guard !f.objects.isEmpty else { return [RundownStep(text: "No furniture or equipment. The scan only finds larger things, so small ones can still be here.", target: .none, act: .dontKnow)] }
        let kinds = Dictionary(grouping: f.objects) { o in let who = RoomFacts.identity(of: o, tags: f.tags); return who.confirmed ? who.shown : o.category }
            .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
        func words(_ kind: (key: String, value: [ScannedObject])) -> String { kind.value.count == 1 ? kind.key : "\(kind.key) (\(kind.value.count))" }
        let told = kinds.prefix(6).map(words).joined(separator: ", "), left = kinds.dropFirst(6).reduce(0) { $0 + $1.value.count }
        let unsure = f.objects.filter(\.lowConfidence).count
        return [RundownStep(text: "\(f.objects.count) \(f.objects.count == 1 ? "object" : "objects"): \(told)" + (left > 0 ? ", and \(left) more." : ".")
                                + (unsure > 0 ? " The scanner was unsure about \(unsure)." : "") + " It goes by shape, so check what each one really is.", target: .objects(f.objects.map(\.id)))]
    }

    private static func howBig(_ f: FactInputs) -> RundownStep {
        let area = f.floorOutlines.reduce(Float(0)) { $0 + RoomFacts.polygonArea($1) }
        guard area > 0 else { return RundownStep(text: "The scan doesn't tell us. It has no floor.", target: .none, act: .dontKnow) }
        return RundownStep(text: "About \(area < 10 ? String(format: "%.1f", area) : "\(Int(area.rounded()))") square meters of floor"
                            + (f.layout.wallHeight.map { ", and the walls are up to \(RoomFacts.meters($0)) tall." } ?? "."), target: .none)
    }

    /// The doors with scanned floor on one side only: they go out of what was scanned
    static func doorsOut(_ f: FactInputs) -> [(door: Segment2D, inside: SIMD2<Float>)] {
        f.layout.passages.compactMap { d in
            let mid = (d.a + d.b) / 2, along = d.b - d.a
            guard simd_length(along) > 0.01 else { return nil }
            let side = simd_normalize(SIMD2(-along.y, along.x)), a = mid + side * 0.5, b = mid - side * 0.5
            func on(_ p: SIMD2<Float>) -> Bool { f.floorOutlines.contains { HeatMapBuilder.pointInPolygon(p, $0) } }
            return on(a) == on(b) ? nil : (d, on(a) ? a : b)
        }
    }

    /// The shortest walk around walls and furniture, measured from where the work is
    static func nearestWayOut(_ f: FactInputs) -> (door: Segment2D, way: [SIMD2<Float>], meters: Float, from: String)? {
        var from = "the middle of the room", start = middle(f)
        if let r = f.route, r.objective.count == 2 { (from, start) = ("the end of the route", SIMD2(r.objective[0], r.objective[1])) }
        else if let peak = RoomFacts.highestEstimate(f) { (from, start) = ("the highest estimate", peak.spot) }
        guard let start, let grid = plainFloor(f), let a = grid.nearestFreeCell(to: start) else { return nil }
        let walls = f.layout.wallSegmentsWithDoorways()
        /// The last step to the door is a straight line: nothing may stand in it either
        func clear(_ p: SIMD2<Float>, _ q: SIMD2<Float>) -> Bool {
            !walls.contains { RoomLayout.intersection(p, q, $0.a, $0.b) != nil } && !f.layout.objects.contains { o in (0...20).contains { o.contains(p + (q - p) * (Float($0) / 20), margin: -0.02) } }
        }
        let far = grid.walkingMeters(from: a)
        var best: (door: Segment2D, way: [SIMD2<Float>], meters: Float, from: String)?
        for (door, _) in doorsOut(f) {
            let mid = (door.a + door.b) / 2
            let here = grid.heat.cellCenter(col: a.col, row: a.row), beside = simd_distance(here, mid)
            if beside < 0.9, beside < best?.meters ?? .infinity, clear(here, mid) { best = (door, [here, mid], beside, from); continue }
            // The free spot near the door that makes the whole walk shortest, with nothing in the last step out
            var ends: [(cell: Int, meters: Double)] = []
            for i in far.indices where far[i].isFinite {
                let step = simd_distance(grid.heat.cellCenter(col: i % grid.width, row: i / grid.width), mid)
                if step < 0.9 { ends.append((i, far[i] + Double(step))) }
            }
            ends.sort { $0.meters < $1.meters }
            guard let end = ends.first(where: { clear(grid.heat.cellCenter(col: $0.cell % grid.width, row: $0.cell / grid.width), mid) }), end.meters < Double(best?.meters ?? .infinity),
                  let cells = grid.findPath(from: a, to: (end.cell % grid.width, end.cell / grid.width)) else { continue }
            let way = cells.map { grid.heat.cellCenter(col: $0.col, row: $0.row) } + [mid]
            best = (door, way, zip(way, way.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }, from)
        }
        return best
    }

    private static func wayOut(_ f: FactInputs) -> RundownStep {
        guard let out = nearestWayOut(f) else {
            let some = !doorsOut(f).isEmpty
            return RundownStep(text: some ? "The scan found a door that goes out, but no clear way to walk to it. Check it in person." : "The scan found no door that goes out of the scanned area. Confirm the way out in person.",
                               target: .none, act: .dontKnow)
        }
        return RundownStep(text: "This one. It's a \(RoomFacts.meters(out.meters)) walk from \(out.from), and \(String(format: "%.2f m", simd_distance(out.door.a, out.door.b))) wide. It goes out of the scanned area. The scan can't tell if it's locked, or only a closet.",
                           target: .spot((out.door.a + out.door.b) / 2), act: .leave, way: out.way)
    }

    /// The floor as a grid where every step costs the same
    private static func plainFloor(_ f: FactInputs) -> RouteGrid? {
        plainFloor(f.floorOutlines).map { RouteGrid(heat: $0, room: f.layout.avoiding(f.tags)) }
    }

    /// Which floor was scanned, with nothing measured on it
    static func plainFloor(_ outlines: [[SIMD2<Float>]]) -> HeatMapGrid? {
        let all = outlines.flatMap { $0 }
        guard var lo = all.first else { return nil }
        var hi = lo
        for p in all { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        let w = max(Int(((hi.x - lo.x) / 0.1).rounded(.up)), 1), h = max(Int(((hi.y - lo.y) / 0.1).rounded(.up)), 1), none = [Float](repeating: 0, count: w * h)
        let inside = (0..<(w * h)).map { i in let c = lo + SIMD2(Float(i % w) + 0.5, Float(i / w) + 0.5) * 0.1; return outlines.contains { HeatMapBuilder.pointInPolygon(c, $0) } }
        return HeatMapGrid(originX: lo.x, originZ: lo.y, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: none, uncertainty: none, inside: inside)
    }

    private static func middle(_ f: FactInputs) -> SIMD2<Float>? {
        f.floorOutlines.max { RoomFacts.polygonArea($0) < RoomFacts.polygonArea($1) }.map { $0.reduce(.zero, +) / Float($0.count) }
    }

    private static func cannotTell(_ f: FactInputs) -> [RundownStep] {
        var steps = [RundownStep(text: "It can't see contamination, gas, or what's inside containers or behind things. It doesn't know what changed since the scan. This is not a clearance to enter.", target: .none, act: .dontKnow)]
        var gaps: [String] = []
        if let far = RoomFacts.farFromReadings(f), far > 0 { gaps.append("\(RoomFacts.percent(far)) of the floor is over \(RoomFacts.meters(RoomFacts.nearReading)) from a reading, so the colors there are mostly a guess.") }
        if f.heat == nil { gaps.append("There are no radiation readings.") }
        let open = notConfirmed(f).count
        if open > 0 { gaps.append("\(open) of \(f.objects.count) objects \(open == 1 ? "has" : "have") no confirmed name.") }
        if f.keyframes == nil { gaps.append("There are no photos to check against.") }
        if !gaps.isEmpty { steps.append(RundownStep(text: "In this scan: " + gaps.joined(separator: " "), target: .none, act: .dontKnow)) }
        return steps
    }

    private static func notConfirmed(_ f: FactInputs) -> [ScannedObject] { f.objects.filter { !RoomFacts.identity(of: $0, tags: f.tags).confirmed } }
    private static func place(_ h: Hazard) -> RundownStep.Target { h.objectId.map { .objects([$0]) } ?? .spot(SIMD2(h.position.x, h.position.z)) }
}
