/*
Scan-to-Plan addition: where someone on your team stands, which way they walk, and why they go around (LeadPlayer.swift).

    standing(by:)    the floor next to a thing, on ITS side of the wall, and the side that's the shortest walk
    way(from:to:)    the shortest walk there
    detour(of:)      nil when it's about direct. Otherwise what's in the way: a wall, a thing, or a gap that's too tight
Pure geometry, tested on the Mac.
*/

import Foundation
import simd

struct CrewFloor {
    enum Blocker: Equatable { case wall, thing(SIMD2<Float>), tight(SIMD2<Float>) }      // the middle of the thing
    struct Detour { let walked, straight: Float, blocker: Blocker }

    let grid: RouteGrid, room: RoomLayout, reachable: [Bool]
    private let looser: RouteGrid                           // the same floor with 15 cm shaved off big furniture: would a gap open up?

    private static let reach: Float = 1.5                   // farther from it than this isn't "at" it, m

    init(grid: RouteGrid, room: RoomLayout, reachable: [Bool]) {
        self.grid = grid; self.room = room; self.reachable = reachable
        var slim = room
        slim.objects = room.objects.map { o in
            guard min(o.halfWidth, o.halfDepth) >= 0.25 else { return o }
            return Footprint2D(center: o.center, axisX: o.axisX, axisZ: o.axisZ, halfWidth: o.halfWidth - 0.15, halfDepth: o.halfDepth - 0.15, top: o.top)
        }
        looser = RouteGrid(heat: grid.heat, room: slim, settings: grid.settings)
    }

    private func center(_ i: Int) -> SIMD2<Float> { grid.heat.cellCenter(col: i % grid.width, row: i / grid.width) }
    private func cell(_ i: Int) -> (col: Int, row: Int) { (i % grid.width, i / grid.width) }

    /// Floor they can walk to, right next to `spot`. Never behind a wall when there's floor on the same side.
    /// Several sides are about as close: the one that's the shortest walk from `from`. nil = they can't get within 1.5 m
    func standing(by spot: SIMD2<Float>, from: SIMD2<Float>? = nil) -> (col: Int, row: Int)? {
        if let c = grid.cell(of: spot), reachable[c.row * grid.width + c.col] { return c }
        let near = reachable.indices.filter { reachable[$0] }.map { (i: $0, d: simd_distance(center($0), spot)) }.filter { $0.d < Self.reach }
        // The middle of a thin thing on a wall can lie right on the wall's line, so the last 10 cm don't count
        let sameSide = near.filter { n in
            let p = center(n.i)
            return room.wallsCrossed(from: p, to: spot + (p - spot) * min(0.1 / max(n.d, 0.1), 1)) == 0
        }
        return shortest(sameSide.isEmpty ? near : sameSide, within: 0.4, from: from)
    }

    /// Where Leona stands to pick something up: as far away as her tongs reach, with no wall in between
    func tongsAway(from spot: SIMD2<Float>, reach tongs: Float, walkingFrom from: SIMD2<Float>? = nil) -> (col: Int, row: Int)? {
        let good = reachable.indices.filter { reachable[$0] }.compactMap { i -> (i: Int, d: Float)? in
            let p = center(i), d = simd_distance(p, spot)
            return d > 0.9 && d < 1.5 && room.wallsCrossed(from: p, to: spot) == 0 ? (i, abs(d - tongs)) : nil
        }
        return shortest(good, within: 0.05, from: from)
    }

    private func shortest(_ all: [(i: Int, d: Float)], within slack: Float, from: SIMD2<Float>?) -> (col: Int, row: Int)? {
        guard let best = all.min(by: { $0.d < $1.d }) else { return nil }
        guard let from, let start = grid.nearestFreeCell(to: from) else { return cell(best.i) }
        let meters = grid.walkingMeters(from: start)
        return all.filter { $0.d <= best.d + slack }.min { (meters[$0.i] + Double($0.d), $0.i) < (meters[$1.i] + Double($1.d), $1.i) }.map { cell($0.i) }
    }

    func way(from: SIMD2<Float>, to end: (col: Int, row: Int)) -> [SIMD2<Float>]? {
        guard let start = grid.nearestFreeCell(to: from), let cells = grid.findPath(from: start, to: end) else { return nil }
        return [from] + cells.dropFirst().map { grid.heat.cellCenter(col: $0.col, row: $0.row) }
    }

    static func long(_ way: [SIMD2<Float>]) -> Float { zip(way, way.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }

    /// Why this walk is a lot longer than a straight line
    func detour(of way: [SIMD2<Float>]) -> Detour? {
        guard let a = way.first, let b = way.last else { return nil }
        let walked = Self.long(way), straight = simd_distance(a, b)
        guard walked > straight * 1.35, walked - straight > 1 else { return nil }

        // Would they fit through somewhere if the furniture were a little smaller?
        if let s = looser.nearestFreeCell(to: a), let e = looser.cell(of: b), let cells = looser.findPath(from: s, to: e) {
            let short = cells.map { grid.heat.cellCenter(col: $0.col, row: $0.row) }
            if walked - Self.long(short) > 1, let p = zip(cells, short).first(where: { !grid.isFree($0.0.col, $0.0.row) })?.1, let thing = thing(at: p) {
                return Detour(walked: walked, straight: straight, blocker: .tight(thing))
            }
        }
        if room.wallsCrossed(from: a, to: b) > 0 { return Detour(walked: walked, straight: straight, blocker: .wall) }
        let steps = max(Int(straight / 0.05), 1)
        for k in 0...steps {
            let p = simd_mix(a, b, SIMD2(repeating: Float(k) / Float(steps)))
            guard let c = grid.cell(of: p), !grid.isFree(c.col, c.row) else { continue }
            return Detour(walked: walked, straight: straight, blocker: thing(at: p).map { .thing($0) } ?? .wall)
        }
        return Detour(walked: walked, straight: straight, blocker: .wall)
    }

    private func thing(at p: SIMD2<Float>) -> SIMD2<Float>? {
        room.objects.first { $0.contains(p, margin: grid.settings.robotMargin + grid.heat.resolution) }?.center
    }
}
