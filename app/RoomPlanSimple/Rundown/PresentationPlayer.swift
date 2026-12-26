/*
Scan-to-Plan addition: plays a presentation inside Walkthrough (what's said and where you stand: Presentation.swift).

You're walked from stop to stop at eye height, the robot goes ahead, points and acts it out, the card says it out loud.
Drag to look around yourself: the next stop takes over again. With Reduce Motion on you're simply at the next stop.
*/

import RealityKit
import RoomPlan
import UIKit
import simd

@MainActor final class PresentationPlayer {
    let card: RundownCard
    var onClose: (() -> Void)?
    var onDetails: (() -> Void)?
    private(set) var position: SIMD2<Float>, yaw: Float, pitch: Float
    private let tour: TourGuide, guide: RoomGuide, room: CapturedRoom, solid: Entity, floorY: Float, route: (points: [SIMD2<Float>], objective: SIMD2<Float>)?
    private var way: [SIMD2<Float>] = [], speed: Float = 1.4, thing: SIMD3<Float>?, looksAround = false, inFront = SIMD2<Float>.zero
    private var starting: (() -> Void)?, trail: [SIMD2<Float>]?               // the route: you follow the robot
    private static let behind: Float = 1.8

    init(steps: [RundownStep], inputs: FactInputs, room: CapturedRoom, floor: HeatMapGrid, peak: Double, solid: Entity, floorY: Float,
         position: SIMD2<Float>, yaw: Float, pitch: Float) {
        let layout = inputs.layout.avoiding(inputs.tags), spots = GuideSpots(room: layout, floor: floor, peak: peak)
        tour = TourGuide(spots: spots, grid: RouteGrid(heat: floor, room: layout))
        guide = RoomGuide(floorY: floorY, spots: spots)
        card = RundownCard(steps: steps)
        card.canAnswer = false
        self.room = room; self.solid = solid; self.floorY = floorY; self.position = position; self.yaw = yaw; self.pitch = pitch
        route = inputs.route.flatMap { r in r.objective.count == 2 ? (RoomFacts.routePoints(inputs), SIMD2(r.objective[0], r.objective[1])) : nil }
        solid.addChild(guide.root)
        card.onShow = { [weak self] in self?.show($0) }
        card.onClose = { [weak self] in self?.onClose?() }
        card.onDetails = { [weak self] in self?.onDetails?() }
    }

    func end() {
        card.stop()
        card.removeFromSuperview()
        guide.root.removeFromParent()
        solid.findEntity(named: RundownHighlight.name)?.removeFromParent()
    }

    func lookedAround(yaw: Float, pitch: Float) { looksAround = true; self.yaw = yaw; self.pitch = pitch }

    private var eye: SIMD3<Float> { [position.x, floorY + TourGuide.eye, position.y] }

    private func show(_ step: RundownStep) {
        solid.findEntity(named: RundownHighlight.name)?.removeFromParent()
        if let glow = RundownHighlight.make(step.target, room: room, floorY: floorY) { solid.addChild(glow) }
        looksAround = false; thing = nil; way = []; trail = nil; starting = nil
        switch step.target {
        case .spot(let p): thing = [p.x, 0.3, p.y]
        case .objects(let ids) where ids.count == 1:
            thing = room.objects.first { $0.identifier.uuidString == ids[0] }.map { let c = $0.transform.columns.3; return [c.x, c.y - floorY, c.z] }
        case .route where route != nil: follow(step); return
        default: break
        }
        var robot: SIMD2<Float>?
        if let thing {
            let shot = tour.shot(of: SIMD2(thing.x, thing.z), height: thing.y, robotKeeps: step.act == .keepAway ? GuideSpots.keepsAway : 0.8, from: position)
            go(to: shot?.you); robot = shot?.robot
        } else {
            robot = tour.speaker(for: position, looking: SIMD2(-sin(yaw), -cos(yaw)))
            // Next tapped quickly, halfway through a turn: nobody to look at means look into the room, never at a wall
            if robot == nil, let open = tour.openView(from: position) { thing = [open.x, 1.2, open.y] }
        }
        inFront = (way.last ?? position) + SIMD2(-sin(yaw), -cos(yaw)) * 2
        // They pick their place for where you'll be standing, not for where you are now
        let at = way.last ?? position
        guide.explain(step, about: thing, at: robot, route: route, eye: [at.x, floorY + TourGuide.eye, at.y])
    }

    /// The route: first to its start, then along it behind the robot
    private func follow(_ step: RundownStep) {
        guard let route, let first = tour.spots.walk(route.points, shortOf: route.objective).first ?? route.points.first else { return }
        thing = [first.x, 0.8, first.y]
        go(to: tour.shot(of: first, height: 0.8, robotKeeps: 0, from: position)?.you)
        let run = { [weak self] in
            guard let self else { return }
            self.thing = nil
            self.trail = self.tour.way(from: self.position, to: first)
            self.guide.explain(step, about: nil, route: route, eye: self.eye)
        }
        if way.isEmpty { run() } else { starting = run }
    }

    private func go(to spot: SIMD2<Float>?) {
        guard let spot, simd_distance(spot, position) > 0.3 else { return }
        if UIAccessibility.isReduceMotionEnabled { position = spot; return }
        way = tour.way(from: position, to: spot)
        let length = zip([position] + way, way).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        speed = min(max(1.4, length / 5), 3)                                // a long way goes a bit faster, so the voice isn't far ahead of you
    }

    /// The point this many meters further on your way: looking there, and not at the next corner, keeps your nose off the walls
    private func along(_ meters: Float) -> SIMD2<Float>? {
        var left = meters, last = position
        for next in way { let d = simd_distance(last, next); if d >= left { return last + (next - last) * (left / max(d, 0.001)) }; left -= d; last = next }
        return way.last
    }

    func tick(_ dt: Float, in arView: ARView) {
        let dt = min(dt, 0.1), still = UIAccessibility.isReduceMotionEnabled
        // 1. Walk
        var ahead: SIMD2<Float>?
        var left = speed * dt
        while let next = way.first, left > 0 {
            let d = simd_distance(position, next)
            if d <= left { position = next; way.removeFirst(); left -= d } else { position += (next - position) / d * left; ahead = next; left = 0 }
        }
        if way.isEmpty, let run = starting { starting = nil; run() }
        let toGo = zip([position] + way, way).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        // 2. Follow the robot along the route
        if var t = trail, let robot = guide.spot {
            if simd_distance(t.last ?? position, robot) > 0.12 { t.append(robot) }
            var rest = zip(t, t.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) } - Self.behind, step = min(1.6 * dt, max(rest, 0))
            while step > 0, let next = t.first {
                let d = simd_distance(position, next)
                if d <= step { position = next; t.removeFirst(); step -= d } else { position += (next - position) / d * step; step = 0 }
            }
            rest = 0; trail = t
        }
        // 3. Look: where you're walking, then at the thing with the robot in view
        if !looksAround {
            var target: SIMD3<Float>?
            if ahead != nil, toGo > 1.5, let ahead = along(1.6) { target = [ahead.x, floorY + 1.4, ahead.y] }
            else {
                let robot = guide.spot.map { SIMD3($0.x, floorY + 1, $0.y) }, about = thing.map { SIMD3($0.x, floorY + $0.y, $0.z) }
                if let about, let robot { target = eye + simd_normalize(about - eye) + simd_normalize(robot - eye) } else { target = about ?? robot }
            }
            if let target, simd_distance(SIMD2(target.x, target.z), position) > 0.3 {
                let d = target - eye, goal = atan2(-d.x, -d.z)
                let up = min(max(atan2(d.y, simd_length(SIMD2(d.x, d.z))) - 0.16, -0.75), 0.3)       // a bit lower, so it's over the card and not behind it
                let turn = atan2(sin(goal - yaw), cos(goal - yaw)), ease = still ? 1 : 1 - exp(-3 * dt)
                yaw += turn * ease; pitch += (up - pitch) * ease
            }
        }
        // 4. The robot. With nowhere to stand they talk from the top of the card
        guard card.frame.height > 0, let menu = guide.menuPlace(in: arView, feet: CGPoint(x: arView.bounds.maxX - 52, y: card.frame.minY)) else { return }
        guide.tick(menu: menu, door: inFront, eye: eye, busy: true)
    }
}
