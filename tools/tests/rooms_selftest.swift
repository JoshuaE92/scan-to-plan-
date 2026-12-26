// Asks the robot every question in many made-up rooms, and checks the answers with separate, simpler math.
// Run: tools/tests/run_rooms_selftest.sh [how many rooms] [first seed]
//   --write <folder> <seed>...   saves those rooms as scan folders, to open them in the app
// Rooms: empty ones, closets, bedrooms, L-shapes, corridors, apartments, halls; 0-4 doors, 0-45 objects, any angle, any floor height.
// Each goes through the same files a real scan makes: room.json + scan_path.csv -> readings -> heat map -> facts -> answers.
import Foundation
import simd

typealias P = SIMD2<Float>
struct MadeRoom { var kind: String, json: [String: Any], path: [PathPoint], source: RadiationSource, objects: Int }

func make(_ seed: Int) -> MadeRoom {
    var rng = SeededGenerator(seed: UInt64(seed) &* 7919 &+ 13)
    func r(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b, using: &rng) }
    func n(_ a: Int, _ b: Int) -> Int { Int.random(in: a...b, using: &rng) }
    func chance(_ p: Float) -> Bool { r(0, 1) < p }
    let kinds = ["empty", "closet", "bedroom", "L-shape", "corridor", "apartment", "hall", "cluttered", "no doors"], kind = kinds[seed % kinds.count]
    // 1. The outline (local meters) and the walls inside it, each with one opening
    var outline: [P], inner: [(P, P)] = []
    func rect(_ w: Float, _ d: Float) -> [P] { [[0, 0], [w, 0], [w, d], [0, d]] }
    switch kind {
    case "closet": outline = rect(r(1.3, 2), r(1.3, 2.2))
    case "corridor": outline = rect(r(1.4, 2), r(8, 14))
    case "hall": outline = rect(r(12, 20), r(10, 16))
    case "L-shape": let w = r(5, 9), d = r(5, 9), a = r(0.4, 0.6) * w, b = r(0.4, 0.6) * d; outline = [[0, 0], [w, 0], [w, b], [a, b], [a, d], [0, d]]
    case "apartment": let w = r(8, 12), d = r(7, 10), x = r(0.4, 0.6) * w, y = r(0.4, 0.6) * d; outline = rect(w, d); inner = [([x, 0], [x, y]), ([x, y], [x, d]), ([0, y], [x, y]), ([x, y], [w, y])]
    default: outline = rect(r(3, 6), r(3, 6))
    }
    var lo = outline[0], hi = outline[0]; for p in outline { lo = simd_min(lo, p); hi = simd_max(hi, p) }
    // 2. Where all of it lies in the scan's own frame
    let turn = r(-.pi, .pi), move = P(r(-4, 4), r(-4, 4)), floorY = r(-1.6, 0.2), tall = r(2.3, 4)
    func world(_ p: P, _ y: Float) -> SIMD3<Float> { [cos(turn) * p.x + sin(turn) * p.y + move.x, y, -sin(turn) * p.x + cos(turn) * p.y + move.y] }
    func transform(_ p: P, _ y: Float, angle: Float) -> [Float] {
        let a = turn + angle, c = world(p, y)                               // x axis along the wall, y up
        return [cos(a), 0, -sin(a), 0, 0, 1, 0, 0, sin(a), 0, cos(a), 0, c.x, c.y, c.z, 1]
    }
    func id() -> String { let h = (0..<32).map { _ in String(n(0, 15), radix: 16, uppercase: true) }.joined(), c = Array(h); return [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(c[$0]) }.joined(separator: "-") }
    func surface(_ category: [String: Any], _ a: P, _ b: P, _ height: Float, y: Float) -> [String: Any] {
        ["identifier": id(), "category": category, "confidence": ["high": [String: Any]()], "dimensions": [simd_distance(a, b), height, 0], "transform": transform((a + b) / 2, y, angle: -atan2(b.y - a.y, b.x - a.x)),
         "parentIdentifier": NSNull(), "story": 0, "completedEdges": [Any](), "curve": NSNull(), "polygonCorners": [Any]()]
    }
    var walls: [[String: Any]] = [], doors: [[String: Any]] = [], openings: [[String: Any]] = [], gaps: [(P, P)] = []
    let edges = outline.indices.map { (outline[$0], outline[($0 + 1) % outline.count]) }
    for e in edges + inner { walls.append(surface(["wall": [String: Any]()], e.0, e.1, tall, y: floorY + tall / 2)) }
    func hole(_ e: (P, P), open: Bool) {
        let long = simd_distance(e.0, e.1), w = min(r(0.7, 1.6), long - 0.3)
        guard w > 0.6 else { return }
        let s = r(0.15 + w / 2, long - 0.15 - w / 2), dir = (e.1 - e.0) / long, a = e.0 + dir * (s - w / 2), b = e.0 + dir * (s + w / 2)
        gaps.append((a, b))
        if open { openings.append(surface(["opening": [String: Any]()], a, b, 2.05, y: floorY + 1.025)) }
        else { doors.append(surface(["door": ["isOpen": chance(0.5)]], a, b, 2.05, y: floorY + 1.025)) }
    }
    if kind != "no doors" { for e in edges.shuffled(using: &rng).prefix(n(1, 4)) { hole(e, open: chance(0.25)) } }
    for e in inner { hole(e, open: chance(0.5)) }
    // 3. Furniture that doesn't overlap. One in ten may block a door, as in real life
    let sizes: [(String, SIMD3<Float>)] = [("storage", [1, 1.4, 0.5]), ("refrigerator", [0.8, 1.8, 0.7]), ("stove", [0.7, 0.9, 0.6]), ("bed", [1.6, 0.6, 2]), ("sink", [0.6, 0.3, 0.5]), ("washerDryer", [0.7, 1, 0.7]),
        ("toilet", [0.5, 0.8, 0.7]), ("bathtub", [1.6, 0.6, 0.8]), ("oven", [0.6, 0.6, 0.6]), ("dishwasher", [0.6, 0.85, 0.6]), ("table", [1.4, 0.75, 0.8]), ("sofa", [2, 0.8, 0.9]), ("chair", [0.5, 0.9, 0.5]),
        ("fireplace", [1.2, 1.1, 0.4]), ("television", [1.2, 0.7, 0.1]), ("stairs", [1, 1.5, 2])]
    let wanted = ["empty": 0, "closet": n(0, 2), "cluttered": n(12, 20), "hall": n(5, 45), "apartment": n(8, 25)][kind] ?? n(1, 9)
    var objects: [[String: Any]] = [], placed: [(P, Float)] = []
    for _ in 0..<(wanted * 6) where objects.count < wanted {
        let (name, base) = sizes[n(0, sizes.count - 1)], size = base * r(0.8, 1.25), c = P(r(lo.x, hi.x), r(lo.y, hi.y)), round = simd_length(P(size.x, size.z)) / 2
        let angle: Float = chance(0.7) ? Float(n(0, 3)) * .pi / 2 : r(-.pi, .pi)
        guard HeatMapBuilder.pointInPolygon(c, outline), !(edges + inner).contains(where: { RouteGrid.distance(from: c, to: Segment2D(a: $0.0, b: $0.1)) < min(size.x, size.z) / 2 + 0.02 }),
              !placed.contains(where: { simd_distance($0.0, c) < ($0.1 + round) * 0.8 }), chance(0.1) || !gaps.contains(where: { simd_distance(($0.0 + $0.1) / 2, c) < round + 0.6 }) else { continue }
        placed.append((c, round))
        objects.append(["identifier": id(), "category": [name: [String: Any]()], "confidence": [["high", "medium", "low"][n(0, 2)]: [String: Any]()], "dimensions": [size.x, size.y, size.z],
                        "transform": transform(c, floorY + size.y / 2, angle: angle), "parentIdentifier": NSNull(), "story": 0, "attributes": [String: Any]()])
    }
    // 4. The floor. RoomPlan leaves the corners out for plain shapes, so half of the rectangles have none
    let mid = (lo + hi) / 2, m = world(mid, floorY), noCorners = outline.count == 4 && chance(0.5)
    let floor: [String: Any] = ["identifier": id(), "category": ["floor": [String: Any]()], "confidence": ["high": [String: Any]()], "dimensions": [hi.x - lo.x, hi.y - lo.y, 0],
        "transform": [cos(turn), 0, -sin(turn), 0, sin(turn), 0, cos(turn), 0, 0, -1, 0, 0, m.x, m.y, m.z, 1] as [Float], "parentIdentifier": NSNull(), "story": 0, "completedEdges": [Any](), "curve": NSNull(),
        "polygonCorners": noCorners ? [[Float]]() : outline.map { p -> [Float] in [p.x - mid.x, p.y - mid.y, 0] }]
    let json: [String: Any] = ["version": 2, "story": 0, "coreModel": "", "referenceOriginTransform": [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1], "walls": walls, "doors": doors, "windows": [Any](), "openings": openings,
                               "objects": objects, "floors": [floor], "sections": [Any]()]
    // 5. Someone walks through it with the phone, from a door if there is one, around the furniture
    let data = try! JSONSerialization.data(withJSONObject: json), file = FileManager.default.temporaryDirectory.appendingPathComponent("made_\(ProcessInfo.processInfo.processIdentifier)_\(seed).json")
    try! data.write(to: file); defer { try? FileManager.default.removeItem(at: file) }
    let layout = try! RoomLayout.load(from: file)
    let poly = outline.map { let w = world($0, 0); return P(w.x, w.z) }
    let grid = floorGrid([poly], layout)
    var at = grid.nearestFreeCell(to: gaps.first.map { let c = ($0.0 + $0.1) / 2; let w = world(c, 0); return P(w.x, w.z) } ?? poly.reduce(.zero, +) / Float(poly.count))!
    let free = grid.reachable(from: at).indices.filter { grid.reachable(from: at)[$0] }
    var t = 0.0, path: [PathPoint] = []
    for _ in 0..<max(4, min(free.count / 250, 14)) {
        let to = free[n(0, free.count - 1)], goal = (col: to % grid.width, row: to / grid.width)
        for c in grid.findPath(from: at, to: goal) ?? [] { let p = grid.heat.cellCenter(col: c.col, row: c.row); path.append(PathPoint(t: t, position: [p.x, floorY + 1.3 + r(-0.1, 0.1), p.y])); t += 0.18 }
        at = goal
    }
    if path.count < 2 { let p = grid.heat.cellCenter(col: at.col, row: at.row); path = (0..<40).map { PathPoint(t: Double($0) * 0.25, position: [p.x + r(-0.05, 0.05), floorY + 1.3, p.y]) } }
    // The app's rule for the made-up source: the object the scan is surest about, storage first; in an empty room the far floor
    func rank(_ o: [String: Any]) -> Int { (["high": 0, "medium": 1, "low": 2][(o["confidence"] as! [String: Any]).keys.first!]!) * 2 + ((o["category"] as! [String: Any])["storage"] != nil ? 0 : 1) }
    let strength = [0.005, 0.0005, 0.05, 0.5][n(0, 3)]                      // the app uses the first; the others check stronger and weaker rooms
    var spot = SIMD3<Float>.zero
    if let o = objects.min(by: { rank($0) < rank($1) }) { let m = o["transform"] as! [Float]; spot = [m[12], m[13], m[14]] }
    else { let p = HeatMapBuilder.farSpot(in: [poly], from: P(path[0].position.x, path[0].position.z))!; spot = [p.x, floorY + 0.3, p.y] }
    return MadeRoom(kind: kind, json: json, path: path, source: RadiationSource(id: "s1", isotope: .cs137, activityCi: strength, position: spot), objects: objects.count)
}
func floorGrid(_ polys: [[P]], _ layout: RoomLayout) -> RouteGrid {
    var lo = polys[0][0], hi = lo; for p in polys.joined() { lo = simd_min(lo, p); hi = simd_max(hi, p) }
    let w = Int(((hi.x - lo.x) / 0.1).rounded(.up)), h = Int(((hi.y - lo.y) / 0.1).rounded(.up)), zero = [Float](repeating: 0, count: w * h)
    return RouteGrid(heat: HeatMapGrid(originX: lo.x, originZ: lo.y, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: zero, uncertainty: zero,
        inside: (0..<(w * h)).map { i in polys.contains { HeatMapBuilder.pointInPolygon(lo + P(Float(i % w) + 0.5, Float(i / w) + 0.5) * 0.1, $0) } }), room: layout)
}
func save(_ m: MadeRoom, to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: m.json, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("room.json"))
    try ("t,x,y,z\n" + m.path.map { String(format: "%.2f,%.4f,%.4f,%.4f", $0.t, $0.position.x, $0.position.y, $0.position.z) }.joined(separator: "\n")).write(to: folder.appendingPathComponent("scan_path.csv"), atomically: true, encoding: .utf8)
}

/// Plain Dijkstra, written apart from the app's route code: the shortest walk from every free floor square to `from`
func walkingMeters(from: P, _ f: FactInputs) -> (P) -> Float? {
    let g = floorGrid(f.floorOutlines, f.layout), h = g.heat
    guard let s = g.nearestFreeCell(to: from) else { return { _ in nil } }
    var d = [Float](repeating: .infinity, count: h.width * h.height), buckets: [[Int]] = [[s.row * h.width + s.col]]; d[buckets[0][0]] = 0
    var b = 0
    while b < buckets.count {
        var k = 0
        while k < buckets[b].count {
            let i = buckets[b][k]; k += 1
            guard Int(d[i] / 0.05) == b else { continue }
            for dx in -1...1 { for dy in -1...1 where dx != 0 || dy != 0 {
                let c = i % h.width + dx, r = i / h.width + dy
                guard c >= 0, r >= 0, c < h.width, r < h.height, g.isFree(c, r), dx == 0 || dy == 0 || (g.isFree(i % h.width, r) && g.isFree(c, i / h.width)) else { continue }
                let j = r * h.width + c, n = d[i] + (dx == 0 || dy == 0 ? 0.1 : 0.14142)
                if n < d[j] - 1e-4 { d[j] = n; let q = Int(n / 0.05); while buckets.count <= q { buckets.append([]) }; buckets[q].append(j) }
            } }
        }
        b += 1
    }
    // To a door: the best free square within 0.9 m of it with no wall in between, plus the rest of the way
    let walls = f.layout.wallSegmentsWithDoorways()
    return { p in
        var best: Float?
        for i in d.indices where d[i].isFinite {
            let c = h.cellCenter(col: i % h.width, row: i / h.width), rest = simd_distance(c, p)
            if rest < 0.9, d[i] + rest < best ?? .infinity, !walls.contains(where: { RoomLayout.intersection(c, p, $0.a, $0.b) != nil }),
               !f.layout.objects.contains(where: { o in (1...30).contains { o.contains(c + (p - c) * (Float($0) / 30), margin: -0.02) } }) { best = d[i] + rest }
        }
        return best
    }
}

extension RundownStep.Target { var isNone: Bool { if case .none = self { return true }; return false } }
struct Report { var stops = 0, stays = 0, robotSeen = 0, onMenu = 0, kind = "", bad: [String] = [], steps = 0, shown = 0, noSpot = 0, sourceOff: Float?, slowest = 0.0, whatIfs = 0, noPlan = false, atDoor = false, narrow = false, wayOut = false, tight = false, trained = false }

func test(_ seed: Int) -> Report {
    let m = make(seed); var rep = Report(kind: m.kind)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rooms_\(ProcessInfo.processInfo.processIdentifier)_\(seed)")
    defer { try? FileManager.default.removeItem(at: folder) }
    func bad(_ s: String) { rep.bad.append("\(m.kind) #\(seed): \(s)") }
    do {
        try save(m, to: folder)
        let layout = try RoomLayout.load(from: folder.appendingPathComponent("room.json")), detector = DetectorModel()
        let readings = SurveySimulator.simulate(path: try SurveyFiles.loadPath(from: folder.appendingPathComponent("scan_path.csv")), sources: [m.source], detector: detector, seed: UInt64(seed), transmission: { layout.transmission(from: $0, to: $1) })
        try SurveyFiles.writeReadings(readings, to: folder.appendingPathComponent("readings.csv"))
        var f = try FactInputs.load(from: folder)
        guard let heat = HeatMapBuilder.build(readings: readings, detector: detector, footprint: f.floorOutlines) else { bad("no heat map"); return rep }
        try SurveyFiles.writeJSON(heat, to: folder.appendingPathComponent("heatmap.json"))
        f = try FactInputs.load(from: folder)
        let peak = max(readings.map { detector.doseRateEstimate(counts: $0.counts) }.max() ?? 0, 1e-9), spots = GuideSpots(room: layout, floor: heat, peak: peak)
        let best = zip(heat.values, heat.inside).filter(\.1).map(\.0).max()!, walls = layout.wallSegmentsWithDoorways()
        // With and without a planned route, and without any readings at all
        var planned = f; let grid = RouteGrid(heat: heat, room: layout), door = f.start.flatMap { grid.doorIn(layout, near: $0) }, mission = f.start.flatMap { grid.planMission(entry: door ?? $0) }
        if let door {
            let c = grid.cell(of: door)!
            if !grid.isFree(c.col, c.row) { bad("the way in stands in something") }
            if !RoomAnswers.doorsOut(f).contains(where: { simd_distance(($0.door.a + $0.door.b) / 2, door) < 1.2 }) { bad("the way in isn't at a door that goes out") }
        }
        if let door, let hot = mission?.objective {
            // So weak that only the way counts. The container must not stand in that way itself, so a few spots are tried
            let floor = f.heat!, cells = floor.inside.indices.filter { floor.inside[$0] }, spots = stride(from: 0, to: cells.count, by: max(cells.count / 25, 1)).map { floor.cellCenter(col: cells[$0] % floor.width, row: cells[$0] / floor.width) }
            func reaches(_ from: SIMD2<Float>) -> Bool {
                spots.contains { c in
                    var job = RetrievalPlan(door: from, source: hot, sourceRateAt1m: 1, container: c); job.poleLength = 2
                    do { _ = try RetrievalSimulator.run(job, grid: grid, room: layout); return true } catch { return error as? RetrievalError == .cantReachContainer }
                }
            }
            if !reaches(door) {
                if RoomAnswers.doorsOut(f).contains(where: { reaches($0.inside) }) { bad("nobody fits from the way in to the hot spot, but from another door they do") } else { rep.narrow = true }
            }
        }
        rep.atDoor = door != nil
        if let mission { planned.route = RouteFile(plan: mission, settings: grid.settings, floorY: f.floorY, avoidedTags: []) }
        var plain = f; plain.heat = nil; plain.start = nil
        for (name, x) in [("fresh", f), ("planned", planned), ("no readings", plain)] {
            for q in RoomQuestion.allCases {
                let t0 = Date(), steps = RoomAnswers.answer(q, x); rep.slowest = max(rep.slowest, Date().timeIntervalSince(t0))
                if steps.isEmpty { bad("\(name) \(q): no answer") }
                for s in steps {
                    rep.steps += 1
                    if s.text.count > 290 { bad("\(name) \(q): too long, \(s.text.count) letters") }
                    if s.text.contains("µSv") && !s.text.contains("SIMULATED") { bad("\(name) \(q): a number without SIMULATED") }
                    if s.text.range(of: #"\bsafe\b|nan|inf\b|washerDryer|Optional|-\d"#, options: .regularExpression) != nil { bad("\(name) \(q): odd words: \(s.text)") }
                    if name == "no readings", s.text.contains("µSv") { bad("\(q): a radiation number without readings: \(s.text)") }
                    // What it points at, and where the robot stands
                    var thing: P?
                    switch s.target {
                    case .spot(let p): thing = p
                    case .objects(let ids):
                        if !ids.allSatisfy({ i in x.objects.contains { $0.id == i } }) { bad("\(q): an object that isn't there") }
                        if ids.count == 1, let o = x.objects.first(where: { $0.id == ids[0] }) { thing = P(o.center.x, o.center.z) }
                    default: break
                    }
                    let way = !s.way.isEmpty ? s.way : s.act == .walk ? RoomFacts.routePoints(x) : [], use = name == "no readings" ? GuideSpots(room: layout, floor: RoomAnswers.plainFloor(x.floorOutlines), peak: 0) : spots
                    if !way.isEmpty {
                        for (k, (a, b)) in zip(way, way.dropFirst()).enumerated() where walls.contains(where: { RoomLayout.intersection(a, b, $0.a, $0.b) != nil }) { bad("\(name) \(q): the way goes through a wall at step \(k + 1) of \(way.count - 1), \(a) to \(b), wall \(walls.first { RoomLayout.intersection(a, b, $0.a, $0.b) != nil }!)"); break }
                        if way.dropFirst().dropLast().contains(where: { p in layout.objects.contains { $0.contains(p, margin: -0.02) } }) { bad("\(name) \(q): the way goes through furniture") }
                        let walk = use.walk(way, shortOf: s.act == .walk ? way.last : nil)
                        if walk.contains(where: use.isHot) { bad("\(name) \(q): the robot walks on hot floor") }
                        if zip(walk, walk.dropFirst()).contains(where: { simd_distance($0, $1) > 0.25 }) { bad("\(name) \(q): the robot jumps") }
                    }
                    if s.target.isNone, let door = f.start {                // nothing to point at: they talk from near the way in
                        if let p = use.watchPoint(door, near: 0, eye: SIMD3(door.x + 6, 8, door.y + 6)) {
                            if use.isHot(p) || use.level(p) == nil || layout.objects.contains(where: { $0.contains(p) }) { bad("\(name) \(q): a bad place to talk from") }
                        } else { rep.onMenu += 1 }
                    }
                    if let thing, [.show, .hazard, .unidentified, .keepAway].contains(s.act) || (!way.isEmpty && use.walk(way, shortOf: s.act == .walk ? way.last : nil).isEmpty) {
                        for k in 0..<4 {                                    // you look from four sides, and from above
                            let a = Float(k) * .pi / 2 + 0.3, eye = SIMD3(thing.x + 9 * cos(a), 8, thing.y + 9 * sin(a))
                            rep.shown += 1
                            guard let p = use.watchPoint(thing, near: s.act == .keepAway ? GuideSpots.keepsAway : 0.8, eye: eye) else { rep.noSpot += 1; continue }
                            if use.isHot(p) { bad("\(name) \(q): the robot stands on hot floor") }
                            if !x.floorOutlines.contains(where: { HeatMapBuilder.pointInPolygon(p, $0) }) { bad("\(name) \(q): the robot stands off the floor") }
                            if layout.objects.contains(where: { $0.contains(p) }) { bad("\(name) \(q): the robot stands in furniture") }
                        }
                    }
                }
            }
        }
        // The presentation: every stop has a place to stand that sees it, and you walk there without crossing a wall
        for (name, var x) in [("planned", planned), ("no readings", plain)] {
            if let o = x.objects.last { var t = TagStore.newTag(at: o.center, anchorObjectId: o.id); t.label = "Valve"; t.note = "Close it before anyone goes in"; x.tags.append(t) }
            let use = name == "no readings" ? GuideSpots(room: layout, floor: RoomAnswers.plainFloor(x.floorOutlines), peak: 0) : spots
            let tour = TourGuide(spots: use, grid: RouteGrid(heat: use.floor!, room: layout)), steps = Presentation.steps(x)
            if !x.objects.isEmpty, !steps.contains(where: { $0.text.contains("Close it before") }) { bad("\(name) present: the note isn't a stop") }
            var at = f.start ?? RoomAnswers.nearestWayOut(x)?.way.first ?? tour.grid.heat.cellCenter(col: 0, row: 0)
            for s in steps {
                var thing: P?, h: Float = 0.3
                if case .spot(let p) = s.target { thing = p }
                if case .objects(let ids) = s.target, ids.count == 1, let o = x.objects.first(where: { $0.id == ids[0] }) { thing = P(o.center.x, o.center.z); h = o.center.y - x.floorY }
                guard let thing else { continue }
                rep.stops += 1
                guard let shot = tour.shot(of: thing, height: h, robotKeeps: s.act == .keepAway ? GuideSpots.keepsAway : 0.8, from: at) else { rep.stays += 1; continue }
                let p = shot.you
                if use.isHot(p) || shot.robot.map(use.isHot) == true { bad("\(name) present: you stand on hot floor") }
                if walls.contains(where: { w in RoomLayout.intersection(p, thing, w.a, w.b).map { simd_distance($0, thing) > 0.2 } ?? false }) { bad("\(name) present: a wall in the way") }
                let way = tour.way(from: at, to: p)
                if way.isEmpty { bad("\(name) present: no way there") }
                for (a, b) in zip(way, way.dropFirst()) where walls.contains(where: { RoomLayout.intersection(a, b, $0.a, $0.b) != nil }) { bad("\(name) present: you walk through a wall"); break }
                if let r = shot.robot {
                    rep.robotSeen += 1
                    if walls.contains(where: { RoomLayout.intersection(p, r, $0.a, $0.b) != nil }) { bad("\(name) present: a wall hides the robot") }
                    if TourGuide.angle(thing - p, r - p) > 0.45 { bad("\(name) present: the robot is out of the picture") }
                }
                at = p
            }
        }
        // The answers themselves, against separate math
        guard case .spot(let hot) = RoomAnswers.answer(.highest, f)[0].target else { bad("highest: points nowhere"); return rep }
        let i = Int((hot.y - heat.originZ) / 0.1) * heat.width + Int((hot.x - heat.originX) / 0.1)
        if heat.values[i] != best { bad("highest: not the highest square") }
        rep.sourceOff = simd_distance(hot, P(m.source.position.x, m.source.position.z))
        if m.objects > 0, !RoomAnswers.answer(.whatsHere, f)[0].text.hasPrefix("\(m.objects) object") { bad("what's here: wrong count") }
        if m.objects == 0, !RoomAnswers.answer(.whatsHere, f)[0].text.hasPrefix("No furniture") { bad("what's here: should be empty") }
        let area = abs(f.floorOutlines[0].indices.reduce(Float(0)) { let a = f.floorOutlines[0][$1], b = f.floorOutlines[0][($1 + 1) % f.floorOutlines[0].count]; return $0 + (a.x * b.y - b.x * a.y) / 2 })
        let said = RoomAnswers.answer(.howBig, f)[0].text.split(separator: " ")[1]
        if abs(Float(said)! - area) > 0.51 { bad("how big: said \(said), is \(area)") }
        // The nearest way out: outer doors only, by a separate shortest-walk search
        let meters = walkingMeters(from: hot, f), sides = f.floorOutlines[0].indices.map { Segment2D(a: f.floorOutlines[0][$0], b: f.floorOutlines[0][($0 + 1) % f.floorOutlines[0].count]) }
        let outer = layout.passages.filter { d in sides.contains { RouteGrid.distance(from: (d.a + d.b) / 2, to: $0) < 0.05 } }
        let reach = outer.compactMap { d in meters((d.a + d.b) / 2) }
        rep.wayOut = !outer.isEmpty
        if RoomAnswers.doorsOut(f).count != outer.count { bad("way out: found \(RoomAnswers.doorsOut(f).count) outer doors, there are \(outer.count)") }
        if let got = RoomAnswers.nearestWayOut(f) {
            if let short = reach.min(), abs(got.meters - short) > max(0.9, short * 0.12) { bad("way out: \(got.meters) m, the shortest is \(short) m") }
            if reach.isEmpty { bad("way out: a way where there is none") }
        } else if !reach.isEmpty { rep.narrow = true }                       // it says there's no clear way: honest, but check how often
        // Training: walking the app's own way must finish the job and cost what the app says; standing around must cost more
        if let job = TrainingJob.make(f, room: layout, speed: 1.4) {
            rep.trained = true
            func rate(_ p: P) -> Double { grid.cell(of: p).map { Double(heat.values[$0.row * heat.width + $0.col]) * job.scale } ?? 0 }
            func walk(pause: Double) -> TrainingRun {
                var run = TrainingRun(), at = job.way[0], paused = false; let dt = 1.0 / 60
                for next in job.way {
                    while simd_distance(at, next) > 0.001 {
                        let d = simd_distance(at, next), s = min(Float(1.4 * dt), d)
                        at += (next - at) / d * s
                        let turned = run.step(at: at, rate: rate(at), seconds: Double(s) / 1.4, job: job)
                        if turned, run.phase == .out { return run }
                        if turned, !paused { paused = true; for _ in 0..<Int(pause / dt) { _ = run.step(at: at, rate: rate(at), seconds: dt, job: job) } }
                    }
                }
                return run
            }
            let good = walk(pause: 0), slow = walk(pause: 60)
            if good.phase != .out { bad("training: the app's own way doesn't finish the job (\(good.phase))") }
            // It ends an arm's length early at both ends, so a bit less is right, more isn't
            if good.dose > job.wayDose * 1.1 + 0.01 { bad("training: the app's way costs \(good.dose), it says \(job.wayDose)") }
            if slow.dose <= good.dose || !(slow.dose <= job.wayDose * 1.2 || slow.review(job, guess: nil, before: nil).contains("stood still")) { bad("training: a minute of standing isn't noticed") }
            for text in [good.review(job, guess: job.hottest, before: nil), slow.review(job, guess: job.start, before: good.dose)] where !text.contains("SIMULATED") || text.range(of: #"\bsafe\b|pass|nan|inf\b|-\d"#, options: .regularExpression) != nil { bad("training: odd words: \(text)") }
            let steps = zip(job.way, job.way.dropFirst())
            if steps.contains(where: { a, b in walls.contains { RoomLayout.intersection(a, b, $0.a, $0.b) != nil } }) { bad("training: the way goes through a wall") }
            var still = TrainingRun(); for _ in 0..<600 { _ = still.step(at: job.start, rate: 500, seconds: 0.1, job: job) }
            if still.dose != 0 { bad("training: dose before the first step") }
        }
        else {                                                              // only right when nothing you can reach is more than a step or two away
            let from = grid.nearestFreeCell(to: door ?? f.start!)!, far = grid.walkingMeters(from: from)
            let farthest = f.objects.compactMap { o in far.indices.filter { i in
                let p = heat.cellCenter(col: i % heat.width, row: i / heat.width)
                return far[i].isFinite && o.distance(to: p) <= TrainingJob.arm && layout.wallsCrossed(from: p, to: P(o.center.x, o.center.z)) == 0
            }.map { far[$0] }.min() }.max() ?? 0
            if farthest > 1.6 { bad("training: no job, but an object is a \(farthest) m walk away") }
        }
        // What if: the plan's door, hot spot and a container somewhere
        if seed % 3 == 0, let mission {
            let sim = RouteGrid(heat: heat, room: layout, settings: { var s = RouterSettings(); s.doseLimitMicroSv = 1000; return s }())
            func plan(_ c: P) -> RetrievalPlan { RetrievalPlan(door: mission.entry, source: mission.objective, sourceRateAt1m: 120 * 2900, container: c) }
            let free = sim.reachable(from: sim.nearestFreeCell(to: mission.entry)!), all = free.indices.filter { free[$0] }.map { heat.cellCenter(col: $0 % heat.width, row: $0 / heat.width) }
            var rng = SeededGenerator(seed: UInt64(seed)), found: (RetrievalPlan, RetrievalRun)?
            for _ in 0..<25 where found == nil { let p = plan(all.randomElement(using: &rng)!); if let x = try? RetrievalSimulator.run(p, grid: sim, room: layout) { found = (p, x) } }
            if let (p, now) = found {
                for q in WhatIf.allCases {
                    guard let c = q.change(p, speed: 0.5) else { continue }
                    var s = sim.settings; s.walkingSpeed = c.speed
                    guard let then = try? RetrievalSimulator.run(c.plan, grid: RouteGrid(heat: heat, room: layout, settings: s), room: layout) else { continue }      // the app says why it can't
                    rep.whatIfs += 1
                    let words = WhatIf.verdict(now, then)
                    if now.problem == nil && then.problem != nil && !words.contains("breaks") { bad("what if \(q): it breaks, but says \(words)") }
                    if then.highestDose.isNaN || then.highestDose <= 0 { bad("what if \(q): dose \(then.highestDose)") }
                    if q == .strongerSource, abs(then.crewDose / now.crewDose - 2) > 0.05 { bad("what if twice as strong: \(now.crewDose) -> \(then.crewDose)") }
                    if q == .slowPickUp || q == .slowWalking, then.crewDose < now.crewDose * 0.999 { bad("what if \(q): less dose") }
                    if q == .morePeople, then.highestDose > now.highestDose * 1.001 { bad("one more person: the highest dose goes up") }
                }
            } else { rep.noPlan = true }
        }
    } catch { bad("\(error)") }
    return rep
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--write" {
    for s in args.dropFirst(2).compactMap(Int.init) { let m = make(s); try save(m, to: URL(fileURLWithPath: args[1]).appendingPathComponent("made_\(m.kind.replacingOccurrences(of: " ", with: "_"))_\(s)")); print(m.kind, m.objects, "objects") }
    exit(0)
}
let count = args.first.flatMap(Int.init) ?? 90, first = args.dropFirst().first.flatMap(Int.init) ?? 0
var reports = [Report?](repeating: nil, count: count); let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: count) { i in let r = test(first + i); lock.withLock { reports[i] = r } }
let all = reports.compactMap { $0 }, problems = all.flatMap(\.bad)
print("routes start at a door in \(all.filter(\.atDoor).count) of the \(all.filter(\.wayOut).count) rooms that have one going out; too tight for a person from every door: \(all.filter(\.narrow).count)")
print("rooms with a job to practice: \(all.filter(\.trained).count) of \(all.count)")
print("room type    rooms  answers  problems  robot has no spot  way out  hottest vs source (typical)")
for (kind, list) in Dictionary(grouping: all, by: \.kind).sorted(by: { $0.key < $1.key }) {
    let off = list.compactMap(\.sourceOff).sorted(), shown = list.reduce(0) { $0 + $1.shown }
    print(kind.padding(toLength: 11, withPad: " ", startingAt: 0), String(format: "%6d %8d %9d %12d of %-5d %3d of %-3d %8.1f m", list.count, list.reduce(0) { $0 + $1.steps }, list.reduce(0) { $0 + $1.bad.count }, list.reduce(0) { $0 + $1.noSpot }, shown,
          list.filter { $0.wayOut && !$0.tight }.count, list.filter(\.wayOut).count, off[off.count / 2]))
}
print("what-ifs worked out: \(all.reduce(0) { $0 + $1.whatIfs }), rooms with no spot for the container: \(all.filter(\.noPlan).count), talks from the menu, no place to stand: \(all.reduce(0) { $0 + $1.onMenu }), a way out exists but it says none is clear: \(all.filter(\.tight).count), slowest answer: \(String(format: "%.2f", all.map(\.slowest).max()!)) s")
// The same problem in several rooms is one line
let stops = all.reduce(0) { $0 + $1.stops }, stays = all.reduce(0) { $0 + $1.stays }
print("presentation stops: \(stops), no better place so you stay: \(stays), the robot and the thing fit in one picture at \(all.reduce(0) { $0 + $1.robotSeen }) of the other \(stops - stays)")
for (what, list) in Dictionary(grouping: problems, by: { String($0.split(separator: ":", maxSplits: 1)[1]).replacingOccurrences(of: #"[0-9.]+"#, with: "N", options: .regularExpression) }).sorted(by: { $0.value.count > $1.value.count }).prefix(30) {
    print("FAIL x\(list.count)\(what)   e.g. \(list[0])")
}
print(problems.isEmpty ? "ALL PASS" : "\(problems.count) FAILED")
exit(problems.isEmpty ? 0 : 1)
