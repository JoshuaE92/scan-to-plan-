/*
Scan-to-Plan addition.

The fact sheet: what a team needs to know at a glance before going in, worked out by plain code (no AI).
Five questions, each answered from the saved scan. Every fact carries WHY it is here and the SOURCE that asks for it
(docs/METRICS.md), so a person can challenge it and the AI summary (later) knows what matters.

  1. How much radiation, and where?      4. What is in there?
  2. What will the plan cost us?         5. What don't we know?
  3. Can we get in and out?
Then: "Check before entry" (most urgent first), and what a scan can NEVER tell you.

The AI will only reword this. It never works out a number.
Radiation is SIMULATED. The sheet never says "safe" and never says which object is the source.
Pure Foundation + simd, so the Mac self-test runs it.
*/

import Foundation
import simd

struct RoomFact: Codable, Equatable {
    let id: String
    let question: String
    let answer: String
    let why: String
    let source: String
}

struct EntryCheck: Codable, Equatable {
    let text: String
    let why: String
    var objectId: String? = nil
    var position: [Float]? = nil          // [x, y, z] in the scan, so a later screen can jump there
}

struct FactSheet: Codable, Equatable {
    let note: String
    let facts: [RoomFact]
    let checks: [EntryCheck]
    let cannotTell: [String]
}

/// One object from room.json
struct ScannedObject {
    let id: String
    let category: String
    let lowConfidence: Bool               // RoomPlan itself wasn't sure
    let transform: simd_float4x4
    let size: SIMD3<Float>

    var center: SIMD3<Float> { SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z) }

    /// Distance on the floor from `p` to the edge of this object (0 = inside its footprint)
    func distance(to p: SIMD2<Float>) -> Float {
        let local = transform.inverse * SIMD4(p.x, center.y, p.y, 1)
        return simd_length(simd_max(SIMD2(abs(local.x) - size.x / 2, abs(local.z) - size.z / 2), .zero))
    }
}

/// Everything the sheet is made from. Anything missing becomes an unknown, never a guess.
struct FactInputs {
    var objects: [ScannedObject] = []
    var floorOutlines: [[SIMD2<Float>]] = []
    var floorY: Float = 0
    var layout = RoomLayout()
    var tags: [Tag] = []
    var heat: HeatMapGrid?
    var route: RouteFile?
    var keyframes: KeyframeLookup?
    var start: SIMD2<Float>?            // where the survey started
    var isFinished = false              // a closed plan: don't suggest changing it

    static func load(from folder: URL) throws -> FactInputs {
        let roomURL = folder.appendingPathComponent("room.json")
        guard let json = try JSONSerialization.jsonObject(with: Data(contentsOf: roomURL)) as? [String: Any] else {
            throw SurveyError.badFile("room.json is not a room")
        }
        func floats(_ v: Any?) -> [Float] { (v as? [NSNumber])?.map(\.floatValue) ?? [] }
        func matrix(_ item: [String: Any]) -> simd_float4x4? {
            let t = floats(item["transform"])
            guard t.count == 16 else { return nil }
            return simd_float4x4(columns: (SIMD4(t[0], t[1], t[2], t[3]), SIMD4(t[4], t[5], t[6], t[7]),
                                           SIMD4(t[8], t[9], t[10], t[11]), SIMD4(t[12], t[13], t[14], t[15])))
        }
        func name(_ v: Any?) -> String { let n = (v as? [String: Any])?.keys.first ?? "object"; return n == "washerDryer" ? "washer or dryer" : n }

        var f = FactInputs()
        f.layout = try RoomLayout.load(from: roomURL).avoiding(EquipmentStore.load(scanFolder: folder))      // nobody walks through a machine
        for item in json["objects"] as? [[String: Any]] ?? [] {
            let d = floats(item["dimensions"])
            guard let m = matrix(item), d.count == 3 else { continue }
            f.objects.append(ScannedObject(id: item["identifier"] as? String ?? "", category: name(item["category"]),
                                           lowConfidence: name(item["confidence"]) == "low", transform: m, size: SIMD3(d[0], d[1], d[2])))
        }
        for item in json["floors"] as? [[String: Any]] ?? [] {
            guard let m = matrix(item) else { continue }
            let corners = (item["polygonCorners"] as? [Any] ?? []).map(floats).filter { $0.count == 3 }.map { SIMD3($0[0], $0[1], $0[2]) }
            let size = floats(item["dimensions"])
            if corners.count >= 3 || size.count == 3 { f.floorOutlines.append(HeatMapBuilder.footprint(corners: corners, transform: m, size: size.count == 3 ? SIMD3(size[0], size[1], size[2]) : .zero)) }
            f.floorY = m.columns.3.y
        }
        f.tags = TagStore.load(from: folder.appendingPathComponent("tags.json"))
        f.heat = try? SurveyFiles.readJSON(HeatMapGrid.self, from: folder.appendingPathComponent("heatmap.json"))
        f.route = try? SurveyFiles.readJSON(RouteFile.self, from: folder.appendingPathComponent("route.json"))
        f.keyframes = KeyframeLookup.load(scanFolder: folder)
        f.start = (try? SurveyFiles.loadReadings(from: folder.appendingPathComponent("readings.csv")))?.first.map { SIMD2($0.position.x, $0.position.z) }
        f.isFinished = PlanVersions.isClosed(folder)
        return f
    }
}

enum RoomFacts {
    // Our own planning choices, NOT from a standard (docs/METRICS.md says so)
    static let nearPeak: Float = 2.0            // m: an object this close to the highest estimate is worth naming
    static let nearRoute: Float = 1.0           // m: the team passes within reach of it
    static let nearReading: Float = 2.0         // m: farther from every reading, the heat map is mostly a guess (same as the map's fading)
    /// 10 CFR 835.2: a "radiation area" is over 0.005 rem (50 uSv) in an hour, measured 30 cm from the source or surface
    static let radiationAreaRate: Float = 50

    static let cannotTell = [
        "Contamination on surfaces or in the air",
        "Chemicals, gas, oxygen level or fire risk",
        "What is inside closed containers, or behind and under things",
        "Anything that changed since the scan",
        "Protective gear, the emergency plan or permission to enter",
    ]

    static func build(_ f: FactInputs) -> FactSheet {
        var facts: [RoomFact] = [], checks: [EntryCheck] = []
        let peak = highestEstimate(f)
        let names = Dictionary(f.objects.map { ($0.id, identity(of: $0, tags: f.tags)) }, uniquingKeysWith: { a, _ in a })
        func title(_ o: ScannedObject) -> String { names[o.id]?.shown ?? o.category }

        // 1. Radiation
        let near = nearHighest(f)
        let place = near.first.map { "Closest object: \(title($0.object)), \(meters($0.distance)) away." } ?? "No scanned object within \(meters(nearPeak))."
        facts.append(RoomFact(id: "radiation", question: "How much radiation, and where?",
            answer: peak.map { "SIMULATED: highest estimate \(number($0.rate)) µSv/h (\(DoseWords.level(Double($0.rate)))). \(place)" } ?? "Unknown: this scan has no radiation readings.",
            why: "Work permits and pre-job briefings both have to state the radiological conditions. For comparison, DOE calls a place a radiation area above 50 µSv/h, measured 30 cm from the source. This is an estimate between readings, so a lower number does not clear the room. Closest object does not mean source.",
            source: "DOE-STD-1098-2017 Art. 321.1b and 324.2b; 10 CFR 835.2"))
        if let peak {
            if peak.rate > radiationAreaRate {
                checks.append(EntryCheck(text: "Highest estimate (SIMULATED) is above 50 µSv/h, DOE's radiation area level", why: "Areas above this level need entry control and a written authorization (10 CFR 835.501).", position: [peak.spot.x, f.floorY, peak.spot.y]))
            }
        } else {
            checks.append(EntryCheck(text: "No radiation readings in this scan", why: "Entry into an area with unknown radiological conditions calls for a work permit (DOE-STD-1098-2017 Art. 322.1f)."))
        }

        // Things a person or a label says to watch out for
        let hazards = Hazards.find(f)
        for h in hazards {
            checks.append(EntryCheck(text: h.confirmed ? h.title : "\(h.title) (not confirmed)", why: h.advice, objectId: h.objectId,
                                     position: [h.position.x, h.position.y, h.position.z]))
        }

        // 2. The plan
        if let r = f.route {
            let stay = r.stayLimitMin.map { "stay limit at the end of the route \(duration($0))" } ?? "no stay limit (no dose there)"
            facts.append(RoomFact(id: "plan", question: "What will the plan cost us?",
                answer: "SIMULATED: \(number(Float(r.totalDose))) of an example limit of \(DoseWords.limit(r.doseLimit)), with 1 min of work. Walking takes \(duration(r.walkTimeMin)), \(stay).",
                why: "Dose is rate times time, so a team needs both. Permits include stay time controls where they apply, and OSHA asks how long the activity will take before anyone enters.",
                source: "DOE-STD-1098-2017 Art. 321.1g; 29 CFR 1910.120(c)(4)(iii)"))
            if r.totalDose > r.doseLimit {
                checks.append(EntryCheck(text: "The route goes over the dose budget (SIMULATED)", why: "Change the route, the time at the end of it, or the budget."))
            }
            if routeIsStale(f) {
                checks.append(EntryCheck(text: "The \"route avoids this\" areas changed after the route was planned", why: "Its dose and path may be out of date. Plan the route again."))
            }
        } else {
            facts.append(RoomFact(id: "plan", question: "What will the plan cost us?", answer: f.isFinished ? "Unknown: this plan was finished without a route." : "Unknown: no route planned yet.",
                why: "Dose is rate times time, so a team needs a route to know either one.",
                source: "DOE-STD-1098-2017 Art. 321.1g; 29 CFR 1910.120(c)(4)(iii)"))
            checks.append(EntryCheck(text: f.isFinished ? "Finished without a route" : "No route planned yet",
                                     why: "Without one there is no dose or time estimate." + (f.isFinished ? "" : " In Workspace, tap Plan, then Route.")))
        }

        // 3. Access
        let area = f.floorOutlines.reduce(Float(0)) { $0 + polygonArea($1) }
        let ways = f.layout.passageWidths
        let doors = ways.min().map { "\(ways.count) \(ways.count == 1 ? "doorway or opening" : "doorways and openings"), narrowest \(meters($0))" } ?? "no doorway found in the scan"
        facts.append(RoomFact(id: "access", question: "Can we get in and out?",
            answer: doors.prefix(1).uppercased() + doors.dropFirst() + "." + (area > 0 ? " About \(Int(area.rounded())) m² of floor." : ""),
            why: "OSHA asks for a site's approximate size and accessibility before entry. That rule is written for whole sites; using it for rooms and doorways is our choice. The narrowest one decides what gear, robot or stretcher fits.",
            source: "29 CFR 1910.120(c)(4)(i) and (iv)"))
        if ways.isEmpty { checks.append(EntryCheck(text: "The scan found no doorway", why: "The way in and out has to be confirmed in person.")) }

        // 4. Objects
        let open = f.objects.filter { names[$0.id]?.confirmed != true }
        facts.append(RoomFact(id: "objects", question: "What is in there?",
            answer: f.objects.isEmpty ? "The scan found no objects." : "\(f.objects.count - open.count) of \(f.objects.count) scanned objects have a name a person confirmed.",
            why: "OSHA asks for the hazards expected on site, so what matters is what each object is. A plain count doesn't help anyone decide, so this shows how many are settled.",
            source: "29 CFR 1910.120(c)(4)(v) and (viii)"))

        // Unconfirmed objects: the ones near the highest estimate or the route get their own line, the rest are one line
        let urgent = urgentObjects(f).filter { u in !hazards.contains { $0.objectId == u.object.id } }       // those already have a line
        for u in urgent {
            let o = u.object
            checks.append(EntryCheck(text: "\(title(o)): \(meters(u.distance)) from the " + (u.nearEstimate ? "highest estimate (SIMULATED)" : "route"),
                                     why: u.nearEstimate ? "Nobody has confirmed what this is, and it's close to the highest radiation estimate. That does not make it the source."
                                                         : "The team walks past this, and nobody has confirmed what it is.",
                                     objectId: o.id, position: [o.center.x, o.center.y, o.center.z]))
        }
        let rest = open.filter { o in !urgent.contains { $0.object.id == o.id } && !hazards.contains { $0.objectId == o.id } }
        if !rest.isEmpty {
            checks.append(EntryCheck(text: "\(rest.count) \(urgent.isEmpty ? "" : "other ")\(rest.count == 1 ? "object" : "objects") not confirmed",
                                     why: tally(rest.map(title))))
        }

        // 5. Unknowns
        var gaps: [String] = []
        if let k = f.keyframes {
            let hidden = f.objects.filter { o in
                guard let m = k.best(for: o.center, room: f.layout) else { return true }
                return k.cropRect(corners: KeyframeLookup.boxCorners(transform: o.transform, size: o.size), in: m.frame) == nil
            }
            if let share = floorWithoutPhoto(f, k) { gaps.append("at least \(percent(share)) of the floor isn't in any photo") }
            if !hidden.isEmpty {
                gaps.append("\(hidden.count) \(hidden.count == 1 ? "object has" : "objects have") no clear photo")
                checks.append(EntryCheck(text: "\(hidden.count) \(hidden.count == 1 ? "object has" : "objects have") no clear photo", why: hidden.map(title).joined(separator: ", ") + ". Names for these can't be checked against a picture."))
            }
        } else {
            gaps.append("no photos in this scan")
            checks.append(EntryCheck(text: "This scan has no photos", why: "Nothing can be checked against a picture."))
        }
        let path = routePoints(f)
        if let h = f.heat {
            if let share = farFromReadings(f) { gaps.append("\(percent(share)) of the floor is over \(meters(nearReading)) from a reading") }
            let far = path.filter { p in (value(h.uncertainty, h, at: p) ?? .infinity) > nearReading }.count
            if far > 0 {
                checks.append(EntryCheck(text: "\(percent(Float(far) / Float(path.count))) of the route is over \(meters(nearReading)) from any reading", why: "The dose there is mostly a guess. Take readings along that stretch."))
            }
        } else { gaps.append("no radiation readings") }
        let unsure = f.objects.filter(\.lowConfidence).count
        if unsure > 0 { gaps.append("the scanner was unsure about \(unsure) of \(f.objects.count) objects") }
        let gapText = gaps.joined(separator: "; ")
        facts.append(RoomFact(id: "unknowns", question: "What don't we know?", answer: gapText.prefix(1).uppercased() + gapText.dropFirst() + ".",
            why: "DOE says a survey needs enough points to characterize the radiation, and lists entry into unknown conditions as work that needs a permit. A blank spot is not a clean spot. The \(meters(nearReading)) cutoff is our own choice.",
            source: "DOE-STD-1098-2017 Art. 551.6 and 322.1f"))

        return FactSheet(note: "Radiation is SIMULATED. Numbers were worked out by the app, not by AI. Not a clearance to enter.",
                         facts: facts, checks: checks, cannotTell: cannotTell)
    }

    // MARK: - Finishing

    /// What the team is agreeing to, read from the saved files: exactly what gets closed. Shown before Finish.
    static func agreement(_ f: FactInputs, equipment: Int, job: String? = nil) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        let path = routePoints(f), tags = f.tags.filter { !$0.isRejected }
        var lines: [String] = []
        if let r = f.route {
            let length = zip(path, path.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
            lines += ["Path: \(meters(length)) in and out, walking \(duration(r.walkTimeMin))",
                      "SIMULATED dose: \(number(Float(r.totalDose))) µSv per person, example limit \(DoseWords.limit(r.doseLimit))"]
        } else { lines.append("No route in this plan.") }
        if let peak = highestEstimate(f) { lines.append("SIMULATED radiation: highest estimate \(number(peak.rate)) µSv/h (\(DoseWords.level(Double(peak.rate))))") }
        if let job { lines.append(job) }
        lines.append([count(Hazards.find(f).count, "named hazard", "named hazards"), count(tags.count, "tag", "tags"),
                      count(equipment, "piece of equipment", "pieces of equipment")].joined(separator: ", "))
        if let r = f.route, r.totalDose > r.doseLimit { lines.append("⚠︎ The path goes over the dose budget.") }
        let crossed = Hazards.crossed(by: path, tags)
        if !crossed.isEmpty { lines.append("⚠︎ The path goes through a red area: \(tally(crossed.map(\.label))).") }
        let look = tags.filter(\.needsLook), unknown = look.filter(\.isOpenQuestion).count, hazards = look.count - unknown
        if hazards > 0 { lines.append("⚠︎ \(count(hazards, "possible hazard hasn't", "possible hazards haven't")) been checked by anyone.") }
        if unknown > 0 { lines.append("⚠︎ \(count(unknown, "thing", "things")) nobody could make out.") }
        return lines.joined(separator: "\n")
    }

    // MARK: - Pieces

    /// Reads the saved scan, works out the sheet and saves it as facts.json (what the AI will be given later).
    /// A finished plan is only read.
    static func make(from folder: URL) throws -> (inputs: FactInputs, sheet: FactSheet) {
        let inputs = try FactInputs.load(from: folder)
        let sheet = build(inputs)
        guard !PlanVersions.isClosed(folder) else { return (inputs, sheet) }
        do { try SurveyFiles.writeJSON(sheet, to: folder.appendingPathComponent("facts.json")) }
        catch { print("⚠️ Could not save facts.json: \(error)") }
        return (inputs, sheet)
    }

    /// Objects within `nearPeak` of the highest estimate, on the same side of a wall, closest first
    static func nearHighest(_ f: FactInputs) -> [(object: ScannedObject, distance: Float)] {
        guard let peak = highestEstimate(f) else { return [] }
        return f.objects.map { (object: $0, distance: $0.distance(to: peak.spot)) }
            .filter { $0.distance <= nearPeak && f.layout.wallsCrossed(from: peak.spot, to: SIMD2($0.object.center.x, $0.object.center.z)) == 0 }
            .sorted { $0.distance < $1.distance }
    }

    /// Objects nobody has confirmed that matter first: near the highest estimate, then along the route
    static func urgentObjects(_ f: FactInputs) -> [(object: ScannedObject, distance: Float, nearEstimate: Bool)] {
        let near = nearHighest(f), nearIds = Set(near.map(\.object.id)), path = routePoints(f)
        func open(_ o: ScannedObject) -> Bool { !identity(of: o, tags: f.tags).confirmed }
        let along = f.objects.filter { !nearIds.contains($0.id) && open($0) }
            .compactMap { o in path.map { o.distance(to: $0) }.min().map { (object: o, distance: $0, nearEstimate: false) } }
            .filter { $0.distance <= nearRoute }.sorted { $0.distance < $1.distance }
        return near.filter { open($0.object) }.map { (object: $0.object, distance: $0.distance, nearEstimate: true) } + along
    }

    static func routePoints(_ f: FactInputs) -> [SIMD2<Float>] {
        (f.route?.points ?? []).filter { $0.count == 3 }.map { SIMD2($0[0], $0[2]) }
    }

    static func routeIsStale(_ f: FactInputs) -> Bool {
        guard let r = f.route else { return false }
        return Set(r.avoidedTags) != Set(f.tags.filter { $0.blocksRoute && !$0.isRejected }.map(\.id))
    }

    static func farFromReadings(_ f: FactInputs) -> Float? {
        guard let h = f.heat else { return nil }
        let cells = h.inside.indices.filter { h.inside[$0] }
        return cells.isEmpty ? nil : Float(cells.filter { h.uncertainty[$0] > nearReading }.count) / Float(cells.count)
    }

    /// The best name we have. Confirmed = a person placed, kept or renamed it. "Unknown ..." never counts, even if kept.
    static func identity(of o: ScannedObject, tags: [Tag]) -> (shown: String, confirmed: Bool, name: String?) {
        let mine = tags.filter { $0.anchorObjectId == o.id && !$0.isRejected }
        func unknown(_ t: Tag) -> Bool { t.label.trimmingCharacters(in: .whitespaces).isEmpty || t.label.lowercased().contains("unknown") || t.label == "New tag" }
        if let t = mine.first(where: { !$0.isPending && !unknown($0) }) { return (t.label, true, t.label) }
        if let t = mine.first(where: { !unknown($0) }) { return ("\(t.label) (not confirmed)", false, t.label) }
        return ("Not identified (the scanner guessed \(o.category))", false, nil)
    }

    static func highestEstimate(_ f: FactInputs) -> (rate: Float, spot: SIMD2<Float>)? {
        guard let h = f.heat, let i = h.inside.indices.filter({ h.inside[$0] }).max(by: { h.values[$0] < h.values[$1] }) else { return nil }
        return (h.values[i], h.cellCenter(col: i % h.width, row: i / h.width))
    }

    private static func value(_ list: [Float], _ h: HeatMapGrid, at p: SIMD2<Float>) -> Float? {
        let col = Int(((p.x - h.originX) / h.resolution).rounded(.down)), row = Int(((p.y - h.originZ) / h.resolution).rounded(.down))
        guard col >= 0, col < h.width, row >= 0, row < h.height, h.inside[row * h.width + col] else { return nil }
        return list[row * h.width + col]
    }

    /// Share of floor spots (every 0.5 m) that no photo shows, neither the floor there nor 1 m above it.
    /// Walls count as blocking the view; furniture doesn't, so the real share can be higher.
    static func floorWithoutPhoto(_ f: FactInputs, _ k: KeyframeLookup) -> Float? {
        let all = f.floorOutlines.flatMap { $0 }
        guard var lo = all.first else { return nil }
        var hi = lo
        for p in all { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        var total = 0, unseen = 0
        for x in stride(from: lo.x + 0.25, to: hi.x, by: 0.5) {
            for z in stride(from: lo.y + 0.25, to: hi.y, by: 0.5) where f.floorOutlines.contains(where: { HeatMapBuilder.pointInPolygon(SIMD2(x, z), $0) }) {
                total += 1
                if k.best(for: SIMD3(x, f.floorY, z), room: f.layout) == nil && k.best(for: SIMD3(x, f.floorY + 1, z), room: f.layout) == nil { unseen += 1 }
            }
        }
        return total > 0 ? Float(unseen) / Float(total) : nil
    }

    static func polygonArea(_ p: [SIMD2<Float>]) -> Float {
        guard p.count >= 3 else { return 0 }
        return abs(p.indices.reduce(Float(0)) { s, i in let a = p[i], b = p[(i + 1) % p.count]; return s + a.x * b.y - b.x * a.y }) / 2
    }

    // MARK: - Wording

    /// ["Chair", "Sofa", "Chair"] -> "2 × Chair, Sofa"
    static func tally(_ names: [String]) -> String {
        Dictionary(grouping: names, by: { $0 }).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
            .map { $0.value.count > 1 ? "\($0.value.count) × \($0.key)" : $0.key }.joined(separator: ", ")
    }

    static func number(_ v: Float) -> String { v == 0 ? "0" : String(format: v >= 10 ? "%.0f" : v >= 1 ? "%.1f" : v >= 0.01 ? "%.2f" : "%.4f", v) }
    static func meters(_ v: Float) -> String { String(format: "%.1f m", v) }
    static func percent(_ v: Float) -> String { v > 0 && v < 0.01 ? "under 1%" : "\(Int((v * 100).rounded()))%" }
    static func duration(_ minutes: Double) -> String { minutes >= 6000 ? "over 100 hours" : minutes >= 120 ? String(format: "%.0f hours", minutes / 60) : minutes >= 1 ? String(format: "%.0f min", minutes) : "under 1 min" }
}

// MARK: - What to watch out for

/// Something in the scan to be careful around
struct Hazard: Equatable {
    let title: String                     // "Steel drum", or "Area marked to avoid"
    let advice: String
    let confirmed: Bool                   // false = only a suggested name so far
    let objectId: String?                 // nil = a spot on the floor or a wall
    let position: SIMD3<Float>
    let distance: Float?                  // m from the highest estimate; nil = no readings
}

/// Plain rules, no AI: a name that contains one of these words, or an area a person marked for the route to avoid.
/// It can only know what the names say. An object nobody has named could still be a hazard, so the rundown says that too.
enum Hazards {
    private static let rules: [(words: Set<String>, advice: String)] = [
        (["radioactive", "irradiator", "cesium", "caesium", "cobalt", "americium", "iridium", "gauge"],
         "The name suggests it may hold a radioactive source. Don't touch it, and keep your distance."),
        (["drum", "barrel"], "Don't move or open it until someone has checked the label and what's inside."),
        (["cylinder", "propane", "oxygen", "acetylene", "gas"], "It may be under pressure. Don't bump or move it."),
        (["chemical", "acid", "solvent", "battery", "batteries", "asbestos", "explosive", "biohazard", "hazard", "toxic", "flammable"],
         "Don't touch it until someone has checked what it is."),
    ]

    static func advice(for name: String) -> String? {
        let words = Set(name.lowercased().split { !$0.isLetter }.flatMap { w in [String(w), w.hasSuffix("s") ? String(w.dropLast()) : String(w)] })
        return rules.first { !$0.words.isDisjoint(with: words) }?.advice
    }

    /// The same, and it also counts if the AI saw a possible hazard in the photo of the thing with this name ("Tank", flagged as a gas cylinder)
    static func advice(for name: String, on tags: [Tag]) -> String? {
        advice(for: name) ?? tags.first { !$0.isRejected && $0.label == name && $0.flaggedAs != nil }
            .map { "The photo may show a hazard (\($0.flaggedAs!)). Don't touch it until someone has checked it." }
    }

    /// Marks everything with a hazardous name for the route to avoid, and unmarks what it marked earlier if the name changed.
    /// A suggested name counts too: going around something that turns out harmless costs little, and rejecting it unmarks it.
    /// Whatever a person chose, on or off, stays.
    static func marked(_ tags: [Tag], objects: [ScannedObject]) -> [Tag] {
        func chosen(_ t: Tag) -> Bool { t.avoidSetBy == "person" || (t.blocksRoute && t.avoidSetBy == nil) }     // nil = marked before this existed
        var done = Set<String>()
        return tags.map { old in
            guard !old.isRejected, !chosen(old) else { return old }
            var tag = old
            tag.blocksRoute = false
            tag.avoidSetBy = nil
            tag.avoidCenter = nil
            guard let object = objects.first(where: { $0.id == old.anchorObjectId }) else {      // a spot on the floor or a wall
                if advice(for: old.label, on: [old]) != nil { tag.blocksRoute = true; tag.avoidSetBy = "app"; tag.avoidSize = 1.6 }
                return tag
            }
            // One mark per object, on the tag that gives it its name
            guard !tags.contains(where: { $0.anchorObjectId == object.id && !$0.isRejected && chosen($0) }),
                  let name = RoomFacts.identity(of: object, tags: tags).name, name == old.label, advice(for: name, on: [old]) != nil,
                  done.insert(object.id).inserted else { return tag }
            // A square that covers the whole object, whichever way it's turned
            let x = object.transform.columns.0, z = object.transform.columns.2
            let reach = max(abs(x.x) * object.size.x + abs(z.x) * object.size.z, abs(x.z) * object.size.x + abs(z.z) * object.size.z)
            tag.blocksRoute = true
            tag.avoidSetBy = "app"
            tag.avoidSize = max(0.8, reach)
            tag.avoidCenter = SIMD2(object.center.x, object.center.z)
            return tag
        }
    }

    /// Marked areas a route goes through anyway (only a drawn or dragged route can)
    static func crossed(by points: [SIMD2<Float>], _ tags: [Tag]) -> [Tag] {
        tags.filter { t in t.blocksRoute && !t.isRejected && points.contains { p in
            let d = abs(p - t.avoidSpot)
            return max(d.x, d.y) < t.avoidSize / 2
        } }
    }

    /// The points of a drawn or dragged route that now sit in one of these areas, moved to the closest free floor
    static func moveOut(_ points: [SIMD2<Float>], of areas: [Tag], grid: RouteGrid) -> [SIMD2<Float>] {
        points.map { p in
            let inside = areas.contains { t in let d = abs(p - t.avoidSpot); return max(d.x, d.y) <= t.blockedWidth / 2 }
            guard inside, let c = grid.nearestFreeCell(to: p) else { return p }
            return grid.heat.cellCenter(col: c.col, row: c.row)
        }
    }

    /// Confirmed ones first, then the closest to the highest estimate. One per object.
    static func find(_ f: FactInputs) -> [Hazard] {
        let peak = RoomFacts.highestEstimate(f)?.spot
        var found: [Hazard] = [], used = Set<String>()
        for tag in f.tags where !tag.isRejected {
            let object = f.objects.first { $0.id == tag.anchorObjectId }
            var name = tag.label, confirmed = !tag.isPending
            if let object {                                    // the object's best name decides, not an old suggestion
                let who = RoomFacts.identity(of: object, tags: f.tags)
                name = who.name ?? ""
                confirmed = who.confirmed
            }
            let known = advice(for: name, on: object == nil ? [tag] : f.tags.filter { $0.anchorObjectId == object!.id })
            let marked = f.tags.contains { $0.blocksRoute && !$0.isRejected && ($0.id == tag.id || (object != nil && $0.anchorObjectId == object?.id)) }
            guard known != nil || marked else { continue }
            if let object, !used.insert(object.id).inserted { continue }
            let named = !name.isEmpty && name != "New tag"
            var text = known ?? "Someone marked this area to avoid."
            // What a person wrote about it. (A suggestion's note isn't a person's.)
            let note = tag.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if tag.source == "human", !note.isEmpty { text += " Note: \(note.count > 120 ? note.prefix(117) + "..." : note)" }
            let place = object?.center ?? tag.position
            found.append(Hazard(title: named ? name : "Area marked to avoid", advice: text, confirmed: confirmed || (marked && !named), objectId: object?.id, position: place,
                                distance: peak.map { p in object?.distance(to: p) ?? simd_distance(p, SIMD2(place.x, place.z)) }))
        }
        return found.sorted { ($0.confirmed ? 0 : 1, $0.distance ?? 0, $0.title) < ($1.confirmed ? 0 : 1, $1.distance ?? 0, $1.title) }
    }
}

extension RoomLayout {
    /// The room with every area marked to avoid added as an obstacle
    func avoiding(_ tags: [Tag]) -> RoomLayout {
        var layout = self
        for tag in tags where tag.blocksRoute && !tag.isRejected { layout.addBlocker(at: tag.avoidSpot, size: tag.blockedWidth) }
        return layout
    }
}

// MARK: - The rundown

/// One thing the app says out loud while it lights up on the model
struct RundownStep: Equatable {
    enum Part: String { case room = "The room", plan = "Your plan" }
    enum Target: Equatable { case none, spot(SIMD2<Float>), spots([SIMD2<Float>]), objects([String]), route }
    var text: String
    let target: Target
    var asksAbout: String? = nil          // object id: show its photo and the Keep / Rename / Reject buttons
    var part = Part.room
    var act = Act.tell                    // what the guide does while it's said (RoomGuide.swift)
    enum Act { case tell, keepAway, hazard, unidentified, dontKnow, walk, show, leave }
    var way: [SIMD2<Float>] = []          // walk this instead of the saved route (.walk stops before the hot spot at its end, .leave goes out)

    /// The same sentence written for a voice
    var spoken: String {
        text.replacingOccurrences(of: "µSv/h", with: "microsieverts per hour")
            .replacingOccurrences(of: "µSv", with: "microsieverts")
            .replacingOccurrences(of: "SIMULATED", with: "simulated")
            .replacingOccurrences(of: #"(\d) m\b"#, with: "$1 meters", options: .regularExpression)
            .replacingOccurrences(of: #"\b1 min\b"#, with: "1 minute", options: .regularExpression)
            .replacingOccurrences(of: #"(\d) min\b"#, with: "$1 minutes", options: .regularExpression)
    }
}

/// The fact sheet cut down to what a person can take in by ear. Everything else is under All details.
///   The room (always, at most 5 points): what to watch out for, what nobody has identified, what the scan can't tell you.
///   Your plan (only with a route, at most 3): its time and dose, and what it passes.
enum Rundown {
    static func steps(_ f: FactInputs) -> [RundownStep] { room(f) + plan(f) }

    private static func question(_ o: ScannedObject, _ f: FactInputs) -> String {
        RoomFacts.identity(of: o, tags: f.tags).name.map { "The suggested name for this is \($0), but nobody has confirmed it." }
            ?? "Nobody has identified this. The scanner guessed \(o.category) from its shape."
    }

    private static func room(_ f: FactInputs) -> [RundownStep] {
        let intro = "Here's what to watch out for before anyone goes in. "
        var steps: [RundownStep] = []

        // 1. The radiation
        if let peak = RoomFacts.highestEstimate(f) {
            steps.append(RundownStep(text: intro + "The highest radiation estimate is here: \(RoomFacts.number(peak.rate)) µSv/h, \(DoseWords.level(Double(peak.rate))), SIMULATED."
                                        + (peak.rate > RoomFacts.radiationAreaRate ? " That's above DOE's radiation area level." : "")
                                        + " Spend as little time near it as you can.", target: .spot(peak.spot), act: .keepAway))
        } else {
            steps.append(RundownStep(text: intro + "This scan has no radiation readings, so treat the radiation as unknown.", target: .none, act: .dontKnow))
        }

        // 2. Known hazards
        let hazards = Hazards.find(f), told = hazards.prefix(2)
        for (i, h) in told.enumerated() {
            let left = hazards.count - told.count
            let more = i == told.count - 1 && left > 0 ? " There \(left == 1 ? "is" : "are") \(left) more to watch out for, under All details." : ""
            steps.append(RundownStep(text: (h.confirmed ? "Watch out: \(h.title). " : "Watch out: this may be \(h.title), but nobody has confirmed it. ") + h.advice + more,
                                     target: h.objectId.map { .objects([$0]) } ?? .spot(SIMD2(h.position.x, h.position.z)),
                                     asksAbout: h.confirmed ? nil : h.objectId, act: .hazard))
        }

        // 3. Things nobody has identified, near the highest estimate
        let hazardIds = Set(hazards.compactMap(\.objectId))
        let asked = RoomFacts.urgentObjects(f).filter { $0.nearEstimate && !hazardIds.contains($0.object.id) }.prefix(3 - max(told.count, 1))
        for u in asked {
            steps.append(RundownStep(text: "\(question(u.object, f)) It's \(RoomFacts.meters(u.distance)) from the highest estimate, so check it first.",
                                     target: .objects([u.object.id]), asksAbout: u.object.id, act: .unidentified))
        }
        if told.isEmpty, asked.isEmpty, let near = RoomFacts.nearHighest(f).first, let name = RoomFacts.identity(of: near.object, tags: f.tags).name {
            steps.append(RundownStep(text: "The closest object is \(name), \(RoomFacts.meters(near.distance)) away. That doesn't make it the source.", target: .objects([near.object.id])))
        }

        // 4. What we don't know
        let covered = hazardIds.union(asked.map(\.object.id))
        let others = f.objects.filter { o in !RoomFacts.identity(of: o, tags: f.tags).confirmed && !covered.contains(o.id) }
        var gaps: [String] = []
        if !others.isEmpty { gaps.append("\(others.count) \(covered.isEmpty ? "" : "other ")\(others.count == 1 ? "object isn't" : "objects aren't") confirmed, and any of them could be a hazard") }
        if let far = RoomFacts.farFromReadings(f), far > 0 { gaps.append("\(RoomFacts.percent(far)) of the floor is far from any reading") }
        steps.append(RundownStep(text: gaps.map { $0 + ". " }.joined() + "The scan can't see contamination, gas or what's inside containers. This is not a clearance to enter."
                                    + (f.route == nil && !f.isFinished ? " Next, plan a route." : ""),
                                 target: others.isEmpty ? .none : .objects(others.map(\.id)), act: .dontKnow))
        return steps
    }

    private static func plan(_ f: FactInputs) -> [RundownStep] {
        guard let r = f.route else { return [] }
        let over = r.totalDose > r.doseLimit ? " That's over the limit." : ""
        let old = RoomFacts.routeIsStale(f) ? " The areas to avoid changed since it was planned, so these numbers may be out of date." : ""
        var steps = [RundownStep(text: "Now your plan. This is the route. Walking takes \(RoomFacts.duration(r.walkTimeMin)), plus 1 minute of work. One person gets \(RoomFacts.number(Float(r.totalDose))) µSv. The example limit is \(DoseWords.whole(r.doseLimit)) µSv, SIMULATED.\(over)\(old)",
                                 target: .route, part: .plan, act: .walk)]

        // The hazard it passes closest to
        let path = RoomFacts.routePoints(f), hazards = Hazards.find(f)
        let passed = hazards.compactMap { h -> (Hazard, Float)? in
            let object = f.objects.first { $0.id == h.objectId }
            let d = path.map { p in object?.distance(to: p) ?? simd_distance(p, SIMD2(h.position.x, h.position.z)) }.min()
            return d.flatMap { $0 <= RoomFacts.nearRoute ? (h, $0) : nil }
        }.sorted { $0.1 < $1.1 }
        if let (h, d) = passed.first {
            let more = passed.count > 1 ? " It passes \(passed.count - 1) more." : ""
            steps.append(RundownStep(text: "Watch out on the way: the route passes \(RoomFacts.meters(d)) from \(h.title)\(h.confirmed ? "" : ", which nobody has confirmed").\(more)",
                                     target: h.objectId.map { .objects([$0]) } ?? .spot(SIMD2(h.position.x, h.position.z)), part: .plan, act: .hazard))
        }

        // Something unidentified within reach of the route
        if let u = RoomFacts.urgentObjects(f).first(where: { u in !u.nearEstimate && !hazards.contains { $0.objectId == u.object.id } }) {
            steps.append(RundownStep(text: "\(question(u.object, f)) The route passes \(RoomFacts.meters(u.distance)) from it.",
                                     target: .objects([u.object.id]), asksAbout: u.object.id, part: .plan, act: .unidentified))
        }
        return steps
    }
}
