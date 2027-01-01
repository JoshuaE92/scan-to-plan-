/*
Scan-to-Plan addition: one person on the team you lead (LeadPlayer.swift).

The same little figure as everywhere in the app, dressed for the job:
  Enrico, the surveyor    a meter in his hand, a lamp and an antenna on his helmet
  Leona, the extractor    a thick apron, dark gloves, a hard hat, and long tongs on her back
  Richard, the hauler     an orange vest, work gloves and a cap. He pushes the container
A teammate only knows how to walk, wait and count their own dose. What they do and say: LeadPlayer.
*/

import RealityKit
import UIKit
import simd

@MainActor final class Teammate {
    enum Role { case surveyor, extractor, hauler }
    enum Step { case say(String), walk([SIMD2<Float>], String), measure([String]), take(String), putDown, grabCart, leaveCart, out }

    let name: String, role: Role, figure: PersonFigure
    var steps: [Step] = [], next = 1, busyUntil = 0.0
    var at: SIMD2<Float>, facing = SIMD2<Float>(1, 0), walked: Float = 0
    var dose = 0.0, isOut = false, isCarrying = false, isPushing = false, overLimit = false, isGone = false
    var place: String?, warned = false
    var reaching: SIMD3<Float>?                             // where the end of the tongs is
    private let tongs = Entity()

    static let speed: Float = 1.0                           // m/s. Slower would be true to protective gear, but dull to watch

    init(_ name: String, _ role: Role, color: EquipmentColor, at: SIMD2<Float>) {
        self.name = name; self.role = role; self.at = at
        figure = PersonFigure(stripe: color)
        RoomModelBuilder.setDrawOrder(figure.shadow, 2)
        typealias M = EquipmentModels
        let dark = M.color(0.13, 0.14, 0.17), yellow = M.color(0.98, 0.78, 0.15), steel = M.color(0.80, 0.83, 0.88)
        switch role {
        case .surveyor:
            let hand = figure.hands[1]
            hand.addChild(M.box([0.20, 0.13, 0.13], at: [0.12, 0.05, 0], yellow))
            hand.addChild(M.box([0.10, 0.012, 0.09], at: [0.10, 0.12, 0], M.color(0.55, 0.93, 1)))
            hand.addChild(M.bar([0.20, 0.05, 0], [0.42, -0.04, 0], thick: [0.045, 0.045], dark))
            figure.head.addChild(M.box([0.07, 0.07, 0.11], at: [0.24, 0.20, 0], yellow))
            figure.head.addChild(M.bar([-0.05, 0.22, 0.14], [-0.05, 0.52, 0.14], thick: [0.02, 0.02], dark))
            figure.head.addChild(M.box([0.05, 0.05, 0.05], at: [-0.05, 0.53, 0.14], yellow))
        case .hauler:
            let orange = M.color(1, 0.50, 0.12), silver = M.color(0.88, 0.90, 0.93)
            figure.body.addChild(M.box([0.05, 0.40, 0.38], at: [0.27, 0.74, 0], orange))
            figure.body.addChild(M.box([0.055, 0.05, 0.40], at: [0.27, 0.70, 0], silver))
            figure.head.addChild(M.box([0.42, 0.10, 0.42], at: [-0.02, 0.23, 0], orange))
            figure.head.addChild(M.box([0.20, 0.03, 0.34], at: [0.26, 0.19, 0], orange))
            for hand in figure.hands { hand.model?.materials = [M.material(yellow)] }
        case .extractor:
            figure.body.addChild(M.box([0.05, 0.46, 0.40], at: [0.27, 0.72, 0], M.color(0.30, 0.34, 0.42)))
            figure.body.addChild(M.box([0.055, 0.05, 0.42], at: [0.27, 0.93, 0], yellow))
            figure.head.addChild(M.box([0.50, 0.045, 0.50], at: [0, 0.18, 0], yellow))
            figure.head.addChild(M.box([0.36, 0.13, 0.36], at: [0, 0.25, 0], yellow))
            for hand in figure.hands { hand.model?.materials = [M.material(dark)] }
            tongs.addChild(M.bar([-0.31, 0.45, -0.32], [-0.31, 1.45, 0.32], thick: [0.045, 0.045], steel))
            tongs.addChild(M.bar([-0.31, 1.40, 0.29], [-0.31, 1.62, 0.32], thick: [0.03, 0.03], dark))
            tongs.addChild(M.bar([-0.31, 1.40, 0.29], [-0.31, 1.55, 0.44], thick: [0.03, 0.03], dark))
            figure.float.addChild(tongs)
        }
    }

    /// One step along `way`. true = there
    func walk(_ way: [SIMD2<Float>], _ dt: Double) -> Bool {
        var left = Self.speed * Float(dt)
        while left > 0, next < way.count {
            let d = way[next] - at, long = simd_length(d)
            if long > 1e-4 { facing = simd_normalize(simd_mix(facing, d / long, SIMD2(repeating: 0.2)) + SIMD2(1e-5, 0)) }
            if long <= left { at = way[next]; next += 1; left -= long; walked += long } else { at += d / long * left; walked += left; left = 0 }
        }
        pose(moving: true)
        return next >= way.count
    }

    func pose(moving: Bool) {
        tongs.isEnabled = reaching == nil
        figure.pose(at: [at.x, 0, at.y], heading: facing, walked: walked, speed: moving ? Self.speed : 0, poleTo: reaching, busy: Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 1000)))
    }

    /// Standing by, looking at `eye` (you)
    func stand(_ eye: SIMD3<Float>, wave: Float = 0) {
        if reaching != nil { pose(moving: false); return }
        tongs.isEnabled = true
        figure.wait(at: [at.x, 0, at.y], look: eye, time: CACurrentMediaTime(), wave: wave)
    }

    var now: LeadSession.Person { .init(at: at, facing: facing, walked: walked, dose: dose, reaching: reaching, isCarrying: isCarrying, isPushing: isPushing, isOut: isOut, isGone: isGone) }

    func become(_ p: LeadSession.Person) {
        at = p.at; facing = p.facing; walked = p.walked; dose = p.dose; reaching = p.reaching
        isCarrying = p.isCarrying; isPushing = p.isPushing; isOut = p.isOut; isGone = p.isGone
    }

    func clear() { steps = []; next = 1; busyUntil = 0 }
}
