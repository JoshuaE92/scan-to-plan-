/*
Scan-to-Plan addition: where the robot may stand and walk (RoomGuide.swift moves them there).

Never on orange or red floor, never inside something, only on floor that was scanned. Kept apart from the drawing so that
tools/tests/run_rooms_selftest.sh can check it in many made-up rooms on the Mac.
*/

import Foundation
import simd

struct GuideSpots {
    let room: RoomLayout?, floor: HeatMapGrid?, peak: Double                // `peak` = the reading the floor colors are a part of
    static let keepsAway: Float = 1.7

    /// The estimate there; nil = not scanned
    func level(_ p: SIMD2<Float>) -> Float? {
        guard let floor else { return 0 }
        let col = Int(((p.x - floor.originX) / floor.resolution).rounded(.down)), row = Int(((p.y - floor.originZ) / floor.resolution).rounded(.down))
        guard col >= 0, row >= 0, col < floor.width, row < floor.height, floor.inside[row * floor.width + col] else { return nil }
        return floor.values[row * floor.width + col]
    }

    /// Orange or red floor under them, or within reach of their shadow
    func isHot(_ p: SIMD2<Float>) -> Bool {
        ([SIMD2(0, 0)] + (0..<8).map { let a = Float($0) * .pi / 4; return SIMD2(cos(a), sin(a)) * 0.35 }).contains {
            level(p + $0).map { RadiationBands.band(forFractionOfPeak: Double($0) / max(peak, 0.001)) >= RadiationBands.rgb.count - 2 } ?? false
        }
    }

    func isOpen(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        guard let room else { return false }
        return !room.wallSegmentsWithDoorways().contains { RouteGrid.distance(from: a, to: $0) < 0.3 || RoomLayout.intersection(a, b, $0.a, $0.b) != nil }
            && !room.objects.contains { o in (0...20).contains { o.contains(a + (b - a) * (Float($0) / 20), margin: 0.3) } }
    }

    /// The part of a way they walk themselves: they start where it's no longer hot, and stop before it gets hot (or `shortOf` its end). Empty = none of it
    func walk(_ points: [SIMD2<Float>], shortOf end: SIMD2<Float>?) -> [SIMD2<Float>] {
        func no(_ p: SIMD2<Float>) -> Bool { isHot(p) || end.map { simd_distance(p, $0) < Self.keepsAway } ?? false }
        var out: [SIMD2<Float>] = points.first.map { no($0) ? [] : [$0] } ?? []
        for (a, b) in zip(points, points.dropFirst()) {
            let steps = max(Int(simd_distance(a, b) / 0.1), 1)
            for k in 1...steps {
                let p = a + (b - a) * (Float(k) / Float(steps))
                if !no(p) { out.append(p) } else if !out.isEmpty { return out }
            }
        }
        return out
    }

    /// A place to stand and point at `thing` from. First choice: from `near` to 3.5 m from it, as cool as it gets, in plain sight of it, not through a door,
    /// where you can see them, and beside or behind it as you see it, so they don't stand in front. If there is none, the closest open floor, seen or not.
    func watchPoint(_ thing: SIMD2<Float>, near: Float, eye: SIMD3<Float>) -> SIMD2<Float>? {
        guard let room else { return nil }
        let walls = room.wallSegmentsWithDoorways(), toYou = simd_normalize(SIMD2(eye.x, eye.z) - thing + SIMD2(1e-4, 0))
        let doors = room.passages.filter { RouteGrid.distance(from: thing, to: $0) > 0.1 }       // the thing itself can be a door
        /// A wall or a tall thing between you and a point `up` meters above their feet. Walls are see-through, but they wash everything out
        func hidden(_ p: SIMD2<Float>, up: Float) -> Bool {
            let you = SIMD2(eye.x, eye.z)
            func lineHeight(_ at: SIMD2<Float>) -> Float { up + (eye.y - up) * simd_distance(p, at) / max(simd_distance(p, you), 0.01) }
            if walls.contains(where: { w in RoomLayout.intersection(p, you, w.a, w.b).map { lineHeight($0) < 2.6 } ?? false }) { return true }
            return (1...30).contains { let q = p + simd_normalize(you - p + SIMD2(1e-4, 0)) * Float($0) * 0.1; return room.objects.contains { $0.contains(q) && $0.top > lineHeight(q) } }
        }
        /// Under their whole foot, or they can end up a hand's width outside, in a door
        func hasFloor(_ p: SIMD2<Float>) -> Bool { [SIMD2(0, 0), SIMD2(0.1, 0), SIMD2(-0.1, 0), SIMD2(0, 0.1), SIMD2<Float>(0, -0.1)].allSatisfy { level(p + $0) != nil } }
        func canStand(_ p: SIMD2<Float>, wall: Float) -> Bool {
            hasFloor(p) && !isHot(p) && !walls.contains { RouteGrid.distance(from: p, to: $0) < wall } && !room.objects.contains { $0.contains(p, margin: wall - 0.05) }
        }
        var best: (spot: SIMD2<Float>, cost: Float)?
        for r in stride(from: near, through: 3.5, by: 0.3) {
            for k in 0..<36 {
                let a = Float(k) * .pi / 18, way = SIMD2(cos(a), sin(a)), p = thing + way * r
                guard canStand(p, wall: 0.4), let here = level(p), !doors.contains(where: { RoomLayout.intersection(p, thing, $0.a, $0.b) != nil }),
                      !walls.contains(where: { RoomLayout.intersection(p, thing, $0.a, $0.b) != nil }) else { continue }
                let front = simd_dot(way, toYou), cost = (front > 0.5 ? front * 2 : abs(front)) + (hidden(p, up: 1) ? 3 : 0) + (hidden(p, up: 0.3) ? 1.5 : 0) + 4 * here / Float(max(peak, 0.001)) + r * 0.3
                if cost < best?.cost ?? .infinity { best = (p, cost) }
            }
        }
        if let best { return best.spot }
        guard let floor else { return nil }
        for wall in [Float(0.35), 0.2] {                                    // a small or full room: any open floor, then a tight spot
            var close: (spot: SIMD2<Float>, far: Float)?
            for row in stride(from: 0, to: floor.height, by: 2) { for col in stride(from: 0, to: floor.width, by: 2) where floor.inside[row * floor.width + col] {
                let p = floor.cellCenter(col: col, row: row), far = simd_distance(p, thing)
                if far >= min(near, 0.6), far < close?.far ?? .infinity, canStand(p, wall: wall) { close = (p, far) }
            } }
            if let close { return close.spot }
        }
        return nil
    }
}
