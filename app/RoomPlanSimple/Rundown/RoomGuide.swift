/*
Scan-to-Plan addition: Poppy, the little robot who works with you.

 - They live on the SCREEN, standing on the menu, out of the room's way. Tap them to make a plan. Left alone, they pass the time
   (GuideIdles.swift) and in the end nod off.
 - Lead the team (LeadPlayer.swift): they give the briefing out loud, big, standing on its card.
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
    private let figure = PersonFigure(stripe: PlanStage.stripes[0], poppy: true), spots: GuideSpots
    private var at: SIMD2<Float>?                                           // where in the room; nil = on the menu
    private var flight: (since: Double, from: Transform, to: SIMD2<Float>?)?
    private var trip: (since: Double, seconds: Double, from: SIMD2<Float>, to: SIMD2<Float>, over: Float)?
    private var step: RundownStep?, place: SIMD2<Float>?, actingFrom: Double?
    private var about = SIMD3<Float>(0, 0, 0)                               // what this point is about, `about.y` = height over the floor
    private var path: [SIMD2<Float>] = [], pathLength: Float = 0, facing = SIMD2<Float>(1, 0)       // the route they walk
    private var resting: (door: SIMD2<Float>, spot: SIMD2<Float>?)?
    private var firstSeen: Double?, cheerFrom = -10.0
    /// Set every frame by whoever lets them speak: how loud right now, nil = quiet
    var voice: Float?
    private var talking: Float = 0                                          // 0...1, so the hands come up and go down smoothly
    // Passing the time
    private lazy var props = IdleProps(on: figure.root)
    private var idle: (kind: GuideIdle, since: Double)?, bag: [GuideIdle] = [], lastIdle: GuideIdle?, played = 0
    private var nextIdle = 0.0, lastTouch = 0.0, asleepFrom: Double?, wokeAt = -10.0
    private static let sleepsAfter = 60.0
    // Showing how the scan was made (ScanReplay.swift): then they're a drone, and the replay says where they are
    private lazy var form = DroneForm(figure)
    private var scan: ScanReplay?, unfolds: Double?

    init(floorY: Float, spots: GuideSpots) {
        self.spots = spots
        root.name = Self.name
        root.position.y = floorY
        RoomModelBuilder.setDrawOrder(figure.shadow, 100_005)               // after the heat map
        root.addChild(figure.root)
    }

    var isBriefing: Bool { step != nil }

    /// Where they are in the room; nil = on the menu or on the way
    var spot: SIMD2<Float>? { at == nil ? nil : SIMD2(figure.root.position.x, figure.root.position.z) }

    /// A place on the screen as a place in the room: very close to the camera, and very small
    func menuPlace(in arView: ARView, feet at: CGPoint, tall: CGFloat = 64) -> Transform? {
        let camera = arView.cameraTransform, turn = simd_float3x3(camera.rotation), ahead = -turn.columns.2, depth: Float = 0.2
        func spot(_ y: CGFloat) -> SIMD3<Float>? { arView.ray(through: CGPoint(x: at.x, y: y)).map { $0.origin + $0.direction * (depth / simd_dot($0.direction, ahead)) } }
        guard root.scene != nil, let feet = spot(at.y), let top = spot(at.y - tall), (feet + top).sum().isFinite else { return nil }     // no picture yet = no numbers yet
        let upright = simd_quatf(simd_float3x3(columns: (turn.columns.2, turn.columns.1, -turn.columns.0)))         // their front to you, their up = the screen's up
        return Transform(scale: SIMD3(repeating: simd_distance(feet, top) / PersonFigure.height / root.scale(relativeTo: nil).x),
                         rotation: root.orientation(relativeTo: nil).inverse * upright, translation: root.convert(position: feet, from: nil))
    }

    /// You touched the screen, anywhere
    func touched() {
        let now = CACurrentMediaTime()
        if asleepFrom != nil { asleepFrom = nil; wokeAt = now }
        lastTouch = now
        nextIdle = max(nextIdle, now + 6)
    }

    /// Between idles the pauses get longer, and the same one never comes twice in a row
    private func passTime(_ now: Double, busy: Bool) {
        #if DEBUG
        // To look at them all, one after the other: set GUIDE_IDLES=1 in the scheme's environment
        if ProcessInfo.processInfo.environment["GUIDE_IDLES"] != nil, asleepFrom == nil, now - wokeAt > 2 {
            if let playing = idle, Float(now - playing.since) < playing.kind.seconds + 0.4 { return }
            if played < GuideIdle.allCases.count { idle = (GuideIdle.allCases[played], now); played += 1 } else { idle = nil; asleepFrom = now; played = 0 }
            return
        }
        #endif
        if busy { idle = nil; asleepFrom = nil; nextIdle = now + 8; lastTouch = now; props.hide(); return }
        if let playing = idle {
            if Float(now - playing.since) >= playing.kind.seconds { idle = nil; props.hide(); nextIdle = now + 9 + 5 * Double(min(played, 4)) + .random(in: 0...3) }
            return
        }
        if asleepFrom == nil, now - lastTouch > Self.sleepsAfter { asleepFrom = now }
        guard asleepFrom == nil, now >= nextIdle, now - wokeAt > 2 else { return }
        if bag.isEmpty { bag = GuideIdle.allCases.shuffled(); if bag.last == lastIdle { bag.swapAt(0, bag.count - 1) } }
        let next = bag.removeLast()
        idle = (next, now); lastIdle = next; played += 1
    }

    /// Hello again, from where they stand on the menu
    func wave() { idle = nil; asleepFrom = nil; firstSeen = CACurrentMediaTime() - 0.6 }

    func cheer() { idle = nil; if !UIAccessibility.isReduceMotionEnabled { cheerFrom = CACurrentMediaTime() } }

    /// The Rundown moved to another point. `about` = the middle of the thing it's about, `route` = the way in and where it goes, if it's about that
    /// `at` = where to stand, if that's already decided (Presentation: so they're in the picture)
    func explain(_ new: RundownStep, about thing: SIMD3<Float>?, at chosen: SIMD2<Float>? = nil, route: (points: [SIMD2<Float>], objective: SIMD2<Float>)?, eye world: SIMD3<Float>) {
        step = new; actingFrom = nil; place = nil; path = []
        let eye = root.convert(position: world, from: nil)
        if new.act == .walk || new.act == .leave {
            // They show the way, but never walk on orange or red floor. `.walk` ends before the hot spot it goes to, `.leave` at the door
            guard let route, let end = route.points.last else { return }
            path = spots.walk(route.points, shortOf: new.act == .walk ? route.objective : nil)
            pathLength = zip(path, path.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
            about = new.act == .walk ? [route.objective.x, 0.1, route.objective.y] : [end.x, 1, end.y]
            place = path.first ?? spots.watchPoint(SIMD2(about.x, about.z), near: 0.8, eye: eye)
        } else if let thing {
            about = thing
            place = chosen ?? spots.watchPoint(SIMD2(thing.x, thing.z), near: new.act == .keepAway ? GuideSpots.keepsAway : 0.8, eye: eye)
        } else { place = chosen }
    }

    /// Where they are after `d` meters of the route, and which way it goes there
    private func onPath(_ d: Float) -> (at: SIMD2<Float>, way: SIMD2<Float>) {
        var left = d
        for (a, b) in zip(path, path.dropFirst()) {
            let l = simd_distance(a, b)
            if left <= l, l > 0 { return (a + (b - a) * (left / l), (b - a) / l) }
            left -= l
        }
        return (path.last ?? .zero, facing)
    }

    /// The Rundown closed: back to the menu
    func finish() { step = nil; place = nil; actingFrom = nil; path = [] }

    /// A plan closed: its first person is them, so they fly back from there
    func comeBack(from spot: SIMD2<Float>) {
        figure.root.transform = Flight.standing(at: spot)
        at = spot; flight = nil; trip = nil
    }

    /// Where they talk from when there's nothing to point at: near the way in, by the same rules. nil = nowhere to stand, so they stay on the menu
    private func rest(by door: SIMD2<Float>, eye: SIMD3<Float>) -> SIMD2<Float>? {
        if resting?.door != door { resting = (door, spots.watchPoint(door, near: 0, eye: eye)) }
        return resting?.spot
    }

    func fly(_ replay: ScanReplay) { finish(); idle = nil; props.hide(); at = nil; flight = nil; trip = nil; unfolds = nil; scan = replay }

    /// It's over. Cut short, they fly home from where they are and change back on the way
    func landed() {
        guard scan != nil else { return }
        scan = nil
        let now = CACurrentMediaTime()
        firstSeen = now - 10; lastTouch = now; nextIdle = now + 9
        if form.amount > 0.1 { unfolds = now; flight = (now, figure.root.transform, nil) } else { form.set(0, time: now); cheer() }
    }

    /// Every frame while they're shown. `menu` = their place on the screen, `door` = the way in, `busy` = you're doing something, so no idles
    func tick(menu: Transform, door: SIMD2<Float>, eye world: SIMD3<Float>, busy: Bool) {
        let now = CACurrentMediaTime(), eye = root.convert(position: world, from: nil), still = UIAccessibility.isReduceMotionEnabled
        figure.lightSpeaker(voice)
        talking += ((voice == nil ? 0 : 1) - talking) * 0.12
        if let scan { scan.pose(figure, form, menu: menu, eye: eye, comesUp: firstSeen == nil, time: now); return }
        defer {
            if let since = unfolds {
                let left = 1 - Float((now - since) / 0.5)
                form.set(max(left, 0), time: now)
                if left <= 0 { unfolds = nil }
            }
        }
        let goal = step == nil ? nil : place ?? trip?.to ?? at ?? flight?.to ?? rest(by: door, eye: eye)       // a point without its own spot: they stay where they are
        if still { at = goal; flight = nil; trip = nil }

        if goal != nil || flight != nil || at != nil { idle = nil; asleepFrom = nil; props.hide(); lastTouch = now; nextIdle = now + 8 }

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
            if firstSeen == nil { firstSeen = now; lastTouch = now; nextIdle = now + 9 }
            let since = Float(now - firstSeen!), wave = (since - 0.6) / 1.8, cheer = Float(now - cheerFrom)
            var spot = menu
            if !still { spot.translation -= menu.rotation.act([0, 1, 0]) * (PersonFigure.height * menu.scale.x * 1.1 * (1 - Flight.smooth(since / 0.6))) }
            figure.stand(on: spot, time: now, cheer: cheer < 1 ? cheer : 0, wave: !still && wave > 0 && wave < 1 ? wave : 0) {
                guard !still, wave >= 1, cheer >= 1 else { props.hide(); return }
                if talking > 0.02 { props.hide(); figure.talk(talking, loud: voice ?? 0, time: now); return }
                passTime(now, busy: busy || step != nil)
                if let idle { figure.play(idle.kind, Float(now - idle.since), props) }
                else if let asleepFrom { figure.sleep(Float(now - asleepFrom), props) }
                else if now - wokeAt < 1.2 { figure.wakeUp(Float(now - wokeAt), props) }
            }
            return
        }
        // 3. From one place in the room to the next
        if (trip?.to ?? here) != goal {
            let from = trip == nil ? here : SIMD2(figure.root.position.x, figure.root.position.z)
            trip = (now, Double(min(max(0.6 + simd_distance(from, goal) * 0.2, 0.8), 2)), from, goal, spots.isOpen(from, goal) ? 0.25 : 2.6)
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
        switch step.act {
        case .keepAway where place != nil: figure.point(at: p, to: about, look: eye, saying: .stop, t: t, time: now)
        case .hazard where place != nil: figure.point(at: p, to: about, look: eye, saying: .no, t: t, time: now)
        case .unidentified where place != nil: figure.wonder(at: p, about: about, look: eye, t: t, time: now)
        case .show where place != nil, .walk where path.isEmpty && place != nil, .leave where path.isEmpty && place != nil: figure.point(at: p, to: about, look: eye, saying: .here, t: t, time: now)
        case .dontKnow: figure.shrug(at: p, look: eye, t: t, time: now)
        case .walk where !path.isEmpty, .leave where !path.isEmpty:
            let seconds = min(max(pathLength / 1.2, 2), 8), done = still ? 1 : min(Float(t) / seconds, 1), walked = pathLength * done, (spot, way) = onPath(walked)
            self.at = spot; place = spot                                     // so the next point starts from here
            guard done < 1 else { figure.point(at: [spot.x, 0, spot.y], to: about, look: eye, saying: .here, t: max(t - Double(seconds), 0), time: now); return }
            facing += (way - facing) * 0.15
            figure.pose(at: [spot.x, 0, spot.y], heading: facing, walked: walked, speed: 1, poleTo: nil)
        default: figure.wait(at: p, look: eye, time: now)
        }
    }

    /// From the feet to the helmet, in the world, to see if a tap was on them
    var body: [SIMD3<Float>] { (0...8).map { figure.root.convert(position: [0, 0.1 + 0.19 * Float($0), 0], to: nil) } }
}
