/*
Scan-to-Plan addition: the little robot who works with you.

 - They live on the SCREEN, standing on the menu, out of the room's way. Tap them to make a plan.
 - The Rundown: they fly into the room, act out what the card says, and fly back to the menu when it closes. They never say anything
   themselves: the words are the Rundown's (RoomFacts.swift, plain code from the scan), so nothing here can be made up.
 - A plan (PlanPlayer.swift): they fly to the way in and stay for the whole plan. One trip in, one trip out.

They're one 3D figure all along: on the menu they're just very small and very close to the camera, so flying in has no cut.
In the room they keep their distance from the hottest spot: a guide standing in the red would say the wrong thing.
With Reduce Motion on, they're simply where they need to be.
*/

import RealityKit
import UIKit
import simd

/// A way through the air, in the room's frame. A Transform = where, which way is up, and how big
enum Flight {
    static let seconds = 1.2
    static func smooth(_ x: Float) -> Float { let x = min(max(x, 0), 1); return x * x * (3 - 2 * x) }

    static func standing(at p: SIMD2<Float>) -> Transform { Transform(translation: [p.x, 0, p.y]) }

    /// Between the menu and the room, `s` 0...1. `ahead` = the way they face: where they're going, then you
    static func leg(_ s: Float, from a: Transform, to b: Transform, eye: SIMD3<Float>) -> (now: Transform, ahead: SIMD3<Float>) {
        let f = smooth(s), at = a.translation + (b.translation - a.translation) * f
        return (Transform(scale: a.scale + (b.scale - a.scale) * f, rotation: simd_slerp(a.rotation, b.rotation, f), translation: at),
                s < 0.7 ? b.translation - a.translation : eye - at)
    }

    /// Between two places in the room: up, over what's in the way, and down
    static func hop(_ s: Float, from a: SIMD2<Float>, to b: SIMD2<Float>, over: Float) -> SIMD3<Float> {
        let p = a + (b - a) * smooth(s)
        return [p.x, over * smooth(min(s, 1 - s) * 3), p.y]
    }
}

@MainActor final class RoomGuide {
    static let name = "RoomGuide"
    let root = Entity()
    private let figure = PersonFigure(stripe: PlanStage.stripes[0]), room: RoomLayout?, floor: HeatMapGrid?
    private var at: SIMD2<Float>?                                           // where in the room; nil = on the menu
    private var flight: (since: Double, from: Transform, to: SIMD2<Float>?)?
    private var trip: (since: Double, seconds: Double, from: SIMD2<Float>, to: SIMD2<Float>, over: Float)?
    private var step: RundownStep?, place: SIMD2<Float>?, actingFrom: Double?
    private var firstSeen: Double?, cheerFrom = -10.0

    /// `floor` = the heat map, because it knows which floor was scanned
    init(floorY: Float, room: RoomLayout?, floor: HeatMapGrid?) {
        self.room = room; self.floor = floor
        root.name = Self.name
        root.position.y = floorY
        RoomModelBuilder.setDrawOrder(figure.shadow, 100_005)               // after the heat map
        root.addChild(figure.root)
    }

    var isBriefing: Bool { step != nil }

    func cheer() { if !UIAccessibility.isReduceMotionEnabled { cheerFrom = CACurrentMediaTime() } }

    /// The Rundown moved to another point
    func explain(_ new: RundownStep, eye: SIMD3<Float>) {
        step = new; actingFrom = nil; place = nil
        if case .spot(let hot) = new.target, new.act == .keepAway { place = watchPoint(hot, eye: root.convert(position: eye, from: nil)) }
    }

    /// The Rundown closed: back to the menu
    func finish() { step = nil; place = nil; actingFrom = nil }

    /// A plan closed: its first person is them, so they fly back from there
    func comeBack(from spot: SIMD2<Float>) {
        figure.root.transform = Flight.standing(at: spot)
        at = spot; flight = nil; trip = nil
    }

    /// Every frame while they're shown. `menu` = their place on the screen, `door` = the way in
    func tick(menu: Transform, door: SIMD2<Float>, eye world: SIMD3<Float>) {
        let now = CACurrentMediaTime(), eye = root.convert(position: world, from: nil), still = UIAccessibility.isReduceMotionEnabled
        let goal = step == nil ? nil : place ?? trip?.to ?? at ?? flight?.to ?? door       // a point without its own spot: they stay where they are
        if still { at = goal; flight = nil; trip = nil }

        // 1. Between the menu and the room
        if (goal == nil) != ((flight.map { $0.to } ?? at) == nil) {
            flight = (now, at == nil && flight == nil ? menu : figure.root.transform, goal)
            if goal == nil, let from = flight?.from { flight?.from = Transform(scale: from.scale, rotation: at == nil ? from.rotation : simd_quatf(angle: 0, axis: [0, 1, 0]), translation: from.translation) }
            trip = nil
        }
        if let f = flight {
            let s = Float((now - f.since) / Flight.seconds)
            if s < 1 {
                let leg = Flight.leg(s, from: f.from, to: f.to.map(Flight.standing) ?? menu, eye: eye)
                figure.fly(through: leg.now, ahead: leg.ahead, time: now)
                return
            }
            at = f.to; flight = nil
        }
        // 2. On the menu. The first time they come up from behind it and wave
        guard let goal, let here = at else {
            if firstSeen == nil { firstSeen = now }
            let since = Float(now - firstSeen!), wave = (since - 0.6) / 1.8, cheer = Float(now - cheerFrom)
            var spot = menu
            if !still { spot.translation -= menu.rotation.act([0, 1, 0]) * (PersonFigure.height * menu.scale.x * 1.1 * (1 - Flight.smooth(since / 0.6))) }
            figure.stand(on: spot, time: now, cheer: cheer < 1 ? cheer : 0, wave: !still && wave > 0 && wave < 1 ? wave : 0)
            return
        }
        // 3. From one place in the room to the next
        if (trip?.to ?? here) != goal {
            let from = trip == nil ? here : SIMD2(figure.root.position.x, figure.root.position.z)
            trip = (now, Double(min(max(0.6 + simd_distance(from, goal) * 0.2, 0.8), 2)), from, goal, isOpen(from, goal) ? 0.25 : 2.6)
        }
        if let t = trip {
            let s = Float((now - t.since) / t.seconds)
            if s < 1 { figure.fly(at: Flight.hop(s, from: t.from, to: t.to, over: t.over), heading: t.to - t.from, time: now); return }
            trip = nil; at = t.to
        }
        // 4. There: act it out
        guard let step, let at else { return }
        if actingFrom == nil { actingFrom = now }
        let t = now - actingFrom!, p = SIMD3(at.x, 0, at.y)
        switch (step.act, step.target) {
        case (.keepAway, .spot(let hot)): figure.warn(at: p, about: [hot.x, 0.1, hot.y], look: eye, t: t, time: now)
        case (.dontKnow, _): figure.shrug(at: p, look: eye, t: t, time: now)
        default: figure.wait(at: p, look: eye, time: now)
        }
    }

    /// From the feet to the helmet, in the world, to see if a tap was on them
    var body: [SIMD3<Float>] { (0...8).map { figure.root.convert(position: [0, 0.1 + 0.19 * Float($0), 0], to: nil) } }

    private func isOpen(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        guard let room else { return false }
        return !room.wallSegmentsWithDoorways().contains { RouteGrid.distance(from: a, to: $0) < 0.3 || RoomLayout.intersection(a, b, $0.a, $0.b) != nil }
            && !room.objects.contains { o in (0...20).contains { o.contains(a + (b - a) * (Float($0) / 20), margin: 0.3) } }
    }

    /// Open scanned floor 1.7 to 3.5 m from the hot spot, as cool as it gets, in plain sight of it, not through a door, where you can see them, and
    /// beside or behind it as you see it, so they don't stand in front
    private func watchPoint(_ hot: SIMD2<Float>, eye: SIMD3<Float>) -> SIMD2<Float>? {
        guard let room else { return nil }
        /// The estimate there; nil = not scanned
        func level(_ p: SIMD2<Float>) -> Float? {
            guard let floor else { return 0 }
            let col = Int((p.x - floor.originX) / floor.resolution), row = Int((p.y - floor.originZ) / floor.resolution)
            guard col >= 0, row >= 0, col < floor.width, row < floor.height, floor.inside[row * floor.width + col] else { return nil }
            return floor.values[row * floor.width + col]
        }
        let walls = room.wallSegmentsWithDoorways(), toYou = simd_normalize(SIMD2(eye.x, eye.z) - hot + SIMD2(1e-4, 0))
        /// A wall or a tall thing between you and them (their middle, 1 m up). Walls are see-through, but they wash everything out
        func hidden(_ p: SIMD2<Float>) -> Bool {
            let you = SIMD2(eye.x, eye.z)
            func lineHeight(_ at: SIMD2<Float>) -> Float { 1 + (eye.y - 1) * simd_distance(p, at) / max(simd_distance(p, you), 0.01) }
            if walls.contains(where: { w in RoomLayout.intersection(p, you, w.a, w.b).map { lineHeight($0) < 2.6 } ?? false }) { return true }
            return (1...30).contains { let q = p + simd_normalize(you - p + SIMD2(1e-4, 0)) * Float($0) * 0.1; return room.objects.contains { $0.contains(q) && $0.top > lineHeight(q) } }
        }
        let hottest = max(level(hot) ?? 0, 0.001)
        var best: (spot: SIMD2<Float>, cost: Float)?
        for r in stride(from: Float(1.7), through: 3.5, by: 0.3) {
            for k in 0..<36 {
                let a = Float(k) * .pi / 18, way = SIMD2(cos(a), sin(a)), p = hot + way * r
                guard let here = level(p), !room.passages.contains(where: { RoomLayout.intersection(p, hot, $0.a, $0.b) != nil }),
                      !walls.contains(where: { RouteGrid.distance(from: p, to: $0) < 0.4 || RoomLayout.intersection(p, hot, $0.a, $0.b) != nil }),
                      !room.objects.contains(where: { $0.contains(p, margin: 0.35) }) else { continue }
                let front = simd_dot(way, toYou), cost = (front > 0.5 ? front * 2 : abs(front)) + (hidden(p) ? 3 : 0) + 4 * here / hottest + r * 0.1
                if cost < best?.cost ?? .infinity { best = (p, cost) }
            }
        }
        return best?.spot
    }
}
