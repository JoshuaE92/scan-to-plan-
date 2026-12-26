/*
Scan-to-Plan addition: a finished room presents itself, from the inside (Walkthrough, Present).

The talk is the Rundown's own points plus a stop at everything someone wrote a note about, so you build a presentation by tagging the room.
Plain code from the scan, no AI. This file works out what is said and where you stand; PresentationPlayer.swift moves you there.
Checked in many made-up rooms: tools/tests/run_rooms_selftest.sh
*/

import Foundation
import simd

enum Presentation {
    static let mostNotes = 6

    static func steps(_ f: FactInputs) -> [RundownStep] {
        var steps = Rundown.steps(f)
        // The team's notes come before "what the scan can't tell you"
        let told = steps.map(\.text).joined(separator: " ")
        let notes = f.tags.filter { !$0.isRejected && !$0.isPending && !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .filter { !told.contains($0.note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)) }
        let stops = notes.prefix(mostNotes).enumerated().map { i, tag -> RundownStep in
            let note = tag.note.trimmingCharacters(in: .whitespacesAndNewlines), left = notes.count - mostNotes
            let more = i == mostNotes - 1 && left > 0 ? " \(left) more \(left == 1 ? "note is" : "notes are") in the room." : ""
            return RundownStep(text: "The team marked this: \(tag.label.isEmpty ? "no name" : tag.label). \(note.count > 200 ? note.prefix(197) + "..." : note)" + more,
                               target: f.objects.contains { $0.id == tag.anchorObjectId } ? .objects([tag.anchorObjectId!]) : .spot(SIMD2(tag.position.x, tag.position.z)), act: .show)
        }
        let end = steps.lastIndex { $0.part == .room } ?? steps.count
        steps.insert(contentsOf: stops, at: end)
        // Where you are
        let area = f.floorOutlines.reduce(Float(0)) { $0 + RoomFacts.polygonArea($1) }, n = f.objects.count
        let size = area > 0 ? "about \(area < 10 ? String(format: "%.1f", area) : "\(Int(area.rounded()))") square meters" : "a room of unknown size"
        steps.insert(RundownStep(text: "Welcome. This is \(size), with \(n) \(n == 1 ? "object" : "objects") the scan found. You're standing in the scan, not the real room. Follow me.", target: .none), at: 0)
        return steps
    }
}

/// Where the audience stands and how it walks there. Same rules as the robot: never on orange or red floor, never through a wall
struct TourGuide {
    let spots: GuideSpots, grid: RouteGrid
    private let walls: [Segment2D], objects: [Footprint2D]
    static let eye: Float = 1.6

    init(spots: GuideSpots, grid: RouteGrid) {
        self.spots = spots; self.grid = grid
        walls = spots.room?.wallSegmentsWithDoorways() ?? []
        objects = spots.room?.objects ?? []
    }

    /// Nothing solid between your eyes and a point `height` over the floor. The thing you look at doesn't block itself
    func sees(_ p: SIMD2<Float>, _ thing: SIMD2<Float>, height: Float) -> Bool {
        if walls.contains(where: { w in RoomLayout.intersection(p, thing, w.a, w.b).map { simd_distance($0, thing) > 0.15 } ?? false }) { return false }
        let others = objects.filter { !$0.contains(thing, margin: 0.1) }
        return !(1..<20).contains { k in
            let s = Float(k) / 20, q = p + (thing - p) * s, y = Self.eye + (height - Self.eye) * s
            return others.contains { $0.top > y && $0.contains(q) }
        }
    }

    /// Where you stand and where the robot stands, so that both the thing and the robot fit in a tall, narrow picture.
    struct Shot { var you: SIMD2<Float>, robot: SIMD2<Float>? }
    static let closest: Float = 1.9, apart: ClosedRange<Float> = 0.17...0.42              // meters from you to the robot; the angle between them as you see it

    /// 2 to 5 m from it, in plain sight, close to where you are. nil = there's no such place, so you stay
    func shot(of thing: SIMD2<Float>, height: Float, robotKeeps near: Float, from now: SIMD2<Float>) -> Shot? {
        let cells = floor(from: now)
        let options = cells.compactMap { p -> (p: SIMD2<Float>, cost: Float)? in
            let d = simd_distance(p, thing)
            return d > 1.5 && d < 5 ? (p, abs(d - 3.2) + 0.12 * simd_distance(p, now)) : nil
        }.sorted { $0.cost < $1.cost }
        let beside = cells.filter { let d = simd_distance($0, thing); return d >= near && d < near + 1.6 && canSpeak($0) && !crossesWall($0, thing) }
        var plain: SIMD2<Float>?, tried = 0
        for o in options where !walls.contains(where: { RouteGrid.distance(from: o.p, to: $0) < 0.35 }) && sees(o.p, thing, height: height) {
            if plain == nil { plain = o.p }
            tried += 1
            if tried > 60 { break }
            let robot = beside.compactMap { r -> (r: SIMD2<Float>, cost: Float)? in
                let angle = Self.angle(thing - o.p, r - o.p), d = simd_distance(r, o.p)
                return Self.apart.contains(angle) && d > Self.closest && d < 5 ? (r, abs(angle - 0.27) * 4 + abs(d - 2.8) * 0.3) : nil
            }.sorted { $0.cost < $1.cost }.prefix(12).first { sees(o.p, $0.r, height: 1.1) && sees(o.p, $0.r, height: 0.5) }
            if let robot { return Shot(you: o.p, robot: robot.r) }
        }
        return plain.map { Shot(you: $0, robot: nil) }
    }

    /// Where you see someone at work, 1.5 to 6 m away, and as many of the other `places` as possible, so you don't have to move again soon
    func lookout(on worker: SIMD2<Float>, places: [SIMD2<Float>], from now: SIMD2<Float>) -> SIMD2<Float>? {
        func cost(_ p: SIMD2<Float>) -> Float { abs(simd_distance(p, worker) - 3.2) * 0.5 + 0.12 * simd_distance(p, now) }
        let near = floor(from: now).filter { p in
            let d = simd_distance(p, worker)
            return d > 1.5 && d < 6 && !walls.contains { RouteGrid.distance(from: p, to: $0) < 0.35 }
        }.sorted { cost($0) < cost($1) }
        let good = near.lazy.filter { sees($0, worker, height: 0.9) }.prefix(60).map { p in (p: p, seen: places.filter { sees(p, $0, height: 0.6) }.count) }
        return good.max { $0.seen != $1.seen ? $0.seen < $1.seen : cost($0.p) > cost($1.p) }?.p
    }

    /// Only talking: the robot in front of you, with as little turning as possible
    func speaker(for you: SIMD2<Float>, looking way: SIMD2<Float>) -> SIMD2<Float>? {
        floor(from: you).filter { let d = simd_distance($0, you); return d > Self.closest && d < 4 && canSpeak($0) }
            .map { ($0, Self.angle(way, $0 - you) + abs(simd_distance($0, you) - 2.6) * 0.5) }.sorted { $0.1 < $1.1 }.prefix(80)
            .first { sees(you, $0.0, height: 1.1) && sees(you, $0.0, height: 0.4) }?.0
    }

    /// The spot farthest away that you can see from here
    func openView(from you: SIMD2<Float>) -> SIMD2<Float>? {
        floor(from: you).sorted { simd_distance($0, you) > simd_distance($1, you) }.first { sees(you, $0, height: 1.2) }
    }

    /// Every other free, cool cell you can walk to
    private func floor(from now: SIMD2<Float>) -> [SIMD2<Float>] {
        guard let start = grid.nearestFreeCell(to: now) else { return [] }
        let reach = grid.reachable(from: start)
        return reach.indices.compactMap { i in
            guard reach[i], (i % grid.width) % 2 == 0, (i / grid.width) % 2 == 0 else { return nil }
            let p = grid.heat.cellCenter(col: i % grid.width, row: i / grid.width)
            return spots.isHot(p) ? nil : p
        }
    }

    private func canSpeak(_ p: SIMD2<Float>) -> Bool { spots.level(p) != nil && !walls.contains { RouteGrid.distance(from: p, to: $0) < 0.4 } }
    private func crossesWall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        walls.contains { w in RoomLayout.intersection(a, b, w.a, w.b).map { simd_distance($0, b) > 0.15 } ?? false }
    }
    static func angle(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { abs(atan2(a.x * b.y - a.y * b.x, simd_dot(a, b))) }

    /// The walk there: around things, away from the radiation, with the grid's zigzag taken out
    func way(from a: SIMD2<Float>, to b: SIMD2<Float>) -> [SIMD2<Float>] {
        guard let s = grid.nearestFreeCell(to: a), let e = grid.nearestFreeCell(to: b), let cells = grid.findPath(from: s, to: e) else { return [] }
        let points = cells.map { grid.heat.cellCenter(col: $0.col, row: $0.row) }
        var out = [points[0]], i = 0
        while i < points.count - 1 {
            var j = min(i + 40, points.count - 1)
            while j > i + 1, !isClear(points[i], points[j]) { j -= 1 }
            out.append(points[j]); i = j
        }
        return out
    }

    private func isClear(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        if walls.contains(where: { RoomLayout.intersection(a, b, $0.a, $0.b) != nil }) { return false }
        let n = max(Int(simd_distance(a, b) / 0.05), 1)
        return (0...n).allSatisfy { k in
            let p = a + (b - a) * (Float(k) / Float(n))
            return grid.cell(of: p).map { grid.isFree($0.col, $0.row) } ?? false && !spots.isHot(p)
        }
    }
}
