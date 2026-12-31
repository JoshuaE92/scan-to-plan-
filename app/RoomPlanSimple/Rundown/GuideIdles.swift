/*
Scan-to-Plan addition: the small things the robot does on the menu while nothing is going on (RoomGuide.swift decides when).

Where the ideas come from: Astro Bot (never just "breathing": wants your attention), EVE in WALL-E (all acting is in how head, body and
hands sit together, and in the eyes), Anki's Vector robot (always a little motion, a small hint before a big move, a pause after each),
and the classic game idles (Mario falls asleep, Sonic looks at you). And Clippy, for what NOT to do: cute once, annoying the third time.
So: one at a time, the pauses get longer, nothing while you're busy, then they nod off. No sounds, no words.

Everything is a pose for a moment `t` (seconds), laid over the normal standing pose, fading in and out so nothing snaps.
Local frame: +x = toward you, +y = up, +z = your left.
*/

import Foundation
import RealityKit
import simd

enum GuideIdle: CaseIterable {
    case knock, peek, sneeze, dance, juggle, stretch
    var seconds: Float {
        switch self {
        case .knock: return 3.4
        case .peek: return 4.2
        case .sneeze: return 3.2
        case .dance: return 4.8
        case .juggle: return 5.6
        case .stretch: return 3.4
        }
    }
}

/// What the idles need besides the robot: three balls and three Zs. Hidden until used
@MainActor final class IdleProps {
    let balls: [ModelEntity], zs: [Entity]

    init(on robot: Entity) {
        // Not orange, yellow or green: those colors mean radiation in this app
        balls = [EquipmentModels.color(0.55, 0.36, 0.96), EquipmentModels.color(0.16, 0.72, 0.75), EquipmentModels.color(1, 1, 1)].map {
            ModelEntity(mesh: .generateSphere(radius: 0.085), materials: [EquipmentModels.material($0)])
        }
        zs = (0..<3).map { _ in
            let z = Entity(), white = EquipmentModels.color(0.80, 0.90, 1)
            for y in [Float(-0.08), 0.08] { z.addChild(EquipmentModels.box([0.03, 0.035, 0.17], at: [0, y, 0], white)) }
            let slash = EquipmentModels.box([0.03, 0.035, 0.21], at: .zero, white)
            slash.orientation = simd_quatf(from: [0, 0, 1], to: simd_normalize([0, -0.16, 0.14]))
            z.addChild(slash)
            return z
        }
        for p in balls + zs { p.isEnabled = false; robot.addChild(p) }
    }

    func hide() { for p in balls + zs where p.isEnabled { p.isEnabled = false } }
}

extension PersonFigure {

    private static func ease(_ x: Float) -> Float { let x = min(max(x, 0), 1); return x * x * (3 - 2 * x) }
    /// 0 → 1 between `a` and `b`
    private static func ramp(_ t: Float, _ a: Float, _ b: Float) -> Float { ease((t - a) / (b - a)) }
    /// Up from `a`, back down by `b`: one hop
    private static func arc(_ t: Float, _ a: Float, _ b: Float) -> Float { t <= a || t >= b ? 0 : sin((t - a) / (b - a) * .pi) }
    private static func turn(_ yaw: Float, _ up: Float, _ tilt: Float) -> simd_quatf {
        simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: up, axis: [0, 0, 1]) * simd_quatf(angle: tilt, axis: [1, 0, 0])
    }

    /// Lays a pose over the standing one, `e` 0...1 = how much of it
    private func lay(_ e: Float, hands to: [SIMD3<Float>], head look: simd_quatf, lift: Float = 0, lean: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0]), size: SIMD3<Float> = .one, eyes open: Float? = nil) {
        for (hand, spot) in zip(hands, to) { hand.position += (spot - hand.position) * e }
        head.orientation = simd_slerp(head.orientation, look, e)
        float.position.y += lift * e
        float.orientation = simd_slerp(float.orientation, lean, e)
        float.scale += (size - float.scale) * e
        if let open { openEyes(1 + (open - 1) * e) }
    }

    /// Talking to you, over the standing pose: the hands take turns, the head moves along with the words. `e` 0...1 = how much of it
    func talk(_ e: Float, loud: Float, time: Double) {
        let t = Float(time.truncatingRemainder(dividingBy: 1000)), tilt = 0.10 * sin(t * 0.9) + 0.05 * sin(t * 2.3)
        let to: [SIMD3<Float>] = [Float(-1), 1].map { side in
            let turn = max(0, sin(t * 1.5 + (side < 0 ? 0 : .pi))), up = turn * turn * (3 - 2 * turn)                  // one hand at a time
            return [0.12 + 0.24 * up, 0.80 + 0.30 * up + 0.05 * loud * up, side * (0.31 + 0.09 * up)]
        }
        lay(e, hands: to, head: Self.turn(0.16 * sin(t * 0.7), 0.02 + 0.07 * loud, tilt), lift: 0.012 * loud, lean: simd_quatf(angle: 0.03 * sin(t * 1.5), axis: [1, 0, 0]))
    }

    /// Call after the standing pose (`wait`), every frame. hands[0] is on your right, hands[1] on your left
    func play(_ idle: GuideIdle, _ t: Float, _ props: IdleProps) {
        let e = min(Self.ramp(t, 0, 0.35), 1 - Self.ramp(t, idle.seconds - 0.35, idle.seconds))
        props.hide()
        switch idle {

        case .knock:                                                        // comes up to the glass, knocks three times, waits for an answer
            let near = Self.ramp(t, 0, 0.5) - Self.ramp(t, 2.9, 3.4), knock = t > 0.7 && t < 1.75 ? abs(sin((t - 0.7) / 0.35 * .pi)) : 0, asks = Self.ramp(t, 1.9, 2.2)
            lay(e, hands: [[0.10, 0.78, -0.32], [0.50, 1.20 + 0.10 * knock, 0.36]], head: Self.turn(0, 0.05, 0.32 * asks), size: SIMD3(repeating: 1 + 0.32 * near), eyes: 1 + 0.2 * asks)
            hands[1].scale = SIMD3(repeating: 1 + e * (0.35 + 0.6 * knock))

        case .peek:                                                         // ducks behind the menu, peeks over it, pops back up
            let down = Self.ramp(t, 0.15, 0.55) - Self.ramp(t, 3.0, 3.25), peeks = Self.ramp(t, 1.1, 1.6) - Self.ramp(t, 3.0, 3.2)
            let y = -1.75 * down + 0.52 * peeks + 0.22 * Self.arc(t, 3.2, 3.6)
            let side = t > 1.7 && t < 2.9 ? 0.75 * sin((t - 1.7) / 1.2 * 2 * .pi) : 0
            let grip = peeks * (1 - Self.ramp(t, 2.9, 3.1))                   // fingers on the edge
            lay(e, hands: [Float(-1), 1].map { [0.05 + 0.32 * grip, 0.78 + 0.49 * grip, $0 * (0.30 + 0.12 * grip)] }, head: Self.turn(side, 0, 0), lift: y, eyes: t > 3.2 ? 1.2 : 1)
            // The menu is a bit see-through, so what's behind it goes away
            body.isEnabled = y > -0.9; head.isEnabled = y > -1.5
            for h in hands { h.isEnabled = y > -0.7 || grip > 0.5 }

        case .sneeze:                                                       // ah... ah... CHOO: the helmet pops off, spins once and lands
            let build = Self.ramp(t, 0.1, 1.2) + 0.12 * sin(t * 14) * Self.ramp(t, 0.6, 1.2), out = t > 1.25, up = Self.arc(t, 1.25, 1.95), after = Self.ramp(t, 2.1, 2.3)
            let spin = Self.ramp(t, 1.25, 1.95) * 2 * .pi
            lay(e, hands: [Float(-1), 1].map { out ? [0.05, 0.72 + 0.62 * up, $0 * (0.36 + 0.12 * up)] : [0.10 + 0.22 * build, 0.78 + 0.42 * build, $0 * (0.30 - 0.08 * build)] },
                head: out ? Self.turn(0, -0.25 * (1 - after), 0.20 * after) : Self.turn(0, 0.42 * build, 0),
                lift: out ? -0.08 * Self.arc(t, 1.25, 1.5) : 0.05 * build, lean: simd_quatf(angle: out ? -0.28 * (1 - Self.ramp(t, 1.3, 1.9)) : 0.12 * build, axis: [0, 0, 1]),
                size: [1, 1 - 0.12 * Self.arc(t, 1.92, 2.15), 1], eyes: out ? (t < 1.6 ? 0.1 : t < 2.3 ? 1.3 : 1) : max(0.12, 1 - build))
            head.position.y = Self.helmetY + 0.60 * up
            if up > 0 { head.orientation = simd_quatf(angle: spin, axis: [0, 1, 0]) }

        case .dance:                                                        // side to side, happy eyes
            let beat = t * 2 * .pi / 1.2, s = sin(beat), up = abs(sin(beat))
            lay(e, hands: [[0.20, 0.98 + 0.26 * s, -0.40], [0.20, 0.98 - 0.26 * s, 0.40]], head: Self.turn(0, 0.06, -0.20 * s), lift: 0.09 * up,
                lean: simd_quatf(angle: 0.20 * s, axis: [1, 0, 0]) * simd_quatf(angle: 0.25 * sin(beat / 2), axis: [0, 1, 0]), size: [1, 0.96 + 0.07 * up, 1], eyes: 0.35)

        case .juggle:                                                       // three balls. The last one lands on their head
            let show = Self.ramp(t, 0.2, 0.5), ends: Float = 4.0, period: Float = 1.5
            var highest: SIMD3<Float> = [0.4, 1.2, 0]
            for (i, ball) in props.balls.enumerated() {
                let u = (t / period + Float(i) / 3).truncatingRemainder(dividingBy: 1), over = (u * 2).truncatingRemainder(dividingBy: 1), side: Float = u < 0.5 ? 1 : -1
                var p = SIMD3<Float>(0.30, 0.90 + 1.15 * 4 * over * (1 - over), side * (0.46 - 0.92 * over)), size = show
                if t > ends {                                               // two are caught, one comes down on the helmet and rolls off
                    size = i == 0 ? 1 - Self.ramp(t, 5.0, 5.2) : 1 - Self.ramp(t, ends, ends + 0.15)
                    let fall = min((t - ends) / 0.45, 1), roll = Self.ramp(t, 4.6, 5.2)
                    // It goes on from where it was in the air at that moment (1.92 m up, a bit to the side)
                    if i == 0 { p = [0.30 - 0.25 * fall + 0.1 * roll, 1.92 - 0.20 * fall + 1.6 * fall * (1 - fall) + 0.16 * Self.arc(t, ends + 0.45, ends + 0.7) - 0.75 * roll * roll, -0.153 * (1 - fall) - 0.5 * roll] }
                }
                ball.isEnabled = size > 0.02
                ball.position = p; ball.scale = SIMD3(repeating: max(size, 0.01))
                if p.y > highest.y { highest = p }
            }
            let s = sin(t * 2 * .pi / (period / 2)), hit = Self.arc(t, ends + 0.42, ends + 0.72), juggling = 1 - Self.ramp(t, ends, ends + 0.3)
            lay(e, hands: [[0.20 * juggling + 0.05, 0.80 + 0.06 * s * juggling, -0.30 - 0.16 * juggling], [0.20 * juggling + 0.05, 0.80 - 0.06 * s * juggling, 0.30 + 0.16 * juggling]],
                head: t < ends + 0.42 ? Self.turn(-highest.z * 0.5, 0.36, 0) : Self.turn(0, 0, 0.15), lift: -0.10 * hit, size: [1, 1 - 0.14 * hit, 1], eyes: t > ends + 0.42 && t < ends + 0.9 ? 0.12 : 1.1)

        case .stretch:                                                      // reaches up, eyes shut, a little shake, lets go
            let up = Self.ramp(t, 0.2, 1.0) - Self.ramp(t, 2.2, 2.7), shake = up * 0.02 * sin(t * 38) * Self.ramp(t, 1.1, 1.5)
            lay(e, hands: [Float(-1), 1].map { [0.02, 0.78 + 0.98 * up, $0 * (0.34 - 0.08 * up) + shake] }, head: Self.turn(0, 0.28 * up, 0), lift: 0.05 * up,
                lean: simd_quatf(angle: 0.10 * up * sin(t * 2), axis: [1, 0, 0]), size: [1 - 0.05 * up, 1 + 0.10 * up, 1 - 0.05 * up], eyes: 1 - 0.9 * up)
        }
    }

    /// Nobody needs them: nods off. Now and then the head jerks up, and sinks again. `t` = seconds asleep
    func sleep(_ t: Float, _ props: IdleProps) {
        let e = Self.ramp(t, 0, 1.6), cycle = t.truncatingRemainder(dividingBy: 9), jerk = t > 8 ? Self.ramp(cycle, 0, 0.15) - Self.ramp(cycle, 0.6, 2.0) : 0, breath = sin(t * 1.3)
        lay(e, hands: [[0.12, 0.70, -0.24], [0.12, 0.70, 0.24]], head: Self.turn(0, -0.42 * (1 - jerk) + 0.03 * breath, 0.16 * (1 - jerk)), lift: -0.03 + 0.012 * breath,
            lean: simd_quatf(angle: 0.07, axis: [1, 0, 0]), size: [1, 1 + 0.018 * breath, 1], eyes: 0.10 + 0.35 * jerk)
        props.hide()
        guard t > 2 else { return }
        for (i, z) in props.zs.enumerated() {                                 // Zs drift up from the helmet
            let u = ((t - 2) / 3.6 + 1 - Float(i) / 3).truncatingRemainder(dividingBy: 1)
            z.isEnabled = t - 2 > Float(i) * 1.2 && jerk < 0.1
            z.position = [0.1, 1.62 + 0.62 * u, -0.26 - 0.22 * u + 0.05 * sin(u * 9)]
            z.scale = SIMD3(repeating: max(0.01, (0.45 + 0.75 * u) * (1 - Self.ramp(u, 0.8, 1))))
        }
    }

    /// You touched the screen while they slept: a jump, wide eyes, a quick shake of the head. `t` 0...1.2 seconds
    func wakeUp(_ t: Float, _ props: IdleProps) {
        props.hide()
        let e = 1 - Self.ramp(t, 0.9, 1.2), jump = Self.arc(t, 0, 0.4), shake = t > 0.45 && t < 0.95 ? 0.35 * sin((t - 0.45) / 0.25 * 2 * .pi) : 0
        lay(e, hands: [Float(-1), 1].map { [0.10, 0.78 + 0.50 * jump, $0 * (0.32 + 0.14 * jump)] }, head: Self.turn(shake, 0, 0), lift: 0.26 * jump, eyes: t < 0.45 ? 1.35 : 1)
    }
}
