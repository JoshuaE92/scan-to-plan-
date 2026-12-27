// Tests SourceRetrieval.swift on the Mac, in the mini hospital. Usage: tools/tests/run_retrieval_selftest.sh   (--json prints runs for a preview)
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "   [\(detail)]"))
    if !ok { failed += 1 }
}
func f(_ v: Double, _ places: Int = 1) -> String { String(format: "%.\(places)f", v) }
func p2(_ v: Any?) -> SIMD2<Float> { let a = (v as! [NSNumber]).map(\.floatValue); return SIMD2(a[0], a[1]) }

let folder = URL(fileURLWithPath: "data/mini_hospital")
let room = try! RoomLayout.load(from: folder.appendingPathComponent("room.json"))
let story = try! JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("scenario.json"))) as! [String: Any]
extension RetrievalRun { var totalDose0: Double { people[0].totalDose } }
let strength = 0.29 * (story["source_activity_Ci"] as! NSNumber).doubleValue * 10_000          // uSv/h at 1 m
let door = p2(story["door"]), source = p2(story["source"]), farSpot = p2(story["container"]), nearSpot = SIMD2<Float>(13.25, 5.75), cornerSpot = SIMD2<Float>(14.8, 6.5)

func makeGrid(_ room: RoomLayout, limit: Double = 1000, speed: Double = 0.5) -> RouteGrid {
    let w = 180, h = 120
    let heat = HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: [Float](repeating: 0, count: w * h),
                           uncertainty: [Float](repeating: 0, count: w * h), inside: [Bool](repeating: true, count: w * h))
    var s = RouterSettings(); s.doseLimitMicroSv = limit; s.walkingSpeed = speed
    return RouteGrid(heat: heat, room: room, settings: s)
}
let grid = makeGrid(room)
func plan(_ container: SIMD2<Float>) -> RetrievalPlan { RetrievalPlan(door: door, source: source, sourceRateAt1m: strength, container: container) }

// Preview mode: one request per line {"x","z","crew","pick","put"} -> one line of JSON back
if CommandLine.arguments.contains("--serve") {
    func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    func r(_ v: Float) -> Double { r(Double(v)) }
    func say(_ o: [String: Any]) { print(String(data: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), encoding: .utf8)!); fflush(stdout) }
    say(["walls": room.wallSegmentsWithDoorways().map { [r($0.a.x), r($0.a.y), r($0.b.x), r($0.b.y)] }, "source": [r(source.x), r(source.y)], "limit": 1000, "curies": story["source_activity_Ci"]!, "steps": RetrievalStep.allCases.map(\.rawValue),
         "objects": room.objects.map { [r($0.center.x), r($0.center.y), r($0.halfWidth), r($0.halfDepth)] }, "rooms": story["rooms"]!, "container": [r(farSpot.x), r(farSpot.y)]])
    while let line = readLine() {
        guard let q = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Double], let x = q["x"], let z = q["z"], let crew = q["crew"], let pick = q["pick"], let put = q["put"],
              let c = grid.cell(of: SIMD2(Float(x), Float(z))), grid.isFree(c.col, c.row) else { say(["error": "The container can't stand there."]); continue }
        var p = plan(SIMD2(Float(x), Float(z))); p.pickUpSeconds = min(max(pick, 1), 300); p.putAwaySeconds = min(max(put, 1), 300)
        p.crew = min(max(Int(crew), 1), 4); p.poleLength = Float(min(max(q["pole"] ?? 2, 1), 4))
        let floor = makeGrid(room, speed: min(max(q["speed"] ?? 0.5, 0.2), 2))
        do {
            let x = try RetrievalSimulator.run(p, grid: floor, room: room)
            var o: [String: Any] = ["carry": r(x.carryMeters), "highest": r(x.highestDose), "crewDose": r(x.crewDose), "end": r(x.duration), "margin": r(min(x.margin, 99)), "placing": r(x.placingDose), "placeSeconds": p.placeContainerSeconds,
                "src": x.source.map { [r($0.time), r($0.position.x), r($0.position.y), $0.inContainer ? 1 : 0] },
                "people": x.people.map { m -> [String: Any] in ["dose": r(m.totalDose), "parts": RetrievalStep.allCases.map { r(m.doseByStep[$0] ?? 0) },
                    "k": m.keyframes.map { [r($0.time), r($0.position.x), r($0.position.y), r($0.dose), Double(RetrievalStep.allCases.firstIndex(of: $0.step)!)] }] }]
            if let b = x.problem {
                o["bad"] = ["t": r(b.time), "text": b.message, "person": b.person] as [String: Any]
                o["fixes"] = RetrievalSimulator.fixes(p, grid: floor, room: room).map { f -> [String: Any] in
                    ["title": f.title, "highest": r(f.highestDose), "crewDose": r(f.crewDose), "x": r(f.plan.container.x), "z": r(f.plan.container.y), "crew": f.plan.crew, "pick": f.plan.pickUpSeconds, "put": f.plan.putAwaySeconds, "pole": r(f.plan.poleLength)] }
            }
            say(o)
        } catch { say(["error": (error as! RetrievalError).rawValue]) }
    }
    exit(0)
}

// ---- 1. The mini hospital loads like a scan
check("hospital loads: 11 walls, 8 doors, 17 objects, one 18 x 12 m floor", room.walls.count == 11 && room.passages.count == 8 && room.objects.count == 17
      && room.floors.count == 1 && abs(room.floors[0].halfWidth - 9) < 1e-4 && abs(room.floors[0].halfDepth - 6) < 1e-4, "\(room.walls.count), \(room.passages.count), \(room.objects.count)")
let everyRoom = grid.reachable(from: grid.nearestFreeCell(to: door)!)
check("every room can be walked to from the front door", (story["rooms"] as! [[String: Any]]).allSatisfy { let c = grid.nearestFreeCell(to: p2($0["at"]))!; return everyRoom[c.row * grid.width + c.col] })

// ---- 2. The story, one person
let t0 = Date()
let far = try! RetrievalSimulator.run(plan(farSpot), grid: grid, room: room), one = far.people[0]
let took = Date().timeIntervalSince(t0)
let near = try! RetrievalSimulator.run(plan(nearSpot), grid: grid, room: room)
check("container by the front door: breaks while carrying", far.problem?.overStep == .carrying, far.problem?.message ?? "no problem")
check("container across from the room's doorway: works", near.problem == nil && near.highestDose < 1000, "\(f(near.highestDose)) uSv")
let corner = try! RetrievalSimulator.run(plan(cornerSpot), grid: grid, room: room)
check("container around the corner: they walk a little farther so they can stand farther from it (was 105.4% of the limit)", corner.highestDose < 1054, "\(f(corner.highestDose)) uSv")

func at(_ x: RetrievalPerson, _ t: Double) -> RetrievalKeyframe {
    guard let n = x.keyframes.firstIndex(where: { $0.time > t }), n > 0 else { return t <= 0 ? x.keyframes[0] : x.keyframes.last! }
    let a = x.keyframes[n - 1], b = x.keyframes[n], g = (t - a.time) / (b.time - a.time)
    return RetrievalKeyframe(time: t, position: a.position + (b.position - a.position) * Float(g), dose: a.dose + (b.dose - a.dose) * g, step: a.step)
}
func sourceAt(_ x: RetrievalRun, _ t: Double) -> SIMD2<Float> {
    guard let n = x.source.firstIndex(where: { $0.time > t }), n > 0 else { return t <= 0 ? x.source[0].position : x.source.last!.position }
    let a = x.source[n - 1], b = x.source[n]
    return a.position + (b.position - a.position) * Float((t - a.time) / (b.time - a.time))
}
let handling: Set<RetrievalStep> = [.pickingUp, .grabbing, .carrying, .settingDown, .puttingAway]
/// Rules every run must follow, whatever the crew
func rules(_ name: String, _ x: RetrievalRun, _ container: SIMD2<Float>) {
    let jumps = zip(x.source, x.source.dropFirst()).contains { simd_distance($0.position, $1.position) > 1.75 * Float($1.time - $0.time) + 0.08 }
    var worst = 0.0, two = false, strayed = 0.0, through = 0.0
    for p in x.people { worst = max(worst, abs(p.doseByStep.values.reduce(0, +) - p.totalDose)) }
    // Dose worked out again from scratch: small time steps, distance from the person to the source, walls
    var again = [Double](repeating: 0, count: x.people.count)
    let dt = 0.02, closed = strength * pow(0.5, 0.05 / 0.007)
    for i in 0..<Int(x.duration / dt) {
        let t = (Double(i) + 0.5) * dt, s = sourceAt(x, t), away = t > x.source.last!.time
        let now = x.people.map { at($0, t) }
        if now.filter({ handling.contains($0.step) }).count > 1 { two = true }
        for (k, n) in now.enumerated() where n.step != .out {
            let d = max(Double(simd_distance(n.position, s)), 0.3), free = [.carrying, .puttingAway, .grabbing, .settingDown].contains(n.step)
            if n.step == .carrying { strayed = max(strayed, abs(d - 2)) }
            if n.step == .carrying || n.step == .puttingAway { if room.wallSegmentsWithDoorways().contains(where: { RoomLayout.intersection(n.position, s, $0.a, $0.b) != nil }) { through += dt } }
            again[k] += (away ? closed : strength) * (free ? 1 : room.transmission(from: SIMD3(s.x, 1, s.y), to: SIMD3(n.position.x, 1, n.position.y))) / (d * d) / 3600 * dt
        }
    }
    let closest = x.people.flatMap { p in stride(from: 0.0, to: x.source.last!.time, by: 0.02).map { simd_distance(at(p, $0).position, sourceAt(x, $0)) } }.min()!
    check("\(name): the source never comes closer than 0.9 m to anyone", closest > 0.9, "\(f(Double(closest), 2)) m")
    let off = zip(again, x.people).map { abs($0 - $1.totalDose) }.max()!
    check("\(name): dose worked out again from positions agrees within 1% of the limit", off < 10, "off by \(f(off, 2))")
    check("\(name): time and dose never go back, parts add up", worst < 1e-6 && x.people.allSatisfy { zip($0.keyframes, $0.keyframes.dropFirst()).allSatisfy { $1.time >= $0.time && $1.dose >= $0.dose - 1e-9 } })
    check("\(name): one person at the source at a time, always a pole's length away while carrying", !two && strayed < 0.1, "two at once: \(two), pole off by \(f(strayed, 3)) m")
    check("\(name): the pole never goes through a wall while carrying or putting it away", through < 0.2, "\(f(through, 2)) s")
    check("\(name): the source never jumps and ends in the container", !jumps && x.source.last!.position == container && x.source.last!.inContainer)
    check("\(name): everyone ends at the door and nobody walks through walls or furniture", x.people.allSatisfy { simd_distance($0.keyframes.last!.position, door) < 0.2
          && $0.keyframes.allSatisfy { let c = grid.cell(of: $0.position)!; return grid.isFree(c.col, c.row) } })
}
rules("1 person, far", far, farSpot); rules("1 person, near", near, nearSpot); rules("1 person, corner", corner, cornerSpot)

// ---- 3. By hand: 120 Ci x 0.29 = 348000 uSv/h at 1 m, a quarter of that at 2 m = 8700 uSv/h = 24.167 uSv every second
let each = 348000.0 / 4 / 3600
let carried = one.keyframes.first { $0.step == .puttingAway }!.time - one.keyframes.first { $0.step == .carrying }!.time
check("carrying = seconds x 24.2 uSv/s, and swinging the pole adds little to the walk", abs(one.doseByStep[.carrying]! - carried * each) < 0.01 && carried >= far.carryMeters / 0.5 - 0.01 && carried < far.carryMeters / 0.5 + 6,
      "\(f(far.carryMeters)) m, \(f(carried)) s, \(f(one.doseByStep[.carrying]!)) uSv")
let reached = Double(simd_distance(one.keyframes.last { $0.step == .puttingAway }!.position, farSpot))
check("putting it away = 10 s, between the rate at 2 m and at the distance they end up", one.doseByStep[.puttingAway]! >= 10 * each - 1e-6 && one.doseByStep[.puttingAway]! <= 10 * each * 4 / (reached * reached), "ends \(f(reached, 2)) m away")
let stood = one.keyframes.first { $0.step == .pickingUp }!, gap = Double(simd_distance(stood.position, source))
check("picking up = 15 s at the distance they stand", abs(one.doseByStep[.pickingUp]! - 15 * 348000 / (gap * gap) / 3600) < 0.01 && gap <= 2 && gap > 1.8, "\(f(gap, 2)) m away")
check("walking out past the closed container costs little", one.doseByStep[.walkingOut]! < 10, f(one.doseByStep[.walkingOut]!, 2))
let b = far.problem!
check("the moment they would go over is where the dose reaches the limit", abs(at(one, b.overTime).dose - 1000) < 1e-6, "\(f(b.overTime)) s")
// The way back, worked out separately: least-dose walk from there to the door with the source left where it was set down
func stopNow(_ x: RetrievalRun, _ t: Double) -> Double {
    let me = at(x.people[0], t), s = sourceAt(x, t), w = 180, h = 120
    let values = (0..<(w * h)).map { i -> Float in let c = grid.heat.cellCenter(col: i % w, row: i / w); let d = max(Double(simd_distance(c, s)), 0.3)
        return Float(strength * room.transmission(from: SIMD3(s.x, 1, s.y), to: SIMD3(c.x, 1, c.y)) / (d * d)) }
    let map = RouteGrid(heat: HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: values, uncertainty: [Float](repeating: 0, count: w * h),
                                          inside: [Bool](repeating: true, count: w * h)), room: room, settings: grid.settings)
    let path = map.findPath(from: map.nearestFreeCell(to: me.position)!, to: map.nearestFreeCell(to: door)!)!
    return me.dose + 3 * strength / Double(simd_distance_squared(me.position, s)) / 3600 + map.dose(of: path).dose
}
check("turning back when it pauses still fits; 1.5 s later it doesn't", stopNow(far, b.time) <= 1000 && stopNow(far, b.time + 1.5) > 1000 && b.time < b.overTime,
      "pauses at \(f(b.time)) s: \(f(stopNow(far, b.time))), later: \(f(stopNow(far, b.time + 1.5)))")

// ---- 4. What changes the answer
var long = plan(farSpot); long.poleLength = 4
let longer = try! RetrievalSimulator.run(long, grid: grid, room: room)
check("a pole twice as long: carrying costs far less, a quarter or more", { let q = longer.people[0].doseByStep[.carrying]! / longer.carryMeters / (one.doseByStep[.carrying]! / far.carryMeters); return q >= 0.2 && q < 0.5 }() && longer.problem == nil, "\(f(longer.highestDose)) uSv")
check("the longest carry that fits sits between the two spots", near.carryMeters < far.longestCarryMeters && far.longestCarryMeters < far.carryMeters, "\(f(near.carryMeters)) < \(f(far.longestCarryMeters)) < \(f(far.carryMeters)) m")
var strong = plan(nearSpot); strong.sourceRateAt1m *= 10
let hot = try! RetrievalSimulator.run(strong, grid: grid, room: room)
check("10x stronger: they should not go in, and no container spot fixes it", hot.problem != nil && hot.longestCarryMeters == 0, hot.problem?.message ?? "")
var shut = room
let t = shut.passages.firstIndex { simd_distance(($0.a + $0.b) / 2, SIMD2(13.2, 7.2)) < 0.1 }!
shut.passages.remove(at: t); shut.gaps.remove(at: t)
var why = ""
do { _ = try RetrievalSimulator.run(plan(farSpot), grid: makeGrid(shut), room: shut) } catch { why = (error as! RetrievalError).rawValue }
check("treatment room door blocked: says it can't get there", why == RetrievalError.cantReachSource.rawValue, why)
check("quick enough for one person (under half a second here)", took < 0.5, "\(f(took * 1000, 0)) ms")

// ---- 5. A crew
let t1 = Date()
let crews = (1...4).map { n -> RetrievalRun in var p = plan(farSpot); p.crew = n; return try! RetrievalSimulator.run(p, grid: grid, room: room) }
let tookCrew = Date().timeIntervalSince(t1)
check("quick enough for crews of 1 to 4 (under 2 seconds here)", tookCrew < 2, "\(f(tookCrew * 1000, 0)) ms")
let two = crews[1]
check("far spot: 1 person fails, 2 fit, and extra people are not used", crews[0].problem != nil && two.problem == nil && crews.map(\.people.count) == [1, 2, 2, 2])
var easy = plan(nearSpot); easy.crew = 4
check("near spot with 4 available: only 1 goes in", try! RetrievalSimulator.run(easy, grid: grid, room: room).people.count == 1)
check("the crew together takes more than one person alone", two.crewDose > far.crewDose, "\(f(two.crewDose)) vs \(f(far.crewDose))")
rules("2 people, far", two, farSpot)
check("person 2 walks in when person 1 leaves the source", abs(two.people[1].keyframes.first { $0.step == .walkingIn }!.time - two.people[0].keyframes.first { $0.step == .walkingOut }!.time) < 1e-6)
// Harder job, so 2, 3 and 4 people really get used
let hardGrid = makeGrid(room, limit: 300)
let hard = (1...4).map { n -> RetrievalRun in var p = plan(farSpot); p.crew = n; return try! RetrievalSimulator.run(p, grid: hardGrid, room: room) }
check("low limit: everyone is used and more people never raises the highest dose", hard.map(\.people.count) == [1, 2, 3, 4] && zip(hard, hard.dropFirst()).allSatisfy { $1.highestDose <= $0.highestDose + 0.01 }, hard.map { f($0.highestDose) }.joined(separator: " "))
check("waiting costs dose", hard[3].people[3].doseByStep[.waiting]! > 1, f(hard[3].people[3].doseByStep[.waiting]!))
rules("3 people, low limit", hard[2], farSpot); rules("4 people, low limit", hard[3], farSpot)
var slow = plan(nearSpot); slow.pickUpSeconds = 60; slow.crew = 3
let shared = try! RetrievalSimulator.run(slow, grid: grid, room: room)
check("a 60 s pick-up gets shared, and the shares add up to 60 s", shared.people.filter { ($0.doseByStep[.pickingUp] ?? 0) > 0 }.count > 1
      && abs(shared.people.reduce(0) { $0 + ($1.doseByStep[.pickingUp] ?? 0) } - 4 * near.people[0].doseByStep[.pickingUp]!) < 1e-6, shared.people.map { f($0.totalDose) }.joined(separator: " "))
rules("60 s pick-up", shared, nearSpot)

// ---- 6. What the critic found (Dec 25)
let slower = (15...45).map { s -> Double in var p = plan(farSpot); p.pickUpSeconds = Double(s); p.crew = 2; return try! RetrievalSimulator.run(p, grid: makeGrid(room, limit: 100), room: room).highestDose }
check("a slower pick-up never gives a lower dose (was 109.7 at 31 s, 106.0 at 33 s)", zip(slower, slower.dropFirst()).allSatisfy { $1 >= $0 - 0.5 })
func refused(_ c: SIMD2<Float>) -> Bool { do { _ = try RetrievalSimulator.run(plan(c), grid: grid, room: room); return false } catch { return (error as! RetrievalError) == .containerSpotTooHot } }
check("container on top of or right beside the source: refused, too hot to put it there", refused(source) && refused(source + SIMD2(-0.6, 0)) && !refused(nearSpot))
let standingDose = strength * room.transmission(from: SIMD3(source.x, 1, source.y), to: SIMD3(nearSpot.x, 1, nearSpot.y)) / Double(simd_distance_squared(source, nearSpot)) / 30
check("placing dose: 2 minutes at the container spot by hand, plus the walk there and back", near.placingDose > standingDose && near.placingDose < standingDose * 2, "\(f(standingDose)) standing, \(f(near.placingDose)) with the walk")
check("whoever places the container counts as someone too", near.mostAnyone == max(near.highestDose, near.placingDose) && near.totalDose >= near.crewDose + near.placingDose * 0.999)
do { // thinner walls can never make a job easier: every container spot, one and two people
    var worse = 0, tried = 0
    let heat = grid.heat
    let cells = heat.inside.indices.filter { heat.inside[$0] }
    for i in stride(from: 0, to: cells.count, by: max(cells.count / 60, 1)) { for crew in [1, 2] {
        var p = plan(heat.cellCenter(col: cells[i] % heat.width, row: cells[i] / heat.width)); p.crew = crew
        var q = p; q.thinWalls = true
        guard let a = try? RetrievalSimulator.run(p, grid: grid, room: room), let b = try? RetrievalSimulator.run(q, grid: grid, room: room) else { continue }
        tried += 1
        if (a.problem != nil && b.problem == nil) || (a.problem == nil && b.problem == nil && a.mostAnyone > b.mostAnyone * 1.001) { worse += 1 }
    } }
    check("concrete walls are never worse than thin ones, wherever the container goes", worse == 0 && tried >= 10, "\(worse) of \(tried)")
}
do { var p = plan(farSpot); p.thinWalls = true; let thin = try! RetrievalSimulator.run(p, grid: grid, room: room), thick = try! RetrievalSimulator.run(plan(farSpot), grid: grid, room: room)
    check("thin walls never give less dose", thin.placingDose >= thick.placingDose * 0.999, "\(f(thick.placingDose)) -> \(f(thin.placingDose))") }
var worst = 0.0, at0 = SIMD2<Float>(0, 0), last: Double?
for i in 0..<60 {                                                      // slide the container along the hall, 4 cm at a time
    let c = SIMD2<Float>(8 + Float(i) * 0.04, 5.75), d = (try? RetrievalSimulator.run(plan(c), grid: grid, room: room))?.highestDose
    if let d, let last, abs(d - last) > worst { worst = abs(d - last); at0 = c }
    last = d
}
check("moving the container 4 cm never changes the dose by more than 5% of the limit (along the hall)", worst < 50, "\(f(worst)) at x \(f(Double(at0.x), 2))")
let fixes = RetrievalSimulator.fixes(plan(farSpot), grid: grid, room: room)
check("fixes: distance first, people last, and every one really fits", fixes.first?.title == "Move the container closer" && fixes.last?.title == "Use 2 people"
      && fixes.allSatisfy { let x = try! RetrievalSimulator.run($0.plan, grid: grid, room: room); return x.problem == nil && abs(x.highestDose - $0.highestDose) < 1e-6 }, fixes.map(\.title).joined(separator: ", "))
check("the suggested container spot stands clear of walls and leaves 10% to spare", room.wallSegmentsWithDoorways().allSatisfy { RouteGrid.distance(from: fixes[0].plan.container, to: $0) >= 0.5 } && fixes[0].highestDose <= 1000 / 1.1 + 0.01)
check("people keep 0.25 m from walls and furniture", ([far, two, near] + hard + [shared]).allSatisfy { $0.people.allSatisfy { $0.keyframes.allSatisfy { k in
    room.wallSegmentsWithDoorways().allSatisfy { RouteGrid.distance(from: k.position, to: $0) >= 0.249 } && !room.objects.contains { $0.contains(k.position, margin: 0.249) } } } })
check("a fix shows the full cost, with putting the container there", fixes.allSatisfy { abs($0.totalDose - (try! RetrievalSimulator.run($0.plan, grid: grid, room: room)).totalDose) < 1e-6 } && fixes[0].totalDose > fixes[0].crewDose + 1)
check("only people raises the crew's total", fixes.dropLast().allSatisfy { $0.crewDose < far.crewDose } && fixes.last!.crewDose > far.crewDose)
var margin = plan(nearSpot); margin.sourceRateAt1m *= 1 + near.margin * 0.99
var past = margin; past.sourceRateAt1m = strength * (1 + near.margin * 1.01)
check("the margin is right: just under it fits, just over doesn't", try! RetrievalSimulator.run(margin, grid: grid, room: room).problem == nil && RetrievalSimulator.run(past, grid: grid, room: room).problem != nil, "\(f(near.margin * 100))%")

// ---- 7. What the engineer found (Dec 25): checked over many container spots and poles, not just three
do {
    struct Bad { var over = 0, close = 0, fast = 0, walled = 0, poked = 0, runs = 0; var worst = 0.0 }
    var spots: [SIMD2<Float>] = []
    for i in 0..<34 { for j in 0..<22 { spots.append(SIMD2(0.6 + Float(i) * 0.51, 0.6 + Float(j) * 0.51)) } }
    nonisolated(unsafe) var bad = Bad(); let lock = NSLock(), hall = room.wallSegmentsWithDoorways()
    DispatchQueue.concurrentPerform(iterations: spots.count) { n in
        guard let c = grid.cell(of: spots[n]), grid.isFree(c.col, c.row) else { return }
        var p = plan(spots[n]); p.poleLength = [1.5, 2, 3, 4][n % 4]
        guard let x = try? RetrievalSimulator.run(p, grid: grid, room: room) else { return }
        var mine = Bad(); mine.runs = 1
        let who = x.people[0], dt = 0.05, closed = strength * pow(0.5, 0.05 / 0.007); var sum = 0.0, through = 0.0, poking = 0.0, before = sourceAt(x, 0), near = Float.infinity, quick: Float = 0
        for i in 1...Int(x.duration / dt) {
            let t = Double(i) * dt, s = sourceAt(x, t), q = at(who, t), away = t > x.source.last!.time, d = simd_distance(q.position, s), free = [.carrying, .puttingAway].contains(q.step)
            sum += (away ? closed : strength) * (free ? 1 : room.transmission(from: SIMD3(s.x, 1, s.y), to: SIMD3(q.position.x, 1, q.position.y))) / Double(d * d) / 3600 * dt
            if !away { near = min(near, d); quick = max(quick, simd_distance(s, before) / Float(dt)) }
            if free, hall.contains(where: { RoomLayout.intersection(q.position, s, $0.a, $0.b) != nil }) { through += dt }
            if free {                       // the pole in 3D, from the hands to the source
                let last = x.source.last!.time, top = RetrievalRun.carryHeight(at: t, in: room) { let u = min(max($0, 0), last - 0.01); return (at(who, u).position, sourceAt(x, u)) }
                if room.objects.contains(where: { o in (1...20).contains { let g = Float($0) / 20; return o.contains(q.position + (s - q.position) * g, margin: -0.03) && 1 - g + top * g < o.top } }) { poking += dt }
            }
            before = s
        }
        if x.problem == nil, sum > 1010 { mine.over = 1 }; if near < 0.85 { mine.close = 1 }; if quick > 6 { mine.fast = 1 }; if through > 0.3 { mine.walled = 1 }; if poking > 0.1 { mine.poked = 1 }
        mine.worst = abs(sum - x.totalDose0)
        if mine.walled == 1 { print("      wall", spots[n], p.poleLength, f(through, 2)) }
        lock.lock(); bad.over += mine.over; bad.close += mine.close; bad.fast += mine.fast; bad.walled += mine.walled; bad.poked += mine.poked; bad.runs += 1; bad.worst = max(bad.worst, mine.worst / x.totalDose0); lock.unlock()
    }
    check("\(bad.runs) container spots, 4 poles: never says it works when the played positions go over", bad.over == 0 && bad.runs > 200, "\(bad.over), dose off by \(f(bad.worst * 100))% at most")
    check("same spots: never closer than 0.85 m, never teleports, never through a wall", bad.close + bad.fast + bad.walled == 0, "close \(bad.close), fast \(bad.fast), wall \(bad.walled)")
    check("same spots: the pole and the source never go through a bed or other furniture", bad.poked == 0, "\(bad.poked) of \(bad.runs)")
}
func turnedDown(_ c: SIMD2<Float>) -> Bool { do { _ = try RetrievalSimulator.run(plan(c), grid: grid, room: room); return false } catch { return (error as! RetrievalError) == .containerDoesNotFit } }
check("a container halfway through a wall is refused", turnedDown(SIMD2(10.5, 7.45)))
check("placing the container counts in the total", abs(near.totalDose - near.crewDose - near.placingDose) < 1e-9 && near.placingDose > 0)

// ---- 8. Choosing where they wait
do {
    var p = plan(farSpot); p.crew = 2
    p.waitingSpot = door
    let same = try! RetrievalSimulator.run(p, grid: grid, room: room)
    check("waiting at the way in = no waiting spot chosen", abs(same.highestDose - two.highestDose) < 0.01, "\(f(same.highestDose)) vs \(f(two.highestDose))")
    let hot = source + SIMD2<Float>(0, -2.2)
    p.waitingSpot = hot
    let bad = try! RetrievalSimulator.run(p, grid: grid, room: room)
    check("waiting next to the source is worse", bad.highestDose > two.highestDose + 10, "\(f(bad.highestDose)) vs \(f(two.highestDose)), \(bad.people.count) people")
    var alone = plan(farSpot); alone.waitingSpot = hot
    check("one person alone ignores the waiting spot", abs(try! RetrievalSimulator.run(alone, grid: grid, room: room).highestDose - far.highestDose) < 1e-9)

    // The low-limit crew: a chosen spot, everything checked again from the positions, the walk there included
    p.crew = 3; p.waitingSpot = SIMD2(door.x + 3, door.y)
    let moved = try! RetrievalSimulator.run(p, grid: hardGrid, room: room)
    rules("3 people, waiting spot inside", moved, farSpot)
    check("everyone walks to the spot first, together, and that walk costs dose", moved.people.count == 3 && moved.people.allSatisfy { $0.keyframes[0].step == .gathering && $0.doseByStep[.gathering]! > 0 }
          && Set(moved.people.map { $0.keyframes.first { $0.step != .gathering }!.time }).count == 1, f(moved.people[0].doseByStep[.gathering]!, 2))
    check("they wait where you said", moved.people.dropFirst().allSatisfy { q in q.keyframes.filter { $0.step == .waiting }.allSatisfy { simd_distance($0.position, p.waitingSpot!) < 0.4 } })

    // Never a pause after it already went wrong
    var late = 0, runs = 0
    for (i, x) in stride(from: Float(1), to: 17, by: 1.6).enumerated() { for z in stride(from: Float(1), to: 11, by: 1.7) {
        var q = plan(farSpot); q.crew = 2 + i % 3; q.waitingSpot = SIMD2(x, z)
        guard let r = try? RetrievalSimulator.run(q, grid: hardGrid, room: room) else { continue }
        runs += 1; if let b = r.problem, b.time > b.overTime + 1e-6 { late += 1 }
    } }
    check("\(runs) waiting spots: the pause never comes after someone is already over", late == 0 && runs > 30, "\(late)")

    let began = Date()
    var q = plan(farSpot); q.crew = 3; q.waitingSpot = hot
    let better = RetrievalSimulator.betterWaitingSpot(q, grid: hardGrid, room: room)
    let before = try! RetrievalSimulator.run(q, grid: hardGrid, room: room).highestDose, after = better.map { try! RetrievalSimulator.run($0, grid: hardGrid, room: room).highestDose }
    check("a better spot really is better", (after ?? .infinity) < before * 0.98, "\(f(before)) -> \(after.map { f($0) } ?? "none") in \(f(Date().timeIntervalSince(began), 2)) s")
    check("nobody waits: no better spot to offer", RetrievalSimulator.betterWaitingSpot(plan(farSpot), grid: grid, room: room) == nil)
    var kept = q; kept.waitingSpot = SIMD2(3, 5.5)
    check("a chosen waiting spot is saved with the plan", try! JSONDecoder().decode(RetrievalPlan.self, from: JSONEncoder().encode(kept)) == kept)
}

// A kept plan (job.json): comes back the same, gives the same answer, and says so when the room changed
do {
    var p = plan(near.source.last!.position); p.crew = 2; p.poleLength = 2.5
    let x = try! RetrievalSimulator.run(p, grid: grid, room: room)
    let file = RetrievalFile(plan: p, limit: 1000, walkingSpeed: 0.5, people: x.people.count, highestDose: x.highestDose, saved: "2026-12-25T12:00:00Z")
    let back = try! JSONDecoder().decode(RetrievalFile.self, from: JSONEncoder().encode(file))
    check("a kept plan comes back exactly the same", back.plan == p && back.limit == 1000 && back.walkingSpeed == 0.5)
    check("...and gives the same answer", !back.differs(from: try! RetrievalSimulator.run(back.plan, grid: grid, room: room)))
    var longer = p; longer.pickUpSeconds = 40
    check("...and a different answer is noticed", back.differs(from: try! RetrievalSimulator.run(longer, grid: grid, room: room)))

    // A machine parked on their way: nobody walks through it
    let who = far.people[0].keyframes, on = who[who.count / 3].position
    let machine = EquipmentPlacement.new(spec: EquipmentCatalog.all[0], at: on)
    let blocked = room.avoiding([machine]), f = blocked.objects.last!, g2 = makeGrid(blocked)
    check("a placed machine counts as furniture, with its height", blocked.objects.count == room.objects.count + 1 && f.top == machine.configuration!.height)
    let was = far.people.contains { $0.keyframes.contains { f.contains($0.position) } }
    if let y = try? RetrievalSimulator.run(plan(far.source.last!.position), grid: g2, room: blocked) {
        check("a machine parked on their way: they go around it", was && !y.people.contains { $0.keyframes.contains { f.contains($0.position) } })
    } else { check("a machine parked on their way: it says it can't be done", was) }
}

// Several plans in one room (SavedPlans)
do {
    func kept(_ people: Int, _ dose: Double, pole: Float = 2, at c: SIMD2<Float> = nearSpot) -> RetrievalFile {
        var p = plan(c); p.poleLength = pole
        return RetrievalFile(plan: p, limit: 1000, walkingSpeed: 0.5, people: people, highestDose: dose, saved: "")
    }
    // What the app wrote before a room could have more than one: no id, no name, no others
    let old = "{\"note\":\"\",\"plan\":" + String(data: try! JSONEncoder().encode(plan(nearSpot)), encoding: .utf8)! + ",\"limit\":1000,\"walkingSpeed\":0.5,\"people\":1,\"highestDose\":800,\"saved\":\"2026-12-25T12:00:00Z\"}"
    var s = SavedPlans(try! JSONDecoder().decode(RetrievalFile.self, from: Data(old.utf8)))
    check("a plan saved by an older app is still there", s.all.count == 1 && s.all[0].name == "1 person" && s.all[0].plan == plan(nearSpot) && s.all[0].mostAnyone == 800)
    s.add(kept(2, 500)); s.add(kept(1, 700, pole: 3)); s.add(kept(1, 900, at: cornerSpot)); s.add(kept(1, 901, at: cornerSpot))
    check("names say what's different", s.all.map { $0.name! } == ["1 person", "2 people", "1 person, 3 m pole", "1 person, container moved", "1 person, container moved (2)"], "\(s.all.map { $0.name! })")
    let back = SavedPlans(try! JSONDecoder().decode(RetrievalFile.self, from: JSONEncoder().encode(s.file!)))
    check("all of them come back from the file, in order", back.all.map(\.id) == s.all.map(\.id) && back.all.map(\.name) == s.all.map(\.name) && zip(back.all, s.all).allSatisfy { $0.plan == $1.plan })
    check("no two have the same id", Set(s.all.map(\.id)).count == 5)
    s.makeTeams(s.all[1].id)
    check("the team's plan is the one Finish and trainings read", s.file!.people == 2 && s.file!.others!.count == 4)
    s.rename(s.all[0].id, "  "); check("an empty name changes nothing", s.all[0].name == "2 people")
    s.rename(s.all[0].id, " Night crew "); check("rename", s.all[0].name == "Night crew")
    for p in s.all { s.remove(p.id) }
    check("the last one deleted: nothing left to write", s.file == nil)
    s.add(kept(1, 1500)); s.add(kept(2, 1200)); s.add(kept(3, 800))
    check("a plan that works takes over from one over the limit", s.all[0].people == 3 && s.all.count == 3 && !s.all[0].isOver)
    s.update(s.all[0].id, kept(3, 1300))
    check("new numbers keep the name", s.all[0].name == "3 people" && s.all[0].highestDose == 1300)
    check("found again only when it's exactly the same plan", s.match(plan(nearSpot), limit: 1000, speed: 0.5) != nil && s.match(plan(nearSpot), limit: 2000, speed: 0.5) == nil)
}

// What if
do {
    let mine = plan(nearSpot), now = try! RetrievalSimulator.run(mine, grid: grid, room: room)
    func then(_ q: WhatIf, _ p: RetrievalPlan) -> RetrievalRun? { q.change(p, speed: 0.5).flatMap { c in try? RetrievalSimulator.run(c.plan, grid: makeGrid(room, speed: c.speed), room: room) } }
    var only = mine; only.crew = 1
    check("what if: only the thing you asked about changes", { var a = WhatIf.strongerSource.change(only, speed: 0.5)!; a.plan.sourceRateAt1m /= 2; return a.plan == only && a.speed == 0.5 }())
    let strong = then(.strongerSource, only)!
    check("what if the source is twice as strong: one person gets twice the dose", abs(strong.crewDose / now.crewDose - 2) < 0.01, "\(f(now.crewDose / 10)) -> \(f(strong.crewDose / 10)) mrem")
    check("it breaks exactly when the margin says it should", (strong.problem != nil) == (now.margin < 1) || now.problem != nil, "margin \(f(now.margin * 100))%")
    check("slower pick up and slower walking cost more, a longer pole less", then(.slowPickUp, only)!.crewDose > now.crewDose && then(.slowWalking, only)!.crewDose > now.crewDose && then(.longerPole, only)!.crewDose < now.crewDose)
    check("asking twice gives the same answer", then(.slowPickUp, only)!.crewDose == then(.slowPickUp, only)!.crewDose)
    var full = far.people.isEmpty ? mine : plan(farSpot); full.crew = 4
    check("never fewer than 1 person or more than 4, and no pole over 4 m", WhatIf.fewerPeople.change(only, speed: 0.5) == nil && WhatIf.morePeople.change(full, speed: 0.5) == nil && { var p = only; p.poleLength = 3.5; return WhatIf.longerPole.change(p, speed: 0.5) == nil }())
    let one = plan(farSpot), broken = try! RetrievalSimulator.run(one, grid: grid, room: room), helped = then(.morePeople, one)!
    check("one more person fixes the plan that breaks, and it says so", broken.problem != nil && helped.problem == nil && WhatIf.verdict(broken, helped).hasPrefix("Then everyone stays under"))
    check("the other way around: it says the plan breaks", WhatIf.verdict(helped, broken).contains("breaks"))
    let one2 = then(.morePeople, only)!
    check("one more person is really used, and the app says what it does", one2.people.count == now.people.count + 1 && !WhatIf.verdict(now, one2).isEmpty, "\(now.people.count) -> \(one2.people.count): \(WhatIf.verdict(now, one2))")
}

// ---- 10. Plan it yourself: a new person plans against a saved plan (Lesson.swift)
do {
    var expert = plan(nearSpot); expert.crew = 3; expert.poleLength = 3; expert.waitingSpot = SIMD2(2, 2)
    let file = RetrievalFile(plan: expert, limit: 1000, walkingSpeed: 0.5, people: 1, highestDose: 1, saved: "")
    let start = Lesson(saved: file).start(door: door)
    check("a lesson keeps the facts of the job", start.source == expert.source && start.sourceRateAt1m == expert.sourceRateAt1m && start.pickUpSeconds == expert.pickUpSeconds && start.putAwaySeconds == expert.putAwaySeconds)
    check("a lesson gives none of the saved choices away", start.container != expert.container && start.crew == 1 && start.waitingSpot == nil && start.poleLength == 2)

    func go(_ p: RetrievalPlan) throws -> RetrievalRun { try RetrievalSimulator.run(p, grid: grid, room: room) }
    let good = plan(nearSpot), poor = plan(farSpot), goodRun = try! go(good), poorRun = try! go(poor)
    let d = Lesson.biggestDifference(mine: (poor, poorRun), theirs: (good, goodRun), play: go)
    check("only the container differs, so that's what mattered", d?.choice == .container && d?.mineIsBetter == false && abs(d!.after - goodRun.mostAnyone) < 0.01, "\(f(d?.before ?? 0, 0)) -> \(f(d?.after ?? 0, 0))")
    let e = Lesson.biggestDifference(mine: (good, goodRun), theirs: (poor, poorRun), play: go)
    check("the other way around it's my choice that was better", e?.choice == .container && e?.mineIsBetter == true)
    check("the same plan has no difference", Lesson.biggestDifference(mine: (good, goodRun), theirs: (good, goodRun), play: go) == nil && Lesson.verdict(mine: goodRun, theirs: goodRun).contains("about as well"))
    check("a plan over the limit is told so", poorRun.problem != nil && Lesson.verdict(mine: poorRun, theirs: goodRun).contains("over the limit"))
    var long = good; long.poleLength = 3
    if let longRun = try? go(long) {
        let l = Lesson.biggestDifference(mine: (long, longRun), theirs: (good, goodRun), play: go)
        check("a better plan than the saved one is called better", longRun.mostAnyone >= goodRun.mostAnyone * 0.95 || (Lesson.verdict(mine: longRun, theirs: goodRun).contains("less dose") && l?.choice == .pole), "\(f(goodRun.mostAnyone, 0)) -> \(f(longRun.mostAnyone, 0))")
    }
    let words = [(good, poor), (poor, good), (good, good), (long, good)].compactMap { a, b in (try? go(a)).flatMap { x in (try? go(b)).map { Lesson.verdict(mine: x, theirs: $0).lowercased() } } }
    check("it never says safe, pass or cleared", words.allSatisfy { w in !["safe", "pass", "cleared"].contains { w.contains($0) } })
}

print("\nSIMULATED example: made-up hospital, 120 Ci Cs-137, limit 100 mrem, container by the front door")
print("  \(far.problem!.message)")
for x in [far, two, near] { print("  \(x.people.count) people, highest \(f(x.highestDose / 10)) mrem, crew \(f(x.crewDose / 10)), \(f(x.duration)) s, placing the container \(f(x.placingDose / 10))") }
for x in fixes { print("  fix: \(x.title): highest \(f(x.highestDose / 10)), crew \(f(x.crewDose / 10)), container \(x.plan.container)") }
print(failed == 0 ? "\nALL PASS" : "\n\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
