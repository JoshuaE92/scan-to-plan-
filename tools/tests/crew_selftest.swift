// Tests CrewSimulation.swift on the Mac. Usage: tools/tests/run_crew_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "   [\(detail)]"))
    if !ok { failed += 1 }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }
func f(_ v: Double) -> String { String(format: "%.2f", v) }

// ---- 1. Numbers worked out by hand: limit 100, 20 to walk in and out, 200 for the whole job (all uSv)
// Door at x = 0 and work spot at x = 10, 1 m/s. Rate is 7200 uSv/h (2 uSv/s) at the work spot and 0 at the door,
// so each 10 s walk averages 1 uSv/s = 10 uSv, and a 100 s job costs 200.
let door = SIMD2<Float>(0, 0), work = SIMD2<Float>(10, 0)
func line(_ p: SIMD2<Float>) -> Double { p.x == 10 ? 7200 : 0 }
func crew(_ n: Int, limit: Double = 100) -> CrewPlan {
    CrewPlan(crewSize: n, jobSeconds: 100, doseLimit: limit, walkingSpeed: 1, pathIn: [door, work], pathOut: [work, door])
}
for (n, each, total) in [(2, 120.0, 240.0), (3, 260.0 / 3, 260.0), (5, 60.0, 300.0)] {
    let t = CrewSimulator.run(crew(n, limit: 1000), rate: line)
    check("\(n) people, no limit in the way: \(f(each)) each, \(f(total)) total", t.members.allSatisfy { near($0.totalDose, each) } && near(t.crewDose, total),
          "\(t.members.map { f($0.totalDose) }.joined(separator: ", "))")
}
let two = CrewSimulator.run(crew(2), rate: line)
check("2 people, limit 100: both leave early, nobody goes over", two.members.allSatisfy { $0.leftEarly && $0.totalDose <= 100 + 1e-9 })
check("2 people, limit 100: 80 s of the 100 s job done, and it says so", near(two.secondsWorked, 80) && two.problems.map(\.kind) == [.outOfTime], two.problems.first?.message ?? "none")
let three = CrewSimulator.run(crew(3), rate: line)
check("3 people, limit 100: finished, no problems", three.jobFinished && three.problems.isEmpty)
check("smallest crew for this job is 3", CrewSimulator.smallestCrew(for: crew(1), rate: line) == 3)

// ---- 2. Order and playback
let m = three.members
check("the next person starts walking in when the one before leaves the work spot",
      zip(m, m.dropFirst()).allSatisfy { a, b in
          near(a.keyframes.first { $0.activity == .walkingOut }!.time, b.keyframes.first { $0.activity == .walkingIn }!.time) })
var oneAtATime = true, doseNeverDrops = true, last = [0.0, 0.0, 0.0]
for i in 0...Int(three.duration * 10) {
    let now = m.map { $0.state(at: Double(i) / 10) }
    if now.filter({ $0.activity == .working }).count > 1 { oneAtATime = false }
    for k in 0..<3 { if now[k].dose < last[k] - 1e-9 { doseNeverDrops = false }; last[k] = now[k].dose }
}
check("never two people at the work spot", oneAtATime)
check("dose never goes down while playing", doseNeverDrops)
let mid = m[0].state(at: 5)
check("5 s in: person 1 is halfway there", near(Double(mid.position.x), 5, 1e-4) && mid.activity == .walkingIn)
check("before Play and after the end: held at the door", m[0].state(at: -5).position == door && m[2].state(at: 9999).position == door)
check("job progress goes 0 -> 1", near(three.progress(at: 0), 0) && near(three.progress(at: three.duration), 1))

// ---- 3. Waiting spot
func warm(_ p: SIMD2<Float>) -> Double { p.x == 10 ? 7200 : 1800 }          // 0.5 uSv/s at the door
let hotWait = CrewSimulator.run(crew(3, limit: 300), rate: warm)
check("a hot waiting spot is reported", hotWait.problems.contains { $0.kind == .badWaitingSpot }, hotWait.problems.first?.message ?? "none")
check("...when the waiting dose passes 10% of the limit (60 s)", near(hotWait.problems.first?.time ?? 0, 60))
check("a cool waiting spot is not", !three.problems.contains { $0.kind == .badWaitingSpot })
let uneven = CrewSimulator.run(crew(2, limit: 150), rate: warm)
check("waiting eats person 2's time, so person 1 does more and the job still finishes", uneven.jobFinished && uneven.members[0].secondsWorked > 50 && uneven.highestDose <= 150 + 1e-9,
      uneven.members.map { "\(f($0.secondsWorked)) s, \(f($0.totalDose))" }.joined(separator: " | "))

// ---- 4. Edges
let tooHot = CrewSimulator.run(crew(4, limit: 15), rate: line)
check("walk alone is over the limit: nobody goes in", tooHot.members.allSatisfy { $0.totalDose == 0 } && tooHot.problems.contains { $0.kind == .walkAloneIsTooMuch })
check("...and no crew size fixes it", CrewSimulator.smallestCrew(for: crew(4, limit: 15), rate: line) == nil)
let clean = CrewSimulator.run(crew(1), rate: { _ in 0 })
check("no radiation: one person finishes with no dose", clean.jobFinished && clean.crewDose == 0 && clean.problems.isEmpty && near(clean.duration, 120))

// ---- 5. A real route: a room with a wall, a doorway and a hot source, planned by the app's own router
var room = RoomLayout()
let doorway = Segment2D(a: SIMD2(4, 2.5), b: SIMD2(4, 3.5))
room.walls = [Segment2D(a: SIMD2(4, 0), b: SIMD2(4, 6))]
room.passages = [doorway]
let w = 80, h = 60
let source = SIMD2<Float>(7, 1)
let empty = HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: [], uncertainty: [], inside: [])
let values = (0..<(w * h)).map { i -> Float in 3000 / (simd_distance_squared(empty.cellCenter(col: i % w, row: i / w), source) + 0.25) }
let heat = HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: values,
                       uncertainty: [Float](repeating: 0, count: w * h), inside: [Bool](repeating: true, count: w * h))
let grid = RouteGrid(heat: heat, room: room, settings: { var s = RouterSettings(); s.doseLimitMicroSv = 100; return s }())      // these examples are for a small limit
let route = grid.planMission(entry: SIMD2(0.5, 5.5), objective: SIMD2(6, 2))!
let one = CrewPlan(route: route, grid: grid, crewSize: 1, jobSeconds: 60)!
let solo = CrewSimulator.run(one, rate: grid.rate(at:))
check("one person, 60 s: same dose as the app's route planner", near(solo.crewDose, route.totalDose, route.totalDose * 1e-4), "\(f(solo.crewDose)) vs \(f(route.totalDose))")
check("...and the same walking time", near(solo.duration - 60, route.walkSeconds, 0.01), "\(f(solo.duration - 60)) vs \(f(route.walkSeconds))")
let farWait = CrewPlan(route: route, grid: grid, crewSize: 4, jobSeconds: 600, waitingSpot: SIMD2(0.5, 0.5))!
check("a chosen waiting spot: people start there and still pass the route's start", simd_distance(farWait.waitingSpot, SIMD2(0.5, 0.5)) < 0.1 && farWait.pathIn.contains(route.points[0]))

// An independent check: walk through the playback in tiny steps, add up rate x time, and compare with the engine's own dose
let four = CrewSimulator.run(farWait, rate: grid.rate(at:))
var added = [Double](repeating: 0, count: 4)
let dt = 0.02
for i in 0..<Int(four.duration / dt) {
    for k in 0..<4 {
        let s = four.members[k].state(at: (Double(i) + 0.5) * dt)
        if s.activity != .out { added[k] += grid.rate(at: s.position) * dt / 3600 }
    }
}
check("adding up rate x time along the playback gives the same dose (within 1%)",
      zip(added, four.members).allSatisfy { near($0, $1.totalDose, max($1.totalDose * 0.01, 0.01)) },
      zip(added, four.members).map { "\(f($0)) vs \(f($1.totalDose))" }.joined(separator: ", "))
let surprise = CrewSimulator.run(farWait, rate: { grid.rate(at: $0) * 10 })
check("a surprise, 10x hotter: the same plan no longer finishes, and still nobody goes over the limit",
      four.jobFinished && !surprise.jobFinished && surprise.problems.contains { $0.kind == .outOfTime } && surprise.highestDose <= 100 + 1e-9,
      surprise.problems.map(\.message).joined(separator: " / "))

// ---- A run to read
print("\nSIMULATED example: 10 min job, limit 100 uSv, 4 people, 3x hotter than planned")
let show = CrewSimulator.run(farWait, rate: { grid.rate(at: $0) * 3 })
for p in show.members {
    print("  person \(p.number): in at \(f((p.keyframes.first { $0.activity == .walkingIn }?.time ?? 0) / 60)) min, worked \(f(p.secondsWorked / 60)) min, dose \(f(p.totalDose))\(p.leftEarly ? ", left early" : "")")
}
print("  crew total \(f(show.crewDose)) uSv in \(f(show.duration / 60)) min; problems: \(show.problems.isEmpty ? "none" : show.problems.map(\.message).joined(separator: " / "))")
print("  smallest crew that finishes: \(CrewSimulator.smallestCrew(for: farWait, rate: { grid.rate(at: $0) * 3 }).map(String.init) ?? "none")")

print(failed == 0 ? "\nALL PASS" : "\n\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
