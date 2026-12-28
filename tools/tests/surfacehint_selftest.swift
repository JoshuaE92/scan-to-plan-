import Foundation
var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
func says(_ h: SurfaceHint, _ word: String) -> Bool { h.text.contains(word) }

check("start: where to point", says(SurfaceHint(), "Point at the floor or a table"))
check("ready: tap the ring, whatever else is true", says(SurfaceHint(state: .ready, searching: 99, foundElsewhere: true, tapped: true), "Tap inside the ring"))
check("a surface next to where you aim: go there", says(SurfaceHint(searching: 1, foundElsewhere: true), "Aim at the blue grid"))
check("almost: keep going, don't send them away", says(SurfaceHint(state: .almost, pointsNear: 0, searching: 20), "Almost"))
check("a plain spot: says so after 3 s, not right away", !says(SurfaceHint(pointsNear: 2, searching: 1), "hard to read") && says(SurfaceHint(pointsNear: 2, searching: 4), "hard to read"))
check("plenty to read: gets more time", !says(SurfaceHint(pointsNear: 40, searching: 8), "Try another") && says(SurfaceHint(pointsNear: 40, searching: 11), "Try another spot"))
check("tapped too early: it's working on it", says(SurfaceHint(pointsNear: 40, searching: 2, tapped: true), "Reading that spot"))
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
